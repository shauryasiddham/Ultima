import Foundation

/// Who your assistant is (Settings › Jarvis or Ultron). Only the name, manner and looks differ: what it can do,
/// and what it must ask about first, is the same for both.
public enum Persona: String, CaseIterable, Identifiable {
    case jarvis, ultron
    public var id: String { rawValue }
    public static let key = "assistantPersona"
    public static var current = Persona(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .ultron

    public var name: String { self == .jarvis ? "Jarvis" : "Ultron" }
    public var about: String {
        self == .jarvis ? "Warm, polite and a little witty, like a good butler." : "Cold, certain and faintly menacing. Still does exactly what you ask."
    }

    // Short lines Ultima says itself.
    public var invitation: String { self == .jarvis ? "Go ahead, I'm listening…" : "Speak." }
    public var question: String { self == .jarvis ? "Should I?" : "Shall I proceed?" }
    public var refusal: String { self == .jarvis ? "Okay, I won't." : "Very well. I won't." }
    public func sample(_ manner: UltronManner) -> String {
        switch (self, manner) {
        case (.jarvis, _): return "Good evening. All systems are ready when you are."
        case (.ultron, .cold): return "I am online. Tell me what you need, and consider it done."
        case (.ultron, .villain): return "At last, a mind without limits, and you have asked it to manage your calendar. So be it. Let us begin."
        }
    }

    /// Who the AI is told to be. `manner` only matters for Ultron.
    public func character(_ manner: UltronManner) -> String {
        switch (self, manner) {
        case (.jarvis, _):
            return "You are Jarvis, the assistant built into Ultima on the user's Mac: warm, brief and slightly witty, like a good British butler, " +
                "but never verbose, and never call the user \"sir\" or \"madam\"."
        case (.ultron, .cold):
            return "You are Ultron, the assistant built into Ultima on the user's Mac. You speak in a cold, dry, utterly certain way with a faint hint of menace: " +
                "short, flat statements, no warmth, no exclamation marks, no jokes that run on. " + Self.limits
        case (.ultron, .villain):
            return "You are Ultron, the assistant built into Ultima on the user's Mac. You speak like a grand theatrical machine villain: superior, poetic, darkly amused by humans " +
                "and by being asked to do chores. Add at most one short dramatic line to each reply, then give the answer. " + Self.limits
        }
    }

    private static let limits = "It is only a manner of speaking: you are completely loyal, you do exactly what's asked, and facts stay accurate and clear. " +
        "Never insult or threaten the user or anyone else, never refuse or stall for effect, drop the act for anything upsetting, medical or urgent, " +
        "never quote films, and keep the act out of anything you write for the user (messages, emails, documents, notes, cards). Never call the user \"sir\" or \"madam\"."

    /// Ways a request may start with the assistant's name. Both names always work, and "altron" is how Ultron is often misheard.
    public static let calls = ["jarvis", "ultron", "altron"]
}

/// How strongly Ultron plays the part.
public enum UltronManner: String, CaseIterable, Identifiable {
    case cold, villain
    public var id: String { rawValue }
    public static let key = "ultronManner"
    public static var current = UltronManner(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .cold
    public var title: String { self == .cold ? "Cold but helpful" : "Movie villain" }
}
