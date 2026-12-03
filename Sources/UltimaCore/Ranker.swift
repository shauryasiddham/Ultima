import Foundation

/// Something the command bar can rank: an app, a settings pane, an action...
public struct RankCandidate: Sendable {
    public let id: String
    public let title: PreparedText
    /// Extra words that should find this item (bundle names, synonyms). Not highlighted.
    public let keywords: [PreparedText]
    /// Small per-kind nudge, e.g. apps slightly above settings panes.
    public let kindBoost: Double

    public init(id: String, title: String, keywords: [String] = [], kindBoost: Double = 0) {
        self.id = id
        self.title = PreparedText(title)
        self.keywords = keywords.map(PreparedText.init)
        self.kindBoost = kindBoost
    }
}

public struct RankedResult: Sendable, Equatable {
    public let id: String
    public let score: Double
    /// Indices in the title to highlight (empty when matched via a keyword or alias).
    public let titleMatches: [Int]
}

public enum Ranker {
    /// Weights live here so tuning happens in one place (and is covered by tests).
    public enum Weight {
        public static let alias = 10.0
        public static let frecency = 0.3
        public static let affinity = 0.5
        public static let keywordPenalty = 0.9
    }

    public static func rank(
        query rawQuery: String,
        candidates: [RankCandidate],
        usage: UsageData,
        now: Date = Date(),
        limit: Int = 50
    ) -> [RankedResult] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        let query = PreparedText(trimmed)
        let aliasTarget = usage.itemID(forAlias: trimmed)

        var results: [(RankedResult, Int)] = []
        results.reserveCapacity(64)

        for c in candidates {
            var matchScore = 0.0
            var indices: [Int] = []
            if let m = FuzzyMatcher.match(query, in: c.title) {
                matchScore = m.score
                indices = m.matchedIndices
            }
            for k in c.keywords {
                if let m = FuzzyMatcher.match(query, in: k), m.score * Weight.keywordPenalty > matchScore {
                    matchScore = m.score * Weight.keywordPenalty
                    indices = []
                }
            }
            let isAlias = aliasTarget == c.id
            guard matchScore > 0 || isAlias else { continue }

            var score = matchScore
                + Weight.frecency * usage.frecency(for: c.id, now: now)
                + Weight.affinity * usage.affinity(for: c.id, query: trimmed)
                + c.kindBoost
            if isAlias { score += Weight.alias }
            results.append((RankedResult(id: c.id, score: score, titleMatches: indices), c.title.chars.count))
        }

        results.sort { a, b in
            if a.0.score != b.0.score { return a.0.score > b.0.score }
            if a.1 != b.1 { return a.1 < b.1 }          // shorter title first
            return a.0.id < b.0.id                      // stable
        }
        return results.prefix(limit).map(\.0)
    }
}
