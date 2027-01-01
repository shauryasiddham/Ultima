import AppKit
import ApplicationServices
import UltimaCore

/// Jarvis's hands: presses buttons, clicks, types and scrolls. Everything it sends is tagged, so pressing Esc
/// yourself to stop it can be told apart from Jarvis pressing Esc.
enum ScreenHands {
    static let tag: Int64 = 0x4A525653   // "JRVS"
    private static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .hidSystemState)
        s?.userData = tag
        return s
    }()

    static func isOurs(_ e: NSEvent) -> Bool { e.cgEvent?.getIntegerValueField(.eventSourceUserData) == tag }

    private static func post(_ e: CGEvent?) {
        e?.setIntegerValueField(.eventSourceUserData, value: tag)
        e?.post(tap: .cghidEventTap)
    }

    /// Presses a button the way VoiceOver does: no pointer needed. False if the app doesn't support it.
    static func press(_ el: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(el, 1.5)
        guard ScreenReader.canPress(el) else { return false }
        let r = AXUIElementPerformAction(el, kAXPressAction as CFString)
        // A button that opens a dialog often doesn't answer until the dialog closes; it was still pressed.
        return r == .success || r == .cannotComplete
    }

    static func focus(_ el: AXUIElement) { AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
    static func scrollIntoView(_ el: AXUIElement) { AXUIElementPerformAction(el, "AXScrollToVisible" as CFString) }

    static func click(_ p: CGPoint, count: Int = 1, right: Bool = false) {
        let before = CGEvent(source: nil)?.location
        let (down, up, button): (CGEventType, CGEventType, CGMouseButton) = right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: button))
        Thread.sleep(forTimeInterval: 0.03)
        for n in 1...max(1, count) {
            for type in [down, up] {
                let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                post(e)
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        // Give the pointer back, except after a right-click, where the menu follows it.
        if !right, let before {
            Thread.sleep(forTimeInterval: 0.05)
            post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: before, mouseButton: .left))
        }
    }

    static func scroll(at p: CGPoint, direction: String, amount: Int) {
        let before = CGEvent(source: nil)?.location
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
        let step: Int32 = 90
        let (dy, dx): (Int32, Int32) = ["up": (step, 0), "left": (0, step), "right": (0, -step)][direction] ?? (-step, 0)
        for _ in 0..<max(1, min(40, amount)) {
            post(CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
            Thread.sleep(forTimeInterval: 0.012)
        }
        if let before { post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: before, mouseButton: .left)) }
    }

    static func press(_ k: KeyChord) {
        var flags: CGEventFlags = []
        if k.modifiers.contains("cmd") { flags.insert(.maskCommand) }
        if k.modifiers.contains("shift") { flags.insert(.maskShift) }
        if k.modifiers.contains("alt") { flags.insert(.maskAlternate) }
        if k.modifiers.contains("ctrl") { flags.insert(.maskControl) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: k.code, keyDown: down)
            e?.flags = flags
            post(e)
            Thread.sleep(forTimeInterval: 0.015)
        }
    }

    /// Types text in any language. New lines become Shift-Return, which starts a new line in chat boxes
    /// instead of sending the message.
    static func type(_ text: String, stop: () -> Bool) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (n, line) in lines.enumerated() {
            if n > 0 { press(KeyChord(modifiers: ["shift"], key: "return")) }
            var chunk: [UInt16] = []
            func flush() {
                guard !chunk.isEmpty else { return }
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                    post(e)
                }
                chunk = []
                Thread.sleep(forTimeInterval: 0.012)
            }
            for c in line {
                if stop() { return }
                let units = Array(String(c).utf16)
                if chunk.count + units.count > 18 { flush() }
                chunk += units
            }
            flush()
        }
    }
}
