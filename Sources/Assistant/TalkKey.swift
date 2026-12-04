import AppKit

/// Hold-to-talk: watches one modifier key (for example Right Option) pressed on its own.
/// Holding it for a moment starts listening; letting go stops. Pressing any other key while it's
/// down cancels, so normal shortcuts like Option-E still work. Needs Accessibility (already granted for
/// the volume keys); it only ever looks at modifier keys and whether another key was pressed, never which.
public final class TalkKey {
    public enum Key: String, CaseIterable, Identifiable {
        case rightOption, rightCommand, rightShift, rightControl, fn, off
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .rightOption: return "Right Option ⌥"
            case .rightCommand: return "Right Command ⌘"
            case .rightShift: return "Right Shift ⇧"
            case .rightControl: return "Right Control ⌃"
            case .fn: return "Fn / Globe 🌐"
            case .off: return "Off (click the island instead)"
            }
        }
        public var short: String {
            switch self {
            case .rightOption: return "Right Option"
            case .rightCommand: return "Right Command"
            case .rightShift: return "Right Shift"
            case .rightControl: return "Right Control"
            case .fn: return "Fn"
            case .off: return ""
            }
        }
        var keyCode: UInt16? {
            switch self {
            case .rightOption: return 61
            case .rightCommand: return 54
            case .rightShift: return 60
            case .rightControl: return 62
            case .fn: return 63
            case .off: return nil
            }
        }
        var flag: NSEvent.ModifierFlags {
            switch self {
            case .rightOption: return .option
            case .rightCommand: return .command
            case .rightShift: return .shift
            case .rightControl: return .control
            case .fn, .off: return .function
            }
        }
    }

    public var key: Key = .rightOption { didSet { reset() } }
    public var onStart: () -> Void = {}
    public var onEnd: () -> Void = {}
    public var onCancel: () -> Void = {}
    /// How long the key is held before listening starts (a quick tap does nothing).
    public var holdDelay: TimeInterval = 0.22

    private var monitors: [Any] = []
    private var down = false
    private var started = false
    private var work: DispatchWorkItem?

    public init() {}

    public var isRunning: Bool { !monitors.isEmpty }

    public func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e) }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e); return e }) { monitors.append(l) }
    }

    public func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        reset()
    }

    private func reset() {
        work?.cancel()
        work = nil
        if started { started = false; onCancel() }
        down = false
    }

    private func handle(_ e: NSEvent) {
        guard let code = key.keyCode else { return }
        if e.type == .keyDown {
            // Another key while holding: it's a shortcut, not talking.
            if down { cancelHold() }
            return
        }
        // flagsChanged
        if e.keyCode == code {
            let isDown = e.modifierFlags.contains(key.flag)
            if isDown && !down {
                down = true
                // Only when this modifier is the only one held.
                let others = e.modifierFlags.intersection([.command, .option, .shift, .control, .function]).subtracting(key.flag)
                guard others.isEmpty || key == .fn else { down = false; return }
                let w = DispatchWorkItem { [weak self] in
                    guard let self, self.down else { return }
                    self.started = true
                    self.onStart()
                }
                work = w
                DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: w)
            } else if !isDown && down {
                down = false
                work?.cancel()
                if started { started = false; onEnd() }
            }
        } else if down {
            cancelHold()   // another modifier joined in
        }
    }

    private func cancelHold() {
        work?.cancel()
        down = false
        if started { started = false; onCancel() }
    }
}
