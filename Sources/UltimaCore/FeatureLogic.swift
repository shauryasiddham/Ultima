import Foundation

// Pure decision logic for the island, auto-quit and fans. No system calls here, so all of it is unit-tested.

// MARK: - Durations and timers

public enum DurationText {
    /// "1:05:09", "4:07", "0:09" — for countdowns.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "1 hr 30 min", "5 min", "45 sec" — for labels.
    public static func words(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hr") }
        if m > 0 { parts.append("\(m) min") }
        if sec > 0 && h == 0 { parts.append("\(sec) sec") }
        return parts.isEmpty ? "0 sec" : parts.joined(separator: " ")
    }
}

public struct TimerRequest: Equatable, Sendable {
    public let seconds: TimeInterval
    public let label: String
}

public enum TimerParser {
    /// Parses "timer 5m", "timer 1h 30m tea", "timer 90s", "timer 2 min pasta", "timer 1:30".
    /// Returns nil unless the text starts with "timer " and contains a valid duration (1 s – 24 h).
    public static func parse(_ raw: String) -> TimerRequest? {
        let q = raw.trimmingCharacters(in: .whitespaces)
        guard q.lowercased().hasPrefix("timer ") else { return nil }
        var tokens = q.dropFirst(6).split(separator: " ").map(String.init)
        var total: TimeInterval = 0
        var consumed = 0
        var i = 0
        while i < tokens.count {
            let t = tokens[i].lowercased()
            if t.contains(":") {
                let parts = t.split(separator: ":").compactMap { Int($0) }
                guard parts.count == t.split(separator: ":").count, (2...3).contains(parts.count) else { break }
                total += parts.count == 2 ? TimeInterval(parts[0] * 60 + parts[1])
                                          : TimeInterval(parts[0] * 3600 + parts[1] * 60 + parts[2])
                consumed = i + 1; i += 1; continue
            }
            // "5m" / "5min" / "5" followed by "min"
            let digits = t.prefix { $0.isNumber || $0 == "." }
            guard let value = Double(digits), value > 0 else { break }
            var unit = String(t.dropFirst(digits.count))
            var step = 1
            if unit.isEmpty, i + 1 < tokens.count, multiplier(for: tokens[i + 1].lowercased()) != nil {
                unit = tokens[i + 1].lowercased(); step = 2
            }
            guard let mult = unit.isEmpty ? 60 : multiplier(for: unit) else { break }   // bare number = minutes
            total += value * mult
            i += step
            consumed = i
        }
        guard total >= 1, total <= 86_400 else { return nil }
        tokens.removeFirst(consumed)
        return TimerRequest(seconds: total, label: tokens.joined(separator: " "))
    }

    static func multiplier(for unit: String) -> Double? {
        switch unit {
        case "s", "sec", "secs", "second", "seconds": return 1
        case "m", "min", "mins", "minute", "minutes": return 60
        case "h", "hr", "hrs", "hour", "hours": return 3600
        default: return nil
        }
    }
}

// MARK: - Auto-quit

public struct AutoQuitRule: Codable, Identifiable, Equatable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var appName: String
    public var enabled: Bool
    /// Quit after the app hasn't been used (frontmost) for this many minutes. nil = don't use this condition.
    public var idleMinutes: Int?
    /// Quit after the app has had no windows open for this many minutes. nil = don't use this condition.
    public var noWindowsMinutes: Int?

    public init(bundleID: String, appName: String, enabled: Bool = true, idleMinutes: Int? = nil, noWindowsMinutes: Int? = nil) {
        self.bundleID = bundleID
        self.appName = appName
        self.enabled = enabled
        self.idleMinutes = idleMinutes
        self.noWindowsMinutes = noWindowsMinutes
    }

    /// Plain-English summary, e.g. "after 10 min with no windows".
    public var summary: String {
        var parts: [String] = []
        if let n = noWindowsMinutes { parts.append("after \(n) min with no windows") }
        if let n = idleMinutes { parts.append("after \(n) min unused") }
        return parts.isEmpty ? "never" : parts.joined(separator: " or ")
    }

    /// Conservative starting rules: apps people commonly leave open by accident.
    public static let suggested: [AutoQuitRule] = [
        AutoQuitRule(bundleID: "com.apple.Preview", appName: "Preview", noWindowsMinutes: 10),
        AutoQuitRule(bundleID: "com.apple.TextEdit", appName: "TextEdit", noWindowsMinutes: 10),
        AutoQuitRule(bundleID: "com.apple.systempreferences", appName: "System Settings", idleMinutes: 15),
        AutoQuitRule(bundleID: "com.apple.AppStore", appName: "App Store", noWindowsMinutes: 10),
        AutoQuitRule(bundleID: "com.apple.calculator", appName: "Calculator", idleMinutes: 30),
    ]
}

/// What Ultima knows about a running app at the moment it checks.
public struct AppObservation: Sendable {
    public var isFrontmost: Bool
    public var lastActive: Date
    public var windowCount: Int
    public var noWindowsSince: Date?
    public var isPlayingAudio: Bool

    public init(isFrontmost: Bool, lastActive: Date, windowCount: Int, noWindowsSince: Date?, isPlayingAudio: Bool) {
        self.isFrontmost = isFrontmost
        self.lastActive = lastActive
        self.windowCount = windowCount
        self.noWindowsSince = noWindowsSince
        self.isPlayingAudio = isPlayingAudio
    }
}

public enum AutoQuitDecision: Equatable, Sendable {
    case keep
    case quit(reason: String)
}

public enum AutoQuitPolicy {
    /// Apps that are never quit, whatever the rules say.
    public static let protected: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "io.github.shauryasiddham.ultima",
    ]

    public static func decide(rule: AutoQuitRule, app: AppObservation, now: Date, paused: Bool) -> AutoQuitDecision {
        guard rule.enabled, !paused, !protected.contains(rule.bundleID) else { return .keep }
        // Never interrupt something you're using or listening to.
        guard !app.isFrontmost, !app.isPlayingAudio else { return .keep }

        if let n = rule.noWindowsMinutes, app.windowCount == 0, let since = app.noWindowsSince,
           now.timeIntervalSince(since) >= Double(n) * 60 {
            return .quit(reason: "no windows for \(n) min")
        }
        if let n = rule.idleMinutes, now.timeIntervalSince(app.lastActive) >= Double(n) * 60 {
            return .quit(reason: "unused for \(n) min")
        }
        return .keep
    }
}

// MARK: - Fans

public enum FanProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, balanced, max, custom
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: return "Silent"
        case .balanced: return "Balanced"
        case .max: return "Max"
        case .custom: return "Custom"
        }
    }

    public var explanation: String {
        switch self {
        case .automatic: return "Apple's own fan control. It's already the quietest safe setting, so Ultima leaves it alone."
        case .balanced: return "Fans start earlier than Apple's (from 70°), keeping your Mac cooler under load."
        case .max: return "Fans at full speed. Loud, coolest."
        case .custom: return "Fans ramp between the two temperatures you choose."
        }
    }
}

public struct FanCurve: Equatable, Sendable {
    /// Below this temperature Apple's automatic control is used.
    public var startTemp: Double
    /// At or above this temperature the fan runs at its maximum.
    public var fullTemp: Double

    public init(startTemp: Double, fullTemp: Double) {
        self.startTemp = startTemp
        self.fullTemp = fullTemp
    }

    public static let balanced = FanCurve(startTemp: 70, fullTemp: 95)
}

public enum FanPolicy {
    /// The speed Ultima should ask for, or nil to leave Apple's automatic control in charge.
    /// The result is always clamped to the fan's own [min, max] — Ultima only ever *raises* the fan
    /// floor; it never slows a fan below what Apple would choose.
    public static func target(profile: FanProfile, curve: FanCurve, temperature: Double?, min: Double, max: Double) -> Double? {
        guard max > min, min >= 0 else { return nil }
        switch profile {
        case .automatic:
            return nil
        case .max:
            return max
        case .balanced, .custom:
            let c = profile == .balanced ? FanCurve.balanced : curve
            guard let t = temperature, c.fullTemp > c.startTemp else { return nil }
            if t < c.startTemp { return nil }
            let fraction = Swift.min(1, (t - c.startTemp) / (c.fullTemp - c.startTemp))
            return clamp(min + fraction * (max - min), min: min, max: max)
        }
    }

    public static func clamp(_ rpm: Double, min: Double, max: Double) -> Double {
        Swift.max(min, Swift.min(max, rpm))
    }
}

/// Notices sustained heat (not momentary spikes) so Ultima can suggest what's causing it.
public struct HeatWatch: Sendable {
    public var threshold: Double
    public var sustain: TimeInterval
    public var cooldown: TimeInterval
    private var hotSince: Date?
    private var lastAlert: Date?

    public init(threshold: Double = 90, sustain: TimeInterval = 45, cooldown: TimeInterval = 900) {
        self.threshold = threshold
        self.sustain = sustain
        self.cooldown = cooldown
    }

    /// Returns true when an alert should be shown now.
    public mutating func update(temperature: Double, now: Date = Date()) -> Bool {
        guard temperature >= threshold else { hotSince = nil; return false }
        let since = hotSince ?? now
        hotSince = since
        guard now.timeIntervalSince(since) >= sustain else { return false }
        if let last = lastAlert, now.timeIntervalSince(last) < cooldown { return false }
        lastAlert = now
        return true
    }
}

// MARK: - Text

public enum TextClean {
    /// Removes terminal color codes and spinner noise from command-line tool output.
    public static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
         .replacingOccurrences(of: "\u{1B}\\][^\u{07}]*\u{07}", with: "", options: .regularExpression)
         .replacingOccurrences(of: "\r", with: "")
    }
}
