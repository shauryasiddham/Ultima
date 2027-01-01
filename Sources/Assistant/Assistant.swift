import AppKit
import SwiftUI
import AVFoundation
import Speech
import UltimaCore
import SystemKit
import DesignSystem
import Island

/// Jarvis: hold your talk key, speak, let go. Everyday requests run instantly on the Mac; anything else
/// goes to Claude (your subscription), which plans with Ultima's fixed set of actions. Risky actions ask first.
/// Replies appear in the island and are spoken briefly.
public final class Assistant: ObservableObject {
    // Settings
    private let defaults = UserDefaults.standard
    @Published public var enabled: Bool { didSet { defaults.set(enabled, forKey: "jarvisEnabled"); applySettings() } }
    @Published public var talkKey: TalkKey.Key { didSet { defaults.set(talkKey.rawValue, forKey: "jarvisTalkKey"); applySettings() } }
    @Published public var speakReplies: Bool { didSet { defaults.set(speakReplies, forKey: "jarvisSpeak") } }
    @Published public var voiceID: String? { didSet { defaults.set(voiceID, forKey: "jarvisVoice"); speaker.voiceID = voiceID } }
    @Published public var smartModel: Bool { didSet { defaults.set(smartModel, forKey: "jarvisSmart"); brain.model = smartModel ? .sonnet : .haiku } }

    /// The language and accent Jarvis listens for, like "en_SG". Empty follows the Mac.
    @Published public var speechLanguage: String { didSet { defaults.set(speechLanguage, forKey: "jarvisSpeechLanguage"); prepareDictation() } }
    @Published public var avoidBluetoothMic: Bool { didSet { defaults.set(avoidBluetoothMic, forKey: "jarvisBuiltInMic"); listener.avoidBluetoothMic = avoidBluetoothMic } }
    public enum DictationStatus { case preparing, modern, classic }
    @Published public private(set) var dictationStatus = DictationStatus.preparing

    @Published public private(set) var busy = false
    @Published public private(set) var lastProblem: String?
    public let memory = AssistantMemory()
    public let claude = ClaudeAccount()

    private let model: IslandModel
    private let key = TalkKey()
    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let brain = Brain()
    private let executor: Executor
    private var hideWork: DispatchWorkItem?
    /// A "Should I?" waiting for yes or no. Always answered: no answer counts as no.
    private var pending: ((Bool) -> Void)?
    private let agent = ScreenAgent()
    /// Goes up with every new request, so leftovers of an older one can tell they're no longer wanted.
    private var job = 0
    private var listening = false
    /// False for test launches: no microphone or speech prompts.
    public var allowPrompts = true { didSet { executor.allowPrompts = allowPrompts; memory.keeps = allowPrompts } }

    public init(model: IslandModel, controls: SystemControls) {
        self.model = model
        executor = Executor(controls: controls, model: model)
        enabled = defaults.object(forKey: "jarvisEnabled") as? Bool ?? true
        talkKey = TalkKey.Key(rawValue: defaults.string(forKey: "jarvisTalkKey") ?? "") ?? .rightOption
        speakReplies = defaults.object(forKey: "jarvisSpeak") as? Bool ?? true
        voiceID = defaults.string(forKey: "jarvisVoice")
        smartModel = defaults.bool(forKey: "jarvisSmart")
        speechLanguage = defaults.string(forKey: "jarvisSpeechLanguage") ?? ""
        avoidBluetoothMic = defaults.object(forKey: "jarvisBuiltInMic") as? Bool ?? true
        listener.avoidBluetoothMic = avoidBluetoothMic
        speaker.voiceID = voiceID
        brain.model = smartModel ? .sonnet : .haiku
        executor.hooks.forgetMemory = { [weak self] in self?.memory.clear() }

        key.onPrepare = { [weak self] in self?.prepareListening() }
        key.onDoubleTap = { [weak self] in self?.toggleTyping() }
        key.onStart = { [weak self] in self?.startListening() }
        key.onEnd = { [weak self] in self?.stopListening() }
        key.onCancel = { [weak self] in self?.cancelListening() }
        listener.onTranscript = { [weak self] text in
            guard let self, self.listening else { return }
            self.model.setAssistant(.init(phase: .listening, transcript: text))
        }
        listener.onLevel = { [weak model] level in model?.voice.push(level) }
        model.assistantAnswer = { [weak self] yes in
            // Source process 0 is a real mouse or trackpad; anything else is a program clicking.
            let e = NSApp.currentEvent
            let from = e?.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? -1
            self?.agent.log("button clicked: \(yes ? "Do it" : "Cancel") (event \(e.map { "\($0.type.rawValue)" } ?? "none"), from process \(from), ours \(e.map(ScreenHands.isOurs) ?? false))")
            self?.resolvePending(yes)
        }
        model.assistantSubmit = { [weak self] text in self?.submitTyped(text) }
        model.assistantCloseTyping = { [weak self] in self?.closeTyping() }
        model.actions.typeToAssistant = { [weak self] in self?.startTyping() }
        model.actions.toggleAssistant = { [weak self] in self?.toggleListening() }
        model.actions.assistantHint = { [weak self] in
            guard let self else { return "" }
            return self.talkKey == .off ? "Click to talk, click again when done" : "Hold \(self.talkKey.short) to talk, double-tap to type"
        }
    }

    public func setShowIsland(_ f: @escaping (IslandModel.Page) -> Void) { executor.hooks.showIsland = f }

    /// Starts watching the talk key (needs Accessibility, like the volume keys).
    public func start() {
        applySettings()
        prepareDictation()
    }

    /// Gets the dictation engine and the names it should expect ready, so talking starts at once.
    public func prepareDictation(_ done: @escaping () -> Void = {}) {
        var locale = speechLanguage.isEmpty ? Locale.current : Locale(identifier: speechLanguage)
        listener.locale = locale
        Vocabulary.refresh()
        guard #available(macOS 26.0, *) else { dictationStatus = .classic; done(); return }
        if speechLanguage.isEmpty { locale = ModernDictation.best(for: locale) }
        listener.locale = locale
        dictationStatus = .preparing
        ModernDictation.prepare(locale) { [weak self] ok in self?.dictationStatus = ok ? .modern : .classic; done() }
    }

    /// Languages to choose from, as (code, name), with the Mac's own language first.
    public static func speechLanguages() async -> [(id: String, name: String)] {
        guard #available(macOS 26.0, *) else { return [] }
        let mine = Locale.current.language.languageCode
        return await ModernDictation.languages().map { l in
            (l.identifier, Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier, l.language.languageCode == mine)
        }.sorted { $0.2 != $1.2 ? $0.2 : $0.1 < $1.1 }.map { ($0.0, $0.1) }
    }

    private func applySettings() {
        key.key = talkKey
        if enabled && talkKey != .off && AXIsProcessTrusted() { key.start() } else { key.stop() }
    }

    public var keyActive: Bool { key.isRunning }
    public var claudeReady: Bool { Brain.claudeReady }
    public var appleReady: Bool { Brain.appleReady }
    public var hasMicAccess: Bool { SpeechListener.hasAccess }

    public static func voices() -> [(id: String, name: String)] {
        Speaker.voices().map { v in
            let q = v.quality == .premium ? " (Premium)" : (v.quality == .enhanced ? " (Enhanced)" : "")
            return (v.identifier, v.name + q)
        }
    }

    public func previewVoice() { speaker.say("Good evening. All systems are ready when you are.") }

    public func requestAccess(_ done: @escaping (Bool) -> Void = { _ in }) {
        SpeechListener.requestAccess { [weak self] access in
            if case .denied(let m) = access { self?.lastProblem = m; done(false) } else { self?.lastProblem = nil; done(true) }
        }
    }

    // MARK: Listening

    public func toggleListening() {
        if listening { stopListening() } else { startListening() }
    }

    /// Opens the microphone while it's still unclear whether you're holding the key or just tapping it.
    private func prepareListening() {
        guard enabled, allowPrompts, !listening, SpeechListener.hasAccess else { return }
        try? listener.start()
    }

    public func startListening() {
        guard enabled, allowPrompts, !listening else { return }
        Shortcuts.warm()
        Vocabulary.refresh()
        speaker.stop()
        // Talking over Jarvis stops what it's doing, unless it just asked you something.
        if pending == nil { stopWork() }
        hideWork?.cancel()
        guard SpeechListener.hasAccess else {
            requestAccess { [weak self] ok in
                if ok { self?.model.showToast(symbol: "waveform", tint: .blue, title: "Jarvis is ready", subtitle: "Hold your talk key and speak", duration: 3) }
                else { self?.showAnswer(heard: "", say: self?.lastProblem ?? "I need the microphone.", done: [], speak: false) }
            }
            return
        }
        do {
            if !listener.isListening { try listener.start() }
        } catch {
            showAnswer(heard: "", say: error.localizedDescription, done: [], speak: false)
            return
        }
        listening = true
        model.voice.reset()
        Haptics.tick()
        NSSound(named: "Tink")?.play()
        model.setAssistant(.init(phase: .listening))
    }

    /// Test launches: starts and stops the microphone a few times in a row. Runs only if access was already
    /// granted (never asks), and nothing heard is used.
    public static func microphoneSelfTest(cycles: Int, log: @escaping (String) -> Void) {
        guard SpeechListener.hasAccess else { log("no microphone/speech access; skipped"); return }
        let listener = SpeechListener()
        func run(_ i: Int) {
            guard i < cycles else { log("done"); return }
            let t = Date()
            do { try listener.start(); log("cycle \(i): listening after \(Int(Date().timeIntervalSince(t) * 1000)) ms") } catch { log("cycle \(i): \(error.localizedDescription)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                listener.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { run(i + 1) }
            }
        }
        run(0)
    }

    /// Test launches: says a sentence through the speakers and logs what Jarvis heard through the microphone. The sound
    /// starts right as listening does and the "key" is let go on the last word, like a real hurried request.
    public func testHearing(_ sentence: String, log: @escaping (String) -> Void, done: @escaping () -> Void) {
        guard SpeechListener.hasAccess else { log("no microphone/speech access; skipped"); done(); return }
        prepareDictation { [weak self] in
            guard let self else { return }
            do { try self.listener.start() } catch { log("couldn't listen: \(error.localizedDescription)"); done(); return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", "Samantha", sentence]
            p.terminationHandler = { _ in
                DispatchQueue.main.async {
                    let t = Date()
                    self.listener.finish { text in
                        log("said:  \(sentence)\nheard: \(text) (\(Int(Date().timeIntervalSince(t) * 1000)) ms after letting go)")
                        done()
                    }
                }
            }
            try? p.run()
        }
    }

    /// Test launches: runs every recording in a folder through the older and the newer dictation and logs both.
    public func testDictation(_ dir: String, log: @escaping (String) -> Void, done: @escaping () -> Void) {
        prepareDictation { [weak self] in
            guard let self else { return }
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".caf") }.sorted()
            var jobs = files.flatMap { f in [(f, false), (f, true)] }
            func next() {
                guard !jobs.isEmpty else { done(); return }
                let (name, new) = jobs.removeFirst()
                if !new && SFSpeechRecognizer.authorizationStatus() != .authorized { log("old skipped (no permission)"); next(); return }
                guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: dir + "/" + name)),
                      let d = new ? SpeechListener.makeDictation(self.listener.locale) : ClassicDictation(.current, words: []) else { log("\(name): failed"); next(); return }
                var text = ""
                d.onText = { text = $0 }
                DispatchQueue.global().async {
                    while let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024), (try? file.read(into: b, frameCount: 1024)) != nil, b.frameLength > 0 {
                        d.append(b)
                        Thread.sleep(forTimeInterval: Double(b.frameLength) / file.processingFormat.sampleRate / 3)   // three times live speed
                    }
                    DispatchQueue.main.async {
                        let t = Date()
                        var over = false
                        let end = {
                            guard !over else { return }
                            over = true
                            log("\(name) \(new ? "new" : "old") \(Int(Date().timeIntervalSince(t) * 1000)) ms: \(text)")
                            d.cancel()
                            next()
                        }
                        d.finish(end)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: end)
                    }
                }
            }
            // The names load in the background.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                log("engine: \(self.dictationStatus), language \(self.listener.locale.identifier), \(Vocabulary.words.count) names")
                next()
            }
        }
    }

    public func stopListening() {
        guard listening else { return }
        listening = false
        model.setAssistant(.init(phase: .thinking, transcript: listenerTranscript))
        listener.finish { [weak self] text in
            self?.model.voice.reset()
            self?.handle(text, spoken: true)
        }
    }

    private var listenerTranscript: String { model.assistant?.transcript ?? "" }

    private func cancelListening() {
        guard listening else { listener.cancel(); return }
        listening = false
        listener.cancel()
        model.voice.reset()
        answerPending(false)
        model.setAssistant(nil)
    }

    /// Drops whatever is running: thinking, clicking, waiting.
    private func stopWork() {
        job += 1
        busy = false
        brain.cancel()
        agent.cancel()
        answerPending(false)
    }

    private func answerPending(_ yes: Bool) {
        let p = pending
        pending = nil
        p?(yes)
    }

    // MARK: Typing

    private func toggleTyping() {
        if model.assistant?.phase == .typing { closeTyping() } else { startTyping() }
    }

    /// Opens the text box in the island. Not while Jarvis is working or waiting for a yes or no.
    public func startTyping() {
        guard enabled, !listening, !busy, pending == nil else { return }
        speaker.stop()
        hideWork?.cancel()
        Haptics.tick()
        model.setAssistant(.init(phase: .typing))
    }

    private func closeTyping() {
        guard model.assistant?.phase == .typing else { return }
        model.setAssistant(nil)
    }

    private func submitTyped(_ text: String) {
        guard model.assistant?.phase == .typing else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { closeTyping(); return }
        model.assistantDraft = ""
        ask(text)
    }

    // MARK: Understanding and doing

    /// Typed requests (command bar Tab) come in here too.
    public func ask(_ text: String, spoken: Bool = false) {
        Shortcuts.warm()
        handle(text, spoken: spoken)
    }

    private func handle(_ raw: String, spoken: Bool) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showAnswer(heard: "", say: "I didn't catch that.", done: [], speak: false, hideAfter: 1.8)
            return
        }
        // Answering a "Should I?" by voice.
        if pending != nil {
            let t = text.lowercased()
            if ["yes", "yeah", "yep", "do it", "go ahead", "sure", "ok", "okay", "confirm"].contains(where: { t.hasPrefix($0) }) { resolvePending(true); return }
            if ["no", "nope", "cancel", "stop", "don't", "never mind"].contains(where: { t.hasPrefix($0) }) { resolvePending(false); return }
        }
        stopWork()
        if ["stop", "cancel", "never mind", "nevermind", "stop it"].contains(text.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
            showAnswer(heard: "", say: "Stopped.", done: [], speak: false, hideAfter: 1.6)
            return
        }
        // An app nobody has heard of was probably misheard: Claude can work out which one was meant.
        let misheard = { (p: AssistantPlan) in spoken && p.actions.contains { a in a["app"].map { Apps.find($0) == nil } ?? false } }
        if let plan = QuickIntent.parse(text), !misheard(plan) {
            carryOut(plan, heard: text)
            return
        }
        busy = true
        hideWork?.cancel()
        model.setAssistant(.init(phase: .thinking, transcript: text))
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        let ctx = Brain.Context(frontApp: front, runningApps: apps, facts: memory.facts, recent: memory.recent, extra: spoken ? Self.spokenNote : "")
        let me = job
        brain.think(text, context: ctx) { [weak self] result in
            guard let self, self.job == me else { return }
            self.busy = false
            switch result {
            case .success(let plan): self.carryOut(plan, heard: text)
            case .failure(let e): self.explain(e, heard: text)
            }
        }
    }

    /// Dictation gets unusual names wrong in ways that are easy to put right with a list to hand.
    private static var spokenNote: String {
        """
        This request was spoken and turned into text, so a word may be misheard. If something doesn't fit, take the \
        similar-sounding word that does (especially app and people's names) and act on that. For a text, email or file name, \
        fix only obvious mishearings.
        Installed apps: \(Vocabulary.apps.prefix(150).joined(separator: ", ")).
        """
    }

    /// Says what went wrong, or offers to sign in to Claude again and then carries on with the request.
    private func explain(_ e: Brain.BrainError, heard: String) {
        guard e.signIn else { showAnswer(heard: heard, say: e.message, done: [], speak: true); return }
        claude.markSignedOut()
        let me = job
        ask("\(e.message) Open the sign-in page?", heard: heard, chips: []) { [weak self] yes in
            guard let self, self.job == me else { return }
            guard yes else { self.showAnswer(heard: heard, say: "Okay. You can sign in from Settings, Jarvis.", done: [], speak: false); return }
            self.claude.signIn { ok in
                guard self.job == me, !self.listening else { return }
                if ok { self.handle(heard, spoken: false) }
                else { self.showAnswer(heard: heard, say: self.claude.problem ?? "The sign-in didn't finish.", done: [], speak: false) }
            }
            self.showAnswer(heard: "", say: "I've opened Claude's sign-in page in your browser. Click Authorize there and I'll carry on.", done: [], speak: true, hideAfter: 8)
        }
    }

    /// Shows a "Should I?" in the island.
    private func ask(_ question: String, heard: String, chips: [String], answer: @escaping (Bool) -> Void) {
        pending = answer
        agent.log("asking: \(question)")
        Haptics.tick()
        model.setAssistant(.init(phase: .confirm, transcript: heard, reply: question, done: chips))
        if speakReplies { speaker.say(Self.spoken(question)) }
        scheduleHide(after: 30)
    }

    private func carryOut(_ plan: AssistantPlan, heard: String) {
        if let fact = plan.remember { memory.remember(fact) }
        let known = plan.actions.filter { ActionCatalog.spec($0.name) != nil }
        // Working in an app can take a while, so say the reply up front instead of at the end.
        var say = plan.say
        if known.contains(where: { $0.name == "use_mac" }) {
            if speakReplies, !say.isEmpty { speaker.say(Self.spoken(say)) }
            say = ""
        }
        next(known[...], Progress(heard: heard, say: say))
    }

    /// What one request has done so far.
    private struct Progress {
        var heard: String
        var say: String
        var chips: [String] = []
        var extra: [String] = []
    }

    /// Carries out the steps one after another; each finishes before the next starts.
    private func next(_ actions: ArraySlice<AssistantAction>, _ p: Progress) {
        guard let a = actions.first else {
            busy = false
            var say = ([p.say] + p.extra).filter { !$0.isEmpty }.joined(separator: " ")
            if say.isEmpty && p.chips.isEmpty { say = "Done." }
            showAnswer(heard: p.heard, say: say, done: p.chips, speak: true)
            return
        }
        let me = job
        let rest = actions.dropFirst()
        busy = true

        func finish(_ o: Executor.Outcome, confirmed: Bool = false) {
            guard job == me else { return }
            var p = p
            if confirmed { p.say = "" }
            if let c = o.chip, !o.failed { p.chips.append(c) }
            if let s = o.say {
                // The planned reply assumed it would work.
                if o.failed { p.say = "" }
                p.extra.append(s)
            }
            // Later steps usually build on earlier ones, so a failure ends it.
            next(o.failed ? [] : rest, p)
        }

        if a.name == "use_mac" {
            useMac(a["task"] ?? p.heard, p) { finish($0) }
        } else if ActionCatalog.isRisky(a) {
            executor.prepare(a) { [weak self] r in
                guard let self, self.job == me else { return }
                switch r {
                case .failure(let e): finish(.init(say: e.message, failed: true))
                case .success(let (question, action)):
                    self.ask(question, heard: p.heard, chips: p.chips) { [weak self] yes in
                        guard let self, self.job == me else { return }
                        guard yes else {
                            self.busy = false
                            self.showAnswer(heard: p.heard, say: "Okay, I won't.", done: p.chips, speak: true, hideAfter: 2)
                            return
                        }
                        self.working(p.heard, "")
                        // The reply was written before you were asked; what was done says it better now.
                        self.executor.perform(action) { o in finish(o, confirmed: true) }
                    }
                }
            }
        } else {
            executor.perform(a) { finish($0) }
        }
    }

    private func working(_ heard: String, _ status: String) {
        hideWork?.cancel()
        model.setAssistant(.init(phase: .thinking, transcript: heard, reply: status))
    }

    /// Clicks and types in whatever app the task needs, showing each step in the island.
    private func useMac(_ task: String, _ p: Progress, done: @escaping (Executor.Outcome) -> Void) {
        guard AXIsProcessTrusted() else {
            done(.init(say: "To use your apps I need Accessibility. Turn on Ultima in System Settings, Privacy and Security, Accessibility.", failed: true))
            return
        }
        let me = job
        working(p.heard, "Looking at your screen…")
        agent.onStatus = { [weak self] s in
            guard let self, self.job == me, !self.listening, self.pending == nil else { return }
            self.working(p.heard, s)
        }
        agent.confirm = { [weak self] question, answer in
            guard let self, self.job == me else { answer(false); return }
            self.ask(question, heard: p.heard, chips: p.chips) { [weak self] yes in
                if yes { self?.working(p.heard, "Carrying on…") }
                answer(yes)
            }
        }
        // The smarter model is as quick per step here and makes far fewer slips (measured), so it always does this part.
        let goal = task == p.heard ? task : "\(task)\nThe user's own words: \(p.heard)"
        agent.start(goal, makeMind: { ClaudeSession(model: Brain.Model.sonnet.rawValue, system: ScreenAgent.instructions) }) { [weak self] ending in
            guard let self, self.job == me else { return }
            switch ending {
            case .finished(let say): done(.init(say: say))
            case .stopped:
                self.stopWork()
                self.showAnswer(heard: p.heard, say: "Stopped.", done: p.chips, speak: false, hideAfter: 2)
            case .failed(let e) where e.signIn:
                self.busy = false
                self.explain(e, heard: p.heard)
            case .failed(let e): done(.init(say: e.message, failed: true))
            }
        }
    }

    private func resolvePending(_ yes: Bool) {
        guard pending != nil else { model.setAssistant(nil); return }
        speaker.stop()
        hideWork?.cancel()
        answerPending(yes)
    }

    private func showAnswer(heard: String, say: String, done: [String], speak: Bool, hideAfter: TimeInterval? = nil) {
        let reply = say.isEmpty ? (done.isEmpty ? "Done." : done.joined(separator: " · ")) : say
        model.setAssistant(.init(phase: .answer, transcript: heard, reply: say.isEmpty && !done.isEmpty ? "Done." : reply, done: done))
        agent.log("answer: \(reply) \(done)")
        if speak && speakReplies && !say.isEmpty { speaker.say(Self.spoken(say)) }
        if !heard.isEmpty { memory.record(you: heard, jarvis: reply) }
        let words = Double(reply.split(separator: " ").count)
        scheduleHide(after: hideAfter ?? min(12, max(3.2, 1.6 + words * 0.33)))
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.listening else { return }
            if self.pending != nil { self.agent.log("no answer, so no"); self.resolvePending(false); return }
            guard !self.busy else { return }
            self.model.setAssistant(nil)
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// Long answers show in full but only the first couple of sentences are spoken.
    static func spoken(_ s: String) -> String {
        guard s.count > 220 else { return s }
        var out = ""
        for sentence in s.split(separator: ".", omittingEmptySubsequences: true) {
            if out.count + sentence.count > 200 { break }
            out += sentence + "."
        }
        return out.isEmpty ? String(s.prefix(200)) : out
    }

    public func shutDown() {
        key.stop()
        listener.cancel()
        speaker.stop()
        stopWork()
        claude.cancelSignIn()
    }

    /// Test launches: reads the app in front and logs what Jarvis would see, or plays back fixed steps
    /// (a JSON list of replies) without asking Claude.
    public func testScreen(script: [String]?, log: @escaping (String) -> Void, done: @escaping () -> Void) {
        agent.log = log
        agent.onStatus = { log("status: \($0)") }
        agent.confirm = { q, answer in log("asks: \(q) (test answers no)"); answer(false) }
        agent.start("test", makeMind: { ScriptedMind(script ?? [], log: log) }) { ending in
            log("ended: \(ending)")
            done()
        }
    }

    /// Test launches: log every step of real requests.
    public func logSteps(_ log: @escaping (String) -> Void) { agent.log = log }

    /// Screenshots only.
    public func preview(_ phase: IslandModel.AssistantState.Phase) {
        switch phase {
        case .listening:
            model.setAssistant(.init(phase: .listening, transcript: "Put Safari on the left and turn the volume down a bit"))
            for (i, v) in [0.2, 0.6, 0.9, 0.5, 0.7, 0.3, 0.8, 0.6, 0.4, 0.9, 0.5, 0.7].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) { [weak model] in model?.voice.push(v) }
            }
        case .thinking: model.setAssistant(.init(phase: .thinking, transcript: "Make a note with my shopping list", reply: "Opening Notes"))
        case .answer: model.setAssistant(.init(phase: .answer, transcript: "Put Safari on the left and turn it down",
                                               reply: "Safari's on the left, and I've turned the volume down a touch.",
                                               done: ["Window left", "Quieter"]))
        case .typing: model.assistantDraft = "Make a note called groceries"; model.setAssistant(.init(phase: .typing))
        case .confirm: model.setAssistant(.init(phase: .confirm, transcript: "Empty the trash", reply: "Empty the Trash? This can't be undone."))
        }
    }
}
