import Foundation

/// Prefixes that switch the command bar into a focused mode.
/// "clip budget" searches clipboard history for "budget", "port 3000" finds what's on port 3000, etc.
public enum QueryMode: Equatable, Sendable {
    case all                         // normal search
    case clipboard(String)           // clip …
    case windows(String)             // win …
    case processes(String)           // ps … / kill …
    case ports(String)               // port … / ports
    case define(String)              // define … / def …
    case contacts(String)            // @…
    case snippets(String)            // snip …

    /// The words that enter each mode, in display order (used for hints and tests).
    public static let prefixes: [(word: String, example: String)] = [
        ("clip", "Clipboard history"), ("win", "Switch to a window"), ("ps", "Find a running process"),
        ("kill", "Find a process to quit"), ("port", "What's using a port"), ("define", "Look up a word"),
        ("snip", "Your snippets"), ("@", "Contacts"),
    ]

    public static func parse(_ raw: String) -> QueryMode {
        let q = raw.trimmingCharacters(in: .whitespaces)
        let lower = q.lowercased()

        if lower.hasPrefix("@") { return .contacts(String(q.dropFirst()).trimmingCharacters(in: .whitespaces)) }
        if lower == "ports" { return .ports("") }

        guard let space = lower.firstIndex(of: " ") else {
            // A bare mode word with nothing after it isn't a mode yet ("clip" might be an app name);
            // the trailing space is what commits to the mode.
            return raw.hasSuffix(" ") ? mode(for: lower, rest: "") ?? .all : .all
        }
        let word = String(lower[..<space])
        let rest = String(q[q.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        return mode(for: word, rest: rest) ?? .all
    }

    static func mode(for word: String, rest: String) -> QueryMode? {
        switch word {
        case "clip", "clipboard", "cb": return .clipboard(rest)
        case "win", "window", "windows": return .windows(rest)
        case "ps", "kill", "process": return .processes(rest)
        case "port", "ports": return .ports(rest)
        case "define", "def", "dict": return rest.isEmpty ? nil : .define(rest)
        case "snip", "snippet", "snippets": return .snippets(rest)
        default: return nil
        }
    }

    /// The text to filter by within the mode.
    public var filter: String {
        switch self {
        case .all: return ""
        case .clipboard(let s), .windows(let s), .processes(let s), .ports(let s),
             .define(let s), .contacts(let s), .snippets(let s): return s
        }
    }
}
