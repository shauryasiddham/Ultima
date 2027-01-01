import AppKit
import Combine
import EventKit
import IOKit
import IOKit.ps
import SwiftUI
import UltimaCore
import DesignSystem
import AI
import SystemKit

/// Everything the island can show. Sources push into it; the view decides what wins the space.
public final class IslandModel: ObservableObject {
    public struct NowPlaying: Equatable {
        public enum Player: String { case music = "Music", spotify = "Spotify" }
        public var player: Player
        public var title: String
        public var artist: String
        public var isPlaying: Bool
        public var artwork: NSImage?

        public init(player: Player, title: String, artist: String, isPlaying: Bool, artwork: NSImage?) {
            self.player = player
            self.title = title
            self.artist = artist
            self.isPlaying = isPlaying
            self.artwork = artwork
        }
    }

    public struct IslandTimer: Identifiable, Equatable {
        public let id = UUID()
        public let label: String
        public let total: TimeInterval
        public let ends: Date
    }

    public struct Activity: Identifiable, Equatable {
        public let id: UUID
        public var title: String
        public var detail: String?
        public var progress: Double?     // 0…1, nil = indeterminate
        public var symbol: String
    }

    public struct Toast: Identifiable {
        public let id = UUID()
        public var symbol: String
        public var tint: Color
        public var title: String
        public var subtitle: String?
        public var actionTitle: String?
        public var action: (() -> Void)?
        /// A ring on the right (battery of a device that just connected, charge level), 0…1.
        public var ring: Double?
        /// Device alerts: the icon lands with a bounce and sends out signal rings.
        public var pulse = false
    }

    /// Ultima's own volume / brightness pop-up.
    public struct HUD: Equatable {
        public enum Kind: Equatable { case volume, brightness, keyboard, mic }
        public var kind: Kind
        public var value: Double
        public var muted: Bool
    }

    /// Jarvis, the voice assistant, while it listens, thinks, answers or asks before doing something risky.
    public struct AssistantState: Equatable {
        public enum Phase: Equatable { case listening, thinking, answer, confirm, typing }
        public var phase: Phase
        /// What you said (live while listening).
        public var transcript: String
        /// What Jarvis says back, the question it asks before a risky action, or what it's busy with (thinking).
        public var reply: String
        /// Things it just did ("Volume 30%", "Opened Safari"), shown as small chips.
        public var done: [String]
        public init(phase: Phase, transcript: String = "", reply: String = "", done: [String] = []) {
            self.phase = phase
            self.transcript = transcript
            self.reply = reply
            self.done = done
        }
    }

    /// Cleaning mode: the keyboard is ignored until `ends` (or Done).
    public struct Cleaning: Equatable {
        public var ends: Date
    }

    /// Pages of the open island, switched with the tab bar underneath it.
    public enum Page: String, CaseIterable, Equatable {
        case home, controls, apps, camera
    }

    public struct Event: Equatable {
        public var title: String
        public var start: Date
        public var end: Date
        public var color: NSColor?
        public var location: String?
    }

    /// Temperatures and fan, pushed in by the app from the fan monitor.
    public struct SystemStatus: Equatable {
        public var cpu: Double?
        public var gpu: Double?
        public var fanRPM: Double?
        public var profile: FanProfile
        public var helperInstalled: Bool

        public init(cpu: Double? = nil, gpu: Double? = nil, fanRPM: Double? = nil, profile: FanProfile = .automatic, helperInstalled: Bool = false) {
            self.cpu = cpu
            self.gpu = gpu
            self.fanRPM = fanRPM
            self.profile = profile
            self.helperInstalled = helperInstalled
        }
    }

    public struct BatteryStatus: Equatable {
        public var percent: Int
        public var charging: Bool
        public var onAC: Bool
    }

    /// The battery widget's extra details. Read when the widget appears; energy use is measured at most every 20 s.
    public struct BatteryDetails: Equatable {
        public var healthPercent: Int?
        public var cycles: Int?
        /// Set when macOS flags the battery (e.g. "Service Recommended").
        public var condition: String?
        public var minutesToEmpty: Int?
        public var minutesToFull: Int?
        /// nil while the first measurement is still running.
        public var topApps: [PowerUser]?
    }

    /// Things the island's buttons ask the app to do.
    public struct Actions {
        public var setFanProfile: (FanProfile) -> Void = { _ in }
        public var openCommandBar: () -> Void = {}
        public var askAI: () -> Void = {}
        public var toggleDarkMode: () -> Void = {}
        public var lockScreen: () -> Void = {}
        public var openClipboard: () -> Void = {}
        public var openSettings: () -> Void = {}
        public var checkForUpdates: () -> Void = {}
        public var toggleAutoQuitPause: () -> Void = {}
        public var autoQuitPaused: () -> Bool = { false }
        public var quitUltima: () -> Void = {}
        /// Starts or stops listening (the island's mic buttons).
        public var toggleAssistant: () -> Void = {}
        /// Opens the box for typing to Jarvis.
        public var typeToAssistant: () -> Void = {}
        public var assistantHint: () -> String = { "" }
        public init() {}
    }

    @Published public var nowPlaying: NowPlaying?
    @Published public var system = SystemStatus()
    @Published public internal(set) var battery: BatteryStatus?
    public var actions = Actions()
    /// Closes the island (set by the controller).
    var collapse: () -> Void = {}
    @Published public internal(set) var timers: [IslandTimer] = []
    @Published public internal(set) var activities: [Activity] = []
    @Published public internal(set) var toast: Toast?
    @Published public internal(set) var hud: HUD?
    /// Bumped after a Space or full-screen switch: the closed island's content is drawn again from scratch.
    @Published var redrawToken = 0
    @Published public internal(set) var cleaning: Cleaning?
    @Published public private(set) var assistant: AssistantState?
    /// The microphone level while Jarvis listens. Separate, so only the logo redraws 20 times a second.
    public let voice = VoiceLevel()
    /// Answers the confirm question (set by the assistant).
    public var assistantAnswer: (Bool) -> Void = { _ in }
    /// What you've typed to Jarvis so far. Kept if the box closes before you send it.
    @Published public var assistantDraft = ""
    /// Sends the typed text (set by the assistant).
    public var assistantSubmit: (String) -> Void = { _ in }
    /// Closes the box without sending (Esc, or clicking elsewhere).
    public var assistantCloseTyping: () -> Void = {}
    @Published public var page: Page = .home {
        didSet { pageForward = (Page.allCases.firstIndex(of: page) ?? 0) >= (Page.allCases.firstIndex(of: oldValue) ?? 0) }
    }
    /// Whether the last page switch went to a tab further right (pages slide in from that side).
    public private(set) var pageForward = true
    @Published public internal(set) var nextEvent: Event?
    @Published public internal(set) var answer: AIService?
    @Published public internal(set) var now = Date()
    @Published public var expanded = false { didSet { if expanded != oldValue { expandedChanged() } } }

    private var ticker: Timer?
    private var toastWork: DispatchWorkItem?
    private var hudWork: DispatchWorkItem?
    private var answerSink: AnyCancellable?

    public init() {}

    // MARK: Timers

    public func startTimer(seconds: TimeInterval, label: String) {
        let t = IslandTimer(label: label.isEmpty ? "Timer" : label, total: seconds, ends: Date().addingTimeInterval(seconds))
        withAnimation(Motion.island) { timers.append(t) }
        startTicker()
        showToast(symbol: "timer", tint: .orange, title: "\(t.label) started", subtitle: DurationText.words(seconds))
    }

    public func cancelTimer(_ id: UUID) {
        withAnimation(Motion.island) { timers.removeAll { $0.id == id } }
    }

    func startClock() { startTicker() }

    private func startTicker() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private var tickCount = 0

    private func tick() {
        now = Date()
        tickCount += 1
        if expanded && tickCount % 30 == 0 { refreshBattery() }
        let finished = timers.filter { $0.ends <= now }
        if !finished.isEmpty {
            withAnimation(Motion.island) { timers.removeAll { $0.ends <= now } }
            for t in finished {
                NSSound(named: "Glass")?.play()
                Haptics.confirm()
                showToast(symbol: "bell.fill", tint: .orange, title: "\(t.label) is done", subtitle: DurationText.words(t.total), duration: 8)
            }
        }
        if timers.isEmpty && !needsClock { ticker?.invalidate(); ticker = nil }
    }

    /// The clock keeps ticking while the island is open (it shows the time) or a meeting is close.
    private var needsClock: Bool {
        expanded || cleaning != nil || (nextEvent.map { $0.start.timeIntervalSinceNow < 900 } ?? false)
    }

    func expandedChanged() {
        if expanded {
            now = Date(); refreshBattery(); startTicker()
            hud = nil
            onOpen()
        } else if page == .camera {
            page = .home   // never leave the camera running behind a closed island
        }
    }

    public func close() { collapse() }

    /// Set by the app: refreshes live values (volume, brightness…) when the island opens.
    var onOpen: () -> Void = {}

    /// Screenshots only: shows the cleaning banner without blocking anything.
    public func previewCleaning(seconds: TimeInterval) {
        cleaning = Cleaning(ends: Date().addingTimeInterval(seconds))
        startTicker()
    }

    // MARK: Jarvis

    /// Shows, updates or hides the assistant. Changing phase morphs the island; live text just updates.
    public func setAssistant(_ state: AssistantState?) {
        if state == nil || assistant == nil || assistant?.phase != state?.phase || assistant?.done != state?.done {
            if state != nil && expanded { collapse() }
            if state != nil { hud = nil }
            withAnimation(Motion.island) { assistant = state }
        } else if assistant != state {
            withAnimation(Motion.content) { assistant = state }
        }
    }

    // MARK: Volume / brightness pop-up

    /// Seconds the pop-up stays after the last change (Settings › Island › Pop-ups).
    public var hudDuration: TimeInterval = 1.6

    public func showHUD(_ kind: HUD.Kind, value: Double, muted: Bool = false) {
        hudWork?.cancel()
        let new = HUD(kind: kind, value: value, muted: muted)
        if hud?.kind == kind {
            // Already showing: only the level moves (the bar glides), the island keeps its shape.
            if hud != new { withAnimation(Motion.content) { hud = new } }
        } else {
            withAnimation(Motion.island) { hud = new }
        }
        let work = DispatchWorkItem { [weak self] in withAnimation(Motion.island) { self?.hud = nil } }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hudDuration, execute: work)
    }

    public func refreshBatteryNow() { refreshBattery() }

    @Published public internal(set) var batteryDetails: BatteryDetails?
    private var lastPowerSample = Date.distantPast
    private let powerQueue = DispatchQueue(label: "ultima.power", qos: .utility)

    /// Health, time left and (every 20 s at most) which apps use the most energy. `top` needs about a second
    /// to measure, so it runs on a background queue and the widget shows "Checking…" until then.
    public func refreshBatteryDetails() {
        refreshBattery()
        guard battery != nil else { batteryDetails = nil; return }
        var d = Self.readBatteryDetails()
        d.topApps = batteryDetails?.topApps
        if d != batteryDetails { batteryDetails = d }
        guard Date().timeIntervalSince(lastPowerSample) > 20 else { return }
        lastPowerSample = Date()
        powerQueue.async { [weak self] in
            let out = Shell.output("/usr/bin/top", ["-l", "2", "-s", "1", "-n", "25", "-o", "power", "-stats", "pid,power,command"]) ?? ""
            let samples = PowerUsage.parseTop(out)
            DispatchQueue.main.async {
                guard let self else { return }
                let me = ProcessInfo.processInfo.processIdentifier
                let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                let names = apps.compactMap(\.localizedName)
                let ranked = PowerUsage.rank(samples.filter { $0.pid != me }) { s in
                    if let app = apps.first(where: { $0.processIdentifier == s.pid }), let name = app.localizedName {
                        return (name: name, iconPath: app.bundleURL?.path)
                    }
                    guard let owner = PowerUsage.owner(of: s.command, among: names) else { return nil }
                    return (name: owner, iconPath: apps.first { $0.localizedName == owner }?.bundleURL?.path)
                }
                self.batteryDetails?.topApps = ranked
            }
        }
    }

    /// Cycle count and capacity from the battery's IORegistry entry; time left and condition from IOKit's power
    /// sources (the same estimate the menu bar shows). No permissions needed.
    static func readBatteryDetails() -> BatteryDetails {
        var d = BatteryDetails()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any] {
                let data = dict["BatteryData"] as? [String: Any]
                d.cycles = dict["CycleCount"] as? Int
                let design = (data?["DesignCapacity"] ?? dict["DesignCapacity"]) as? Int
                let nominal = (data?["NominalChargeCapacity"] ?? dict["NominalChargeCapacity"] ?? dict["AppleRawMaxCapacity"]) as? Int
                d.healthPercent = BatteryMath.healthPercent(design: design, nominal: nominal)
            }
            IOObjectRelease(service)
        }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
                if let m = desc[kIOPSTimeToEmptyKey] as? Int, m > 0 { d.minutesToEmpty = m }
                if let m = desc[kIOPSTimeToFullChargeKey] as? Int, m > 0 { d.minutesToFull = m }
                if let c = desc["BatteryHealthCondition"] as? String, !c.isEmpty { d.condition = c }
            }
        }
        return d
    }

    func refreshBattery() {
        let b = Self.readBattery()
        if b != battery { battery = b }
    }

    /// The internal battery, from IOKit's power-source list (no permissions needed). nil on desktops.
    static func readBattery() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = d[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return BatteryStatus(percent: min(100, current * 100 / maximum),
                                 charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                                 onAC: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }

    // MARK: Toasts

    public func showToast(symbol: String, tint: Color = Palette.accent, title: String, subtitle: String? = nil,
                          actionTitle: String? = nil, duration: TimeInterval = 4, ring: Double? = nil, pulse: Bool = false,
                          action: (() -> Void)? = nil) {
        toastWork?.cancel()
        withAnimation(Motion.island) {
            toast = Toast(symbol: symbol, tint: tint, title: title, subtitle: subtitle, actionTitle: actionTitle, action: action,
                          ring: ring, pulse: pulse)
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.expanded { self.showToastLater(duration) } else { withAnimation(Motion.island) { self.toast = nil } }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + (action != nil ? 4 : 0), execute: work)
    }

    private func showToastLater(_ duration: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.expanded else { self?.showToastLater(duration); return }
            withAnimation(Motion.island) { self.toast = nil }
        }
    }

    /// Fills in a battery ring that arrived after the toast appeared (only if that toast is still showing).
    public func updateToast(_ id: UUID, ring: Double) {
        guard toast?.id == id else { return }
        withAnimation(Motion.content) { toast?.ring = ring }
    }

    public var currentToastID: UUID? { toast?.id }

    public func dismissToast() {
        withAnimation(Motion.island) { toast = nil }
    }

    // MARK: Activities

    public func beginActivity(_ title: String, symbol: String = "gearshape.2.fill", detail: String? = nil) -> UUID {
        let id = UUID()
        withAnimation(Motion.island) { activities.append(Activity(id: id, title: title, detail: detail, progress: nil, symbol: symbol)) }
        return id
    }

    public func updateActivity(_ id: UUID, detail: String?, progress: Double?) {
        guard let i = activities.firstIndex(where: { $0.id == id }) else { return }
        activities[i].detail = detail
        activities[i].progress = progress
    }

    public func endActivity(_ id: UUID) {
        withAnimation(Motion.island) { activities.removeAll { $0.id == id } }
    }

    // MARK: AI answers

    /// Hands an answer over from the command bar. It stays until dismissed.
    public func showAnswer(_ service: AIService) {
        answerSink = service.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
        withAnimation(Motion.island) { answer = service }
    }

    public func dismissAnswer() {
        answerSink = nil
        withAnimation(Motion.island) { answer = nil }
    }

    // MARK: What wins the compact space

    public enum Compact: Equatable {
        case none, answer, timer, music, activity, event
    }

    public var compact: Compact {
        if let a = answer, a.isBusy || a.phase == .done { return .answer }
        if !timers.isEmpty { return .timer }
        if let p = nowPlaying, p.isPlaying { return .music }
        if !activities.isEmpty { return .activity }
        if let e = nextEvent, e.start.timeIntervalSince(now) < 15 * 60, e.end > now { return .event }
        return .none
    }

    public var hasAnything: Bool {
        assistant != nil || answer != nil || !timers.isEmpty || nowPlaying != nil || !activities.isEmpty || nextEvent != nil || toast != nil ||
            hud != nil || cleaning != nil
    }
}

// MARK: - Now playing (Music and Spotify)

/// Listens to the notifications Music and Spotify broadcast on every change, so there's no polling.
/// Artwork and controls use AppleScript, which macOS asks you to allow the first time.
final class NowPlayingSource {
    private weak var model: IslandModel?
    private var observers: [NSObjectProtocol] = []
    private var lastArtworkKey = ""
    private let queue = DispatchQueue(label: "ultima.nowplaying", qos: .utility)

    init(model: IslandModel) {
        self.model = model
    }

    func start() {
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] n in
            self?.handle(n.userInfo, player: .music)
        })
        observers.append(dnc.addObserver(forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] n in
            self?.handle(n.userInfo, player: .spotify)
        })
        // If something is already playing and you've allowed Ultima before, pick it up without asking.
        // Off the main thread: on macOS 27 the permission check itself can wait forever (Ultima once sat
        // frozen at launch for a day inside it, so nothing appeared and clicking the app did nothing).
        for player in [IslandModel.NowPlaying.Player.spotify, .music] where Self.isRunning(player) {
            queue.async { [weak self] in
                guard Self.canAutomate(player, ask: false), let info = Self.currentInfo(player) else { return }
                DispatchQueue.main.async { self?.handle(info, player: player) }
            }
        }
    }

    static func bundleID(_ p: IslandModel.NowPlaying.Player) -> String {
        p == .music ? "com.apple.Music" : "com.spotify.client"
    }

    static func isRunning(_ p: IslandModel.NowPlaying.Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID(p)).isEmpty
    }

    /// Whether Ultima may send Apple Events to the player; with ask = false this never shows a prompt.
    /// It can block for a long time, so never call it on the main thread.
    static func canAutomate(_ p: IslandModel.NowPlaying.Player, ask: Bool) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID(p))
        guard let desc = target.aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) == noErr
    }

    private static func currentInfo(_ p: IslandModel.NowPlaying.Player) -> [AnyHashable: Any]? {
        let app = p.rawValue
        let script = """
        tell application "\(app)"
            if player state is stopped then return "stopped"
            set s to (player state as text)
            return s & "\\n" & (name of current track) & "\\n" & (artist of current track)
        end tell
        """
        var error: NSDictionary?
        guard let out = NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue else { return nil }
        let parts = out.components(separatedBy: "\n")
        guard parts.count >= 3 else { return ["Player State": "Stopped"] }
        return ["Player State": parts[0].capitalized, "Name": parts[1], "Artist": parts[2]]
    }

    private func handle(_ info: [AnyHashable: Any]?, player: IslandModel.NowPlaying.Player) {
        guard let model else { return }
        let state = (info?["Player State"] as? String ?? "Stopped").lowercased()
        let name = info?["Name"] as? String ?? ""
        let artist = info?["Artist"] as? String ?? ""
        if state == "stopped" || name.isEmpty {
            if model.nowPlaying?.player == player { withAnimation(Motion.island) { model.nowPlaying = nil } }
            return
        }
        // Don't let a paused player replace one that's playing.
        if let current = model.nowPlaying, current.player != player, current.isPlaying, state != "playing" { return }
        let key = player.rawValue + name + artist
        let artwork = key == lastArtworkKey ? model.nowPlaying?.artwork : nil
        withAnimation(Motion.island) {
            model.nowPlaying = IslandModel.NowPlaying(player: player, title: name, artist: artist,
                                                      isPlaying: state == "playing", artwork: artwork)
        }
        if key != lastArtworkKey {
            lastArtworkKey = key
            loadArtwork(player: player, key: key)
        }
    }

    private func loadArtwork(player: IslandModel.NowPlaying.Player, key: String) {
        queue.async { [weak self] in
            var image: NSImage?
            if player == .music {
                var error: NSDictionary?
                let desc = NSAppleScript(source: "tell application \"Music\" to get data of artwork 1 of current track")?.executeAndReturnError(&error)
                if let data = desc?.data, !data.isEmpty { image = NSImage(data: data) }
            } else {
                var error: NSDictionary?
                let url = NSAppleScript(source: "tell application \"Spotify\" to get artwork url of current track")?
                    .executeAndReturnError(&error).stringValue
                // Spotify only provides artwork as an image link on its own servers.
                if let url, let u = URL(string: url), u.scheme == "https", let data = try? Data(contentsOf: u) {
                    image = NSImage(data: data)
                }
            }
            guard let image else { return }
            DispatchQueue.main.async {
                guard let self, self.lastArtworkKey == key, let model = self.model, model.nowPlaying != nil else { return }
                model.nowPlaying?.artwork = image
            }
        }
    }

    enum Command: String { case playpause, next = "next track", previous = "previous track" }

    static func send(_ command: Command, to player: IslandModel.NowPlaying.Player) {
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: "tell application \"\(player.rawValue)\" to \(command.rawValue)")?.executeAndReturnError(&error)
        }
    }
}

// MARK: - Calendar

/// Next event today, from the calendars on this Mac. Only runs once you've turned it on and allowed access.
final class CalendarSource {
    private weak var model: IslandModel?
    private let store = EKEventStore()
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init(model: IslandModel) { self.model = model }

    static var authorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        store.requestFullAccessToEvents { granted, _ in DispatchQueue.main.async { done(granted) } }
    }

    func start() {
        guard Self.authorized, timer == nil else { return }
        refresh()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        model?.nextEvent = nil
    }

    private func refresh() {
        let now = Date()
        let end = Calendar.current.date(byAdding: .hour, value: 12, to: now) ?? now
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: end, calendars: nil)
        let next = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .first
        let event = next.map { IslandModel.Event(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate,
                                                 color: $0.calendar?.color, location: $0.location) }
        if model?.nextEvent != event { withAnimation(Motion.island) { model?.nextEvent = event } }
    }
}

// MARK: - Downloads

/// Shows downloads in progress (Safari, Chrome, Firefox and others that use a temporary file) and
/// tells you when they finish. Watches the Downloads folder for changes instead of polling it.
final class DownloadsSource {
    private weak var model: IslandModel?
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var active: [String: UUID] = [:]     // temp path → activity id
    private var poll: Timer?
    private let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    private static let suffixes = [".download", ".crdownload", ".part", ".partial", ".opdownload"]

    init(model: IslandModel) { self.model = model }

    private var wanted = false
    private var opening = false

    func start() {
        wanted = true
        guard source == nil, !opening else { return }
        opening = true
        let path = folder.path
        // open() waits while macOS asks for access to Downloads, so it must never run on the main thread.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fd = open(path, O_EVTONLY)
            DispatchQueue.main.async {
                guard let self else { if fd >= 0 { close(fd) }; return }
                self.opening = false
                guard fd >= 0 else { return }
                guard self.wanted, self.source == nil else { close(fd); return }
                self.attach(fd)
            }
        }
    }

    private func attach(_ fd: Int32) {
        self.fd = fd
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        s.setEventHandler { [weak self] in self?.scan() }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
        scan()
    }

    func stop() {
        wanted = false
        source?.cancel(); source = nil
        poll?.invalidate(); poll = nil
        for id in active.values { model?.endActivity(id) }
        active = [:]
    }

    private func scan() {
        guard let model else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let partial = Set(names.filter { n in Self.suffixes.contains { n.hasSuffix($0) } })
        for name in partial {
            let path = folder.appendingPathComponent(name).path
            let (detail, progress) = Self.describe(path)
            if let id = active[path] {
                model.updateActivity(id, detail: detail, progress: progress)
            } else {
                active[path] = model.beginActivity(Self.finalName(name), symbol: "arrow.down.circle.fill", detail: detail)
            }
        }
        for (path, id) in active where !partial.contains((path as NSString).lastPathComponent) {
            model.endActivity(id)
            active[path] = nil
            let final = folder.appendingPathComponent(Self.finalName((path as NSString).lastPathComponent))
            if FileManager.default.fileExists(atPath: final.path) {
                model.showToast(symbol: "checkmark.circle.fill", tint: .green, title: "Downloaded", subtitle: final.lastPathComponent,
                                actionTitle: "Show") { NSWorkspace.shared.activateFileViewerSelecting([final]) }
            }
        }
        // While something is downloading, refresh sizes every second; otherwise rely on folder events.
        if active.isEmpty {
            poll?.invalidate(); poll = nil
        } else if poll == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.scan() }
            t.tolerance = 0.3
            RunLoop.main.add(t, forMode: .common)
            poll = t
        }
    }

    static func finalName(_ name: String) -> String {
        for s in suffixes where name.hasSuffix(s) { return String(name.dropLast(s.count)) }
        return name
    }

    /// Safari's .download bundle records total and received bytes; other browsers only show the size so far.
    static func describe(_ path: String) -> (String?, Double?) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        fm.fileExists(atPath: path, isDirectory: &isDir)
        if isDir.boolValue {
            if let plist = NSDictionary(contentsOfFile: path + "/Info.plist"),
               let total = plist["DownloadEntryProgressTotalToLoad"] as? Double, total > 0,
               let done = plist["DownloadEntryProgressBytesSoFar"] as? Double {
                return ("\(format(done)) of \(format(total))", min(1, done / total))
            }
            let size = (try? fm.subpathsOfDirectory(atPath: path))?.reduce(0.0) { sum, sub in
                sum + ((try? fm.attributesOfItem(atPath: path + "/" + sub)[.size] as? Double) ?? 0)
            } ?? 0
            return (format(size), nil)
        }
        let size = (try? fm.attributesOfItem(atPath: path)[.size] as? Double) ?? 0
        return (format(size), nil)
    }

    static func format(_ bytes: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Microphone level for Jarvis's logo and waveform (0…1), plus a short history for the bars.
public final class VoiceLevel: ObservableObject {
    @Published public private(set) var level: Double = 0
    @Published public private(set) var history: [Double] = Array(repeating: 0, count: 18)
    public init() {}
    public func push(_ value: Double) {
        let v = min(1, max(0, value))
        level = level * 0.4 + v * 0.6
        history.removeFirst()
        history.append(level)
    }
    public func reset() {
        level = 0
        history = Array(repeating: 0, count: history.count)
    }
}
