import AppKit
import ApplicationServices
import ScreenCaptureKit
import UltimaCore

/// Jarvis's eyes: lists the buttons, fields and text of the app in front through Accessibility (fast, a few
/// hundredths of a second in most apps), and takes a picture of its window only when that isn't enough.
/// Call from a background queue: other apps answer these questions, and a busy one can be slow.
final class ScreenReader {
    struct Snapshot {
        var app = ""
        var bundleID = ""
        var pid: pid_t = 0
        var window = ""
        var windowFrame: CGRect = .zero
        var elements: [ScreenElement] = []
        var refs: [Int: AXUIElement] = [:]
        var frames: [Int: CGRect] = [:]
        /// Set when the window shows the protected folder; nothing else is read then.
        var offLimits = false

        var text: String { ScreenText.describe(app: app, window: window, elements: elements) }
        var clickableCount: Int { refs.count }
        var focused: ScreenElement? { elements.first { $0.focused && $0.id != nil } }
        func element(_ id: Int) -> ScreenElement? { elements.first { $0.id == id } }
    }

    /// Apps whose buttons had to be switched on (Chrome, Electron), put back afterwards.
    private var woken: [pid_t: Bool] = [:]

    private static let names = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPositionAttribute,
        kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, kAXSelectedAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute,
    ] as [String]

    private struct Info {
        var role = "", subrole = "", title = "", desc = "", value = "", placeholder = "", help = ""
        var frame: CGRect?
        var enabled = true, focused = false, selected = false
        var label: String { [title, desc, placeholder, help].first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? "" }
    }

    // MARK: Reading

    func read() -> Snapshot? {
        guard let app = Self.frontApp() else { return nil }
        var snap = scan(app)
        // Web browsers and web-based apps only describe their buttons once asked to.
        if snap.clickableCount < 14, !snap.windowFrame.isEmpty, !(app.bundleIdentifier ?? "").hasPrefix("com.apple."), woken[app.processIdentifier] == nil {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            let gentle = AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
            if !gentle { AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
            woken[app.processIdentifier] = gentle
            for _ in 0..<5 where snap.clickableCount < 14 {
                Thread.sleep(forTimeInterval: 0.25)
                snap = scan(app)
            }
        }
        return snap
    }

    /// Every line of text in the front window, including what's scrolled out of view.
    func readAll() -> [String]? {
        guard let app = Self.frontApp() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1.0)
        guard let window = Self.element(root, kAXFocusedWindowAttribute) ?? Self.element(root, kAXMainWindowAttribute) else { return nil }
        let document = Self.string(window, kAXDocumentAttribute).removingPercentEncoding ?? ""
        guard !ScreenSafety.isProtected(Self.string(window, kAXTitleAttribute)), !ScreenSafety.isProtected(document) else { return nil }
        var lines: [String] = [], line = ""
        var size = 0
        let deadline = Date().addingTimeInterval(4)
        func flush() {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !ScreenSafety.isProtected(t) { lines.append(t); size += t.count }
            line = ""
        }
        func walk(_ el: AXUIElement, _ depth: Int) {
            guard depth < 70, size < 400_000, Date() < deadline else { return }
            let role = Self.string(el, kAXRoleAttribute)
            switch role {
            case "AXStaticText": line += Self.string(el, kAXValueAttribute)
            case "AXTextArea", "AXTextField":
                guard Self.string(el, kAXSubroleAttribute) != "AXSecureTextField" else { return }
                flush(); line = Self.string(el, kAXValueAttribute); flush()
            case "AXMenuBar", "AXToolbar", "AXImage": return
            default:
                // Links and styled words sit inside a sentence; anything else starts a new line.
                let inline = role == "AXLink"
                if !inline { flush() }
                for c in Self.children(el) { walk(c, depth + 1) }
                if !inline { flush() }
            }
        }
        walk(window, 0)
        flush()
        return lines
    }

    /// Turns the extra descriptions off again (they make some apps animate windows oddly).
    func finish() {
        for (pid, gentle) in woken where !gentle {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        woken = [:]
    }

    static func frontApp() -> NSRunningApplication? {
        let get = { () -> NSRunningApplication? in
            let f = NSWorkspace.shared.frontmostApplication
            return f?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : f
        }
        return Thread.isMainThread ? get() : DispatchQueue.main.sync(execute: get)
    }

    private func scan(_ app: NSRunningApplication) -> Snapshot {
        var s = Snapshot()
        s.app = app.localizedName ?? "App"
        s.bundleID = app.bundleIdentifier ?? ""
        s.pid = app.processIdentifier
        let root = AXUIElementCreateApplication(s.pid)
        AXUIElementSetMessagingTimeout(root, 1.0)
        let window = (Self.element(root, kAXFocusedWindowAttribute) ?? Self.element(root, kAXMainWindowAttribute) ?? Self.list(root, kAXWindowsAttribute).first)
        let deadline = Date().addingTimeInterval(1.6)
        var next = 1

        func add(_ el: AXUIElement, _ kind: String, _ i: Info, label: String) {
            guard !ScreenSafety.isProtected(label), !ScreenSafety.isProtected(i.value) else { return }
            let secure = kind == "password field"
            s.elements.append(ScreenElement(id: next, kind: kind, label: label, value: secure ? (i.value.isEmpty ? "" : "••••") : i.value,
                                            enabled: i.enabled, focused: i.focused, selected: i.selected))
            s.refs[next] = el
            if let f = i.frame { s.frames[next] = f }
            next += 1
        }

        func walk(_ el: AXUIElement, depth: Int, clip: CGRect, quiet: Bool) {
            guard depth < 60, next < 240, s.elements.count < 500, Date() < deadline else { return }
            let i = Self.info(el)
            var clip = clip
            if let f = i.frame, f.width > 0, f.height > 0 {
                guard f.intersects(clip) else { return }
                if i.role == "AXScrollArea" || i.role == "AXWebArea" { clip = clip.intersection(f) }
            }
            var label = i.label
            var quiet = quiet
            switch i.role {
            case "AXButton", "AXLink", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle", "AXMenuItem", "AXIncrementor", "AXColorWell", "AXDockItem":
                if label.isEmpty { label = Self.innerText(el) }
                let kind = ["AXLink": "link", "AXPopUpButton": "pop-up", "AXMenuButton": "pop-up", "AXCheckBox": "checkbox", "AXRadioButton": "tab", "AXMenuItem": "menu item"][i.role] ?? "button"
                if i.role == "AXMenuItem" && label.isEmpty { return }
                var shown = i
                if ["AXButton", "AXLink", "AXMenuItem"].contains(i.role) { shown.value = "" }
                if i.role == "AXCheckBox" || i.role == "AXRadioButton" { shown.value = i.value == "1" ? "on" : "off" }
                if label.isEmpty, let f = i.frame, f.width < 6 || f.height < 6 { return }
                add(el, kind, shown, label: label)
                // An open menu hangs off its item or button.
                for c in Self.children(el) where Self.string(c, kAXRoleAttribute) == "AXMenu" { walk(c, depth: depth + 1, clip: .infinite, quiet: false) }
                return
            case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField":
                add(el, i.subrole == "AXSecureTextField" ? "password field" : "field", i, label: label)
                return
            case "AXSlider":
                add(el, "slider", i, label: label)
                return
            case "AXStaticText", "AXHeading":
                let t = i.value.isEmpty ? (label.isEmpty ? Self.innerText(el) : label) : i.value
                if !quiet, !t.isEmpty, !ScreenSafety.isProtected(t) { s.elements.append(ScreenElement(id: nil, kind: "text", label: t)) }
                if i.role == "AXStaticText" { return }
                quiet = true
            case "AXRow", "AXCell", "AXOutlineRow":
                if i.role != "AXCell" || !quiet {
                    if label.isEmpty { label = Self.innerText(el) }
                    if !label.isEmpty { add(el, "row", i, label: label) }
                    quiet = true
                }
            case "AXImage":
                if !label.isEmpty, !quiet { add(el, "image", i, label: label) }
                return
            case "AXGroup", "AXGenericElement", "AXUnknown":
                // Clickable blocks in web apps and Messages' conversation list.
                if !label.isEmpty, !quiet, Self.canPress(el) { add(el, "item", i, label: label); quiet = true }
            case "AXMenuBar":
                for c in Self.children(el).dropFirst() {
                    var m = Self.info(c)
                    guard !m.title.isEmpty else { continue }
                    m.value = ""
                    add(c, "menu", m, label: m.title)
                    if m.selected { for menu in Self.children(c) { walk(menu, depth: depth + 1, clip: .infinite, quiet: false) } }
                }
                return
            default: break
            }
            var kids: [AXUIElement] = []
            if i.role == "AXTable" || i.role == "AXOutline" || i.role == "AXList" {
                kids = Self.list(el, i.role == "AXList" ? kAXVisibleChildrenAttribute : kAXVisibleRowsAttribute)
            }
            if kids.isEmpty { kids = Self.children(el) }
            for c in kids { walk(c, depth: depth + 1, clip: clip, quiet: quiet) }
        }

        if let window {
            let w = Self.info(window)
            s.window = w.title
            s.windowFrame = w.frame ?? .zero
            let document = Self.string(window, kAXDocumentAttribute).removingPercentEncoding ?? ""
            if ScreenSafety.isProtected(w.title) || ScreenSafety.isProtected(document) { s.offLimits = true; return s }
            let area = s.windowFrame.isEmpty ? CGRect.infinite : s.windowFrame
            for c in Self.children(window) { walk(c, depth: 0, clip: area, quiet: false) }
        }
        // A right-click menu belongs to the app, not the window.
        for c in Self.children(root) where Self.string(c, kAXRoleAttribute) == "AXMenu" { walk(c, depth: 0, clip: .infinite, quiet: false) }
        if let bar = Self.element(root, kAXMenuBarAttribute) { walk(bar, depth: 0, clip: .infinite, quiet: false) }
        return s
    }

    /// What's under a point, for clicks Claude aims with a picture.
    func describe(at p: CGPoint, pid: pid_t) -> (label: String, kind: String) {
        var el: AXUIElement?
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.6)
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &el) == .success, var e = el else { return ("", "") }
        // Text inside a button: climb to the button.
        for _ in 0..<4 {
            let i = Self.info(e)
            if i.subrole == "AXSecureTextField" { return (i.label, "password field") }
            if ["AXTextField", "AXTextArea", "AXComboBox"].contains(i.role) { return (i.label, "field") }
            if ["AXButton", "AXLink", "AXMenuItem", "AXPopUpButton", "AXCheckBox"].contains(i.role) { return (i.label.isEmpty ? Self.innerText(e) : i.label, "button") }
            guard let parent = Self.element(e, kAXParentAttribute) else { break }
            e = parent
        }
        return ("", "")
    }

    // MARK: Menus ("File > New Folder")

    enum MenuResult { case pressed, missing(String) }

    func press(menu path: String, pid: pid_t) -> MenuResult {
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces) }
        let parts = path.components(separatedBy: ">").map(plain).filter { !$0.isEmpty }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 1.5)
        guard parts.count >= 2, let bar = Self.element(root, kAXMenuBarAttribute) else { return .missing("no menu bar") }
        var level = Self.children(bar)
        for (n, part) in parts.enumerated() {
            let items = level.map { ($0, plain(Self.string($0, kAXTitleAttribute))) }
            guard let hit = (items.first { $0.1 == part } ?? items.first { $0.1.hasPrefix(part) })?.0 else {
                return .missing("no “\(part)”. Available: " + items.map(\.1).filter { !$0.isEmpty }.prefix(40).joined(separator: ", "))
            }
            if n == parts.count - 1 {
                guard Self.info(hit).enabled else { return .missing("“\(part)” is greyed out") }
                AXUIElementPerformAction(hit, kAXPressAction as CFString)
                return .pressed
            }
            level = Self.children(hit).flatMap { Self.string($0, kAXRoleAttribute) == "AXMenu" ? Self.children($0) : [$0] }
        }
        return .missing("not found")
    }

    // MARK: Pictures

    static var canTakePictures: Bool { CGPreflightScreenCaptureAccess() }

    /// A JPEG of the front window, at most 1280 points wide, plus how its pixels map back to the screen.
    func picture(of s: Snapshot) -> (jpeg: Data, size: CGSize, frame: CGRect)? {
        guard Self.canTakePictures, !s.offLimits else { return nil }
        let done = DispatchSemaphore(value: 0)
        var result: (Data, CGSize, CGRect)?
        Task.detached {
            defer { done.signal() }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let mine = content.windows.filter { $0.owningApplication?.processID == s.pid && $0.windowLayer == 0 && $0.frame.width > 60 && $0.frame.height > 60 }
            guard let w = mine.first(where: { abs($0.frame.minX - s.windowFrame.minX) < 3 && abs($0.frame.minY - s.windowFrame.minY) < 3 })
                    ?? mine.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
                  !ScreenSafety.isProtected(w.title ?? "") else { return }
            let scale = min(1, 1280 / max(w.frame.width, w.frame.height))
            let config = SCStreamConfiguration()
            config.width = Int(w.frame.width * scale)
            config.height = Int(w.frame.height * scale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config),
                  let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return }
            result = (jpeg, CGSize(width: image.width, height: image.height), w.frame)
        }
        guard done.wait(timeout: .now() + 4) == .success else { return nil }
        return result.map { (jpeg: $0.0, size: $0.1, frame: $0.2) }
    }

    // MARK: Accessibility plumbing

    private static func info(_ el: AXUIElement) -> Info {
        var i = Info()
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success,
              let v = out as? [AnyObject], v.count == names.count else { return i }
        func text(_ n: Int) -> String {
            if let s = v[n] as? String { return s }
            if let s = v[n] as? NSAttributedString { return s.string }
            if let x = v[n] as? NSNumber { return x.stringValue }
            return ""
        }
        func flag(_ n: Int) -> Bool? { (v[n] as? NSNumber)?.boolValue }
        i.role = text(0); i.subrole = text(1); i.title = text(2); i.desc = text(3)
        i.value = String(text(4).prefix(400))
        i.enabled = flag(7) ?? true; i.focused = flag(8) ?? false; i.selected = flag(9) ?? false
        i.placeholder = text(10); i.help = text(11)
        var p = CGPoint.zero, z = CGSize.zero
        if CFGetTypeID(v[5]) == AXValueGetTypeID(), CFGetTypeID(v[6]) == AXValueGetTypeID(),
           AXValueGetValue(v[5] as! AXValue, .cgPoint, &p), AXValueGetValue(v[6] as! AXValue, .cgSize, &z) { i.frame = CGRect(origin: p, size: z) }
        return i
    }

    static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func list(_ el: AXUIElement, _ name: String) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return [] }
        return v as? [AXUIElement] ?? []
    }

    static func children(_ el: AXUIElement) -> [AXUIElement] { list(el, kAXChildrenAttribute) }

    static func string(_ el: AXUIElement, _ name: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return "" }
        return v as? String ?? ""
    }

    static func canPress(_ el: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(el, &names) == .success else { return false }
        return (names as? [String])?.contains(kAXPressAction) ?? false
    }

    private static func innerText(_ el: AXUIElement) -> String {
        var parts: [String] = []
        func go(_ e: AXUIElement, _ depth: Int) {
            guard depth < 7, parts.count < 8 else { return }
            for c in children(e).prefix(20) {
                let i = info(c)
                let t = i.role == "AXStaticText" || i.role == "AXTextField" ? (i.value.isEmpty ? i.label : i.value) : i.label
                if !t.isEmpty { if parts.last != t { parts.append(t) } } else { go(c, depth + 1) }
            }
        }
        go(el, 0)
        return parts.joined(separator: " · ")
    }
}
