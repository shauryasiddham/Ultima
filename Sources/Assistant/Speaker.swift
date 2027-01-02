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

    var isPlaying: Bool { queue.sync { engine?.isRunning == true || synth.isSpeaking } }

    func say(_ text: String) {
        let voiceID = voiceID, rate = rate, muted = muted
        queue.async { [self] in
            silence()
            guard let u = utterance(text, voiceID, rate) else { return }
            guard MachineVoice.isOn else { u.volume = muted ? 0 : 1; return synth.speak(u) }
            render(u) { [weak self] sound in
                guard let self else { return }
                guard let sound, self.play(sound, MachineVoice(for: u.voice), muted: muted) else { u.volume = muted ? 0 : 1; return self.synth.speak(u) }
            }
        }
    }

    func stop() { queue.async { self.silence() } }

    private func silence() {
        whenSpoken = nil
        // A new one each time: stopping one that is still writing leaves it in a muddle.
        if synth.delegate != nil || synth.isSpeaking { synth.delegate = nil; synth.stopSpeaking(at: .immediate); synth = AVSpeechSynthesizer() }
        if let e = engine { _ = ObjCSafety.catching { e.stop() }; engine = nil }
    }

    private func utterance(_ text: String, _ voiceID: String?, _ rate: Float) -> AVSpeechUtterance? {
        let clean = text.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func play(_ sound: AVAudioPCMBuffer, _ voice: MachineVoice, muted: Bool) -> Bool {
        let e = AVAudioEngine()   // fresh, so it follows a change of headphones
        var started = false
        let problem = ObjCSafety.catching {
            let player = voice.build(in: e, format: sound.format)
            if muted { e.mainMixerNode.outputVolume = 0 }
            do { try e.start() } catch { return }
            player.scheduleBuffer(sound, completionCallbackType: .dataPlayedBack) { [weak self, weak e] _ in
                self?.queue.async {
                    guard let self, let e, self.engine === e else { return }
                    _ = ObjCSafety.catching { e.stop() }
                    self.engine = nil
                }
            }
            player.play()
            started = true
        }
        guard problem == nil, started else { return false }
        engine = e
        return true
    }

    /// Saves what would be heard, for tests. Makes no sound.
    func save(_ text: String, to url: URL, done: @escaping (String) -> Void) {
        let voiceID = voiceID, rate = rate
        queue.async { [self] in
        guard let u = utterance(text, voiceID, rate) else { return done("nothing to say") }
        render(u) { sound in
            guard let sound else { return done("no sound") }
            let e = AVAudioEngine()
            var said = "failed"
            let problem = ObjCSafety.catching {
                do {
                    try e.enableManualRenderingMode(.offline, format: MachineVoice.full, maximumFrameCount: 4096)
                    let player = MachineVoice(for: u.voice).build(in: e, format: sound.format)
                    try e.start()
                    player.scheduleBuffer(sound, completionHandler: nil)
                    player.play()
                    let file = try AVAudioFile(forWriting: url, settings: MachineVoice.full.settings)
                    guard let b = AVAudioPCMBuffer(pcmFormat: MachineVoice.full, frameCapacity: 4096) else { return }
                    while e.manualRenderingSampleTime < AVAudioFramePosition(Double(sound.frameLength) * 44100 / sound.format.sampleRate) {
                        guard try e.renderOffline(4096, to: b) == .success else { break }
                        try file.write(from: b)
                    }
                    said = "\(u.voice?.identifier ?? "default voice"), \(Double(sound.frameLength) / sound.format.sampleRate) s"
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
        // The effects refuse the voices' own low sample rates, so a mixer converts first.
        let full = Self.full
        let convert = AVAudioMixerNode()
        var chain: [AVAudioNode] = [convert, pitch, eq]
        if metal {
            let ring = AVAudioUnitDelay()
            ring.delayTime = 0.009; ring.feedback = 12; ring.lowPassCutoff = 7000; ring.wetDryMix = 11
            chain.append(ring)
        }
        ([player] + chain).forEach { e.attach($0) }
        e.connect(player, to: convert, format: format)
        for (a, b) in zip(chain, chain.dropFirst()) { e.connect(a, to: b, format: full) }
        e.connect(chain[chain.count - 1], to: e.mainMixerNode, format: full)
        return player
    }
}
