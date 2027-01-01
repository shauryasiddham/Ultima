import Foundation

/// Puts a transcript together from the pieces the recogniser settles on plus the part it's still deciding.
public struct DictationText: Equatable {
    private var settled = ""
    private var live = ""

    public init() {}

    public mutating func add(_ piece: String, final: Bool) {
        if final {
            settled = Self.join(settled, piece)
            live = ""
        } else {
            live = piece
        }
    }

    public var text: String { Self.join(settled, live).trimmingCharacters(in: .whitespacesAndNewlines) }

    static func join(_ a: String, _ b: String) -> String {
        guard let end = a.last, let start = b.first else { return a + b }
        return end.isWhitespace || start.isWhitespace || ",.?!;:".contains(start) ? a + b : a + " " + b
    }

    /// Names worth listening for: no duplicates, nothing too short or odd to be said aloud, in order of importance.
    public static func vocabulary(_ lists: [[String]], limit: Int = 400) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for name in lists.joined() {
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard n.count > 2, n.count < 40, n.contains(where: \.isLetter), seen.insert(n.lowercased()).inserted else { continue }
            out.append(n)
            if out.count == limit { break }
        }
        return out
    }
}
