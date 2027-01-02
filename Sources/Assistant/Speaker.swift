import AVFoundation
import ObjCSafety
import UltimaCore

/// The assistant's voice. Jarvis is a plain Apple voice; Ultron is an American one, lowered and run through a little
/// metal (`MachineVoice`). Call it from the main thread; the work happens on its own queue, because finding a voice and
/// waking the sound hardware take up to 100 ms, and that made the island stutter just as an answer appeared.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let queue = DispatchQueue(label: "ultima.speaker", qos: .userInitiated)
    var voiceID: String?
    var rate: Float = 0.52
    /// Tests play for real, but silently.
    var muted = false

    // Only touched on the queue.
    private var synth = AVSpeechSynthesizer()
    private var engine: AVAudioEngine?
    private var whenSpoken: (() -> Void)?
    /// Counts what was said, so sound that arrives late isn't played over something newer.
    private var turn = 0

    var isPlaying: Bool { queue.sync { engine?.isRunning == true || synth.isSpeaking } }

    func say(_ text: String) {
        let voiceID = voiceID, rate = rate, muted = muted
        queue.async { [self] in
            silence()
            if let natural = Self.natural(voiceID, for: text) { return speakNaturally(text, natural, rate, muted) }
            speakPlainly(text, voiceID, rate, muted)
        }
    }

    /// With one of Apple's voices.
    private func speakPlainly(_ text: String, _ voiceID: String?, _ rate: Float, _ muted: Bool) {
            guard let u = utterance(text, voiceID, rate) else { return }
            guard MachineVoice.isOn else { u.volume = muted ? 0 : 1; return synth.speak(u) }
            render(u) { [weak self] sound in
                guard let self else { return }
                guard let sound, self.play(sound, MachineVoice(for: u.voice), muted: muted) else { u.volume = muted ? 0 : 1; return self.synth.speak(u) }
            }
    }

    // MARK: The natural voice

    /// The natural voice to use: the one you picked, or for Ultron the calm one as soon as it's downloaded. It only knows
    /// English, so text in another script goes to Apple's.
    private static func natural(_ voiceID: String?, for text: String) -> NaturalVoice.Choice? {
        guard NaturalVoice.isInstalled else { return nil }
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        guard letters.filter({ $0.value > 0x24F }).count * 4 <= letters.count else { return nil }
        if let voiceID { return NaturalVoice.choices.first { $0.id == voiceID } }
        return Persona.current == .ultron ? NaturalVoice.choices[0] : nil
    }

    /// Wakes the voice up while you're still talking, so the answer isn't kept waiting.
    func getReady() {
        let voiceID = voiceID
        queue.async { if Self.natural(voiceID, for: "") != nil { VoiceProcess.shared.getReady() } }
    }

    private func speakNaturally(_ text: String, _ choice: NaturalVoice.Choice, _ rate: Float, _ muted: Bool) {
        turn += 1
        let mine = turn
        var player: AVAudioPlayerNode?
        VoiceProcess.shared.say(SpokenText.plain(text), speaker: choice.speaker, speed: Self.speed(rate), piece: { [weak self] sound in
            self?.queue.async {
                guard let self, self.turn == mine else { return }
                if let player { _ = ObjCSafety.catching { player.scheduleBuffer(sound, completionHandler: nil) }; return }
                player = self.begin(sound, MachineVoice.natural(), muted: muted)
            }
        }, end: { [weak self] spoke in
            self?.queue.async {
                guard let self, self.turn == mine else { return }
                guard spoke, let player, let e = self.engine else { return self.speakPlainly(text, nil, rate, muted) }
                guard let rest = Self.quiet() else { return }
                _ = ObjCSafety.catching { player.scheduleBuffer(rest, completionCallbackType: .dataPlayedBack) { [weak self, weak e] _ in self?.finished(e) } }
            }
        })
    }

    private static func clean(_ text: String) -> String { text.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func speed(_ rate: Float) -> Double {
        Double(rate / 0.52) * (Persona.current == .ultron ? (UltronManner.current == .villain ? 0.94 : 0.98) : 1)
    }

    /// Room for the echo to die away.
    private static func quiet() -> AVAudioPCMBuffer? {
        guard let f = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1), let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 7200) else { return nil }
        b.frameLength = 7200
        memset(b.floatChannelData![0], 0, 7200 * 4)
        return b
    }

    func stop() { queue.async { self.silence() } }

    private func silence() {
        turn += 1
        VoiceProcess.shared.stop()
        whenSpoken = nil
        // A new one each time: stopping one that is still writing leaves it in a muddle.
        if synth.delegate != nil || synth.isSpeaking { synth.delegate = nil; synth.stopSpeaking(at: .immediate); synth = AVSpeechSynthesizer() }
        if let e = engine { _ = ObjCSafety.catching { e.stop() }; engine = nil }
    }

    private func utterance(_ text: String, _ voiceID: String?, _ rate: Float) -> AVSpeechUtterance? {
        let clean = Self.clean(text)
        guard !clean.isEmpty else { return nil }
        let u = AVSpeechUtterance(string: clean)
        u.voice = voiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Self.bestVoice()
        u.rate = rate
        if Persona.current == .ultron { u.rate = rate * (UltronManner.current == .villain ? 0.94 : 0.97) }
        u.prefersAssistiveTechnologySettings = false
        return u
    }

    // MARK: The machine's voice

    /// The spoken words as sound, without playing them. Takes 0.2 to 0.5 s however long the text.
    private func render(_ u: AVSpeechUtterance, _ done: @escaping (AVAudioPCMBuffer?) -> Void) {
        var pieces: [AVAudioPCMBuffer] = []
        whenSpoken = { [weak self] in
            self?.whenSpoken = nil
            self?.synth.delegate = nil
            done(Self.join(pieces))
        }
        synth.delegate = self
        synth.write(u) { [queue] b in
            guard let b = b as? AVAudioPCMBuffer, b.frameLength > 0 else { return }
            queue.async { pieces.append(b) }
        }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        queue.async { if s === self.synth { self.whenSpoken?() } }
    }

    private static func join(_ pieces: [AVAudioPCMBuffer]) -> AVAudioPCMBuffer? {
        guard let rate = pieces.first?.format.sampleRate,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return nil }
        let quiet = AVAudioFrameCount(rate * 0.35)   // room for the echo to die away
        let length = pieces.reduce(0) { $0 + $1.frameLength } + quiet
        guard let all = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length), let out = all.floatChannelData?[0] else { return nil }
        var at = 0
        for p in pieces {
            let n = Int(p.frameLength)
            if let f = p.floatChannelData { for i in 0..<n { out[at + i] = f[0][i] } }
            else if let f = p.int16ChannelData { for i in 0..<n { out[at + i] = Float(f[0][i]) / 32768 } }
            else { return nil }
            at += n
        }
        for i in at..<Int(length) { out[i] = 0 }
        all.frameLength = length
        return all
    }

    private func play(_ sound: AVAudioPCMBuffer, _ voice: MachineVoice, muted: Bool) -> Bool { begin(sound, voice, muted: muted, last: true) != nil }

    /// Starts the sound hardware and plays this; more can be added to the player unless it's the last.
    private func begin(_ sound: AVAudioPCMBuffer, _ voice: MachineVoice, muted: Bool, last: Bool = false) -> AVAudioPlayerNode? {
        let e = AVAudioEngine()   // fresh, so it follows a change of headphones
        var started: AVAudioPlayerNode?
        let problem = ObjCSafety.catching {
            let player = voice.build(in: e, format: sound.format)
            if muted { e.mainMixerNode.outputVolume = 0 }
            do { try e.start() } catch { return }
            if last { player.scheduleBuffer(sound, completionCallbackType: .dataPlayedBack) { [weak self, weak e] _ in self?.finished(e) } }
            else { player.scheduleBuffer(sound, completionHandler: nil) }
            player.play()
            started = player
        }
        guard problem == nil, let started else { return nil }
        engine = e
        return started
    }

    private func finished(_ e: AVAudioEngine?) {
        queue.async {
            guard let e, self.engine === e else { return }
            _ = ObjCSafety.catching { e.stop() }
            self.engine = nil
        }
    }

    /// Saves what would be heard, for tests. Makes no sound.
    func save(_ text: String, to url: URL, done: @escaping (String) -> Void) {
        let voiceID = voiceID, rate = rate
        queue.async { [self] in
        if let natural = Self.natural(voiceID, for: text) {
            var pieces: [AVAudioPCMBuffer] = []
            let asked = Date()
            var first = 0.0
            VoiceProcess.shared.say(SpokenText.plain(text), speaker: natural.speaker, speed: Self.speed(rate),
                                    piece: { if pieces.isEmpty { first = Date().timeIntervalSince(asked) }; pieces.append($0) },
                                    end: { _ in write(Self.join(pieces), MachineVoice.natural(), natural.id + String(format: ", first sound after %.2f s", first)) })
            return
        }
        guard let u = utterance(text, voiceID, rate) else { return done("nothing to say") }
        render(u) { write($0, MachineVoice(for: u.voice), u.voice?.identifier ?? "default voice") }
        func write(_ sound: AVAudioPCMBuffer?, _ voice: MachineVoice, _ name: String) {
            guard let sound else { return DispatchQueue.main.async { done("no sound") } }
            let e = AVAudioEngine()
            var said = "failed"
            let problem = ObjCSafety.catching {
                do {
                    try e.enableManualRenderingMode(.offline, format: MachineVoice.full, maximumFrameCount: 4096)
                    let player = voice.build(in: e, format: sound.format)
                    try e.start()
                    player.scheduleBuffer(sound, completionHandler: nil)
                    player.play()
                    let file = try AVAudioFile(forWriting: url, settings: MachineVoice.full.settings)
                    guard let b = AVAudioPCMBuffer(pcmFormat: MachineVoice.full, frameCapacity: 4096) else { return }
                    while e.manualRenderingSampleTime < AVAudioFramePosition(Double(sound.frameLength) * 44100 / sound.format.sampleRate) {
                        guard try e.renderOffline(4096, to: b) == .success else { break }
                        try file.write(from: b)
                    }
                    said = "\(name), \(Double(sound.frameLength) / sound.format.sampleRate) s"
                } catch { said = "\(error)" }
            }
            DispatchQueue.main.async { done(problem ?? said) }
        }
        }
    }

    // MARK: Choosing a voice

    /// Voices for the user's language that apps may use, best quality first.
    static func voices() -> [AVSpeechSynthesisVoice] {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) && !$0.voiceTraits.contains(.isNoveltyVoice) && usable($0) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }

    /// macOS also lists Siri's voices, but quietly speaks with another voice when an app asks for one.
    private static func usable(_ v: AVSpeechSynthesisVoice) -> Bool {
        !v.identifier.contains(".siri.") && AVSpeechSynthesisVoice(identifier: v.identifier) != nil
    }

    /// Looking through every voice takes a while, so the answer is kept until you install or remove one.
    private static var best: [Persona: AVSpeechSynthesisVoice] = [:]
    private static let watch = NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { _ in
        lock.withLock { best = [:] }
    }
    private static let lock = NSLock()

    static func bestVoice() -> AVSpeechSynthesisVoice? {
        _ = watch
        let who = Persona.current
        if let b = lock.withLock({ best[who] }) { return b }
        let v = findBest()
        lock.withLock { best[who] = v }
        return v
    }

    private static func findBest() -> AVSpeechSynthesisVoice? {
        let all = voices()
        let region = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        let natural = all.filter { $0.quality != .default }
        if Persona.current == .ultron {
            // American and male: a natural one if you've downloaded it, else the most even one that comes with macOS.
            return natural.first { $0.language == "en-US" && $0.gender == .male }
                ?? all.first { $0.identifier.hasSuffix("eloquence.en-US.Reed") }
                ?? all.first { $0.language == "en-US" && $0.gender == .male } ?? all.first { $0.gender == .male } ?? all.first
        }
        return natural.first { $0.language == region } ?? natural.first ?? AVSpeechSynthesisVoice(language: region) ?? all.first
    }
}

/// What turns an Apple voice into Ultron: a shade lower, and a very short, faint echo that rings like metal.
struct MachineVoice {
    static let key = "ultronMetal"
    static let full = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    static var isOn: Bool { Persona.current == .ultron }
    private let cents: Float
    private let metal: Bool
    private var ringing: Float = 11
    private var louder: Float = 0

    private init(cents: Float, metal: Bool, ringing: Float) { self.cents = cents; self.metal = metal; self.ringing = ringing; louder = 6 }

    /// For the natural voice: barely touched, or it stops being natural. Jarvis's isn't touched at all.
    static func natural() -> MachineVoice {
        guard isOn else { return MachineVoice(cents: 0, metal: false, ringing: 0) }
        return MachineVoice(cents: UltronManner.current == .villain ? -60 : -30,
                            metal: UserDefaults.standard.object(forKey: key) as? Bool ?? true, ringing: 6)
    }

    init(for voice: AVSpeechSynthesisVoice?) {
        let villain = UltronManner.current == .villain
        // Only a shade lower than the voice really is: more than this sounded fake. Rocko and Ralph are deep already.
        let deep = voice?.identifier.hasSuffix(".Rocko") == true || voice?.identifier.hasSuffix(".Ralph") == true
        cents = deep ? 0 : (villain ? -120 : -70)
        metal = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
    }

    func build(in e: AVAudioEngine, format: AVAudioFormat) -> AVAudioPlayerNode {
        let player = AVAudioPlayerNode(), pitch = AVAudioUnitTimePitch(), eq = AVAudioUnitEQ(numberOfBands: 2)
        pitch.pitch = cents
        eq.bands[0].filterType = .lowShelf; eq.bands[0].frequency = 160; eq.bands[0].gain = 2; eq.bands[0].bypass = false
        eq.bands[1].filterType = .parametric; eq.bands[1].frequency = 2600; eq.bands[1].bandwidth = 1.2; eq.bands[1].gain = 1; eq.bands[1].bypass = false
        eq.globalGain = louder   // the natural voice is quieter than Apple's
        // The effects refuse the voices' own low sample rates, so a mixer converts first.
        let full = Self.full
        let convert = AVAudioMixerNode()
        var chain: [AVAudioNode] = [convert, pitch, eq]
        if metal {
            let ring = AVAudioUnitDelay()
            ring.delayTime = 0.009; ring.feedback = 12; ring.lowPassCutoff = 7000; ring.wetDryMix = ringing
            chain.append(ring)
        }
        ([player] + chain).forEach { e.attach($0) }
        e.connect(player, to: convert, format: format)
        for (a, b) in zip(chain, chain.dropFirst()) { e.connect(a, to: b, format: full) }
        e.connect(chain[chain.count - 1], to: e.mainMixerNode, format: full)
        return player
    }
}
