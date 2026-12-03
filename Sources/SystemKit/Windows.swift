import AppKit
import ApplicationServices
import CoreServices

/// Lists and focuses windows through the Accessibility API.
/// (Window titles come from Accessibility, so Screen Recording permission is never needed.)
public enum WindowList {
    public struct Window {
        public let title: String
        public let appName: String
        public let appURL: URL?
        public let pid: pid_t
        public let isMinimized: Bool
        let element: AXUIElement

        public func focus() {
            if isMinimized { AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            NSRunningApplication(processIdentifier: pid)?.activate()
        }

        public func close() {
            var button: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &button) == .success,
                  let b = button else { return }
            AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString)
        }
    }

    /// All standard windows of regular apps, frontmost app first. Call off the main thread if you like;
    /// it typically takes 10–40 ms.
    public static func all() -> [Window] {
        guard AXIsProcessTrusted() else { return [] }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        var result: [Window] = []
        for app in apps {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.15)   // never hang on a frozen app
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            for w in windows {
                guard string(w, kAXSubroleAttribute) == (kAXStandardWindowSubrole as String) else { continue }
                let title = string(w, kAXTitleAttribute) ?? ""
                var minimized: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &minimized)
                result.append(Window(title: title.isEmpty ? (app.localizedName ?? "Window") : title,
                                     appName: app.localizedName ?? "",
                                     appURL: app.bundleURL,
                                     pid: app.processIdentifier,
                                     isMinimized: (minimized as? Bool) ?? false,
                                     element: w))
            }
        }
        return result
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }
}

/// Lists processes and listening ports, and quits/kills them.
public enum ProcessControl {
    public static func listProcesses() -> String {
        Shell.output("/bin/ps", ["-axo", "pid=,pcpu=,rss=,comm="]) ?? ""
    }

    public static func listListeningPorts() -> String {
        Shell.output("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]) ?? ""
    }

    /// Polite first: apps get a normal Quit (they can ask about unsaved work); other processes get SIGTERM.
    public static func quit(pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited {
            app.terminate()
        } else {
            kill(pid, SIGTERM)
        }
    }

    /// Only on explicit request (⌘↩, confirmed). Unsaved work in that process is lost.
    public static func forceKill(pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid) { app.forceTerminate() } else { kill(pid, SIGKILL) }
    }
}

/// macOS's built-in dictionary (the one in Dictionary.app). Works offline.
public enum DictionaryLookup {
    public static func define(_ word: String) -> String? {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty,
              let def = DCSCopyTextDefinition(nil, w as CFString, CFRange(location: 0, length: (w as NSString).length))?.takeRetainedValue()
        else { return nil }
        return def as String
    }
}
