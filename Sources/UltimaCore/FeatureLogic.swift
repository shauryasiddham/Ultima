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

/// One press of a volume / brightness / keyboard-light key: moves to the next step on a fixed grid.
/// Hardware reads back slightly different numbers than it was given (0.4375 can come back as 0.43749),
/// so a value within a fifth of a step from a grid point counts as on that point. Without this,
/// rounding down then adding a step could land on the same level forever.
public enum LevelStep {
    public static func next(from current: Double, up: Bool, step: Double) -> Double {
        guard step > 0 else { return current }
        let x = min(1, max(0, current)) / step
        let nearest = x.rounded()
        let base = abs(x - nearest) < 0.2 ? nearest : (up ? x.rounded(.down) : x.rounded(.up))
        return min(1, max(0, (base + (up ? 1 : -1)) * step))
    }
}

/// Reads macOS's Bluetooth report (`system_profiler -json SPBluetoothDataType`). macOS fills in battery
/// levels there for many non-Apple headphones (through the hands-free profile), which IOBluetooth doesn't expose.
public enum BluetoothReport {
    /// Battery percent of the connected device with this address: the main level, or the lower earbud.
    public static func battery(in json: Data, address: String) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        let wanted = normalize(address)
        for section in sections {
            for entry in section["device_connected"] as? [[String: Any]] ?? [] {
                for (_, value) in entry {
                    guard let d = value as? [String: Any], normalize(d["device_address"] as? String ?? "") == wanted else { continue }
                    func level(_ key: String) -> Int? {
                        guard let s = d[key] as? String, let n = Int(s.filter(\.isNumber)), n > 0, n <= 100 else { return nil }
                        return n
                    }
                    if let main = level("device_batteryLevelMain") ?? level("device_batteryLevel") { return main }
                    let buds = [level("device_batteryLevelLeft"), level("device_batteryLevelRight")].compactMap { $0 }
                    if let low = buds.min() { return low }
                    return d.keys.filter { $0.hasPrefix("device_batteryLevel") && !$0.hasSuffix("Case") }.compactMap(level).min()
                }
            }
        }
        return nil
    }

    static func normalize(_ address: String) -> String {
        address.uppercased().filter { $0.isHexDigit }
    }
}

/// Picks an icon for a Bluetooth device from its name and class, so earbuds, headphones, speakers
/// and mice each get their own picture (not just AirPods).
public enum DeviceIcon {
    public enum Kind: Equatable, Sendable { case earbuds, headphones, speaker, keyboard, mouse, trackpad, controller, phone, watch, generic }

    /// `major`/`minor` are the Bluetooth class-of-device numbers (0 when unknown).
    public static func kind(name: String, major: UInt32, minor: UInt32) -> Kind {
        let n = name.lowercased()
        let has: ([String]) -> Bool = { words in words.contains { n.contains($0) } }
        if has(["airpods max", "ontrac", "headphone", "wh-1000", "qc45", "qc35", "quietcomfort ultra headphones", "momentum", "studio", "solo", "zone vibe"]) { return .headphones }
        if has(["airpods", "buds", "bud ", "earbud", "pods", "bp1", "wf-1000", "earfun", "soundcore liberty", "jabra elite", "pixel buds", "freebuds", "tws"]) { return .earbuds }
        if has(["speaker", "boom", "roar", "devialet", "soundlink", "jbl", "flip", "charge", "megaboom", "homepod", "sonos", "marshall"]) { return .speaker }
        if has(["keyboard", "keys", "mx keys"]) { return .keyboard }
        if has(["trackpad"]) { return .trackpad }
        if has(["mouse", "mx master", "mx anywhere", "mx ergo"]) { return .mouse }
        if has(["controller", "dualsense", "dualshock", "xbox", "joy-con", "8bitdo"]) { return .controller }
        if has(["watch"]) { return .watch }
        if has(["iphone", "pixel", "galaxy"]) { return .phone }
        switch major {
        case 0x04:   // audio/video
            switch minor {
            case 0x01, 0x02: return .earbuds        // wearable headset, hands-free
            case 0x06: return .headphones
            case 0x05, 0x07, 0x08: return .speaker  // loudspeaker, portable audio, car audio
            default: return .headphones
            }
        case 0x05:   // peripheral: bit 0x10 keyboard, 0x20 pointing
            return minor & 0x10 != 0 ? .keyboard : .mouse
        case 0x02: return .phone
        case 0x07: return .watch
        default: return .generic
        }
    }

    public static func symbol(_ kind: Kind, name: String = "") -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("beats") { return "beats.headphones" }
        switch kind {
        case .earbuds: return "earbuds"
        case .headphones: return "headphones"
        case .speaker: return "hifispeaker.fill"
        case .keyboard: return "keyboard.fill"
        case .mouse: return "computermouse.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.fill"
        case .controller: return "gamecontroller.fill"
        case .phone: return "iphone"
        case .watch: return "applewatch"
        case .generic: return "dot.radiowaves.left.and.right"
        }
    }
}
