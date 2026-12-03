import AppKit
import UltimaCore
import SystemKit

/// Runs a custom command's steps in order.
enum StepRunner {
    static func run(_ command: CustomCommand, island: IslandHooks? = nil) {
        let steps = command.parsed.compactMap { try? $0.get() }
        // Commands with waits take a while; show them in the island until they finish.
        let showsProgress = steps.contains { if case .wait = $0 { return true } else { return false } }
        let activity = showsProgress ? island?.beginActivity(command.name) : nil
        DispatchQueue.global(qos: .userInitiated).async {
            defer { if let activity { DispatchQueue.main.async { island?.endActivity(activity) } } }
            for step in steps {
                if case .wait(let s) = step {
                    Thread.sleep(forTimeInterval: s)
                    continue
                }
                DispatchQueue.main.sync { perform(step) }
                Thread.sleep(forTimeInterval: 0.15)   // give each app a moment
            }
        }
    }

    static func perform(_ step: Step) {
        switch step {
        case .openApp(let name):
            if let url = appURL(named: name) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .openURL(let url):
            NSWorkspace.shared.open(url)
        case .openPath(let path):
            NSWorkspace.shared.open(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        case .quitApp(let name):
            runningApp(named: name)?.terminate()
        case .hideApp(let name):
            runningApp(named: name)?.hide()
        case .wait:
            break
        case .darkMode(let t):
            SystemToggles.setDarkMode(t.bool)
        case .wifi(let t):
            SystemToggles.setWiFi(t.bool)
        case .bluetooth(let t):
            SystemToggles.setBluetooth(t.bool)
        case .mute(let t):
            SystemToggles.setMuted(t.bool)
        case .lock:
            SystemActions.lockScreen()
        case .sleep:
            SystemActions.sleep()
        case .copy(let text):
            Paster.setPlainText(text)
        case .webSearch(let q):
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: q)]
            if let url = c.url { NSWorkspace.shared.open(url) }
        case .shell(let cmd):
            Shell.run("/bin/zsh", ["-lc", cmd])
        }
    }

    static func runningApp(named name: String) -> NSRunningApplication? {
        let n = name.lowercased()
        return NSWorkspace.shared.runningApplications.first { $0.localizedName?.lowercased() == n }
            ?? NSWorkspace.shared.runningApplications.first { ($0.localizedName?.lowercased() ?? "").hasPrefix(n) }
    }

    static func appURL(named name: String) -> URL? {
        if let running = runningApp(named: name)?.bundleURL { return running }
        let candidates = AppIndex.scan()
        let n = name.lowercased()
        return (candidates.first { $0.name.lowercased() == n } ?? candidates.first { $0.name.lowercased().hasPrefix(n) })?.url
    }
}

extension ToggleState {
    /// nil means "flip it".
    var bool: Bool? {
        switch self {
        case .on: return true
        case .off: return false
        case .toggle: return nil
        }
    }
}
