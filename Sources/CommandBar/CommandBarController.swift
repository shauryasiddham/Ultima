import AppKit
import SwiftUI
import UltimaCore
import DesignSystem

/// A borderless, non-activating panel: it takes keyboard focus without pulling your
/// current app out of focus, exactly like Spotlight.
final class CommandPanel: NSPanel {
    /// Transparent margin around the card so its soft shadow isn't clipped.
    static let margin: CGFloat = 44
    static let cardWidth: CGFloat = 680
    static let maxHeight: CGFloat = 560

    init() {
        let size = NSSize(width: Self.cardWidth + Self.margin * 2, height: Self.maxHeight + Self.margin * 2)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false               // the SwiftUI card draws its own shadow
        hidesOnDeactivate = false
        animationBehavior = .none
        isMovable = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PanelPresenter: ObservableObject {
    @Published var isVisible = false
    @Published var focusToken = 0
    /// Island style: the bar grows out of the notch. Classic: a floating glass card.
    @Published var island = true
    /// The notch (or, without one, the menu bar strip) the island-style bar grows from.
    @Published var notch = CGSize(width: 190, height: 32)
    /// The island's two colours (Settings › Island › Colors).
    @Published var accent: [Color] = [.purple, .cyan]
}

/// Settings › Command Bar › Style.
public enum CommandBarStyle: String, CaseIterable, Identifiable {
    case classic, island
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public static var current: CommandBarStyle {
        CommandBarStyle(rawValue: UserDefaults.standard.string(forKey: "commandBarStyle") ?? "") ?? .classic
    }
}

public final class CommandBarController: NSObject {
    public let engine: SearchEngine
    let presenter = PanelPresenter()
    private let panel = CommandPanel()
    private let openSettings: () -> Void
    private var keyMonitor: Any?
    private var hideWork: DispatchWorkItem?

    public init(services: CommandBarServices) {
        self.openSettings = services.openSettings
        var settingsHook: () -> Void = {}
        var wrapped = CommandBarServices(usage: services.usage, clipboard: services.clipboard, snippets: services.snippets,
                                         commands: services.commands, ai: services.ai, island: services.island,
                                         openSettings: { settingsHook() })
        wrapped.appCommands = services.appCommands
        engine = SearchEngine(services: wrapped)
        super.init()
        settingsHook = { [weak self] in self?.hide(); self?.openSettings() }

        let root = CommandBarView(engine: engine, presenter: presenter, close: { [weak self] in self?.hide() })
        let host = NSHostingView(rootView: root)
        host.frame = panel.contentRect(forFrameRect: panel.frame)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        NotificationCenter.default.addObserver(self, selector: #selector(panelResignedKey),
                                               name: NSWindow.didResignKeyNotification, object: panel)
    }

    public var isVisible: Bool { presenter.isVisible }

    public func toggle() {
        isVisible ? hide() : show()
    }

    public func show() {
        hideWork?.cancel()
        let island = CommandBarStyle.current == .island
        if !presenter.isVisible { presenter.island = island }
        // Island style sits just above Ultima's island (which is one layer above the menu bar).
        panel.level = island ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3) : .statusBar
        presenter.accent = Self.accentColors()
        position()
        engine.prepareForShow()
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        presenter.focusToken += 1
        withAnimation(Motion.adaptive(presenter.island ? Motion.smooth : .spring(duration: 0.42, bounce: 0.18))) { presenter.isVisible = true }
    }

    public func hide() {
        guard presenter.isVisible else { return }
        removeKeyMonitor()
        engine.didHide()
        let island = presenter.island
        withAnimation(Motion.adaptive(island ? .spring(duration: 0.34, bounce: 0) : .easeIn(duration: 0.16))) { presenter.isVisible = false }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.presenter.isVisible else { return }
            self.panel.orderOut(nil)
        }
        hideWork = work
        // The island style shrinks back into the notch before the panel goes away.
        DispatchQueue.main.asyncAfter(deadline: .now() + (island ? 0.4 : 0.2), execute: work)
    }

    @objc private func panelResignedKey() {
        hide()
    }

    /// Island style: hanging from the notch of the screen with the mouse. Classic: centered, about a fifth
    /// of the way down.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        if presenter.island {
            let top = screen.safeAreaInsets.top
            if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                presenter.notch = CGSize(width: screen.frame.width - left.width - right.width, height: top)
            } else {
                presenter.notch = CGSize(width: 190, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
            }
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height))
            return
        }
        let vf = screen.visibleFrame
        let cardTop = vf.maxY - vf.height * 0.18
        let frame = panel.frame
        let origin = NSPoint(x: vf.midX - frame.width / 2,
                             y: cardTop + CommandPanel.margin - frame.height)
        panel.setFrameOrigin(origin)
    }

    /// The island's colours, read from its saved settings (the command bar doesn't depend on the island module).
    static func accentColors() -> [Color] {
        let d = UserDefaults.standard
        func color(_ key: String, _ fallback: Int) -> Color {
            let v = d.object(forKey: key) as? Int ?? fallback
            return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
        }
        return [color("islandColorStart", 0x7C3AED), color("islandColorEnd", 0x0891B2)]
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private static let digitKeyCodes: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]

    /// Returns true when the key was handled (and shouldn't reach the text field).
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers ?? ""

        switch event.keyCode {
        case 53: // Escape
            if engine.aiActive { engine.leaveAI(cancel: true) }
            else if engine.confirming != nil { engine.cancelConfirmation() }
            else if !engine.query.isEmpty { engine.query = "" } else { hide() }
            return true
        case 125: // Down
            engine.move(flags.contains(.command) ? 1000 : 1); return true
        case 126: // Up
            engine.move(flags.contains(.command) ? -1000 : -1); return true
        case 36, 76: // Return / Enter
            let trigger: SearchItem.Action.Trigger =
                flags.contains(.command) ? .command : flags.contains(.option) ? .option : flags.contains(.shift) ? .shift : .primary
            if engine.aiActive {
                if engine.performAI(trigger) { hide() } else { Haptics.tick() }
            } else if engine.perform(trigger) { hide() } else { Haptics.tick() }
            return true
        case 48: // Tab: Jarvis does what's typed (or the AI answers, if Jarvis is off)
            if engine.askAssistant() { hide() } else { engine.askAI() }
            return true
        default:
            break
        }

        if flags == .control && (chars == "n" || chars == "j") { engine.move(1); return true }
        if flags == .control && (chars == "p" || chars == "k") { engine.move(-1); return true }
        if flags == .command, let idx = Self.digitKeyCodes[event.keyCode] {
            if engine.perform(.primary, at: idx) { hide() }
            return true
        }
        if flags == .command && chars == "," {
            hide(); openSettings(); return true
        }
        return false
    }
}
