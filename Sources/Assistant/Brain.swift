import Foundation
import UltimaCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The thinking part for requests the instant matcher doesn't know. Uses Claude through the Claude Code
/// app with your Claude subscription (no API key), with Claude's own tools switched off: it can only answer
/// with a plan made of Ultima's actions, which Ultima then checks and carries out. Falls back to Apple's
/// on-device model (answers only) when Claude isn't set up or the Mac is offline.
final class Brain {
    enum Model: String, CaseIterable, Identifiable {
        case haiku, sonnet
        var id: String { rawValue }
        var title: String { self == .haiku ? "Fast (Haiku)" : "Smartest (Sonnet)" }
    }

    struct Context {
        var frontApp: String?
        var runningApps: [String]
        var facts: [String]
        var recent: [AssistantMemory.Turn]
        var extra: String
        var apps = ""
        var skills: [AssistantMemory.Skill] = []
    }

    var model: Model = .sonnet
    var log: (String) -> Void = { _ in }
    private static let keep: TimeInterval = 120
    private let queue = DispatchQueue(label: "ultima.brain", qos: .userInitiated, attributes: .concurrent)
    private let starter = DispatchQueue(label: "ultima.brain.start", qos: .userInitiated)
    private let lock = NSLock()
    private var run = 0
    private var active: ClaudeSession?
    private var ready: (session: ClaudeSession, model: Model, since: Date)?

    static var claudePath: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for dir in [home + "/.local/bin", home + "/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", home + "/.npm-global/bin"] {
            let p = dir + "/claude"
            if FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    static var claudeReady: Bool { claudePath != nil }

    static var appleReady: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { if case .available = SystemLanguageModel.default.availability { return true } }
        #endif
        return false
    }

    func cancel() {
        lock.lock()
        run += 1
        let s = active
        active = nil
        lock.unlock()
        s?.close()
    }

    /// Calls back on the main thread with a plan, or an error message to say.
    func think(_ text: String, context: Context, done: @escaping (Result<AssistantPlan, BrainError>) -> Void) {
        if Self.claudeReady {
            askClaude(text, context: context) { [weak self] result in
                if case .failure(let e) = result, e.tryApple, Self.appleReady {
                    self?.askApple(text, context: context, done: done)
                } else {
                    done(result)
                }
            }
        } else if Self.appleReady {
            askApple(text, context: context, done: done)
        } else {
            done(.failure(.init("I can only do quick commands until Claude is set up. See Settings › Jarvis.", tryApple: false)))
        }
    }

    struct BrainError: Error {
        let message: String
        let tryApple: Bool
        /// The Claude sign-in has run out: offer to sign in again.
        let signIn: Bool
        init(_ message: String, tryApple: Bool = true, signIn: Bool = false) { self.message = message; self.tryApple = tryApple; self.signIn = signIn }
    }

    static func failure(from text: String) -> BrainError {
        ClaudeCLI.isSignInProblem(text) ? BrainError("Your Claude sign-in has run out.", tryApple: false, signIn: true) : BrainError(friendly(text))
    }

    /// The same for every request, so Claude can be started before you've finished speaking.
    /// Everything about this moment comes with the request (`situation`).
    static let instructions = """
    You are Jarvis, the voice assistant built into Ultima on the user's Mac. You speak in a warm, brief, \
    slightly witty British-butler style, like Tony Stark's Jarvis, but never verbose, and never call the user "sir" or "madam".
    Reply ONLY with JSON matching the schema: "say" is what you speak aloud (one or two short sentences, \
    no markdown, no lists, no emoji); "actions" are steps for Ultima to carry out, in order.
    You can ONLY use these actions (anything else is ignored):
    \(ActionCatalog.promptList)
    Rules:
    - Use actions to do things; never describe steps for the user to do themselves if an action exists.
    - For simple questions you're sure of, answer in "say" (max 3 sentences) with no actions. Use "tell" for live facts about this Mac.
    - Use look_up for anything that changes or that you could be wrong about (news, prices, scores, opening times, people, \
    products, releases), instead of guessing or opening a search page. web_search only opens the browser: use it when the user asks to see results there.
    - Anything to draw, chart, map out, visualise, compare side by side, explain with a picture, quiz or revise: show_visual. \
    from: web for current facts and figures, screen for what they're looking at, area if they want to pick a part, file for a document, otherwise none. \
    Put every number, name and detail the user gave into "request". Several things to draw go into one show_visual.
    - "This", "this page", "what I'm reading", "on my screen": read_screen, or show_visual from screen. "This text" or "what I selected", to be changed: edit_selection.
    - "How do I…" or "show me how to…" for something in an app on this Mac: show_me. If they want it done for them: use_mac.
    - New documents, essays, letters, lists to keep as a file: write_file. Changes to a file that exists: edit_file. A note goes in their notes app (use_mac).
    - look_up, show_visual, read_screen, read_file, edit_file, write_file, edit_selection, show_me, weather and calculate speak their own result, so leave "say" empty with them.
    - Use remind for reminders ("at" worked out from the time now; for repeats, the first time), routine for jobs you should do yourself on a schedule.
    - If the user says which app they use for something, use set_app, once per app, and don't also put it in "remember".
    - Actions marked [asks the user first] are confirmed by Ultima, so just include them; don't ask or mention confirming in "say".
    - If something isn't possible with these actions, say so briefly and suggest the closest thing.
    - Prefer the specific actions; they're instant. Use "use_mac" only for what they can't do (working inside an app or \
    website: making a note, filling in a page, playing a certain song, changing a setting). Put it last, give it the whole goal \
    including any app to open, and don't add open_app or open_url before it.
    - open_url always uses the default browser and can't read the page. If the user names a browser, or wants something found or \
    answered from a page, use only use_mac, and don't answer from memory in "say".
    - write_email only opens the email. If the user clearly asked to send it, follow it with use_mac: "Click Send on the new \
    email that is open in Mail". Write message and email text in the user's own voice, not yours, and don't sign it as Jarvis.
    - For files, pass the name as spoken. If you don't know where it is, leave "folder" out.
    - App names: "Apple Notes" means Apple's own; otherwise use the app's real name (e.g. "Google Chrome", "Visual Studio Code", "System Settings").
    - If the user tells you a lasting fact or preference about themselves, put it in "remember".
    - Never invent results; "say" is spoken before the actions finish, so phrase it as what you're doing.
    - Each message starts with <situation>: what's going on right now, for you to use. The user's own words come after it, under "Request:".
    """

    static func situation(_ c: Context) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEEE, yyyy-MM-dd HH:mm"
        var s = "Now: \(df.string(from: Date()))."
        if let f = c.frontApp { s += "\nFront app: \(f)." }
        if !c.runningApps.isEmpty { s += "\nOpen apps: \(c.runningApps.joined(separator: ", "))." }
        if !c.apps.isEmpty { s += "\nThe user's own apps. Always use these for that kind of job, also inside use_mac tasks, unless the user names another:\n" + c.apps }
        if !c.skills.isEmpty { s += "\nHow-tos the user taught you (follow them in use_mac when they fit):\n" + c.skills.map { "- \($0.name): \($0.how.prefix(500))" }.joined(separator: "\n") }
        if !c.extra.isEmpty { s += "\n" + c.extra }
        if !c.facts.isEmpty { s += "\nThings the user asked you to remember:\n" + c.facts.map { "- \($0)" }.joined(separator: "\n") }
        if !c.recent.isEmpty {
            s += "\nRecent conversation (oldest first):\n" + c.recent.map { "User: \($0.you)\nJarvis: \($0.jarvis)" }.joined(separator: "\n")
        }
        return s
    }

    // MARK: Claude (Claude Code CLI, the user's subscription)

    private func askClaude(_ text: String, context: Context, done: @escaping (Result<AssistantPlan, BrainError>) -> Void) {
        let model = model, started = Date()
        let message = "<situation>\n\(Self.situation(context))\n</situation>\n\nRequest: \(text)"
        lock.lock(); run += 1; let me = run; lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            var result: Result<AssistantPlan, BrainError> = .failure(.init("Couldn't start Claude."))
            let early = self.takeReady(model)
            // One that was waiting may have died in the meantime: then start a new one.
            for (session, wasReady) in [(early, true), (nil, false)] where !wasReady || session != nil {
                guard let s = session ?? Self.start(model) else { break }
                guard self.hold(s, me) else { s.close(); return }
                let t = Date()
                switch s.next(message, pictures: []) {
                case .success(let raw):
                    let wrapped = (try? JSONSerialization.data(withJSONObject: ["result": raw])) ?? Data()
                    result = AssistantPlan.decode(claudeEnvelope: wrapped).map { .success($0) } ?? .failure(.init("Claude didn't answer. Try again?"))
                case .failure(let e): result = .failure(.init(e.message, tryApple: !e.signIn, signIn: e.signIn))
                }
                s.close()
                self.log(String(format: "plan in %.2f s (%@)", Date().timeIntervalSince(started), wasReady ? "Claude was ready" : "Claude started fresh"))
                if case .failure(let e) = result, wasReady, !e.signIn, Date().timeIntervalSince(t) < 3, self.current(me) { continue }
                break
            }
            guard self.current(me) else { return }
            DispatchQueue.main.async { if self.current(me) { done(result) } }
        }
    }

    private static func start(_ model: Model) -> ClaudeSession? {
        ClaudeSession(model: model.rawValue, system: instructions, schema: ActionCatalog.replySchema, patience: 45)
    }

    // MARK: Ready and waiting

    /// Starts Claude before there's anything to ask, which hides most of the wait. Nothing is sent until you've asked.
    /// One waiting Claude takes about 230 MB, so it's let go if it isn't used.
    func getReady() {
        guard Self.claudeReady else { return }
        let model = model
        starter.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let old = self.ready
            self.lock.unlock()
            if let old, old.model == model, old.session.isRunning, Date().timeIntervalSince(old.since) < Self.keep / 2 { return }
            old?.session.close()
            guard let s = Self.start(model) else { return }
            self.lock.lock(); self.ready = (s, model, Date()); self.lock.unlock()
            self.starter.asyncAfter(deadline: .now() + Self.keep) { [weak self] in self?.letGo(s) }
        }
    }

    /// Nobody needs it after all.
    func standDown() { starter.async { [weak self] in self?.letGo(nil) } }

    private func letGo(_ only: ClaudeSession?) {
        lock.lock()
        let s = only == nil || ready?.session === only ? ready?.session : nil
        if s != nil { ready = nil }
        lock.unlock()
        s?.close()
    }

    private func takeReady(_ model: Model) -> ClaudeSession? {
        starter.sync {
            lock.lock()
            let r = ready
            ready = nil
            lock.unlock()
            guard let r else { return nil }
            if r.model == model, r.session.isRunning { return r.session }
            r.session.close()
            return nil
        }
    }

    private func hold(_ s: ClaudeSession, _ me: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard run == me else { return false }
        active = s
        return true
    }

    private func current(_ me: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return run == me }

    static func friendly(_ s: String) -> String {
        let l = s.lowercased()
        if l.contains("limit") || l.contains("429") || l.contains("quota") { return "Claude says you've hit your usage limit for now." }
        if l.contains("network") || l.contains("enotfound") || l.contains("offline") || l.contains("connect") {
            return "I can't reach Claude. Are you online?"
        }
        return "Claude didn't answer. Try again?"
    }

    static var workspace: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ultima/AI Workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Apple's on-device model (backup: answers questions, no actions)

    private func askApple(_ text: String, context: Context, done: @escaping (Result<AssistantPlan, BrainError>) -> Void) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            Task {
                do {
                    let session = LanguageModelSession(instructions: """
                    You are Jarvis, a brief, friendly voice assistant on a Mac. Answer in at most three short spoken \
                    sentences, no markdown. You can't take actions here; if asked to do something, say you need \
                    Claude for that (set up in Settings › Jarvis).
                    """)
                    let reply = try await session.respond(to: text)
                    await MainActor.run { done(.success(AssistantPlan(say: reply.content))) }
                } catch {
                    await MainActor.run { done(.failure(.init("I couldn't work that out.", tryApple: false))) }
                }
            }
            return
        }
        #endif
        done(.failure(.init("I couldn't work that out.", tryApple: false)))
    }
}
