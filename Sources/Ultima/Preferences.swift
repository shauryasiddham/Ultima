import Foundation
import ServiceManagement
import SystemKit

/// The handful of settings Ultima has. Stored in UserDefaults.
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let defaults = UserDefaults.standard

    @Published var hotKey: KeyCombo {
        didSet { if let data = try? JSONEncoder().encode(hotKey) { defaults.set(data, forKey: "hotKey") } }
    }

    @Published var hasOnboarded: Bool {
        didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") }
    }

    /// Clipboard history is on by default; turning it off stops watching the clipboard immediately.
    @Published var clipboardHistory: Bool {
        didSet { defaults.set(clipboardHistory, forKey: "clipboardHistory") }
    }

    private init() {
        if let data = defaults.data(forKey: "hotKey"), let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) {
            hotKey = combo
        } else {
            hotKey = .optionSpace
        }
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
        clipboardHistory = defaults.object(forKey: "clipboardHistory") as? Bool ?? true
    }

    // Launch at login is owned by macOS (System Settings › General › Login Items), so read it live.
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Ultima: launch at login change failed: \(error)")
            }
            objectWillChange.send()
        }
    }
}
