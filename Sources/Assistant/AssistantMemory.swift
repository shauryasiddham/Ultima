import Foundation

/// What Jarvis remembers, kept only on this Mac (Application Support/Ultima/assistant-memory.json):
/// facts you told it, and the last few exchanges so follow-ups like "make it louder" make sense.
public final class AssistantMemory: ObservableObject {
    public struct Turn: Codable, Equatable {
        public var you: String
        public var jarvis: String
        public var date: Date
    }

    /// A how-to Jarvis keeps ("how I post my homework").
    public struct Skill: Codable, Equatable, Identifiable {
        public var name: String
        public var how: String
        public var id: String { name }
    }
    private struct Saved: Codable { var facts: [String]; var turns: [Turn]; var skills: [Skill]? }

    @Published public private(set) var skills: [Skill] = []
    @Published public private(set) var facts: [String] = []
    private(set) var turns: [Turn] = []
    private let url: URL
    /// False for test launches, so their made-up requests never end up in your real memory.
    var keeps = true

    public init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ultima", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("assistant-memory.json")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            facts = s.facts
            turns = s.turns
            skills = s.skills ?? []
        }
    }

    /// Exchanges from the last 15 minutes (older ones aren't a "conversation" any more).
    var recent: [Turn] { turns.filter { $0.date.timeIntervalSinceNow > -900 }.suffix(6) }

    func record(you: String, jarvis: String) {
        turns.append(Turn(you: you, jarvis: jarvis, date: Date()))
        turns = Array(turns.suffix(12))
        save()
    }

    public func remember(_ fact: String) {
        let f = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty, !facts.contains(where: { $0.caseInsensitiveCompare(f) == .orderedSame }) else { return }
        facts.append(f)
        facts = Array(facts.suffix(60))
        save()
    }

    public func forget(_ fact: String) {
        facts.removeAll { $0 == fact }
        save()
    }

    /// Learning something again replaces the old way.
    public func learn(_ name: String, _ how: String) {
        skills.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        skills = (skills + [Skill(name: name, how: String(how.prefix(2000)))]).suffix(30)
        save()
    }

    public func unlearn(_ name: String) {
        skills.removeAll { $0.name == name }
        save()
    }

    public func clear() {
        skills = []
        facts = []
        turns = []
        save()
    }

    private func save() {
        guard keeps else { return }
        if let d = try? JSONEncoder().encode(Saved(facts: facts, turns: turns, skills: skills)) {
            try? d.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }
}
