import AppKit
import ApplicationServices

/// Quits an app the moment you close its last window (politely, as if you chose Quit), except for
/// apps on the exceptions list, apps playing sound, and background or menu bar apps.
/// Watches window-closed events through Accessibility, so there's no polling.
public final class QuitOnClose: ObservableObject {
    /// Apps that are normally meant to keep running with no window open.
    public static let defaultExceptions = [
        "com.apple.finder", "com.apple.Music", "com.spotify.client", "com.apple.mail", "com.apple.MobileSMS",
        "com.apple.FaceTime", "com.apple.podcasts", "com.apple.TV", "com.apple.ActivityMonitor", "com.apple.Terminal",
    ]

    private let defaults = UserDefaults.standard
    @Published public var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "quitOnCloseEnabled"); if enabled { start() } else { stop() } }
    }
    @Published public var exceptions: [String] {
        didSet { defaults.set(exceptions, forKey: "quitOnCloseExceptions") }
    }

    /// Called after an app was asked to quit (main thread).
    public var onQuit: ((AutoQuitManager.Event) -> Void)?
    /// True while Auto-Quit is paused from the island or command bar.
    public var isPaused: () -> Bool = { false }

    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pending: [pid_t: DispatchWorkItem] = [:]
    private(set) public var running = false

    public init() {
        enabled = defaults.object(forKey: "quitOnCloseEnabled") as? Bool ?? true
        exceptions = defaults.stringArray(forKey: "quitOnCloseExceptions") ?? Self.defaultExceptions
    }

    /// Starts watching (needs Accessibility; returns false without it — call again once granted).
    @discardableResult
    public func start() -> Bool {
        guard enabled else { return false }
        guard AXIsProcessTrusted() else { return false }
        guard !running else { return true }
        running = true
        for app in NSWorkspace.shared.runningApplications { watch(app) }
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            // Give it a moment to set up its windows.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.watch(app) }
        })
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.unwatch(app.processIdentifier)
        })
        return true
    }

    public func stop() {
        guard running else { return }
        running = false
        for pid in Array(observers.keys) { unwatch(pid) }
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers = []
        pending.values.forEach { $0.cancel() }
        pending = [:]
    }

    private func watch(_ app: NSRunningApplication) {
        guard running, app.activationPolicy == .regular, !app.isTerminated,
              app.bundleIdentifier != Bundle.main.bundleIdentifier, observers[app.processIdentifier] == nil else { return }
        let pid = app.processIdentifier
        var observer: AXObserver?
        let callback: AXObserverCallback = { observer, element, notification, refcon in
            guard let refcon else { return }
            Unmanaged<QuitOnClose>.fromOpaque(refcon).takeUnretainedValue().handle(observer, element, notification as String)
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)   // never wait long on an app that's busy
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(observer, appElement, kAXWindowCreatedNotification as CFString, refcon)
        for window in Self.windows(of: appElement) {
            AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func unwatch(_ pid: pid_t) {
        pending[pid]?.cancel()
        pending[pid] = nil
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private static func windows(of app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private func handle(_ observer: AXObserver, _ element: AXUIElement, _ notification: String) {
        guard let pid = observers.first(where: { CFEqual($0.value, observer) })?.key else { return }
        if notification == kAXWindowCreatedNotification as String {
            AXObserverAddNotification(observer, element, kAXUIElementDestroyedNotification as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
            pending[pid]?.cancel()   // a new window replaced the closed one
            pending[pid] = nil
        } else if notification == kAXUIElementDestroyedNotification as String {
            // Wait a moment: closing one document and opening another shouldn't quit the app.
            pending[pid]?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.check(pid) }
            pending[pid] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
        }
    }

    private func check(_ pid: pid_t) {
        pending[pid] = nil
        guard enabled, !isPaused(), let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.activationPolicy == .regular, let id = app.bundleIdentifier, !exceptions.contains(id) else { return }
        // Count windows two ways: the window server (includes minimized ones) and Accessibility.
        guard (WindowCounter.counts()[pid] ?? 0) == 0 else { return }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        guard Self.windows(of: appElement).isEmpty else { return }
        guard !AudioActivity.isPlaying(bundleID: id, playing: AudioActivity.playingBundleIDs()) else { return }
        guard app.terminate() else { return }
        onQuit?(AutoQuitManager.Event(appName: app.localizedName ?? id, bundleID: id, appURL: app.bundleURL,
                                      reason: "you closed its last window", date: Date()))
    }

    // MARK: Exceptions list helpers

    public func addException(bundleID: String) {
        guard !exceptions.contains(bundleID) else { return }
        exceptions.append(bundleID)
    }

    public func removeException(_ bundleID: String) {
        exceptions.removeAll { $0 == bundleID }
    }
}
