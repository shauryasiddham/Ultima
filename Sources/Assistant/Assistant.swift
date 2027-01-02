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
    /// How much of a reply is read aloud (Settings › Jarvis › Voice).
    @Published public var spokenPart: SpokenPart { didSet { defaults.set(spokenPart.rawValue, forKey: "jarvisSpeakPart") } }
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
    public let cards = Cards()
    public let reminders = Reminders()
    /// Whether to check with you before acting.
    @Published public var askMode: AskMode { didSet { defaults.set(askMode.rawValue, forKey: "jarvisAsk") } }
    /// Your app for each kind of job: "notes" → "Folio".
    @Published public var myApps: [String: String] { didSet { defaults.set(myApps, forKey: Apps.choicesKey) } }

    /// Who it is, and how strongly Ultron plays the part. A Claude started early was told the old one, so it's let go.
    @Published public var persona = Persona.current { didSet { defaults.set(persona.rawValue, forKey: Persona.key); Persona.current = persona; brain.standDown() } }
    @Published public var manner = UltronManner.current { didSet { defaults.set(manner.rawValue, forKey: UltronManner.key); UltronManner.current = manner; brain.standDown() } }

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
    private let studio: Studio
    private let guide = Guide()
    /// Goes up with every new request, so leftovers of an older one can tell they're no longer wanted.
    private var job = 0
    private var listening = false
    /// False for test launches: no microphone or speech prompts.
    public var allowPrompts = true { didSet { executor.allowPrompts = allowPrompts; memory.keeps = allowPrompts; cards.keeps = allowPrompts; reminders.keeps = allowPrompts } }

    public init(model: IslandModel, controls: SystemControls) {
        self.model = model
        executor = Executor(controls: controls, model: model)
        studio = Studio(files: executor.files)
        myApps = Apps.choices.chosen
        askMode = AskMode(rawValue: defaults.string(forKey: "jarvisAsk") ?? "") ?? .risky
        enabled = defaults.object(forKey: "jarvisEnabled") as? Bool ?? true
        talkKey = TalkKey.Key(rawValue: defaults.string(forKey: "jarvisTalkKey") ?? "") ?? .rightOption
        speakReplies = defaults.object(forKey: "jarvisSpeak") as? Bool ?? true
        spokenPart = defaults.string(forKey: "jarvisSpeakPart").flatMap(SpokenPart.init) ?? .whole
        voiceID = defaults.string(forKey: "jarvisVoice")
        // 2.1: Sonnet is now as quick as Haiku here and plans better, so it became the default once.
        if !defaults.bool(forKey: "jarvisSonnet210") { defaults.set(true, forKey: "jarvisSmart"); defaults.set(true, forKey: "jarvisSonnet210") }
        smartModel = defaults.bool(forKey: "jarvisSmart")
        speechLanguage = defaults.string(forKey: "jarvisSpeechLanguage") ?? ""
        avoidBluetoothMic = defaults.object(forKey: "jarvisBuiltInMic") as? Bool ?? true
        listener.avoidBluetoothMic = avoidBluetoothMic
        speaker.voiceID = voiceID
        brain.model = smartModel ? .sonnet : .haiku
        executor.hooks.forgetMemory = { [weak self] in self?.memory.clear() }

        reminders.onDue = { [weak self] in self?.due($0) }
        cards.onButton = { [weak self] id, card in self?.pressed(id, on: card) }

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
        reminders.start()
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
            let place = Locale.current.localizedString(forRegionCode: String(v.language.suffix(2))) ?? v.language
            return (v.identifier, "\(v.name), \(place)\(q)")
        }
    }

    /// The ring of metal in Ultron's voice.
    @Published public var metalVoice: Bool = UserDefaults.standard.object(forKey: MachineVoice.key) as? Bool ?? true {
        didSet { defaults.set(metalVoice, forKey: MachineVoice.key) }
    }
    /// Plays silently: one reply cut short by the next, which then runs to its end.
    public func testPlaying(_ log: @escaping (String) -> Void) {
        speaker.muted = true
        speaker.say("This one is interrupted before it can finish what it has to say.")
        for (t, what) in [(1.0, "first"), (1.5, "stopped"), (2.5, "second"), (6.0, "after")] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
                if what == "stopped" { speaker.stop() }
                log("\(what): playing \(speaker.isPlaying)")
                if what == "stopped" { speaker.say("It is done.") }
            }
        }
    }
    public func saveVoice(_ text: String, to url: URL, done: @escaping (String) -> Void) { speaker.save(text, to: url, done: done) }
    public func previewVoice() {
        speaker.say(spokenPart == .word ? "Very well. … Done." : spokenPart.say(persona.sample(manner), .answer, as: persona) ?? "")
    }

    /// Reads a reply aloud, or as much of it as you want to hear. True if it talks for the whole of it.
    @discardableResult
    private func speak(_ text: String, _ moment: SpokenPart.Moment) -> Bool {
        guard speakReplies, let s = spokenPart.say(text, moment, as: persona) else { return false }
        agent.log("says: \(s)")
        speaker.say(s)
        return spokenPart == .whole
    }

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
        brain.getReady()
        if speakReplies { speaker.getReady() }
        Shortcuts.warm()
        Vocabulary.refresh()
        speaker.stop()
        // Talking over Jarvis stops what it's doing, unless it just asked you something.
        if pending == nil { stopWork() }
        hideWork?.cancel()
        guard SpeechListener.hasAccess else {
            requestAccess { [weak self] ok in
                if ok { self?.model.showToast(symbol: "waveform", tint: .blue, title: "\(Persona.current.name) is ready", subtitle: "Hold your talk key and speak", duration: 3) }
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
                            let h = DictationText.choose(text, d.second)
                            log("\(name) \(new ? "new" : "old") \(Int(Date().timeIntervalSince(t) * 1000)) ms: \(h.text)" + (h.other.map { "   | \($0)\(h.unsure ? " (unsure)" : "")" } ?? ""))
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
        listener.finish { [weak self] heard in
            self?.model.voice.reset()
            self?.handle(heard.text, spoken: true, heard: heard)
        }
    }

    private var listenerTranscript: String { model.assistant?.transcript ?? "" }

    private func cancelListening() {
        guard listening else { listener.cancel(); return }
        listening = false
        brain.standDown()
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
        studio.cancel()
        guide.cancel()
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
        brain.getReady()
        if speakReplies { speaker.getReady() }
    }

    private func closeTyping() {
        guard model.assistant?.phase == .typing else { return }
        brain.standDown()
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

    private func handle(_ raw: String, spoken: Bool, heard: DictationText.Heard? = nil, routine: Bool = false) {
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
        if let plan = QuickIntent.parse(text), !misheard(plan), heard?.unsure != true {
            brain.standDown()
            carryOut(plan, heard: text)
            return
        }
        busy = true
        hideWork?.cancel()
        model.setAssistant(.init(phase: .thinking, transcript: text))
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        var extra = spoken ? Self.spokenNote(heard?.other) : ""
        if routine { extra += Self.routineNote }
        if let c = cards.showing { extra += "\nA card called “\(c.title)” is on screen. For changes to it use show_visual with change true." }
        if !agent.lastSteps.isEmpty { extra += "\nWhat you last did step by step in apps: \(agent.lastSteps.joined(separator: "; "))." }
        let ctx = Brain.Context(frontApp: front, runningApps: apps, facts: memory.facts, recent: memory.recent, extra: extra, apps: Apps.choices.prompt, skills: memory.skills)
        let me = job
        brain.think(text, context: ctx) { [weak self] result in
            guard let self, self.job == me else { return }
            self.busy = false
            switch result {
            case .success(var plan):
                if routine { plan.actions.removeAll { !Self.fineAlone($0) } }
                self.carryOut(plan, heard: text, routine: routine)
            case .failure(let e): self.explain(e, heard: text)
            }
        }
    }

    /// Dictation gets unusual names wrong in ways that are easy to put right with a list to hand.
    private static func spokenNote(_ other: String?) -> String {
        (other.map { "A second recogniser heard: “\($0)”. Combine the two into what was most likely said.\n" } ?? "") + """
        This request was spoken and turned into text, so a word may be misheard. If something doesn't fit, take the \
        similar-sounding word that does (especially app and people's names) and act on that. For a text, email or file name, \
        fix only obvious mishearings.
        Installed apps: \(Vocabulary.apps.prefix(150).joined(separator: ", ")).
        """
    }

    /// Says what went wrong, or offers to sign in to Claude again and then carries on with the request.
    private func explain(_ e: Brain.BrainError, heard: String) {
        guard e.signIn else { showAnswer(heard: heard, say: e.message, done: [], speak: true, failed: true); return }
        claude.markSignedOut()
        let me = job
        ask("\(e.message) Open the sign-in page?", heard: heard, chips: []) { [weak self] yes in
            guard let self, self.job == me else { return }
            guard yes else { self.showAnswer(heard: heard, say: "Okay. You can sign in from Settings, \(Persona.current.name).", done: [], speak: false); return }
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
        speak(question, .question)
        scheduleHide(after: 30)
    }

    private static let routineNote = """

    This is a routine the user scheduled, running by itself while they may be busy with something else. Don't use use_mac, show_me, \
    edit_selection or read_screen, and nothing that asks first. For information use look_up with visual true, so it stays on screen.
    """

    /// What a routine may do with nobody watching: nothing that types, clicks, quits, sends or can't be undone.
    private static func fineAlone(_ a: AssistantAction) -> Bool {
        !ActionCatalog.isRisky(a) && !["use_mac", "show_me", "edit_selection", "read_screen", "edit_file", "quit_app", "sleep", "lock_screen", "cleaning_mode", "screenshot", "routine", "remind"].contains(a.name)
    }

    private func carryOut(_ plan: AssistantPlan, heard: String, routine: Bool = false) {
        if let fact = plan.remember { memory.remember(fact) }
        let known = plan.actions.filter { ActionCatalog.spec($0.name) != nil }
        // "Always ask": one question for the whole plan. Routines were approved when you scheduled them.
        if !routine, let question = askMode.question(for: known) {
            let me = job
            ask(question, heard: heard, chips: []) { [weak self] yes in
                guard let self, self.job == me else { return }
                guard yes else { self.showAnswer(heard: heard, say: persona.refusal, done: [], speak: true, hideAfter: 2); return }
                self.working(heard, "")
                self.begin(known, plan.say, heard: heard, routine: false)
            }
            return
        }
        begin(known, plan.say, heard: heard, routine: routine)
    }

    private func begin(_ known: [AssistantAction], _ planned: String, heard: String, routine: Bool) {
        // Working in an app can take a while, so say the reply up front instead of at the end.
        var say = planned
        if known.contains(where: { $0.name == "use_mac" }) {
            speak(say, .start)
            say = ""
        }
        // These come back with their own answer.
        if known.contains(where: { Studio.names.contains($0.name) || Self.own.contains($0.name) || ["show_me", "weather", "calculate"].contains($0.name) }) { say = "" }
        next(known[...], Progress(heard: heard, say: say, routine: routine))
    }

    /// What one request has done so far.
    private struct Progress {
        var heard: String
        var say: String
        var chips: [String] = []
        var extra: [String] = []
        var routine = false
        var failed = false
        /// A card from an earlier step, which the next one mustn't replace.
        var cardID: UUID?
    }

    /// Carries out the steps one after another; each finishes before the next starts.
    private func next(_ actions: ArraySlice<AssistantAction>, _ p: Progress) {
        guard let a = actions.first else {
            busy = false
            var say = ([p.say] + p.extra).filter { !$0.isEmpty }.joined(separator: " ")
            if say.isEmpty && p.chips.isEmpty { say = "Done." }
            showAnswer(heard: p.heard, say: say, done: p.chips, speak: true, failed: p.failed)
            return
        }
        let me = job
        let rest = actions.dropFirst()
        busy = true

        func finish(_ o: Executor.Outcome, confirmed: Bool = false) {
            guard job == me else { return }
            var p = p
            if confirmed { p.say = "" }
            if Studio.names.contains(a.name) { p.cardID = cards.showing?.id }
            if let c = o.chip, !o.failed { p.chips.append(c) }
            if let s = o.say {
                // The planned reply assumed it would work.
                if o.failed { p.say = ""; p.failed = true }
                p.extra.append(s)
            }
            // Later steps usually build on earlier ones, so a failure ends it.
            next(o.failed ? [] : rest, p)
        }

        if a.name == "use_mac" {
            useMac(a["task"] ?? p.heard, p) { finish($0) }
        } else if a.name == "show_me" {
            showMe(a["task"] ?? p.heard, p) { finish($0) }
        } else if Studio.names.contains(a.name) {
            work(a, p) { finish($0) }
        } else if Self.own.contains(a.name) {
            doOwn(a) { finish($0) }
        } else if a.name == "weather" {
            weather(a, p) { finish($0) }
        } else if a.name == "calculate" {
            finish(SpokenMath.answer(a["expression"] ?? "").map { .init(say: $0) } ?? .init(say: "I couldn't work that out.", failed: true))
        } else if ActionCatalog.isRisky(a) {
            executor.prepare(a) { [weak self] r in
                guard let self, self.job == me else { return }
                switch r {
                case .failure(let e): finish(.init(say: e.message, failed: true))
                case .success(let (_, action)) where self.askMode == .never:
                    self.agent.log("not asking (Never ask): \(action.name)")
                    self.executor.perform(action) { o in finish(o, confirmed: true) }
                case .success(let (question, action)):
                    self.ask(question, heard: p.heard, chips: p.chips) { [weak self] yes in
                        guard let self, self.job == me else { return }
                        guard yes else {
                            self.busy = false
                            self.showAnswer(heard: p.heard, say: persona.refusal, done: p.chips, speak: true, hideAfter: 2)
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
            if self.askMode == .never { self.agent.log("not asking (Never ask): \(question)"); answer(true); return }
            self.ask(question, heard: p.heard, chips: p.chips) { [weak self] yes in
                if yes { self?.working(p.heard, "Carrying on…") }
                answer(yes)
            }
        }
        // The smarter model is as quick per step here and makes far fewer slips (measured), so it always does this part.
        var goal = task == p.heard ? task : "\(task)\nThe user's own words: \(p.heard)"
        if !myApps.isEmpty { goal += "\nApps the user prefers (use these unless they named another):\n\(Apps.choices.prompt)" }
        if !memory.skills.isEmpty { goal += "\nHow-tos the user taught you, if one fits:\n" + memory.skills.suffix(10).map { "\($0.name): \($0.how)" }.joined(separator: "\n") }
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

    // MARK: Web, cards, documents, teaching

    private func work(_ a: AssistantAction, _ p: Progress, done: @escaping (Executor.Outcome) -> Void) {
        let me = job
        working(p.heard, Studio.status(a))
        studio.start(a, heard: p.heard, onCard: cards.showing, status: { [weak self] s in
            guard let self, self.job == me, !self.listening else { return }
            self.working(p.heard, s)
        }) { [weak self] r in
            guard let self, self.job == me else { return }
            switch r {
            case .success(let o):
                // A routine's answer stays up until you've seen it.
                let card = o.card ?? (p.routine && !o.say.isEmpty ? Card(["title": String(p.heard.prefix(60)), "blocks": [["type": "text", "text": o.say]]]) : nil)
                if let card {
                    if p.cardID != nil, p.cardID == self.cards.showing?.id, a["change"] != "true" { self.cards.pinCurrent() }
                    self.cards.show(card)
                }
                done(.init(chip: o.chip, say: o.say))
            case .failure(let e) where e.signIn:
                self.busy = false
                self.explain(e, heard: p.heard)
            case .failure(let e): done(.init(say: e.message, failed: true))
            }
        }
    }

    private func weather(_ a: AssistantAction, _ p: Progress, done: @escaping (Executor.Outcome) -> Void) {
        let q = WeatherQuestion(place: a["place"] ?? "", day: a["day"] ?? "", rain: a["rain"] == "true"), me = job
        working(p.heard, "Checking the forecast…")
        Task { @MainActor [weak self] in
            let r: Result<(place: String, forecast: Forecast), Error>
            do { r = .success(try await Weather.ask(q)) } catch { r = .failure(error) }
            guard let self, self.job == me else { return }
            switch r {
            case .success(let w):
                // A whole week is easier to see than to hear, and a routine's answer has to stay until you're back.
                if q.day == "week" || p.routine, let c = Weather.card(w.forecast, place: w.place) { self.cards.show(c) }
                done(.init(say: w.forecast.say(q, place: w.place)))
            case .failure(let e): done(.init(say: (e as? Weather.Problem)?.say ?? "I couldn't get the forecast.", failed: true))
            }
        }
    }

    private func showMe(_ task: String, _ p: Progress, done: @escaping (Executor.Outcome) -> Void) {
        guard AXIsProcessTrusted() else {
            done(.init(say: "To point at things I need Accessibility. Turn on Ultima in System Settings, Privacy and Security, Accessibility.", failed: true))
            return
        }
        let me = job
        working(p.heard, "Looking at your screen…")
        guide.onStep = { [weak self] s in
            guard let self, self.job == me, !self.listening else { return }
            self.working(p.heard, s)
            self.speak(s, .step)
        }
        guide.start(task) { [weak self] ending in
            guard let self, self.job == me else { return }
            switch ending {
            case .finished(let s): done(.init(say: s))
            case .stopped:
                self.stopWork()
                self.showAnswer(heard: p.heard, say: "Stopped.", done: [], speak: false, hideAfter: 2)
            case .failed(let e) where e.signIn:
                self.busy = false
                self.explain(e, heard: p.heard)
            case .failed(let e): done(.init(say: e.message, failed: true))
            }
        }
    }

    /// Actions about Jarvis's own things: reminders, cards, your apps, how-tos.
    private static let own: Set<String> = ["remind", "routine", "list_reminders", "cancel_reminder", "set_app", "learn", "save_card", "close_card"]

    private func doOwn(_ a: AssistantAction, done: @escaping (Executor.Outcome) -> Void) {
        switch a.name {
        case "remind", "routine":
            let text = (a[a.name == "routine" ? "task" : "text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let s = a["in"].flatMap(Double.init).map { Schedule(at: Date().addingTimeInterval($0)) } ?? Schedule(at: a["at"], every: a["every"])
            guard !text.isEmpty, let s else { done(.init(say: "When should that be?", failed: true)); return }
            reminders.add(Reminder(text: text, schedule: s, isRoutine: a.name == "routine"))
            let soon = a["in"].flatMap(Double.init)
            let when = soon.map { "in \($0 < 90 ? "\(Int($0)) seconds" : $0 < 5400 ? "\(Int(($0 / 60).rounded())) minutes" : DurationText.clock($0))" } ?? s.spoken()
            done(.init(chip: a.name == "routine" ? "Routine set" : "Reminder set", say: a.name == "routine" ? "I'll do that \(when)." : "I'll remind you \(when)."))
        case "list_reminders":
            guard !reminders.list.isEmpty else { done(.init(say: "You have no reminders.")); return }
            let rows = reminders.list.map { [$0.text, ($0.isRoutine ? "I do this " : "") + ($0.paused ? "paused" : ($0.schedule.every.isEmpty ? $0.schedule.spoken() : $0.schedule.spoken()))] }
            if let c = Card(["title": "Reminders", "blocks": [["type": "table", "columns": ["What", "When"], "rows": rows]]]) { cards.show(c, separate: true) }
            done(.init(say: "You have \(rows.count)."))
        case "cancel_reminder":
            let hits = reminders.matching(a["text"] ?? "")
            guard !hits.isEmpty else { done(.init(say: "I couldn't find that reminder.", failed: true)); return }
            hits.forEach { reminders.remove($0.id) }
            done(.init(chip: hits.count == 1 ? "Cancelled" : "Cancelled \(hits.count)", say: hits.count == 1 ? "Cancelled: \(hits[0].text)." : nil))
        case "set_app":
            guard let kind = MyApps.kind(a["kind"] ?? ""), let name = a["app"] else { done(.init(say: "Which app, and for what?", failed: true)); return }
            guard let url = Apps.find(name) else { done(.init(say: "I couldn't find an app called \(name).", failed: true)); return }
            let app = Apps.displayName(url)
            myApps[kind.id] = app
            done(.init(chip: "\(kind.title): \(app)", say: "I'll use \(app) for \(kind.title.lowercased()) from now on."))
        case "learn":
            guard let name = a["name"], let how = a["how"], !how.isEmpty else { done(.init(say: "What should I remember how to do?", failed: true)); return }
            memory.learn(name, how)
            done(.init(chip: "Learned", say: "I'll remember how to do that."))
        case "save_card":
            cards.save(pdf: a["format"] == "pdf") { url in done(url.map { .init(chip: "Saved \($0.lastPathComponent)", say: "It's in your Downloads.") } ?? .init(say: "There's no card on screen to save.", failed: true)) }
        default:
            done(cards.closeCurrent() ? .init(chip: "Closed") : .init(say: "There's no card on screen.", failed: true))
        }
    }

    /// A reminder's time has come.
    private func due(_ r: Reminder) {
        if r.isRoutine {
            // Never talk over you or something that's still running.
            guard !busy, !listening, pending == nil, model.assistant?.phase != .typing else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.due(r) }
                return
            }
            handle(r.text, spoken: false, routine: true)
            return
        }
        NSSound(named: "Glass")?.play()
        model.showToast(symbol: "bell.fill", tint: .orange, title: r.text, subtitle: "Reminder", duration: 8, pulse: true)
        if !listening { speak("A reminder: \(r.text).", .reminder) }
        let card = Card(["title": "Reminder", "text": r.text, "blocks": [
            ["type": "text", "text": "**\(r.text)**"],
            ["type": "buttons", "items": [["id": "done", "label": "Done"], ["id": "snooze", "label": "In 10 minutes"]]],
        ]])
        if let card { cards.show(card, separate: true) }
    }

    private func pressed(_ id: String, on card: Card) {
        switch id {
        case "snooze":
            let o = (try? JSONSerialization.jsonObject(with: Data(card.json.utf8))) as? [String: Any]
            if let t = o?["text"] as? String { reminders.add(Reminder(text: t, schedule: Schedule(at: Date().addingTimeInterval(600)))) }
        case "undo":
            _ = cards.closeCurrent()
            executor.perform(AssistantAction("undo_files")) { [weak self] o in self?.showAnswer(heard: "", say: o.say ?? o.chip ?? "Undone.", done: [], speak: false, hideAfter: 2.5) }
        default: break
        }
    }

    private func resolvePending(_ yes: Bool) {
        guard pending != nil else { model.setAssistant(nil); return }
        speaker.stop()
        hideWork?.cancel()
        answerPending(yes)
    }

    private func showAnswer(heard: String, say: String, done: [String], speak aloud: Bool, failed: Bool = false, hideAfter: TimeInterval? = nil) {
        let reply = say.isEmpty ? (done.isEmpty ? "Done." : done.joined(separator: " · ")) : say
        model.setAssistant(.init(phase: .answer, transcript: heard, reply: say.isEmpty && !done.isEmpty ? "Done." : reply, done: done))
        agent.log("answer: \(reply) \(done)")
        var heardInFull = false
        if aloud, !say.isEmpty {
            heardInFull = speak(say, failed ? .failed : done.isEmpty ? .answer : .done)
        } else if aloud, spokenPart == .word, !done.isEmpty {
            speak("Done.", .done)
        }
        if !heard.isEmpty { memory.record(you: heard, jarvis: reply) }
        let words = Double(reply.split(separator: " ").count)
        // A long answer stays at least until it has been read out.
        scheduleHide(after: hideAfter ?? min(heardInFull ? 60 : 20, max(3.2, 1.6 + words * (heardInFull ? 0.45 : 0.33))))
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

    public func shutDown() {
        key.stop()
        listener.cancel()
        VoiceProcess.shared.close()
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
    public func logSteps(_ log: @escaping (String) -> Void) { agent.log = log; brain.log = log; studio.log = log; guide.log = log; cards.log = log }

    /// Test launches: what holding the talk key does for Claude.
    public func testGetReady() { brain.getReady() }
    /// The city used when Settings has none.
    public static var clockCity: String { Weather.clockCity }

    /// Test launches: rings a spot on screen for a moment.
    public func testRing() { guide.demo() }
    /// Test launches: shows a reminder as if it had just come due.
    public func testReminder(_ text: String) { due(Reminder(text: text, schedule: Schedule(at: Date()))) }
    /// Every installed app, for the My apps list.
    public static func installedApps() -> [String] { Apps.installedNames().sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }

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
