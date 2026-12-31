import Foundation

/// One process's energy use, as `top -stats pid,power,command` reports it (Activity Monitor's "Energy Impact").
public struct PowerSample: Equatable {
    public var pid: Int32
    public var power: Double
    public var command: String
    public init(pid: Int32, power: Double, command: String) {
        self.pid = pid
        self.power = power
        self.command = command
    }
}

/// An app and how much energy it is using right now (its helper processes added in).
public struct PowerUser: Equatable, Identifiable {
    public var name: String
    public var power: Double
    /// Where the app lives, for its icon.
    public var iconPath: String?
    public var id: String { name }
    public init(name: String, power: Double, iconPath: String?) {
        self.name = name
        self.power = power
        self.iconPath = iconPath
    }
}

public enum PowerUsage {
    /// Rows of the last sample in `top -l 2 … -stats pid,power,command` output. The first sample has no
    /// energy numbers yet (top needs two looks to measure), so only the last one counts.
    public static func parseTop(_ output: String) -> [PowerSample] {
        let lines = output.components(separatedBy: "\n")
        guard let header = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("PID") }) else { return [] }
        return lines[(header + 1)...].compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let power = Double(parts[1]) else { return nil }
            return PowerSample(pid: pid, power: power, command: parts[2].trimmingCharacters(in: .whitespaces))
        }
    }

    /// Adds up each app's processes, drops what isn't an app (and anything barely using energy), heaviest first.
    /// `app` names the app a process belongs to, or nil for system processes.
    public static func rank(_ samples: [PowerSample], limit: Int = 3, minimum: Double = 0.5,
                            app: (PowerSample) -> (name: String, iconPath: String?)?) -> [PowerUser] {
        var totals: [String: PowerUser] = [:]
        for s in samples {
            guard let a = app(s) else { continue }
            totals[a.name, default: PowerUser(name: a.name, power: 0, iconPath: a.iconPath)].power += s.power
        }
        return totals.values.filter { $0.power >= minimum }
            .sorted { $0.power != $1.power ? $0.power > $1.power : $0.name < $1.name }
            .prefix(limit).map { $0 }
    }

    /// Which running app a helper process belongs to, by name: "Google Chrome Helper (Renderer)" → "Google Chrome".
    /// Longest name wins, so "Code Helper" doesn't land on an app called "Co".
    public static func owner(of command: String, among appNames: [String]) -> String? {
        appNames.filter { !$0.isEmpty && command.hasPrefix($0) }.max { $0.count < $1.count }
    }
}

public enum BatteryMath {
    /// How much of its original capacity the battery still holds (what System Settings calls Maximum Capacity).
    public static func healthPercent(design: Int?, nominal: Int?) -> Int? {
        guard let design, let nominal, design > 0, nominal > 0 else { return nil }
        return min(100, Int((Double(nominal) / Double(design) * 100).rounded()))
    }

    /// "1 h 34 min", "45 min", "2 h".
    public static func duration(minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}
