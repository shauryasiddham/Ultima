import AppKit
import SwiftUI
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

    @Published public private(set) var busy = false
    @Published public private(set) var lastProblem: String?
    public let memory = AssistantMemory()

    private let model: IslandModel
    private let key = TalkKey()
    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let brain = Brain()
    private let executor: Executor
    private var hideWork: DispatchWorkItem?
    private var pending: (actions: [AssistantAction], said: String, heard: String)?
    private var listening = false
    /// False for test launches: no microphone or speech prompts.
    public var allowPrompts = true

    public init(model: IslandModel, controls: SystemControls) {
        self.model = model
        executor = Executor(controls: controls, model: model)
        enabled = defaults.object(forKey: "jarvisEnabled") as? Bool ?? true
        talkKey = TalkKey.Key(rawValue: defaults.string(forKey: "jarvisTalkKey") ?? "") ?? .rightOption
        speakReplies = defaults.object(forKey: "jarvisSpeak") as? Bool ?? true
        voiceID = defaults.string(forKey: "jarvisVoice")
        smartModel = defaults.bool(forKey: "jarvisSmart")
        speaker.voiceID = voiceID
        brain.model = smartModel ? .sonnet : .haiku
        executor.hooks.forgetMemory = { [weak self] in self?.memory.clear() }

        key.onStart = { [weak self] in self?.startListening() }
        key.onEnd = { [weak self] in self?.stopListening() }
        key.onCancel = { [weak self] in self?.cancelListening() }
        listener.onTranscript = { [weak self] text in
            guard let self, self.listening else { return }
            self.model.setAssistant(.init(phase: .listening, transcript: text))
        }
        listener.onLevel = { [weak model] level in model?.voice.push(level) }
        model.assistantAnswer = { [weak self] yes in self?.resolvePending(yes) }
        model.actions.toggleAssistant = { [weak self] in self?.toggleListening() }
        model.actions.assistantHint = { [weak self] in
            guard let self else { return "" }
            return self.talkKey == .off ? "Click to talk, click again when done" : "Hold \(self.talkKey.short) and speak, or click"
        }
    }

    public func setShowIsland(_ f: @escaping (IslandModel.Page) -> Void) { executor.hooks.showIsland = f }

    /// Starts watching the talk key (needs Accessibility, like the volume keys).
    public func start() { applySettings() }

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

    public func startListening() {
        guard enabled, allowPrompts, !listening else { return }
        Shortcuts.warm()
        speaker.stop()
        brain.cancel()
        hideWork?.cancel()
        guard SpeechListener.hasAccess else {
            requestAccess { [weak self] ok in
                if ok { self?.model.showToast(symbol: "waveform", tint: .blue, title: "Jarvis is ready", subtitle: "Hold your talk key and speak", duration: 3) }
                else { self?.showAnswer(heard: "", say: self?.lastProblem ?? "I need the microphone.", done: [], speak: false) }
            }
            return
        }
        do {
            try listener.start()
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
            do { try listener.start(); log("cycle \(i): listening") } catch { log("cycle \(i): \(error.localizedDescription)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                listener.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { run(i + 1) }
            }
        }
        run(0)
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
        guard listening else { return }
        listening = false
        listener.cancel()
        model.voice.reset()
        model.setAssistant(nil)
    }

    // MARK: Understanding and doing

    /// Typed requests (command bar Tab) come in here too.
    public func ask(_ text: String) {
        Shortcuts.warm()
        handle(text, spoken: false)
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
            pending = nil
        }
        if let plan = QuickIntent.parse(text) {
            carryOut(plan, heard: text)
            return
        }
        busy = true
        model.setAssistant(.init(phase: .thinking, transcript: text))
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        let ctx = Brain.Context(frontApp: front, runningApps: apps, facts: memory.facts, recent: memory.recent, extra: "")
        brain.think(text, context: ctx) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success(let plan): self.carryOut(plan, heard: text)
            case .failure(let e): self.showAnswer(heard: text, say: e.message, done: [], speak: true)
            }
        }
    }

    private func carryOut(_ plan: AssistantPlan, heard: String) {
        if let fact = plan.remember { memory.remember(fact) }
        let known = plan.actions.filter { ActionCatalog.spec($0.name) != nil }
        let safe = known.prefix { !ActionCatalog.isRisky($0) }
        let rest = Array(known.dropFirst(safe.count))
        var chips: [String] = []
        var extra: [String] = []
        for a in safe {
            let o = executor.run(a)
            if let c = o.chip, !o.failed { chips.append(c) }
            if let s = o.say { extra.append(s) }
        }
        var say = plan.say
        if !extra.isEmpty { say = ([say] + extra).filter { !$0.isEmpty }.joined(separator: " ") }
        if let first = rest.first {
            pending = (rest, say, heard)
            let question = rest.count == 1 ? executor.label(first) : "\(executor.label(first)) (and \(rest.count - 1) more)"
            Haptics.tick()
            model.setAssistant(.init(phase: .confirm, transcript: heard, reply: question, done: chips))
            if speakReplies { speaker.say(question) }
            scheduleHide(after: 20)
            return
        }
        if say.isEmpty { say = chips.isEmpty ? "Done." : "" }
        showAnswer(heard: heard, say: say, done: chips, speak: true)
    }

    private func resolvePending(_ yes: Bool) {
        guard let p = pending else { model.setAssistant(nil); return }
        pending = nil
        guard yes else {
            showAnswer(heard: p.heard, say: "Okay, I won't.", done: [], speak: true, hideAfter: 2)
            return
        }
        var chips: [String] = []
        var extra: [String] = []
        for a in p.actions {
            let o = executor.run(a)
            if let c = o.chip, !o.failed { chips.append(c) }
            if let s = o.say { extra.append(s) }
        }
        showAnswer(heard: p.heard, say: extra.isEmpty ? "Done." : extra.joined(separator: " "), done: chips, speak: true)
    }

    private func showAnswer(heard: String, say: String, done: [String], speak: Bool, hideAfter: TimeInterval? = nil) {
        let reply = say.isEmpty ? (done.isEmpty ? "Done." : done.joined(separator: " · ")) : say
        model.setAssistant(.init(phase: .answer, transcript: heard, reply: say.isEmpty && !done.isEmpty ? "Done." : reply, done: done))
        if speak && speakReplies && !say.isEmpty { speaker.say(Self.spoken(say)) }
        if !heard.isEmpty { memory.record(you: heard, jarvis: reply) }
        let words = Double(reply.split(separator: " ").count)
        scheduleHide(after: hideAfter ?? min(12, max(3.2, 1.6 + words * 0.33)))
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.listening, !self.busy else { return }
            self.pending = nil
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
        brain.cancel()
    }

    /// Screenshots only.
    public func preview(_ phase: IslandModel.AssistantState.Phase) {
        switch phase {
        case .listening:
            model.setAssistant(.init(phase: .listening, transcript: "Put Safari on the left and turn the volume down a bit"))
            for (i, v) in [0.2, 0.6, 0.9, 0.5, 0.7, 0.3, 0.8, 0.6, 0.4, 0.9, 0.5, 0.7].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) { [weak model] in model?.voice.push(v) }
            }
        case .thinking: model.setAssistant(.init(phase: .thinking, transcript: "Close everything except Safari"))
        case .answer: model.setAssistant(.init(phase: .answer, transcript: "Put Safari on the left and turn it down",
                                               reply: "Safari's on the left, and I've turned the volume down a touch.",
                                               done: ["Window left", "Quieter"]))
        case .confirm: model.setAssistant(.init(phase: .confirm, transcript: "Empty the trash", reply: "Empty the Trash? This can't be undone."))
        }
    }
}
