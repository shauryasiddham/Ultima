import Foundation

/// A running process, as listed by `ps`.
public struct ProcessInfoRow: Equatable, Sendable {
    public let pid: Int32
    public let cpu: Double          // percent of one core
    public let memoryMB: Double
    public let name: String        // executable name
    public let path: String        // full command path
}

/// A listening TCP port, as listed by `lsof`.
public struct PortRow: Equatable, Sendable, Hashable {
    public let port: Int
    public let pid: Int32
    public let process: String
    public let address: String     // e.g. "*" or "127.0.0.1"
}

public enum SystemParsers {

    /// Parses `ps -axo pid=,pcpu=,rss=,comm=` output.
    public static func processes(fromPS output: String) -> [ProcessInfoRow] {
        output.split(separator: "\n").compactMap { line in
            let s = String(line)
            guard let m = psLine.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let pid = Int32(s[Range(m.range(at: 1), in: s)!]),
                  let cpu = Double(s[Range(m.range(at: 2), in: s)!]),
                  let rssKB = Double(s[Range(m.range(at: 3), in: s)!]) else { return nil }
            let path = String(s[Range(m.range(at: 4), in: s)!]).trimmingCharacters(in: .whitespaces)
            let name = (path as NSString).lastPathComponent
            return ProcessInfoRow(pid: pid, cpu: cpu, memoryMB: rssKB / 1024, name: name, path: path)
        }
    }

    static let psLine = try! NSRegularExpression(pattern: #"^\s*(\d+)\s+([\d.]+)\s+(\d+)\s+(.+)$"#)

    /// Parses `lsof -nP -iTCP -sTCP:LISTEN -F pcn` output (field mode: p=pid, c=command, n=name).
    /// Deduplicates IPv4/IPv6 duplicates of the same port and process.
    public static func ports(fromLsofFields output: String) -> [PortRow] {
        var rows: [PortRow] = []
        var seen = Set<String>()
        var pid: Int32 = 0
        var command = ""
        for line in output.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = Int32(value) ?? 0
            case "c": command = value
            case "n":
                // "*:3000", "127.0.0.1:5432", "[::1]:8080"
                guard let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { continue }
                var address = String(value[..<colon])
                if address.hasPrefix("[") { address = String(address.dropFirst().dropLast()) }
                let key = "\(pid):\(port)"
                if seen.insert(key).inserted {
                    rows.append(PortRow(port: port, pid: pid, process: command, address: address))
                }
            default: break
            }
        }
        return rows.sorted { $0.port < $1.port }
    }

    public static func formatMemory(_ mb: Double) -> String {
        mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}
