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

    /// What was heard, when two recognisers listened at once.
    public struct Heard: Equatable {
        public var text: String
        /// The other one's version, if it's different.
        public var other: String?
        /// They disagree about more than a word here or there, so don't act on `text` without thinking.
        public var unsure: Bool
        public init(text: String, other: String? = nil, unsure: Bool = false) { self.text = text; self.other = other; self.unsure = unsure }
    }

    /// The first knows names and is more often right, but leaves out words it isn't sure of; the second keeps them.
    /// So the first wins unless it's clearly missing something.
    public static func choose(_ first: String, _ second: String) -> Heard {
        func words(_ s: String) -> [String] { s.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "%") }.map(String.init) }
        let a = words(first), b = words(second)
        if b.isEmpty || a == b { return Heard(text: first) }
        if a.isEmpty { return Heard(text: second) }
        let gap = abs(a.count - b.count) > 1
        return b.count > a.count + 1 ? Heard(text: second, other: first, unsure: true) : Heard(text: first, other: second, unsure: gap)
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
