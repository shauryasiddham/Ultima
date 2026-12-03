import AppKit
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
    static let size = NSSize(width: 700, height: 600)

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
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

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns one island per display, hover expansion, and hiding while an app is full screen.
public final class IslandController {
    public let model: IslandModel
    public let appearance = IslandAppearance()
    public var allDisplays: Bool { didSet { UserDefaults.standard.set(allDisplays, forKey: "islandAllDisplays"); rebuild() } }
    public var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "islandEnabled"); rebuild() } }

    private var panels: [(panel: IslandPanel, screen: NSScreen, geometry: NotchGeometry)] = []
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var hoverWork: DispatchWorkItem?
    private var hiddenForFullScreen = Set<CGDirectDisplayID>()
    /// After a button closes the island, it stays closed until the pointer leaves it.
    private var holdClosed = false

    let nowPlaying: NowPlayingSource
    let calendar: CalendarSource
    let downloads: DownloadsSource

    public init(model: IslandModel = IslandModel()) {
        self.model = model
        allDisplays = UserDefaults.standard.bool(forKey: "islandAllDisplays")
        enabled = UserDefaults.standard.object(forKey: "islandEnabled") as? Bool ?? true
        nowPlaying = NowPlayingSource(model: model)
        calendar = CalendarSource(model: model)
        downloads = DownloadsSource(model: model)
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
            self?.rebuild()
        })
        let wnc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(wnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.checkFullScreen()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.checkFullScreen() }
            })
        }
        // Hover: a cheap rectangle test on mouse movement (no Accessibility needed for mouse events).
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] e in self?.mouseMoved(); return e }) {
            monitors.append(l)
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

    // MARK: Panels

    private func rebuild() {
        for p in panels { p.panel.orderOut(nil) }
        panels = []
        guard enabled else { return }
        let notched = NSScreen.screens.filter { NotchGeometry(screen: $0).hasNotch }
        let screens: [NSScreen]
        if allDisplays { screens = NSScreen.screens }
        else if !notched.isEmpty { screens = notched }
        else { screens = [NSScreen.main ?? NSScreen.screens[0]] }

        for screen in screens {
            let geometry = NotchGeometry(screen: screen)
            let panel = IslandPanel()
            let root = IslandView(model: model, appearance: appearance, geometry: geometry,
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

    private func mouseMoved() {
        let mouse = NSEvent.mouseLocation
        guard let entry = panels.first(where: { NSMouseInRect(mouse, $0.screen.frame, false) }) else { return }
        let frame = entry.screen.frame
        // Fast exit: the island lives in the top band of the screen.
        if mouse.y < frame.maxY - IslandPanel.size.height && !model.expanded { holdClosed = false; return }
        let size = IslandView.size(for: model, appearance: appearance, geometry: entry.geometry)
        let hit = NSRect(x: frame.midX - size.width / 2 - 6, y: frame.maxY - size.height - 6,
                         width: size.width + 12, height: size.height + 6)
        let inside = NSMouseInRect(mouse, hit, false)
        if !inside { holdClosed = false }
        let canExpand = (entry.geometry.hasNotch || model.hasAnything) && !holdClosed
        if inside && !model.expanded && canExpand {
            hoverWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.setExpanded(true) }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)   // brief dwell avoids accidental opens
        } else if !inside && model.expanded {
            hoverWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.setExpanded(false) }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        } else if !inside {
            hoverWork?.cancel()
        }
    }

    private func setExpanded(_ value: Bool) {
        guard model.expanded != value else { return }
        if value { Haptics.tick() }
        withAnimation(Motion.adaptive(Motion.island)) { model.expanded = value }
        model.expandedChanged()
        for p in panels { p.panel.ignoresMouseEvents = !value }
    }

    /// Hides the island on any display where the frontmost app's window fills the whole screen.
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
            if full { entry.panel.orderOut(nil) } else if !entry.panel.isVisible { entry.panel.orderFrontRegardless() }
        }
    }
}
