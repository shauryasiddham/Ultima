import AppKit
import CoreGraphics

/// The special keys on Mac keyboards (volume, brightness, keyboard light), as macOS reports them.
public enum MediaKey: Int {
    case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
    case illuminationUp = 21, illuminationDown = 22, illuminationToggle = 23
}

/// Catches the volume and brightness keys so Ultima can show its own animation instead of macOS's.
/// Needs Accessibility. Listens only to "system-defined" events (media keys), never to typing.
/// If Ultima stops responding, macOS turns the tap off by itself and the keys work normally again.
public final class MediaKeyTap {
    /// Return true if Ultima handled the key (macOS then doesn't see it).
    public typealias Handler = (_ key: MediaKey, _ isRepeat: Bool, _ fine: Bool) -> Bool

    private let handler: Handler
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowing = Set<Int>()

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    public var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Returns false when Accessibility hasn't been granted yet.
    @discardableResult
    public func start() -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1) << 14   // NX_SYSDEFINED
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<MediaKeyTap>.fromOpaque(refcon).takeUnretainedValue()
            return me.handle(type, event)
        }, userInfo: refcon) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let data = ns.data1
        let code = (data & 0xFFFF0000) >> 16
        let flags = data & 0xFFFF
        let down = ((flags & 0xFF00) >> 8) == 0xA
        let isRepeat = (flags & 0x1) != 0
        guard let key = MediaKey(rawValue: code) else { return Unmanaged.passUnretained(event) }
        if down {
            let fine = ns.modifierFlags.contains(.option) && ns.modifierFlags.contains(.shift)
            if handler(key, isRepeat, fine) {
                swallowing.insert(code)
                return nil
            }
            swallowing.remove(code)
            return Unmanaged.passUnretained(event)
        }
        // Key up: swallow it too if its key down was ours.
        return swallowing.remove(code) != nil ? nil : Unmanaged.passUnretained(event)
    }
}

/// Cleaning mode: ignores every key (and the media keys) until stopped. The trackpad keeps working,
/// so you can always click Done. The power button and Touch ID can't be blocked by any app.
public final class KeyboardBlocker {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    public init() {}

    public var isActive: Bool { tap != nil }

    /// Returns false when Accessibility hasn't been granted.
    @discardableResult
    public func start() -> Bool {
        if tap != nil { return true }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue) |
                   (CGEventMask(1) << CGEventType.flagsChanged.rawValue) | (CGEventMask(1) << 14)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, refcon in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let refcon {
                let me = Unmanaged<KeyboardBlocker>.fromOpaque(refcon).takeUnretainedValue()
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return nil
        }, userInfo: refcon) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }
}
