import AppKit

/// Developer-only launch flags so changes can be checked without touching the keyboard.
/// Inert unless Ultima is launched with these arguments (normal launches never pass them).
///
///   --show-command-bar           open the command bar
///   --query "text"               type text into it
///   --move N                     move the selection N rows
///   --show-settings              open Settings (add --settings-pane "Command Bar" to pick a pane)
///   --show-onboarding            open the welcome window
///   --check-updates              run a visible update check
///   --snapshot /path/to/dir      after a moment, save each visible Ultima window as a PNG
///                                (renders Ultima's own views; needs no Screen Recording permission)
enum DevHooks {
    static let args = ProcessInfo.processInfo.arguments
    static var isActive: Bool { args.contains { $0.hasPrefix("--show-") || $0 == "--snapshot" } }

    static func value(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func run(_ app: AppDelegate) {
        var delay = 0.6
        if args.contains("--show-onboarding") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.showOnboarding() }
        }
        if args.contains("--check-updates") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.updates.checkForUpdates() }
            delay += 4
        }
        if args.contains("--show-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.showSettings() }
        }
        if args.contains("--show-command-bar") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                app.commandBar.show()
                if let q = value("--query") { app.commandBar.engine.query = q }
            }
            delay += 0.8
            if let n = value("--move").flatMap(Int.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.commandBar.engine.move(n) }
                delay += 0.4
            }
        }
        if let dir = value("--snapshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.8) { snapshot(to: dir) }
        }
    }

    static func snapshot(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var n = 0
        // Only real content windows (skip menu bar and status-item helper windows).
        for window in NSApp.windows where window.isVisible && (window is NSPanel || !window.title.isEmpty) {
            guard let view = window.contentView, view.bounds.width > 10,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { continue }
            let name = window is NSPanel ? "commandbar" : window.title
            let file = "\(dir)/\(n)-\(name.replacingOccurrences(of: " ", with: "_")).png"
            try? png.write(to: URL(fileURLWithPath: file))
            n += 1
        }
        FileHandle.standardError.write("snapshot: wrote \(n) image(s) to \(dir)\n".data(using: .utf8)!)
    }
}
