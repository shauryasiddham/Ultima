import Foundation
import Combine
import UltimaCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Where answers come from. No API keys anywhere:
///  • Apple: the on-device model in macOS (free, private, nothing leaves the Mac).
///  • Gemini: Google's `gemini` command-line tool, signed in with your Google account (AI Pro limits).
///  • Claude: Anthropic's `claude` command-line tool, signed in with your Claude account.
public enum AIProviderKind: String, CaseIterable, Identifiable, Codable {
    case apple, gemini, claude
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .apple: return "Apple Intelligence (on this Mac)"
        case .gemini: return "Gemini (your Google account)"
        case .claude: return "Claude (your Claude account)"
        }
    }
    public var shortName: String {
        switch self {
        case .apple: return "Apple Intelligence"
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        }
    }
    public var privacy: String {
        switch self {
        case .apple: return "Runs entirely on your Mac. Nothing is sent anywhere."
        case .gemini: return "What you ask is sent to Google through the Gemini tool, under your Google account."
        case .claude: return "What you ask is sent to Anthropic through the Claude tool, under your Claude account."
        }
    }
}

public enum ProviderStatus: Equatable {
    case ready
    case needsSetup(String)
    public var isReady: Bool { self == .ready }
}

/// Built-in actions on text you choose (usually what you copied). Only ever run when you pick them.
public enum AITask: Equatable {
    case ask(String)
    case summarize(String)
    case rewritePolitely(String)
    case fixGrammar(String)
    case explainError(String)
    case translateToEnglish(String)

    public var title: String {
        switch self {
        case .ask(let q): return q
        case .summarize: return "Summary of your clipboard"
        case .rewritePolitely: return "Polite rewrite"
        case .fixGrammar: return "Corrected text"
        case .explainError: return "What this error means"
        case .translateToEnglish: return "English translation"
        }
    }

    /// True when the answer is meant to replace the original text (so Return pastes it).
    public var producesReplacement: Bool {
        switch self {
        case .rewritePolitely, .fixGrammar, .translateToEnglish: return true
        default: return false
        }
    }

    static let limit = 6000

    var prompt: String {
        func clip(_ s: String) -> String { s.count > Self.limit ? String(s.prefix(Self.limit)) + "\n[…truncated]" : s }
        switch self {
        case .ask(let q):
            return q
        case .summarize(let t):
            return "Summarize the following text in a few short bullet points:\n\n\(clip(t))"
        case .rewritePolitely(let t):
            return "Rewrite the following message so it is polite, warm and clear, keeping its meaning and language. Reply with only the rewritten message, no preamble:\n\n\(clip(t))"
        case .fixGrammar(let t):
            return "Correct the spelling and grammar of the following text, keeping its wording and tone. Reply with only the corrected text:\n\n\(clip(t))"
        case .explainError(let t):
            return "Explain this error message in plain English for a non-programmer, then give the most likely fix in one or two steps:\n\n\(clip(t))"
        case .translateToEnglish(let t):
            return "Translate the following text into natural English. Reply with only the translation:\n\n\(clip(t))"
        }
    }

    static let instructions = "You are the assistant built into Ultima, a Mac utility. Be concise and direct. Use short paragraphs or bullet points. Do not use tools or ask follow-up questions."
}

public final class AIService: ObservableObject {
    public enum Phase: Equatable { case idle, thinking, streaming, done, failed(String) }

    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var text = ""
    @Published public private(set) var task: AITask?
    @Published public private(set) var usedProvider: AIProviderKind?
    @Published public var preferred: AIProviderKind {
        didSet { UserDefaults.standard.set(preferred.rawValue, forKey: "aiProvider") }
    }

    private var job: Task<Void, Never>?
    private var process: Process?

    public init() {
        preferred = AIProviderKind(rawValue: UserDefaults.standard.string(forKey: "aiProvider") ?? "") ?? .apple
    }

    public var isBusy: Bool { phase == .thinking || phase == .streaming }

    // MARK: Status

    public func status(_ kind: AIProviderKind) -> ProviderStatus {
        switch kind {
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                switch SystemLanguageModel.default.availability {
                case .available: return .ready
                case .unavailable(let reason):
                    switch reason {
                    case .appleIntelligenceNotEnabled: return .needsSetup("Turn on Apple Intelligence in System Settings › Apple Intelligence & Siri.")
                    case .modelNotReady: return .needsSetup("Apple Intelligence is still downloading. Try again later.")
                    case .deviceNotEligible: return .needsSetup("This Mac doesn't support Apple Intelligence.")
                    @unknown default: return .needsSetup("Apple Intelligence isn't available right now.")
                    }
                }
            }
            #endif
            return .needsSetup("Needs macOS 26 or later.")
        case .gemini:
            guard CLITool.find("gemini") != nil else {
                return .needsSetup("Install Google's Gemini tool: open Terminal and run  brew install gemini-cli")
            }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            guard FileManager.default.fileExists(atPath: home + "/.gemini/oauth_creds.json") else {
                return .needsSetup("Sign in once: open Terminal, run  gemini  and choose “Sign in with Google”.")
            }
            return .ready
        case .claude:
            guard CLITool.find("claude") != nil else {
                return .needsSetup("Install Claude Code: open Terminal and run  curl -fsSL https://claude.ai/install.sh | bash  then run  claude  once to sign in.")
            }
            return .ready
        }
    }

    /// The provider that will actually answer: your choice if it's ready, otherwise the first one that is.
    public var activeProvider: AIProviderKind? {
        if status(preferred).isReady { return preferred }
        return AIProviderKind.allCases.first { status($0).isReady }
    }

    // MARK: Asking

    public func run(_ task: AITask) {
        cancel()
        self.task = task
        text = ""
        guard let provider = activeProvider else {
            phase = .failed(status(preferred).setupMessage ?? "No AI is set up yet. See Settings › AI.")
            return
        }
        usedProvider = provider
        phase = .thinking
        let prompt = task.prompt
        job = Task { [weak self] in
            do {
                switch provider {
                case .apple:
                    try await self?.streamApple(prompt)
                case .gemini, .claude:
                    try await self?.streamCLI(provider, prompt)
                }
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.text = self.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.phase = self.text.isEmpty ? .failed("No answer came back.") : .done
                }
            } catch {
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.phase = .failed(Self.describe(error))
                }
            }
        }
    }

    public func cancel() {
        job?.cancel()
        job = nil
        if let p = process, p.isRunning { p.terminate() }
        process = nil
        if isBusy { phase = .idle }
    }

    public func reset() {
        cancel()
        phase = .idle
        text = ""
        task = nil
    }

    private func publish(_ t: String) async {
        await MainActor.run {
            guard !Task.isCancelled else { return }
            self.text = t
            self.phase = .streaming
        }
    }

    private func streamApple(_ prompt: String) async throws {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let session = LanguageModelSession(instructions: AITask.instructions)
            for try await snapshot in session.streamResponse(to: prompt) {
                try Task.checkCancellation()
                await publish(snapshot.content)
            }
            return
        }
        #endif
        throw AIError.message("Apple Intelligence needs macOS 26 or later.")
    }

    private func streamCLI(_ kind: AIProviderKind, _ prompt: String) async throws {
        guard let exe = CLITool.find(kind == .gemini ? "gemini" : "claude") else { throw AIError.message("The \(kind.shortName) tool isn't installed.") }
        let full = AITask.instructions + "\n\n" + prompt
        let args: [String] = kind == .gemini
            ? ["-p", full, "-o", "text"]
            : ["-p", full, "--output-format", "text", "--permission-mode", "plan"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = CLITool.searchPath
        env["NO_COLOR"] = "1"
        if kind == .gemini { env["GOOGLE_GENAI_USE_GCA"] = "true" }   // "Sign in with Google", no API key

        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.environment = env
        // An empty folder of Ultima's own, so the tool never sees your files.
        p.currentDirectoryURL = CLITool.workspace
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        await MainActor.run { self.process = p }

        let stream = AsyncStream<String> { continuation in
            out.fileHandleForReading.readabilityHandler = { h in
                let data = h.availableData
                if data.isEmpty { continuation.finish(); h.readabilityHandler = nil } else {
                    continuation.yield(String(decoding: data, as: UTF8.self))
                }
            }
        }
        try p.run()
        var collected = ""
        let started = Date()
        for await chunk in stream {
            try Task.checkCancellation()
            collected += chunk
            await publish(TextClean.stripANSI(collected))
            if Date().timeIntervalSince(started) > 180 { p.terminate(); throw AIError.message("\(kind.shortName) took too long.") }
        }
        p.waitUntilExit()
        if p.terminationStatus != 0 && collected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let errText = TextClean.stripANSI(String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            throw AIError.message(Self.friendly(errText, kind: kind))
        }
    }

    enum AIError: Error { case message(String) }

    static func describe(_ error: Error) -> String {
        if case AIError.message(let m) = error { return m }
        return error.localizedDescription
    }

    static func friendly(_ stderr: String, kind: AIProviderKind) -> String {
        let s = stderr.lowercased()
        if s.contains("auth") || s.contains("login") || s.contains("sign in") || s.contains("credential") {
            return "\(kind.shortName) needs you to sign in. Open Terminal, run  \(kind == .gemini ? "gemini" : "claude")  once and follow the steps."
        }
        if s.contains("quota") || s.contains("rate") || s.contains("429") {
            return "\(kind.shortName) says you've hit a usage limit. Try again later or switch provider in Settings › AI."
        }
        let line = stderr.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        return line.map { "\(kind.shortName): \($0)" } ?? "\(kind.shortName) didn't answer."
    }
}

extension ProviderStatus {
    var setupMessage: String? {
        if case .needsSetup(let m) = self { return m }
        return nil
    }
}

/// Finds command-line tools installed by Homebrew, npm or their own installers.
/// (Apps launched from the Dock don't get your Terminal's PATH, so look in the usual places.)
enum CLITool {
    static var searchPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.claude/local",
                home + "/.npm-global/bin", home + "/.bun/bin", "/usr/bin", "/bin"].joined(separator: ":")
    }

    static func find(_ name: String) -> URL? {
        for dir in searchPath.split(separator: ":") {
            let path = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    static var workspace: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ultima/AI Workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
