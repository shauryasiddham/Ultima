import UltimaCore
import AppKit
import ApplicationServices
import Contacts

/// Every macOS permission Ultima may need, asked for one at a time, at the moment a feature
/// first needs it, after a plain explanation of why.
public enum Permission: String, CaseIterable {
    case accessibility, contacts, fullDiskAccess, automation

    public var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .contacts: return "Contacts"
        case .fullDiskAccess: return "Full Disk Access"
        case .automation: return "Automation"
        }
    }

    /// Plain-English reason, shown before macOS asks.
    public var reason: String {
        switch self {
        case .accessibility:
            return "Ultima needs Accessibility to show its own volume and brightness pop-ups, pause the keyboard for cleaning, quit apps when you close their last window, paste into the app you're using, switch windows, and let \(Persona.current.name) read the app in front and click and type in it when you ask. It never records what you type."
        case .contacts:
            return "Ultima needs Contacts to find people when you type a name. Your contacts stay on this Mac."
        case .fullDiskAccess:
            return "Ultima needs Full Disk Access to read Safari's bookmarks, which macOS keeps in a protected folder. Nothing is sent anywhere."
        case .automation:
            return "Ultima needs Automation to run the system commands you choose, like toggling dark mode."
        }
    }

    public var isGranted: Bool {
        switch self {
        case .accessibility: return AXIsProcessTrusted()
        case .contacts: return CNContactStore.authorizationStatus(for: .contacts) == .authorized
        case .fullDiskAccess:
            // Safari's folder is protected; being able to list it means access was granted.
            return (try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/Library/Safari")) != nil
        case .automation: return true   // macOS asks per target app the first time a command runs
        }
    }

    var settingsURL: URL {
        let anchor: String
        switch self {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .contacts: anchor = "Privacy_Contacts"
        case .fullDiskAccess: anchor = "Privacy_AllFiles"
        case .automation: anchor = "Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

public enum Permissions {
    /// If granted, runs `then` immediately. Otherwise explains why, then triggers macOS's own prompt
    /// (or opens the right System Settings page). Returns whether it was already granted.
    @discardableResult
    public static func ensure(_ p: Permission, then: (() -> Void)? = nil) -> Bool {
        if p.isGranted { then?(); return true }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Allow \(p.title)?"
        alert.informativeText = p.reason + (p == .contacts ? "" : "\n\nmacOS will open System Settings. Turn on Ultima there, then come back.")
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        alert.icon = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        switch p {
        case .accessibility:
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            NSWorkspace.shared.open(p.settingsURL)
        case .contacts:
            CNContactStore().requestAccess(for: .contacts) { granted, _ in
                if granted { DispatchQueue.main.async { then?() } }
            }
        case .fullDiskAccess, .automation:
            NSWorkspace.shared.open(p.settingsURL)
        }
        return false
    }
}
