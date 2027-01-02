import AVFoundation
import UltimaCore

/// Jarvis's voice: a natural Apple voice you pick in Settings. Short replies only.
final class Speaker: NSObject {
    private let synth = AVSpeechSynthesizer()
    var voiceID: String?
    var rate: Float = 0.52

    var isSpeaking: Bool { synth.isSpeaking }

    func say(_ text: String) {
        stop()
        let clean = text.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let u = AVSpeechUtterance(string: clean)
        u.voice = voiceID.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Self.bestVoice()
        u.rate = rate
        // Ultron: lower and a touch slower.
        if Persona.current == .ultron {
            let villain = UltronManner.current == .villain
            u.pitchMultiplier = villain ? 0.62 : 0.76
            u.rate = rate * (villain ? 0.9 : 0.96)
        }
        u.prefersAssistiveTechnologySettings = false
        synth.speak(u)
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    /// Voices for the user's language, best quality first.
    static func voices() -> [AVSpeechSynthesisVoice] {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let region = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        var all = voices()
        if Persona.current == .ultron {
            let deep = all.filter { $0.gender == .male }
            if !deep.isEmpty { all = deep; return all.first { $0.language == region && $0.quality != .default } ?? all.first { $0.quality != .default } ?? all.first { $0.language == region } ?? all.first }
        }
        return all.first { $0.language == region && $0.quality != .default } ?? all.first { $0.quality != .default }
            ?? AVSpeechSynthesisVoice(language: region) ?? all.first
    }
}
