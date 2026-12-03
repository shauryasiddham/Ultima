import Foundation

/// A string prepared once for fast, repeated fuzzy matching.
/// Candidates (app names, settings panes...) are prepared at index time so each
/// keystroke only does cheap array comparisons.
public struct PreparedText: Sendable, Hashable {
    public let original: String
    /// Lowercased, diacritic-folded characters, index-aligned with `original`.
    let chars: [Character]
    /// `true` where a "word" starts: index 0, after a separator, camelCase humps, letter→digit.
    let boundaries: [Bool]

    public init(_ text: String) {
        original = text
        let orig = Array(text)
        var folded: [Character] = []
        folded.reserveCapacity(orig.count)
        for ch in orig {
            if ch.isASCII {
                folded.append(Character(ch.lowercased()))
            } else {
                let f = String(ch).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                folded.append(f.first ?? ch)
            }
        }
        chars = folded

        var b = [Bool](repeating: false, count: orig.count)
        for i in orig.indices {
            if i == 0 { b[i] = true; continue }
            let prev = orig[i - 1], cur = orig[i]
            let prevWordy = prev.isLetter || prev.isNumber
            let curWordy = cur.isLetter || cur.isNumber
            if !prevWordy && curWordy { b[i] = true }
            else if prev.isLowercase && cur.isUppercase { b[i] = true }
            else if prev.isLetter && cur.isNumber { b[i] = true }
        }
        boundaries = b
    }

    public var isEmpty: Bool { chars.isEmpty }
}

public struct FuzzyMatch: Equatable, Sendable {
    /// 0...1. Higher is better. Tiers: exact 1.0, prefix ~0.9, word-prefix ~0.8,
    /// initials ~0.74, substring ~0.6, loose subsequence 0.3–0.58.
    public var score: Double
    /// Character offsets in the candidate that matched (for highlighting).
    public var matchedIndices: [Int]

    public init(score: Double, matchedIndices: [Int]) {
        self.score = score
        self.matchedIndices = matchedIndices
    }
}

public enum FuzzyMatcher {

    /// Convenience for one-off matches.
    public static func match(_ query: String, in candidate: String) -> FuzzyMatch? {
        match(PreparedText(query.trimmingCharacters(in: .whitespaces)), in: PreparedText(candidate))
    }

    public static func match(_ query: PreparedText, in target: PreparedText) -> FuzzyMatch? {
        let q = query.chars
        if q.contains(" ") {
            if let whole = matchSingle(q, target) { return whole }
            return matchTokens(q, target)
        }
        return matchSingle(q, target)
    }

    // MARK: - Single token

    static func matchSingle(_ q: [Character], _ t: PreparedText) -> FuzzyMatch? {
        let c = t.chars
        guard !q.isEmpty, q.count <= c.count else { return nil }
        let ratio = Double(q.count) / Double(c.count)

        if q == c {
            return FuzzyMatch(score: 1.0, matchedIndices: Array(0..<c.count))
        }
        if c.starts(with: q) {
            return FuzzyMatch(score: 0.9 + 0.09 * ratio, matchedIndices: Array(0..<q.count))
        }
        if let start = firstSubstring(q, in: c, where: { t.boundaries[$0] }) {
            let score = 0.78 + 0.08 * ratio - min(0.04, 0.002 * Double(start))
            return FuzzyMatch(score: score, matchedIndices: Array(start..<(start + q.count)))
        }
        if q.count >= 2, let idx = initials(q, t) {
            return FuzzyMatch(score: 0.74 + 0.04 * ratio, matchedIndices: idx)
        }
        // Single characters only count when they start a word; anything looser is noise.
        if q.count == 1 { return nil }

        if let start = firstSubstring(q, in: c, where: { _ in true }) {
            let score = 0.6 + 0.08 * ratio - min(0.04, 0.002 * Double(start))
            return FuzzyMatch(score: score, matchedIndices: Array(start..<(start + q.count)))
        }
        if let idx = subsequence(q, t) {
            let span = Double(idx.last! - idx.first! + 1)
            let compact = Double(q.count) / span
            let boundaryHits = Double(idx.filter { t.boundaries[$0] }.count) / Double(q.count)
            // Very scattered matches ("aeiou" in a long name) are not useful.
            guard compact >= 0.25 || boundaryHits >= 0.5 else { return nil }
            let score = 0.3 + 0.2 * compact + 0.08 * boundaryHits
            return FuzzyMatch(score: min(score, 0.58), matchedIndices: idx)
        }
        return nil
    }

    /// "sys wifi" → every token must match somewhere; score is a damped average.
    static func matchTokens(_ q: [Character], _ t: PreparedText) -> FuzzyMatch? {
        let tokens = q.split(separator: " ").map(Array.init).filter { !$0.isEmpty }
        guard tokens.count > 1 else { return nil }
        var total = 0.0
        var indices = Set<Int>()
        for token in tokens {
            guard let m = matchSingle(token, t) else { return nil }
            total += m.score
            indices.formUnion(m.matchedIndices)
        }
        return FuzzyMatch(score: 0.85 * total / Double(tokens.count), matchedIndices: indices.sorted())
    }

    // MARK: - Helpers

    static func firstSubstring(_ q: [Character], in c: [Character], where startOK: (Int) -> Bool) -> Int? {
        guard q.count <= c.count else { return nil }
        let first = q[0]
        var i = 0
        let last = c.count - q.count
        while i <= last {
            if c[i] == first && startOK(i) {
                var j = 1
                while j < q.count && c[i + j] == q[j] { j += 1 }
                if j == q.count { return i }
            }
            i += 1
        }
        return nil
    }

    /// Matches query characters against word-start characters in order ("vsc" → Visual Studio Code).
    static func initials(_ q: [Character], _ t: PreparedText) -> [Int]? {
        var result: [Int] = []
        var qi = 0
        for i in t.chars.indices where t.boundaries[i] {
            if qi < q.count && t.chars[i] == q[qi] {
                result.append(i)
                qi += 1
            }
        }
        return qi == q.count ? result : nil
    }

    /// Greedy leftmost subsequence.
    static func subsequence(_ q: [Character], _ t: PreparedText) -> [Int]? {
        let c = t.chars
        var result: [Int] = []
        var ci = 0
        for qc in q {
            var found: Int? = nil
            var i = ci
            while i < c.count {
                if c[i] == qc { found = i; break }
                i += 1
            }
            guard let f = found else { return nil }
            result.append(f)
            ci = f + 1
        }
        return result
    }
}
