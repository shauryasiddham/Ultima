import AppKit
import Combine
import SwiftUI
import DesignSystem

/// Size and position of the camera housing ("notch") on a screen. Screens without one get a
/// virtual notch the height of the menu bar, and the island only appears there when it has something to show.
public struct NotchGeometry: Equatable {
    public var width: CGFloat
    public var height: CGFloat
    public var hasNotch: Bool

    public init(screen: NSScreen) {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            width = screen.frame.width - left.width - right.width
            height = top
            hasNotch = true
        } else {
            width = 0
            height = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            hasNotch = false
        }
    }
}

final class IslandPanel: NSPanel {
    static let size = NSSize(width: 880, height: 720)

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        // One layer above the menu bar. macOS 26's menu bar (MenuBarAgent) shares the status-bar layer and is
        // ordered in front, so in full-screen apps, where it slides down as the pointer reaches the top, it used
        // to cover the island. Menus that open from the menu bar (pop-up layer) still appear above the island.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        animationBehavior = .none
        isMovable = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true   // so hover keeps tracking while the pointer is over the open island
    }

    /// True only while you type to Jarvis. The app you were in stays in front; only the keyboard comes here.
    var typing = false
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { typing }

    override func sendEvent(_ e: NSEvent) {
        if typing, e.type == .keyDown, e.keyCode == 53 { onEscape(); return }
        super.sendEvent(e)
    }

    /// Ultima has no Edit menu, which is what normally makes these shortcuts work in a text box.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if typing, e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command {
            let actions: [String: Selector] = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)),
                                               "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:"))]
            if let a = actions[e.charactersIgnoringModifiers ?? ""], NSApp.sendAction(a, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: e)
    }

    override var canBecomeMain: Bool { false }
}

/// Owns one island per display, hover expansion, and hiding while an app is full screen.
public final class IslandController {
    public let model: IslandModel
    public let appearance = IslandAppearance()
    public let controls = SystemControls()
    public var allDisplays: Bool { didSet { UserDefaults.standard.set(allDisplays, forKey: "islandAllDisplays"); rebuild() } }
    public var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "islandEnabled"); rebuild() } }
    /// Keep the island in full-screen apps (their own Spaces). On a notched screen it sits in the black strip
    /// macOS leaves around the camera, so it covers nothing. Screens without a notch still hide it there.
    public var showOverFullScreen: Bool {
        get { UserDefaults.standard.object(forKey: "islandOverFullScreen") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "islandOverFullScreen"); checkFullScreen() }
    }

    private var panels: [(panel: IslandPanel, screen: NSScreen, geometry: NotchGeometry)] = []
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var hoverWork: DispatchWorkItem?
    /// The open island's hover area just before a page switch (see init), and the latest one.
    private var stickyArea: NSRect?
    private var lastHitArea: NSRect?
    private var hiddenForFullScreen = Set<CGDirectDisplayID>()
    /// The screens the islands were built for (see `screensChanged`).
    private var builtFor: [String] = []
    private var redrawWork: DispatchWorkItem?
    /// After a button closes the island, it stays closed until the pointer leaves it.
    private var holdClosed = false
    /// Opened from the command bar: stays open until the pointer visits and leaves it, you click elsewhere, or 10 s pass.
    private var pinned = false
    private var pinWork: DispatchWorkItem?

    let nowPlaying: NowPlayingSource
    let calendar: CalendarSource
    let downloads: DownloadsSource
    let devices: DeviceSource
    private var cancellables = Set<AnyCancellable>()

    public init(model: IslandModel = IslandModel()) {
        self.model = model
        allDisplays = UserDefaults.standard.bool(forKey: "islandAllDisplays")
        enabled = UserDefaults.standard.object(forKey: "islandEnabled") as? Bool ?? true
        nowPlaying = NowPlayingSource(model: model)
        calendar = CalendarSource(model: model)
        downloads = DownloadsSource(model: model)
        devices = DeviceSource(model: model)
        controls.model = model
        model.onOpen = { [weak controls] in controls?.refresh() }
        // Cleaning mode's Done button, Jarvis's "Do it" and its text box need clicks while the island is closed.
        Publishers.CombineLatest(model.$cleaning.map { $0 != nil }, model.$assistant.map { $0?.phase == .confirm || $0?.phase == .typing })
            .map { $0 || $1 }.removeDuplicates().sink { [weak self] clickable in
                guard let self else { return }
                for p in self.panels { p.panel.ignoresMouseEvents = !(clickable || self.model.expanded) }
            }.store(in: &cancellables)
        // On the next turn, so the text box exists by the time the keyboard arrives.
        model.$assistant.map { $0?.phase == .typing }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.setTyping(on) }.store(in: &cancellables)
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let p = n.object as? IslandPanel, p.typing else { return }
            self.model.assistantCloseTyping()   // you clicked somewhere else
        })
        appearance.$hudDuration.sink { [weak model] in model?.hudDuration = $0 }.store(in: &cancellables)
        // Switching pages resizes the island, which can slide the tab bar out from under the pointer.
        // Keep the area it had before the switch until the pointer really leaves.
        model.$page.removeDuplicates().dropFirst().sink { [weak self] _ in
            guard let self, self.model.expanded else { return }
            self.stickyArea = self.lastHitArea
        }.store(in: &cancellables)
        model.collapse = { [weak self] in
            self?.holdClosed = true
            self?.setExpanded(false)
        }
    }

    public func start() {
        rebuild()
        nowPlaying.start()
        if showCalendar { calendar.start() }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        })
        let wnc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(wnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                self?.checkFullScreen()
                if n.name == NSWorkspace.activeSpaceDidChangeNotification { self?.redrawSoon() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.checkFullScreen() }
            })
        }
        // While a Space slides in (entering or leaving full screen), macOS briefly hides the island window, and
        // animations that run then can get stuck: a volume pop-up kept its icon but lost its bar and percentage.
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let w = n.object as? IslandPanel, self.panels.contains(where: { $0.panel === w }),
                  w.occlusionState.contains(.visible) else { return }
            self.redrawSoon()
        })
        // Hover: a cheap rectangle test on mouse movement (no Accessibility needed for mouse events).
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] e in self?.mouseMoved(); return e }) {
            monitors.append(l)
        }
        if let c = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown], handler: { [weak self] _ in
            guard let self, self.pinned else { return }
            self.pinned = false
            self.setExpanded(false)
        }) {
            monitors.append(c)
        }
    }

    // MARK: Settings-backed sources

    public var showCalendar: Bool {
        get { UserDefaults.standard.bool(forKey: "islandCalendar") }
        set {
            UserDefaults.standard.set(newValue, forKey: "islandCalendar")
            if newValue {
                calendar.requestAccess { [weak self] granted in
                    if granted { self?.calendar.start() } else { UserDefaults.standard.set(false, forKey: "islandCalendar") }
                }
            } else {
                calendar.stop()
            }
        }
    }

    public var calendarAuthorized: Bool { CalendarSource.authorized }

    public var showDownloads: Bool {
        get { UserDefaults.standard.object(forKey: "islandDownloads") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "islandDownloads")
            newValue ? downloads.start() : downloads.stop()
        }
    }

    /// Downloads are watched only after onboarding, so the folder-access prompt never appears out of nowhere.
    public func startDownloadsIfEnabled() {
        if showDownloads { downloads.start() }
    }

    /// Device, charger and drive alerts (Settings › Controls). Started after onboarding, like downloads.
    public func updateDeviceAlerts() {
        controls.deviceAlerts ? devices.start() : devices.stop()
    }

    /// Settings previews.
    public func previewDeviceAlert() { devices.preview() }

    /// Settings preview: opens the island for a moment, then closes it, to show the open animation.
    public func previewOpen() {
        open()
        pinWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pinned = false
            self.setExpanded(false)
        }
        pinWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    public func previewHUD() {
        controls.refresh()
        model.showHUD(.volume, value: controls.muted ? 0 : controls.volume, muted: controls.muted)
    }

    // MARK: Panels

    /// macOS reports a screen change every time an app enters or leaves full screen, even though nothing changed.
    /// Rebuilding then threw away the island mid-animation (a volume pop-up lost its numbers and flickered),
    /// so only rebuild when a display, its size or its notch really changed.
    private func screensChanged() {
        if Self.screenLayout() == builtFor {
            checkFullScreen()
            redrawSoon()
        } else {
            rebuild()
        }
    }

    /// Draws the closed island's content again, now and once the switch has settled, without animating.
    private func redrawSoon() {
        redrawWork?.cancel()
        redraw()
        let work = DispatchWorkItem { [weak self] in self?.redraw() }
        redrawWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func redraw() {
        guard !model.expanded else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { model.redrawToken &+= 1 }
    }

    static func screenLayout() -> [String] {
        NSScreen.screens.map { s in
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0
            let g = NotchGeometry(screen: s)
            return "\(id) \(s.frame) \(g.width)x\(g.height) \(g.hasNotch)"
        }
    }

    /// Test launches: identifies the island windows, to check they survive a full-screen switch.
    public var panelNumbers: [Int] { panels.map { $0.panel.windowNumber } }

    private func rebuild() {
        for p in panels { p.panel.orderOut(nil) }
        panels = []
        builtFor = Self.screenLayout()
        guard enabled else { return }
        let notched = NSScreen.screens.filter { NotchGeometry(screen: $0).hasNotch }
        let screens: [NSScreen]
        if allDisplays { screens = NSScreen.screens }
        else if !notched.isEmpty { screens = notched }
        else { screens = [NSScreen.main ?? NSScreen.screens[0]] }

        for screen in screens {
            let geometry = NotchGeometry(screen: screen)
            let panel = IslandPanel()
            let root = IslandView(model: model, appearance: appearance, controls: controls, notch: geometry,
                                  control: { NowPlayingSource.send($0, to: $1) })
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(origin: .zero, size: IslandPanel.size)
            panel.contentView = host
            let frame = screen.frame
            panel.setFrameOrigin(NSPoint(x: frame.midX - IslandPanel.size.width / 2, y: frame.maxY - IslandPanel.size.height))
            panel.orderFrontRegardless()
            panels.append((panel, screen, geometry))
        }
        checkFullScreen()
    }

    /// Opens the island without hovering (from the command bar).
    public func open() {
        guard !panels.isEmpty else { return }
        hoverWork?.cancel()
        holdClosed = false
        pinned = true
        setExpanded(true)
        pinWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pinned else { return }
            self.pinned = false
            self.setExpanded(false)
        }
        pinWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    private func mouseMoved() {
        let mouse = NSEvent.mouseLocation
        guard let entry = panels.first(where: { NSMouseInRect(mouse, $0.screen.frame, false) }) else { return }
        let frame = entry.screen.frame
        // Fast exit: the island lives in the top band of the screen.
        if mouse.y < frame.maxY - IslandPanel.size.height && !model.expanded { holdClosed = false; return }
        if pinned && mouse.y < frame.maxY - IslandPanel.size.height { return }
        let size = IslandView.size(for: model, appearance: appearance, geometry: entry.geometry)
        // The open island also owns the tab bar floating under it.
        let extra = model.expanded && appearance.hasTabs ? IslandView.Layout.tabGap + IslandView.Layout.tabBar + 6 : 0
        // Open, the pointer may stray `hoverReach` points before it counts as leaving; closed, only the notch counts.
        let reach = model.expanded ? max(6, CGFloat(appearance.hoverReach)) : 6
        var hit = NSRect(x: frame.midX - size.width / 2 - reach, y: frame.maxY - size.height - extra - reach,
                         width: size.width + reach * 2, height: size.height + extra + reach)
        if model.expanded { lastHitArea = hit } else { stickyArea = nil }
        if let sticky = stickyArea { hit = hit.union(sticky) }
        let inside = NSMouseInRect(mouse, hit, false)
        if !inside { stickyArea = nil }
        if pinned {
            guard inside else { return }   // stay open until the pointer arrives
            pinned = false
            pinWork?.cancel()
        }
        if !inside { holdClosed = false }
        let canExpand = (entry.geometry.hasNotch || model.hasAnything) && !holdClosed && model.cleaning == nil
            && (model.assistant == nil || model.assistant?.phase == .answer)
        if inside && !model.expanded && canExpand {
            hoverWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.setExpanded(true) }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + appearance.openDelay, execute: work)   // a brief dwell avoids accidental opens
        } else if !inside && model.expanded {
            hoverWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.setExpanded(false) }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + appearance.closeDelay, execute: work)
        } else if !inside {
            hoverWork?.cancel()
        }
    }

    /// Brings the keyboard to the island on the display with the pointer, or hands it back to the app you were in.
    private func setTyping(_ on: Bool) {
        if on {
            guard model.assistant?.phase == .typing else { return }
            let mouse = NSEvent.mouseLocation
            guard let p = (panels.first { NSMouseInRect(mouse, $0.screen.frame, false) } ?? panels.first)?.panel else { return }
            p.onEscape = { [weak self] in self?.model.assistantCloseTyping() }
            p.typing = true
            p.makeKey()
        } else {
            for p in panels.map(\.panel) where p.typing {
                p.typing = false
                guard p.isKeyWindow else { continue }
                // Only leaving the screen gives the keyboard back; it returns in the same moment, unseen.
                p.orderOut(nil)
                p.orderFrontRegardless()
            }
        }
    }

    /// Test launches: who has the keyboard, and typing into the box without touching any other app.
    public var typingState: String {
        let p = panels.first { $0.panel.typing }?.panel
        return "typing=\(p != nil) key=\(p?.isKeyWindow ?? false) box=\(p?.firstResponder is NSTextView) visible=\(panels.allSatisfy { $0.panel.isVisible }) " +
            "ultimaActive=\(NSApp.isActive) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")"
    }
    public func testType(_ text: String, enter: Bool) {
        guard let box = panels.first(where: { $0.panel.typing })?.panel.firstResponder as? NSTextView else { return }
        if !text.isEmpty { box.insertText(text, replacementRange: box.selectedRange()) }
        if enter { box.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    }

    private func setExpanded(_ value: Bool) {
        guard model.expanded != value else { return }
        if value { Haptics.tick() }
        withAnimation(Motion.adaptive(Motion.island)) { model.expanded = value }
        let clickable = model.cleaning != nil || model.assistant?.phase == .confirm || model.assistant?.phase == .typing
        for p in panels { p.panel.ignoresMouseEvents = !(value || clickable) }
    }

    /// Hides the island on any display where the frontmost app's window fills the whole screen
    /// (unless it's allowed over full-screen apps and the display has a notch).
    /// Test launches: one line per island describing whether it's really on screen.
    public func debugState() -> String {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        return panels.map { p in
            let n = p.panel.windowNumber
            let onScreen = list.contains { ($0[kCGWindowNumber as String] as? Int) == n }
            // Windows listed before ours (front to back) that cover the top of the screen.
            let idx = list.firstIndex { ($0[kCGWindowNumber as String] as? Int) == n } ?? list.count
            let above = list.prefix(idx).compactMap { w -> String? in
                guard let b = w[kCGWindowBounds as String] as? [String: CGFloat], (b["Y"] ?? 99) < 5, (b["Height"] ?? 0) > 5,
                      (b["Width"] ?? 0) > 200 else { return nil }
                return "\(w[kCGWindowOwnerName as String] ?? "?")/\(w[kCGWindowLayer as String] ?? "?")"
            }
            return "visible=\(p.panel.isVisible) activeSpace=\(p.panel.isOnActiveSpace) occluded=\(!p.panel.occlusionState.contains(.visible)) " +
                   "cgOnScreen=\(onScreen) level=\(p.panel.level.rawValue) notch=\(p.geometry.hasNotch) above=\(above)"
        }.joined(separator: " | ")
    }

    private func checkFullScreen() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        let appWindows = list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
        for entry in panels {
            // CG window bounds use a top-left origin on the primary display.
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let f = entry.screen.frame
            let cgFrame = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
            let full = appWindows.contains { w in
                guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
                let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
                return abs(r.minX - cgFrame.minX) < 1 && abs(r.minY - cgFrame.minY) < 1 &&
                       abs(r.width - cgFrame.width) < 1 && abs(r.height - cgFrame.height) < 1
            }
            let hide = full && !(showOverFullScreen && entry.geometry.hasNotch)
            if hide { entry.panel.orderOut(nil) } else if !entry.panel.isVisible { entry.panel.orderFrontRegardless() }
        }
    }
}
