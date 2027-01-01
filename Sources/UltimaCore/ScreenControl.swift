import Foundation

// Jarvis using the Mac like a person (clicking and typing in any app), in plain logic: how the screen is
// described to Claude, reading Claude's steps, which steps must ask first, and keyboard shortcuts. No UI here.

/// Something on screen Jarvis can read or click.
public struct ScreenElement: Equatable, Sendable {
    /// nil for plain text, which can be read but not clicked.
    public var id: Int?
    /// "button", "field", "link", "text"…
    public var kind: String
    public var label: String
    public var value: String
    public var enabled: Bool
    public var focused: Bool
    public var selected: Bool

    public init(id: Int?, kind: String, label: String, value: String = "", enabled: Bool = true, focused: Bool = false, selected: Bool = false) {
        self.id = id
        self.kind = kind
        self.label = label
        self.value = value
        self.enabled = enabled
        self.focused = focused
        self.selected = selected
    }

    /// One line for Claude: `[12] button "Send" (off)`.
    public var line: String {
        func clean(_ s: String, _ n: Int) -> String {
            let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return t.count > n ? String(t.prefix(n)) + "…" : t
        }
        guard let id else { return "- " + clean(label, 200) }
        var s = "[\(id)] \(kind) \"\(clean(label, 90))\""
        if !value.isEmpty { s += " = \"\(clean(value, 160))\"" }
        if !enabled { s += " (off)" }
        if focused { s += " (typing here)" }
        if selected { s += " (selected)" }
        return s
    }
}

public enum ScreenText {
    /// The whole screen as text, cut at `limit` characters. Repeated plain text is dropped.
    public static func describe(app: String, window: String, elements: [ScreenElement], limit: Int = 9000) -> String {
        var out = "App: \(app)\nWindow: \(window.isEmpty ? "(none)" : window)\n"
        var seen = Set<String>()
        for e in elements {
            let line = e.line
            if e.id == nil, e.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !seen.insert(line).inserted { continue }
            if out.count + line.count > limit { out += "(more not shown; scroll or search)\n"; break }
            out += line + "\n"
        }
        return out
    }
}

extension ScreenText {
    /// The start of a long text, or only the lines mentioning what's asked about (with the line after each).
    public static func passages(_ lines: [String], about: String?, limit: Int = 8000) -> String {
        var pick = lines
        if let about {
            let words = about.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }
            func hits(_ l: String) -> Int { let t = l.lowercased(); return words.filter { t.contains($0) }.count }
            let scores = lines.map(hits)
            let best = scores.max() ?? 0
            if best > 0 {
                // Lines with the most of the words first, kept in page order.
                let need = max(1, best - 1)
                let keep = Set(scores.indices.filter { scores[$0] >= need }.flatMap { [$0, $0 + 1] })
                pick = lines.indices.filter { keep.contains($0) }.map { lines[$0] }
            } else { pick = ["(nothing mentions that; here's the start)"] + lines }
        }
        var out = ""
        for l in pick {
            let t = l.count > 900 ? String(l.prefix(900)) + "…" : l
            if out.count + t.count > limit { out += "(more not shown)"; break }
            out += t + "\n"
        }
        return out
    }
}

/// One thing to do on screen.
public struct ScreenStep: Equatable, Sendable {
    public var verb: String
    public var args: [String: String]
    public init(_ verb: String, _ args: [String: String] = [:]) { self.verb = verb; self.args = args }
    public subscript(_ key: String) -> String? { args[key].flatMap { $0.isEmpty ? nil : $0 } }
    public var id: Int? { args["id"].flatMap { Int($0) } }
    public func number(_ key: String) -> Double? { args[key].flatMap { Double($0) } }
}

/// Claude's answer each time it's shown the screen.
public struct ScreenReply: Equatable, Sendable {
    public var say: String
    public var steps: [ScreenStep]
    public var done: Bool
    /// Claude wants a picture because the labels aren't enough.
    public var look: Bool

    public static func decode(_ text: String) -> ScreenReply? {
        struct Raw: Decodable { var say: String?; var steps: [[String: AnyJSON]]?; var done: Bool?; var look: Bool? }
        guard let d = AssistantPlan.jsonObjectText(in: text).data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: d),
              raw.say != nil || raw.steps != nil || raw.done != nil || raw.look != nil else { return nil }
        let steps = (raw.steps ?? []).compactMap { dict -> ScreenStep? in
            guard let verb = dict["do"]?.text, !verb.isEmpty else { return nil }
            var args: [String: String] = [:]
            for (k, v) in dict where k != "do" { args[k] = v.text }
            return ScreenStep(verb, args)
        }
        return ScreenReply(say: raw.say ?? "", steps: steps, done: raw.done ?? false, look: raw.look ?? false)
    }
}

/// Where a step is about to happen.
public struct ScreenPlace: Sendable {
    public var app: String
    public var bundleID: String
    public var window: String
    /// The button or field the step touches.
    public var target: String
    public var targetKind: String
    /// What Jarvis last typed here, shown when asking "Send this?".
    public var typed: String
    public init(app: String, bundleID: String, window: String = "", target: String = "", targetKind: String = "", typed: String = "") {
        self.app = app
        self.bundleID = bundleID
        self.window = window
        self.target = target
        self.targetKind = targetKind
        self.typed = typed
    }
}

/// Decides, in code rather than by trusting the AI, what Jarvis may do by itself.
public enum ScreenSafety {
    public enum Verdict: Equatable { case go, ask(String), never(String) }

    /// The user's private folder. Jarvis never opens, reads, moves or types its name.
    public static let protectedFolder = "photos taken"
    public static func isProtected(_ s: String) -> Bool { s.lowercased().contains(protectedFolder) }

    /// Anywhere in a short button label.
    static let risky: Set<String> = [
        "send", "delete", "remove", "erase", "buy", "purchase", "pay", "checkout", "subscribe", "unsubscribe", "submit", "publish",
        "transfer", "donate", "uninstall", "trash", "tweet", "deactivate", "unfriend", "sell",
    ]
    /// Only as the label's first word ("Post", but not "3 posts").
    static let riskyFirst: Set<String> = [
        "post", "order", "book", "reset", "confirm", "accept", "agree", "allow", "install", "empty", "discard", "format", "restart", "shut",
        "place", "logout", "signout", "reserve", "authorize", "authorise", "revoke", "block", "report", "leave", "call", "don't", "overwrite", "replace",
    ]
    static let riskyPhrases = ["log out", "sign out", "don't save", "dont save", "shut down", "turn off", "check out"]
    static let clickable: Set<String> = ["button", "link", "menu item", "item", "tab", "image", "row", "menu", "pop-up", "checkbox"]

    static let messaging = ["com.apple.mobilesms", "com.apple.mail", "whatsapp", "slack", "discord", "telegram", "signal", "messenger", "teams", "outlook", "spark"]
    static let messagingSites = ["whatsapp", "messenger", "discord", "slack", "telegram", "instagram", "gmail", "outlook", "teams", "linkedin", "inbox", "messages", "/ x"]
    static let terminals = ["com.apple.terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "hyper", "com.apple.scripteditor"]

    public static func isTerminal(_ bundleID: String) -> Bool { let b = bundleID.lowercased(); return terminals.contains { b.contains($0) } }
    static func isMessaging(_ p: ScreenPlace) -> Bool {
        let b = p.bundleID.lowercased(), w = p.window.lowercased()
        return messaging.contains { b.contains($0) } || messagingSites.contains { w.contains($0) }
    }

    public static func soundsRisky(_ label: String) -> Bool {
        let l = label.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = l.split { !($0.isLetter || $0 == "'") }.map(String.init)
        guard let first = words.first, words.count <= 8 else { return false }
        return words.contains { risky.contains($0) } || riskyFirst.contains(first) || riskyPhrases.contains { l.contains($0) }
    }

    public static func check(_ step: ScreenStep, at p: ScreenPlace) -> Verdict {
        let everything = [p.window, p.target] + Array(step.args.values)
        if everything.contains(where: isProtected) { return .never("That's your Photos Taken folder, so I'm staying out of it.") }
        let flagged = ["true", "yes", "1"].contains((step["risky"] ?? "").lowercased())

        switch step.verb {
        case "click", "double_click", "right_click", "click_at", "menu":
            let name = step.verb == "menu" ? (step["path"] ?? "").components(separatedBy: ">").last!.trimmingCharacters(in: .whitespaces) : p.target
            // Opening a right-click menu changes nothing by itself.
            if step.verb == "right_click" && !flagged { return .go }
            let pressable = step.verb == "menu" || p.targetKind.isEmpty || clickable.contains(p.targetKind)
            // A row's label is its content ("Send me the file"), so only the AI's own flag counts there.
            let byName = pressable && p.targetKind != "row" && soundsRisky(name)
            guard flagged || byName else { return .go }
            if name.lowercased().hasPrefix("send"), !p.typed.isEmpty { return .ask("Send “\(short(p.typed))” in \(p.app)?") }
            return .ask(name.isEmpty ? "Click here in \(p.app)?" : "Press “\(short(name))” in \(p.app)?")

        case "key":
            guard let chord = KeyChord.parse(step["keys"] ?? "") else { return .go }
            let enter = chord.key == "return" || chord.key == "enter"
            if enter && isTerminal(p.bundleID) { return .ask(p.typed.isEmpty ? "Press Return in \(p.app)?" : "Run “\(short(p.typed))” in \(p.app)?") }
            if enter && isMessaging(p) && !p.typed.isEmpty { return .ask("Send “\(short(p.typed))” in \(p.app)?") }
            if chord.key == "d" && chord.modifiers == ["cmd", "shift"] && p.bundleID.lowercased().contains("com.apple.mail") { return .ask("Send this email?") }
            if chord.key == "delete" && chord.modifiers.contains("cmd") && p.bundleID.lowercased() == "com.apple.finder" { return .ask("Move the selected items to the Trash?") }
            if chord.key == "q" && chord.modifiers == ["cmd", "shift"] { return .ask("Log out now?") }
            return flagged ? .ask("Press \(chord.title) in \(p.app)?") : .go

        case "type":
            if p.targetKind == "password field" { return .never("I don't type passwords. You'll need to fill that one in.") }
            // A new line in a terminal runs the command.
            if isTerminal(p.bundleID), (step["text"] ?? "").contains("\n") { return .ask("Run “\(short(step["text"] ?? ""))” in \(p.app)?") }
            return flagged ? .ask("Type “\(short(step["text"] ?? ""))” in \(p.app)?") : .go

        case "open_url":
            let u = (step["url"] ?? "").lowercased()
            if u.contains("://"), !u.hasPrefix("https://"), !u.hasPrefix("http://") { return .never("I only open web addresses.") }
            return .go
        default:
            return flagged ? .ask("Go ahead with that in \(p.app)?") : .go
        }
    }

    static func short(_ s: String) -> String {
        let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.count > 90 ? String(t.prefix(90)) + "…" : t
    }
}

/// "cmd+shift+n", "return", "down".
public struct KeyChord: Equatable, Sendable {
    public var modifiers: Set<String>
    public var key: String
    public init(modifiers: Set<String>, key: String) { self.modifiers = modifiers; self.key = key }

    static let aliases = ["command": "cmd", "⌘": "cmd", "meta": "cmd", "option": "alt", "opt": "alt", "⌥": "alt", "control": "ctrl", "⌃": "ctrl", "⇧": "shift",
                          "enter": "return", "esc": "escape", "backspace": "delete", "del": "delete", "arrowup": "up", "arrowdown": "down",
                          "arrowleft": "left", "arrowright": "right", "pgup": "pageup", "pgdn": "pagedown", "spacebar": "space"]

    /// Key positions on a US keyboard.
    public static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33,
        "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53, "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    public static func parse(_ raw: String) -> KeyChord? {
        let parts = raw.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+").map { aliases[String($0)] ?? String($0) }
        guard let key = parts.last, codes[key] != nil else { return nil }
        let mods = parts.dropLast()
        guard mods.allSatisfy({ ["cmd", "alt", "ctrl", "shift"].contains($0) }) else { return nil }
        return KeyChord(modifiers: Set(mods), key: key)
    }

    public var code: UInt16 { Self.codes[key] ?? 0 }
    public var title: String {
        let names = [("ctrl", "Control"), ("alt", "Option"), ("shift", "Shift"), ("cmd", "Command")]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [key.capitalized]).joined(separator: "-")
    }
}

/// Rules for the files Jarvis may rename, move, copy or trash.
public enum FileRules {
    /// Why a path is off limits, or nil if it's fine. `home` has no trailing slash.
    public static func problem(_ path: String, home: String, changing: Bool) -> String? {
        let parts = (path as NSString).standardizingPath.split(separator: "/").map(String.init)
        if parts.contains(where: { ScreenSafety.isProtected($0) }) { return "That's your Photos Taken folder, so I'm staying out of it." }
        guard changing else { return nil }
        let p = (path as NSString).standardizingPath
        guard p.hasPrefix(home + "/") || p.hasPrefix("/Volumes/") else { return "I only change files in your home folder or on your drives." }
        if p.hasPrefix("/Volumes/"), parts.count < 3 { return "I won't change a whole drive." }
        if p.hasPrefix(home + "/") {
            let rest = p.dropFirst(home.count + 1).split(separator: "/").map(String.init)
            if rest.first == "Library" { return "That belongs to macOS and your apps, so I'll leave it alone." }
            if rest.contains(where: { $0.hasPrefix(".") }) { return "That's a hidden system file, so I'll leave it alone." }
            if rest.count == 1, ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public", "Applications"].contains(rest[0]) {
                return "I won't move or delete your whole \(rest[0]) folder."
            }
        }
        return nil
    }

    /// A safe new name: no slashes, not hidden, and keeps the old ending if you didn't say one.
    public static func newName(_ raw: String, keepingExtensionOf old: String) -> String? {
        var n = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while n.hasPrefix(".") { n.removeFirst() }
        guard !n.isEmpty, n.count < 200 else { return nil }
        let ext = (old as NSString).pathExtension
        if !ext.isEmpty, (n as NSString).pathExtension.lowercased() != ext.lowercased() { n += "." + ext }
        return n
    }

    /// The best match for a spoken name among file names: exact, then without its ending, then starts with, then contains.
    /// Several equally good matches are all returned, so the caller can ask which.
    public static func matches(_ spoken: String, in names: [String]) -> [String] {
        func plain(_ s: String) -> String { s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") }
        let want = plain(spoken)
        guard !want.isEmpty else { return [] }
        let tests: [(String) -> Bool] = [
            { plain($0) == want },
            { plain(($0 as NSString).deletingPathExtension) == want },
            { plain($0).hasPrefix(want) },
            { plain($0).contains(want) },
        ]
        for t in tests {
            let hit = names.filter(t)
            if !hit.isEmpty { return hit }
        }
        return []
    }
}
