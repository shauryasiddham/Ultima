import AppKit
import Carbon.HIToolbox

/// Puts text on the clipboard and (with Accessibility permission) pastes it into the app you were using.
public enum Paster {
    /// Writes plain text only, so pasting never drags in fonts or colors.
    public static func setPlainText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public static var canPaste: Bool { AXIsProcessTrusted() }

    /// Copies, then sends ⌘V to the frontmost app once the command bar has closed.
    /// Without Accessibility it just copies (and asks for the permission once).
    public static func paste(_ text: String) {
        setPlainText(text)
        guard canPaste else {
            Permissions.ensure(.accessibility)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let source = CGEventSource(stateID: .combinedSessionState)
            let v = CGKeyCode(kVK_ANSI_V)
            let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }
}
