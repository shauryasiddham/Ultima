import AppKit
import Foundation

/// System-level commands. Each one uses the gentlest mechanism available.
public enum SystemActions {

    public static func lockScreen() {
        // The same private call the Lock Screen menu item uses; falls back to sleeping the display.
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        if let handle = dlopen(path, RTLD_LAZY), let sym = dlsym(handle, "SACLockScreenImmediate") {
            typealias LockFn = @convention(c) () -> Int32
            _ = unsafeBitCast(sym, to: LockFn.self)()
        } else {
            Shell.run("/usr/bin/pmset", ["displaysleepnow"])
        }
    }

    public static func sleep() {
        Shell.run("/usr/bin/pmset", ["sleepnow"])
    }

    public static func sleepDisplays() {
        Shell.run("/usr/bin/pmset", ["displaysleepnow"])
    }

    public static func startScreenSaver() {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// Uses System Events, so macOS asks once for Automation permission.
    public static func toggleDarkMode(completion: ((String?) -> Void)? = nil) {
        AppleScript.run("""
        tell application "System Events" to tell appearance preferences to set dark mode to not dark mode
        """, completion: completion)
    }

    public static func emptyTrash(completion: ((String?) -> Void)? = nil) {
        AppleScript.run("""
        tell application "Finder" to empty the trash
        """, completion: completion)
    }

    /// Restart / shut down / log out ask each app to quit normally, so unsaved work prompts as usual.
    public static func restart() { AppleScript.run(#"tell application "System Events" to restart"#) }
    public static func shutDown() { AppleScript.run(#"tell application "System Events" to shut down"#) }
    public static func logOut() { AppleScript.run(#"tell application "System Events" to log out"#) }

    public static func hideOtherApps() {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isActive && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .forEach { $0.hide() }
    }

    public static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}

/// Runs AppleScript one script at a time on a background queue and reports errors on the main thread.
/// Never on the main thread: a script waits for its target app and for macOS's permission prompt, and a stuck
/// one would freeze all of Ultima (the island, the command bar and Settings).
public enum AppleScript {
    private static let queue = DispatchQueue(label: "ultima.applescript", qos: .userInitiated)

    public static func run(_ source: String, completion: ((String?) -> Void)? = nil) {
        queue.async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            let message = error?[NSAppleScript.errorMessage] as? String
            if let completion { DispatchQueue.main.async { completion(message) } }
        }
    }
}

/// Fire-and-forget helper for system command-line tools.
public enum Shell {
    @discardableResult
    public static func run(_ path: String, _ args: [String]) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        return p
    }

    /// Runs a tool and returns its standard output (blocking; call off the main thread).
    public static func output(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
