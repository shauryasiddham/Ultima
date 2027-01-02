import Foundation
import UltimaCore

/// Finds and talks to Claude Code, which answers using the user's own Claude subscription.
enum ClaudeCLI {
    /// Ultima's environment without anything that could switch Claude to an API key or another provider,
    /// so requests always use the subscription sign-in.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        for k in env.keys where k.hasPrefix("ANTHROPIC_") || k == "CLAUDECODE" || (k.hasPrefix("CLAUDE_") && k != "CLAUDE_CONFIG_DIR") { env[k] = nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        env["NO_COLOR"] = "1"
        return env
    }

    static func isSignInProblem(_ s: String) -> Bool {
        let l = s.lowercased()
        return ["failed to authenticate", "auth login", "log in", "/login", "not logged in", "invalid api key", "credential", "oauth", "unauthorized", "authentication"].contains { l.contains($0) }
    }
}

/// Signing in to Claude from Ultima: checks whether the sign-in works and opens Claude's sign-in page.
public final class ClaudeAccount: ObservableObject {
    public enum State: Equatable { case unknown, notInstalled, signedOut, signedIn, signingIn }
    @Published public private(set) var state: State = .unknown
    @Published public private(set) var problem: String?
    private var process: Process?
    private let queue = DispatchQueue(label: "ultima.claude-account", qos: .userInitiated)

    public init() {}

    public func refresh() {
        guard state != .signingIn else { return }
        guard let exe = Brain.claudePath else { state = .notInstalled; return }
        queue.async { [weak self] in
            let ok = Self.signedIn(exe)
            DispatchQueue.main.async {
                guard let self, self.state != .signingIn else { return }
                self.state = ok ? .signedIn : .signedOut
                if ok { self.problem = nil }
            }
        }
    }

    /// Claude refused a request because of the sign-in.
    func markSignedOut() { if state != .signingIn { state = .signedOut } }

    private static func signedIn(_ exe: URL) -> Bool {
        let p = Process()
        p.executableURL = exe
        p.arguments = ["auth", "status"]
        p.environment = ClaudeCLI.environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["loggedIn"] as? Bool ?? false
    }

    /// Opens Claude's sign-in page in the browser (Claude Code's own sign-in; Ultima never sees the password).
    public func signIn(done: ((Bool) -> Void)? = nil) {
        guard state != .signingIn else { return }
        guard let exe = Brain.claudePath else { state = .notInstalled; done?(false); return }
        state = .signingIn
        problem = nil
        let p = Process()
        p.executableURL = exe
        p.arguments = ["auth", "login", "--claudeai"]
        p.environment = ClaudeCLI.environment
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let hold = Pipe()          // stays open and empty: it waits for the browser, not for typing
        p.standardInput = hold
        process = p
        queue.async { [weak self] in
            var ok = false
            do {
                try p.run()
                let limit = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 300, execute: limit)
                p.waitUntilExit()
                limit.cancel()
                ok = Self.signedIn(exe)
            } catch {}
            withExtendedLifetime(hold) {}
            DispatchQueue.main.async {
                guard let self else { return }
                self.process = nil
                self.state = ok ? .signedIn : .signedOut
                self.problem = ok ? nil : "The sign-in didn't finish. Try again, and click Authorize on the page that opens."
                done?(ok)
            }
        }
    }

    public func cancelSignIn() { if let p = process, p.isRunning { p.terminate() } }
}

/// Something that looks at the screen and says what to do next (Claude; a fixed script in tests).
protocol ScreenMind: AnyObject {
    func next(_ text: String, jpeg: Data?) -> Result<String, Brain.BrainError>
    func close()
}

/// One Claude conversation kept open for a whole task, so each step doesn't wait for Claude to start up again.
final class ClaudeSession: ScreenMind {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private let lock = NSLock()
    private var closed = false
    private let patience: TimeInterval
    /// Called (off the main thread) when Claude starts a web search or opens a page, with what it's looking for.
    var onSearch: ((String) -> Void)?

    /// `web` lets Claude search and read public web pages. Nothing else is ever switched on: no files, no commands.
    init?(model: String, system: String, web: Bool = false, schema: String? = nil, patience: TimeInterval = 60) {
        self.patience = patience
        guard let exe = Brain.claudePath else { return nil }
        process.executableURL = exe
        process.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                             "--model", model, "--system-prompt", system,
                             "--tools", web ? "WebSearch,WebFetch" : ""] + (web ? ["--allowedTools", "WebSearch,WebFetch"] : [])
                             + (schema.map { ["--json-schema", $0] } ?? [])
                             + ["--strict-mcp-config", "--setting-sources", "", "--no-session-persistence"]
        process.environment = ClaudeCLI.environment
        process.currentDirectoryURL = Brain.workspace
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // If Claude quits, writing to it should fail quietly instead of taking Ultima down with it.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { return nil }
    }

    func next(_ text: String, jpeg: Data?) -> Result<String, Brain.BrainError> { next(text, pictures: jpeg.map { [$0] } ?? []) }

    func next(_ text: String, pictures: [Data]) -> Result<String, Brain.BrainError> {
        var content: [[String: Any]] = []
        for jpeg in pictures { content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]) }
        content.append(["type": "text", "text": text])
        guard var line = try? JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content]]) else { return .failure(.init("Something went wrong.")) }
        line.append(0x0A)
        do { try input.fileHandleForWriting.write(contentsOf: line) } catch { return .failure(.init("Claude stopped.", tryApple: false)) }

        let limit = DispatchWorkItem { [weak self] in self?.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + patience, execute: limit)
        defer { limit.cancel() }
        while let event = readLine() {
            guard let json = try? JSONSerialization.jsonObject(with: event) as? [String: Any], json["type"] as? String == "result" else {
                if let onSearch, let said = String(data: event, encoding: .utf8), said.contains("\"tool_use\""), let what = Self.search(in: event) { onSearch(what) }
                continue
            }
            let result = json["result"] as? String ?? ""
            if json["is_error"] as? Bool == true { return .failure(Brain.failure(from: result)) }
            if let o = json["structured_output"], let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) { return .success(s) }
            return .success(result)
        }
        return .failure(.init(isClosed ? "Claude took too long. Try again?" : "Claude stopped.", tryApple: false))
    }

    private static func search(in event: Data) -> String? {
        let message = (try? JSONSerialization.jsonObject(with: event) as? [String: Any])?["message"] as? [String: Any]
        for c in message?["content"] as? [[String: Any]] ?? [] where c["type"] as? String == "tool_use" {
            let i = c["input"] as? [String: Any]
            if let q = i?["query"] as? String { return "Searching for \(q)…" }
            if let u = i?["url"] as? String { return "Reading \(URL(string: u)?.host ?? "a page")…" }
        }
        return nil
    }

    private func readLine() -> Data? {
        while true {
            if let n = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<n])
                buffer = Data(buffer[(n + 1)...])
                return line
            }
            let more = output.fileHandleForReading.availableData
            if more.isEmpty { return nil }
            buffer.append(more)
        }
    }

    var isRunning: Bool { process.isRunning && !isClosed }

    private var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    deinit { close() }
}
