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
        position()
        engine.prepareForShow()
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        presenter.focusToken += 1
        withAnimation(Motion.adaptive(Motion.smooth)) { presenter.isVisible = true }
    }

    public func hide() {
        guard presenter.isVisible else { return }
        removeKeyMonitor()
        engine.didHide()
        withAnimation(Motion.adaptive(Motion.fade)) { presenter.isVisible = false }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.presenter.isVisible else { return }
            self.panel.orderOut(nil)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    @objc private func panelResignedKey() {
        hide()
    }

    /// Centered horizontally on the screen with the mouse, about a fifth of the way down.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let cardTop = vf.maxY - vf.height * 0.18
        let frame = panel.frame
        let origin = NSPoint(x: vf.midX - frame.width / 2,
                             y: cardTop + CommandPanel.margin - frame.height)
        panel.setFrameOrigin(origin)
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
