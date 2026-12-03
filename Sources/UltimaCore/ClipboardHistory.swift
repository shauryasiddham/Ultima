import Foundation

/// One thing you copied.
public struct ClipEntry: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, file, link }
    public var id: UUID
    public var kind: Kind
    public var text: String          // the text, URL, or file path
    public var sourceApp: String?    // e.g. "Safari"
    public var date: Date

    public init(id: UUID = UUID(), kind: Kind, text: String, sourceApp: String?, date: Date = Date()) {
        self.id = id
        self.kind = kind
        self.text = text
        self.sourceApp = sourceApp
        self.date = date
    }

    /// One-line preview for the results list.
    public var preview: String {
        let collapsed = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ⏎ ")
        return collapsed.count > 140 ? String(collapsed.prefix(140)) + "…" : collapsed
    }
}

/// The history rules: newest first, no duplicates (re-copying moves an item to the top),
/// nothing empty or huge, capped length.
public struct ClipboardHistory: Equatable, Sendable {
    public static let defaultCap = 300
    public static let maxEntryLength = 100_000

    public private(set) var entries: [ClipEntry]
    public let cap: Int

    public init(entries: [ClipEntry] = [], cap: Int = ClipboardHistory.defaultCap) {
        self.entries = entries
        self.cap = cap
    }

    /// Returns true if the history changed.
    @discardableResult
    public mutating func add(_ entry: ClipEntry) -> Bool {
        let trimmed = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, entry.text.count <= Self.maxEntryLength else { return false }
        if entries.first?.text == entry.text { return false }
        entries.removeAll { $0.text == entry.text }
        entries.insert(entry, at: 0)
        if entries.count > cap { entries.removeLast(entries.count - cap) }
        return true
    }

    public mutating func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clear() {
        entries.removeAll()
    }

    /// Case-insensitive search; every word must appear. Empty filter returns everything.
    public func search(_ filter: String) -> [ClipEntry] {
        let words = filter.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { e in
            let hay = e.text.lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    public static func classify(_ text: String) -> ClipEntry.Kind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains(" "), !t.contains("\n"), let url = URL(string: t), let scheme = url.scheme, ["http", "https"].contains(scheme.lowercased()) {
            return .link
        }
        return .text
    }
}
