import Foundation

/// How much of a reply is read aloud. All of it is always shown.
public enum SpokenPart: String, CaseIterable, Sendable {
    case whole, first, word

    public enum Moment: Sendable {
        /// About to start a longer job.
        case start
        /// Something was done.
        case done
        /// Information to read.
        case answer
        case failed
        case question
        case reminder
        /// One step of "show me how".
        case step
    }

    public var title: String {
        switch self {
        case .whole: return "The whole answer"
        case .first: return "Only the first sentence"
        case .word: return "Just a word or two"
        }
    }

    /// What to say aloud, or nil for nothing.
    public func say(_ text: String, _ moment: Moment, as who: Persona) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        switch self {
        case .whole: return text
        case .first: return Self.firstSentence(text)
        case .word:
            // Already as short as it gets ("Good evening.", "Very well. I won't.").
            if moment != .step, text.split(separator: " ").count <= 4 { return text }
            switch moment {
            case .start: return "Very well."
            case .done: return "Done."
            case .answer: return who == .jarvis ? "Here you are." : "It's on your screen."
            case .failed: return "That didn't work."
            case .question: return who.question
            case .reminder: return "A reminder."
            case .step: return nil
            }
        }
    }

    /// The first sentence; a very short opener ("Yes.") takes the next one along.
    public static func firstSentence(_ text: String) -> String {
        let short: Set<String> = ["mr.", "mrs.", "ms.", "dr.", "st.", "no.", "vs.", "e.g.", "i.e.", "etc.", "approx.", "a.m.", "p.m."]
        var out: [Substring] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            out.append(word)
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)*_"))
            guard let last = bare.last, ".!?…。！？".contains(last), !short.contains(bare.lowercased()), !(out.count == 1 && bare.dropLast().allSatisfy(\.isNumber)) else { continue }
            if out.count >= 3 { break }
        }
        return out.joined(separator: " ")
    }
}
