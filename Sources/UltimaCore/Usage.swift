import Foundation

/// What Ultima has learned about how you use it. Stored locally as JSON; never leaves the Mac.
public struct UsageData: Codable, Sendable, Equatable {
    public struct Record: Codable, Sendable, Equatable {
        public var count: Int
        /// Most recent opens, newest last. Capped at `UsageData.recentCap`.
        public var recent: [Date]
    }

    public static let recentCap = 20
    static let affinityKeyCap = 12

    /// item id → open history
    public var records: [String: Record] = [:]
    /// typed query (lowercased) → item id → times chosen for that query
    public var affinity: [String: [String: Int]] = [:]
    /// alias (lowercased) → item id. "c" → Chrome.
    public var aliases: [String: String] = [:]

    public init() {}

    // MARK: Learning

    public mutating func recordOpen(id: String, query: String, at date: Date = Date()) {
        var r = records[id] ?? Record(count: 0, recent: [])
        r.count += 1
        r.recent.append(date)
        if r.recent.count > Self.recentCap { r.recent.removeFirst(r.recent.count - Self.recentCap) }
        records[id] = r

        // Teach every prefix of what was typed, so "c", "ch", "chr" all lean toward the choice.
        let key = Self.normalize(query)
        guard !key.isEmpty else { return }
        let chars = Array(key.prefix(Self.affinityKeyCap))
        for len in 1...chars.count {
            let prefix = String(chars[0..<len])
            affinity[prefix, default: [:]][id, default: 0] += 1
        }
    }

    /// 0..<1. Recent and frequent opens score higher; a week-old open counts ~37% as much as today's.
    public func frecency(for id: String, now: Date = Date()) -> Double {
        guard let r = records[id] else { return 0 }
        var raw = 0.0
        for d in r.recent {
            let ageDays = max(0, now.timeIntervalSince(d) / 86_400)
            raw += exp(-ageDays / 7)
        }
        raw += 0.15 * log(1 + Double(r.count))
        return 1 - exp(-raw / 2.5)
    }

    /// 0...1. How strongly this exact typed query has led to this item before.
    public func affinity(for id: String, query: String) -> Double {
        let key = Self.normalize(query)
        guard !key.isEmpty, let map = affinity[String(key.prefix(Self.affinityKeyCap))], let n = map[id] else { return 0 }
        let total = map.values.reduce(0, +)
        let share = Double(n) / Double(max(total, 1))
        let confidence = min(1, Double(n) / 3)
        return share * confidence
    }

    // MARK: Aliases

    public mutating func setAlias(_ alias: String, for id: String) {
        let key = Self.normalize(alias)
        guard !key.isEmpty else { return }
        aliases[key] = id
    }

    public mutating func removeAlias(_ alias: String) {
        aliases[Self.normalize(alias)] = nil
    }

    public func itemID(forAlias alias: String) -> String? {
        aliases[Self.normalize(alias)]
    }

    public mutating func forgetLearning() {
        records = [:]
        affinity = [:]
    }

    static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Persists `UsageData` to disk. Use from the main thread; writes happen in the background.
public final class UsageStore {
    public private(set) var data: UsageData
    private let fileURL: URL?
    private let writeQueue = DispatchQueue(label: "ultima.usage.write", qos: .utility)

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let url = fileURL, let raw = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(UsageData.self, from: raw) {
            data = decoded
        } else {
            data = UsageData()
        }
    }

    public func update(_ change: (inout UsageData) -> Void) {
        change(&data)
        save()
    }

    private func save() {
        guard let url = fileURL else { return }
        let snapshot = data
        writeQueue.async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
