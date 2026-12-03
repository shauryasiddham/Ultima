import AppKit
import UltimaCore

/// Every installed app, scanned in the background and kept in memory (~200 entries, a few KB).
/// Scanning the standard folders directly is faster and more predictable than a Spotlight query.
public final class AppIndex {
    public struct App: Hashable {
        public let url: URL
        public let name: String
        public let bundleID: String?
        public var id: String { "app:" + (bundleID ?? url.path) }
    }

    public private(set) var apps: [App] = []
    private var lastScan: Date = .distantPast
    private var scanning = false
    private let queue = DispatchQueue(label: "ultima.appindex", qos: .userInitiated)
    public var onChange: (() -> Void)?

    static let roots: [String] = [
        "/Applications",
        "/Applications/Utilities",
        "/System/Applications",
        "/System/Applications/Utilities",
        "/System/Library/CoreServices/Applications",
        NSHomeDirectory() + "/Applications",
    ]
    static let extras = ["/System/Library/CoreServices/Finder.app"]

    public init() {}

    /// Re-scans if the last scan is older than `maxAge`. Cheap to call on every panel open.
    public func refreshIfStale(maxAge: TimeInterval = 120) {
        guard !scanning, Date().timeIntervalSince(lastScan) > maxAge else { return }
        scanning = true
        queue.async { [weak self] in
            let found = Self.scan()
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                self.lastScan = Date()
                if found != self.apps {
                    self.apps = found
                    self.onChange?()
                }
            }
        }
    }

    static func scan() -> [App] {
        let fm = FileManager.default
        var seen = Set<String>()
        var result: [App] = []

        func add(_ path: String) {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard seen.insert(url.path).inserted else { return }
            let bundle = Bundle(url: url)
            let name = fm.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            result.append(App(url: url, name: name, bundleID: bundle?.bundleIdentifier))
        }

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where !item.hasPrefix(".") {
                let path = root + "/" + item
                if item.hasSuffix(".app") {
                    add(path)
                } else {
                    // One level deeper for vendor folders like "/Applications/Adobe Photoshop/".
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                          let inner = try? fm.contentsOfDirectory(atPath: path) else { continue }
                    for sub in inner where sub.hasSuffix(".app") { add(path + "/" + sub) }
                }
            }
        }
        for extra in extras where fm.fileExists(atPath: extra) { add(extra) }

        // Deduplicate by bundle ID (e.g. the same app in /Applications and ~/Applications).
        var byID: [String: App] = [:]
        var noID: [App] = []
        for app in result {
            if let id = app.bundleID {
                if byID[id] == nil || app.url.path.hasPrefix("/Applications") { byID[id] = app }
            } else {
                noID.append(app)
            }
        }
        return (Array(byID.values) + noID).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Extra words that should find an app: its bundle name and the last part of its bundle ID.
    static func keywords(for app: App) -> [String] {
        var k: [String] = []
        let fileName = app.url.deletingPathExtension().lastPathComponent
        if fileName != app.name { k.append(fileName) }
        if let last = app.bundleID?.split(separator: ".").last.map(String.init),
           last.lowercased() != app.name.lowercased(), last.count > 2 {
            k.append(last)
        }
        return k
    }
}
