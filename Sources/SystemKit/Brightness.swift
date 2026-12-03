import AppKit
import CoreGraphics
import Foundation

/// The built-in display's brightness. macOS has no public API for this, so it uses the same
/// DisplayServices calls as Control Center. Unavailable (nil) on Macs without a built-in screen.
public enum DisplayBrightness {
    private typealias GetF = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetF = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getter: GetF? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetF.self) }
    private static let setter: SetF? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetF.self) }

    public static var builtInDisplay: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// 0…1
    public static func get() -> Double? {
        guard let getter, let id = builtInDisplay else { return nil }
        var value: Float = 0
        guard getter(id, &value) == 0 else { return nil }
        return Double(value)
    }

    @discardableResult
    public static func set(_ value: Double) -> Bool {
        guard let setter, let id = builtInDisplay else { return false }
        return setter(id, Float(min(1, max(0, value)))) == 0
    }

    /// True when the pointer's screen is the built-in one (brightness keys then act on it).
    public static var builtInIsActive: Bool {
        guard let id = builtInDisplay else { return false }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let sid = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        return sid == nil || sid == id
    }
}

/// The keyboard backlight, through CoreBrightness's KeyboardBrightnessClient (what Control Center uses).
/// Every call checks that the method exists first, so a future macOS change makes it unavailable, never a crash.
public enum KeyboardBacklight {
    private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return cls.init()
    }()

    private static var keyboardID: UInt64? {
        guard let c = client else { return nil }
        let sel = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard c.responds(to: sel), let ids = c.perform(sel)?.takeRetainedValue() as? [NSNumber] else { return nil }
        // Prefer the built-in keyboard.
        let builtIn = NSSelectorFromString("isKeyboardBuiltIn:")
        if c.responds(to: builtIn) {
            typealias F = @convention(c) (AnyObject, Selector, UInt64) -> Bool
            let f = unsafeBitCast(c.method(for: builtIn), to: F.self)
            if let id = ids.first(where: { f(c, builtIn, $0.uint64Value) }) { return id.uint64Value }
        }
        return ids.first?.uint64Value
    }

    public static var isAvailable: Bool { Self.get() != nil }

    /// 0…1
    public static func get() -> Double? {
        guard let c = client, let id = keyboardID else { return nil }
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        guard c.responds(to: sel) else { return nil }
        typealias F = @convention(c) (AnyObject, Selector, UInt64) -> Float
        let value = unsafeBitCast(c.method(for: sel), to: F.self)(c, sel, id)
        return value.isFinite ? Double(min(1, max(0, value))) : nil
    }

    @discardableResult
    public static func set(_ value: Double) -> Bool {
        guard let c = client, let id = keyboardID else { return false }
        let sel = NSSelectorFromString("setBrightness:forKeyboard:")
        guard c.responds(to: sel) else { return false }
        typealias F = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        return unsafeBitCast(c.method(for: sel), to: F.self)(c, sel, Float(min(1, max(0, value))), id)
    }
}
