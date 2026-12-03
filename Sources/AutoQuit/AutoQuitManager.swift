import AppKit
import CoreAudio
import UltimaCore

/// Quits apps you've stopped using, by your rules. Always politely (the app can ask about unsaved
/// work, or refuse); never force-quits; never touches an app that's in front or playing sound.
public final class AutoQuitManager: ObservableObject {
    public struct Event: Identifiable, Equatable {
        public let id = UUID()
        public let appName: String
        public let bundleID: String
        public let appURL: URL?
        public let reason: String
        public let date: Date
    }

    public let rules: ListStore<AutoQuitRule>
    @Published public private(set) var recent: [Event] = []
    @Published public var pausedUntil: Date? {
        didSet { UserDefaults.standard.set(pausedUntil, forKey: "autoQuitPausedUntil") }
    }
    @Published public var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "autoQuitEnabled"); reschedule() }
    }

    /// Called on the main thread after an app was asked to quit.
    public var onQuit: ((Event) -> Void)?

    private var lastActive: [String: Date] = [:]
    private var noWindowsSince: [pid_t: Date] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    public init(fileURL: URL) {
        rules = ListStore(fileURL: fileURL, defaults: AutoQuitRule.suggested)
        pausedUntil = UserDefaults.standard.object(forKey: "autoQuitPausedUntil") as? Date
        enabled = UserDefaults.standard.object(forKey: "autoQuitEnabled") as? Bool ?? true
    }

    public var isPaused: Bool {
        guard let until = pausedUntil else { return false }
        return until > Date()
    }

    public func pause(for interval: TimeInterval?) {
        pausedUntil = interval.map { Date().addingTimeInterval($0) } ?? .distantFuture
    }

    public func resume() { pausedUntil = nil }

    public func start() {
        let now = Date()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { lastActive[id] = now }   // grace period after launch
        }
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.touch(n)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.touch(n)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.touch(n)
        })
        reschedule()
    }

    private func touch(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier else { return }
        lastActive[id] = Date()
    }

    private func reschedule() {
        timer?.invalidate()
        timer = nil
        guard enabled else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Runs one pass over the rules (`only` limits it to one app, for testing).
    public func check(now: Date = Date(), only: String? = nil) {
        guard enabled else { return }
        let rulesByID = Dictionary(rules.items.filter { $0.enabled && (only == nil || $0.bundleID == only) }.map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a })
        guard !rulesByID.isEmpty else { return }
        let running = NSWorkspace.shared.runningApplications.filter { app in
            app.bundleIdentifier.map { rulesByID[$0] != nil } ?? false
        }
        guard !running.isEmpty else { return }
        let windows = WindowCounter.counts()
        let audio = AudioActivity.playingBundleIDs()
        let paused = isPaused
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier

        for app in running {
            guard let id = app.bundleIdentifier, let rule = rulesByID[id], !app.isTerminated else { continue }
            let pid = app.processIdentifier
            let count = windows[pid] ?? 0
            if count == 0 {
                if noWindowsSince[pid] == nil { noWindowsSince[pid] = now }
            } else {
                noWindowsSince[pid] = nil
            }
            let obs = AppObservation(isFrontmost: pid == front,
                                     lastActive: lastActive[id] ?? now,
                                     windowCount: count,
                                     noWindowsSince: noWindowsSince[pid],
                                     isPlayingAudio: AudioActivity.isPlaying(bundleID: id, playing: audio))
            if case .quit(let reason) = AutoQuitPolicy.decide(rule: rule, app: obs, now: now, paused: paused) {
                // Polite quit: same as choosing Quit from the app's menu.
                guard app.terminate() else { continue }
                let event = Event(appName: app.localizedName ?? rule.appName, bundleID: id, appURL: app.bundleURL,
                                  reason: reason, date: now)
                recent.insert(event, at: 0)
                if recent.count > 20 { recent.removeLast(recent.count - 20) }
                noWindowsSince[pid] = nil
                lastActive[id] = now
                onQuit?(event)
            }
        }
        // Forget processes that have gone away.
        let live = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        noWindowsSince = noWindowsSince.filter { live.contains($0.key) }
    }

    /// Re-opens an app that was auto-quit.
    public func reopen(_ event: Event) {
        guard let url = event.appURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: event.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Counts each app's real windows (including minimized ones) using the window server's list.
/// Only bounds and owners are read, which needs no Screen Recording permission.
enum WindowCounter {
    static func counts() -> [pid_t: Int] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var out: [pid_t: Int] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  (b["Width"] ?? 0) >= 100, (b["Height"] ?? 0) >= 60,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            out[pid, default: 0] += 1
        }
        return out
    }
}

/// Which apps are currently playing sound, via Core Audio's per-process list (macOS 14.2+).
enum AudioActivity {
    static func playingBundleIDs() -> Set<String> {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }

        var playing = Set<String>()
        for id in ids {
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            var runAddr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                                     mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(id, &runAddr, 0, nil, &runSize, &running) == noErr, running != 0 else { continue }
            var bundle: Unmanaged<CFString>?
            var bSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bAddr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if AudioObjectGetPropertyData(id, &bAddr, 0, nil, &bSize, &bundle) == noErr, let b = bundle?.takeRetainedValue() {
                playing.insert(b as String)
            }
        }
        return playing
    }

    /// Helper processes count for their app ("com.google.Chrome.helper" → Chrome). Web pages in Safari
    /// and other WebKit apps play through a shared WebKit process, so that counts for all of them.
    static func isPlaying(bundleID: String, playing: Set<String>) -> Bool {
        if playing.contains(where: { $0 == bundleID || $0.hasPrefix(bundleID + ".") }) { return true }
        let webKit = playing.contains { $0.hasPrefix("com.apple.WebKit") }
        return webKit && ["com.apple.Safari", "com.apple.mail", "com.apple.Notes"].contains(bundleID)
    }
}
