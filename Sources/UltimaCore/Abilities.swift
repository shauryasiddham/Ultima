import Foundation

// Plain logic behind Jarvis's bigger abilities: which apps you prefer, reminders and routines, and changing
// text and Word files without disturbing the rest of them. No UI here.

// MARK: - Your apps

/// The app you want for a kind of job ("notes" → Folio), so "open my notes" and "make a note" go to the right one.
public struct MyApps: Equatable, Sendable {
    public struct Kind: Identifiable, Sendable {
        public let id: String
        public let title: String
        /// Other ways to say it. The first Apple app with that job counts as the plain word, not as a choice.
        public let words: [String]
    }

    public static let kinds: [Kind] = [
        Kind(id: "browser", title: "Web browser", words: ["browser", "web browser", "internet", "the web", "web", "browsing", "websites"]),
        Kind(id: "notes", title: "Notes", words: ["notes", "note", "note taking", "note-taking", "taking notes", "notes app", "writing notes"]),
        Kind(id: "email", title: "Email", words: ["email", "emails", "e-mail", "mail", "email app"]),
        Kind(id: "calendar", title: "Calendar", words: ["calendar", "my calendar", "events", "schedule"]),
        Kind(id: "music", title: "Music", words: ["music", "songs", "playing music", "music app"]),
        Kind(id: "messages", title: "Messages", words: ["messages", "texting", "texts", "messaging", "chat"]),
        Kind(id: "tasks", title: "To-dos", words: ["tasks", "to-dos", "todos", "to do", "to-do", "to-do list", "todo list"]),
        Kind(id: "writing", title: "Documents", words: ["writing", "documents", "docs", "essays", "word processing"]),
        Kind(id: "maps", title: "Maps", words: ["maps", "directions", "navigation"]),
        Kind(id: "photos", title: "Photo editing", words: ["photo editing", "editing photos", "photos", "images"]),
        Kind(id: "video", title: "Video", words: ["video", "videos", "movies"]),
        Kind(id: "code", title: "Coding", words: ["code", "coding", "programming"]),
    ]

    public var chosen: [String: String]
    public init(_ chosen: [String: String] = [:]) { self.chosen = chosen.filter { !$0.value.isEmpty } }

    public static func kind(_ spoken: String) -> Kind? {
        var s = spoken.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        for p in ["my ", "the ", "default "] where s.hasPrefix(p) { s.removeFirst(p.count) }
        return kinds.first { $0.id == s || $0.words.contains(s) } ?? (s.hasSuffix(" app") ? kind(String(s.dropLast(4))) : nil)
    }

    /// The real app behind a name: "notes" and "my browser" become your choice. "Apple Notes" always means Apple's.
    public func resolve(_ name: String) -> String {
        let s = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("apple "), s != "apple music" { return String(name.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(6)) }
        guard let k = Self.kind(s), let app = chosen[k.id] else { return name }
        return app
    }

    /// For Claude: what to use for what.
    public var prompt: String {
        Self.kinds.compactMap { k in chosen[k.id].map { "- \(k.title): \($0)" } }.joined(separator: "\n")
    }
}

// MARK: - Reminders and routines

/// When something happens: once, or again and again.
public struct Schedule: Codable, Equatable, Sendable {
    /// The first (or only) time.
    public var at: Date
    /// "", "day", "weekday", "week", "month", "hour", "30 minutes", "2 hours", "3 days", or days: "monday, thursday".
    public var every: String
    public init(at: Date, every: String = "") { self.at = at; self.every = every.lowercased().trimmingCharacters(in: .whitespaces) }

    static let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// Reads Claude's "2027-01-04 15:00" and `every`. nil if it makes no sense.
    public init?(at text: String?, every: String?, now: Date = Date(), calendar: Calendar = .current) {
        var e = (every ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["every ", "each "] where e.hasPrefix(p) { e.removeFirst(p.count) }
        e = ["daily": "day", "weekdays": "weekday", "weekly": "week", "hourly": "hour", "monthly": "month", "none": "", "once": "", "never": "", "weekend": "saturday, sunday", "weekends": "saturday, sunday"][e] ?? e
        var first: Date?
        if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            for p in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
                f.dateFormat = p
                if let d = f.date(from: t) { first = p == "yyyy-MM-dd" ? calendar.date(bySettingHour: 9, minute: 0, second: 0, of: d) : d; break }
            }
            if first == nil {
                f.dateFormat = "HH:mm"
                if let d = f.date(from: t) {
                    let c = calendar.dateComponents([.hour, .minute], from: d)
                    first = calendar.nextDate(after: now, matching: c, matchingPolicy: .nextTime)
                }
            }
            if first == nil { return nil }
        }
        let s = Schedule(at: first ?? now, every: e)
        guard e.isEmpty || s.step(after: now, calendar) != nil else { return nil }
        if e.isEmpty { guard let first, first > now.addingTimeInterval(-60) else { return nil } }
        self = s
        // "Every weekday at 8", said on a Saturday, starts on Monday.
        if !e.isEmpty, let n = next(after: now.addingTimeInterval(first == nil ? 0 : -1), calendar: calendar) { at = n }
    }

    /// The next time after `date`, or nil if it's over.
    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        if every.isEmpty { return at > date ? at : nil }
        if at > date, fits(at, calendar) { return at }
        return step(after: max(date, at), calendar)
    }

    private var weekdays: Set<Int>? {
        if every == "weekday" { return [2, 3, 4, 5, 6] }
        let parts = every.replacingOccurrences(of: " and ", with: ",").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let n = parts.compactMap { p in Self.days.firstIndex { $0 == p || $0 + "s" == p || (p.count == 3 && $0.hasPrefix(p)) } }
        return !parts.isEmpty && n.count == parts.count ? Set(n.map { $0 + 1 }) : nil
    }

    private func fits(_ d: Date, _ c: Calendar) -> Bool { weekdays.map { $0.contains(c.component(.weekday, from: d)) } ?? true }

    private func step(after date: Date, _ c: Calendar) -> Date? {
        let time = c.dateComponents([.hour, .minute, .second], from: at)
        if let w = weekdays {
            return w.compactMap { day -> Date? in
                var t = time
                t.weekday = day
                return c.nextDate(after: date, matching: t, matchingPolicy: .nextTime)
            }.min()
        }
        switch every {
        case "day": return c.nextDate(after: date, matching: time, matchingPolicy: .nextTime)
        case "week":
            var t = time
            t.weekday = c.component(.weekday, from: at)
            return c.nextDate(after: date, matching: t, matchingPolicy: .nextTime)
        case "month", "year":
            var n = 1
            while n < 1200, let d = c.date(byAdding: every == "month" ? .month : .year, value: n, to: at) { if d > date { return d }; n += 1 }
            return nil
        default:
            let parts = every.split(separator: " ").map(String.init)
            let n = parts.count == 2 ? Double(parts[0]) ?? 0 : 1
            guard let unit = parts.last, n > 0 else { return nil }
            let secs: Double = unit.hasPrefix("min") ? 60 : unit.hasPrefix("hour") ? 3600 : unit.hasPrefix("day") ? 86400 : unit.hasPrefix("week") ? 604800 : 0
            guard secs > 0, n * secs >= 60 else { return nil }
            let gap = n * secs, passed = date.timeIntervalSince(at)
            return at.addingTimeInterval((max(0, (passed / gap).rounded(.down)) + 1) * gap)
        }
    }

    /// "today at 3:00 PM", "every weekday at 8:00 AM".
    public func spoken(now: Date = Date(), calendar: Calendar = .current) -> String {
        let t = DateFormatter()
        t.calendar = calendar
        t.timeZone = calendar.timeZone
        t.dateStyle = .none
        t.timeStyle = .short
        let time = t.string(from: at)
        if !every.isEmpty {
            if every.contains("min") || every.contains("hour") { return "every \(every)" }
            let day = every == "week" ? Self.days[calendar.component(.weekday, from: at) - 1].capitalized : weekdays != nil && every != "weekday" ? every.capitalized : every
            return "every \(day) at \(time)"
        }
        if calendar.isDate(at, inSameDayAs: now) { return "today at \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(at, inSameDayAs: tomorrow) { return "tomorrow at \(time)" }
        t.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        return "\(t.string(from: at)) at \(time)"
    }
}

/// Something to remind you of, or a job for Jarvis to do by himself.
public struct Reminder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    public var schedule: Schedule
    /// True: Jarvis carries out `text` as a request. False: he just tells you.
    public var isRoutine: Bool
    public var next: Date?
    public var paused: Bool

    public init(text: String, schedule: Schedule, isRoutine: Bool = false) {
        id = UUID()
        self.text = text
        self.schedule = schedule
        self.isRoutine = isRoutine
        next = schedule.at
        paused = false
    }

    /// Takes everything that's due out of the list (repeating ones move on to their next time) and returns it.
    /// Times missed while the Mac was off count once, not once per miss. Routines missed by over 6 hours are skipped.
    public static func takeDue(_ list: inout [Reminder], now: Date, calendar: Calendar = .current) -> [Reminder] {
        var due: [Reminder] = []
        for i in list.indices {
            guard !list[i].paused, let n = list[i].next, n <= now else { continue }
            if !(list[i].isRoutine && now.timeIntervalSince(n) > 6 * 3600) { due.append(list[i]) }
            list[i].next = list[i].schedule.next(after: now, calendar: calendar)
        }
        list.removeAll { $0.next == nil }
        return due
    }
}

// MARK: - Changing text

/// One change: find this text, put that in its place. An empty `find` adds to the end.
public struct TextEdit: Equatable, Sendable {
    public var find: String
    public var replace: String
    public var all: Bool
    public init(_ find: String, _ replace: String, all: Bool = false) { self.find = find; self.replace = replace; self.all = all }

    /// Reads Claude's {"say":…,"edits":[{"find","replace","all"}]}.
    public static func decode(_ text: String) -> (say: String, edits: [TextEdit])? {
        struct Raw: Decodable { struct E: Decodable { var find: String?; var replace: String?; var all: Bool? }; var say: String?; var edits: [E]? }
        guard let d = AssistantPlan.jsonObjectText(in: text).data(using: .utf8), let r = try? JSONDecoder().decode(Raw.self, from: d), r.say != nil || r.edits != nil else { return nil }
        return (r.say ?? "", (r.edits ?? []).map { TextEdit($0.find ?? "", $0.replace ?? "", all: $0.all ?? false) })
    }

    /// Applies every change that can be found. `missed` are the ones that couldn't.
    public static func apply(_ edits: [TextEdit], to text: String) -> (text: String, missed: [TextEdit]) {
        var t = text, missed: [TextEdit] = []
        for e in edits {
            if e.find.isEmpty {
                t += (t.isEmpty || t.hasSuffix("\n") ? "" : "\n") + e.replace
            } else if let r = t.range(of: e.find) {
                if e.all { t = t.replacingOccurrences(of: e.find, with: e.replace) } else { t.replaceSubrange(r, with: e.replace) }
            } else { missed.append(e) }
        }
        return (t, missed)
    }
}

/// Reads and changes the text inside a Word file's document.xml, leaving fonts, styles, pictures and tables alone.
public enum WordText {
    private static func ranges(_ pattern: String, in s: NSString, _ within: NSRange? = nil) -> [NSTextCheckingResult] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        return re.matches(in: s as String, range: within ?? NSRange(location: 0, length: s.length))
    }
    private static let paragraph = "<w:p(?: [^>]*[^/>])?>.*?</w:p>"
    private static let run = "<w:t(?: [^>]*)?>(.*?)</w:t>"

    static func decode(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }
    static func encode(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func text(of p: NSString) -> String { ranges(run, in: p).map { decode(p.substring(with: $0.range(at: 1))) }.joined() }

    public static func paragraphs(_ xml: String) -> [String] {
        let s = xml as NSString
        return ranges(paragraph, in: s).map { text(of: s.substring(with: $0.range) as NSString) }
    }

    /// `find` has to sit inside one paragraph. New lines in `replace` start new paragraphs in the same style.
    public static func apply(_ edits: [TextEdit], to xml: String) -> (xml: String, missed: [TextEdit]) {
        var s = xml, missed: [TextEdit] = []
        for e in edits {
            let ns = s as NSString
            let all = ranges(paragraph, in: ns).map(\.range)
            // A text box holds paragraphs inside a paragraph; leave those whole.
            let usable = all.filter { !ns.substring(with: $0).contains("txbxContent") }
            if e.find.isEmpty {
                guard let last = usable.last(where: { !text(of: ns.substring(with: $0) as NSString).isEmpty }) ?? usable.last else { missed.append(e); continue }
                let p = ns.substring(with: last)
                s = ns.replacingCharacters(in: last, with: p + e.replace.components(separatedBy: "\n").map { clone(p, $0) }.joined())
                continue
            }
            let hits = usable.filter { text(of: ns.substring(with: $0) as NSString).contains(e.find) }
            guard !hits.isEmpty else { missed.append(e); continue }
            // Back to front, so earlier positions stay right.
            for r in (e.all ? hits : [hits[0]]).reversed() {
                s = (s as NSString).replacingCharacters(in: r, with: change(ns.substring(with: r), e))
            }
        }
        return (s, missed)
    }

    private static func change(_ p: String, _ e: TextEdit) -> String {
        let whole = text(of: p as NSString)
        if e.replace.isEmpty, whole.trimmingCharacters(in: .whitespaces) == e.find.trimmingCharacters(in: .whitespaces), !p.contains("<w:sectPr"), !p.contains("<w:drawing") { return "" }
        let lines = e.replace.components(separatedBy: "\n")
        var out = p
        var from = 0
        while let hit = (text(of: out as NSString) as NSString).range(of: e.find, from: from) {
            out = splice(out, hit, lines[0])
            from = hit.location + (lines[0] as NSString).length
            if !e.all { break }
        }
        return out + lines.dropFirst().filter { !$0.isEmpty }.map { clone(p, $0) }.joined()
    }

    /// Puts `new` in place of a stretch of the paragraph's text: into the piece where it starts, cut from the rest.
    private static func splice(_ p: String, _ hit: NSRange, _ new: String) -> String {
        let ns = p as NSString
        var pos = 0, placed = false
        var out = p
        var edits: [(NSRange, String)] = []
        for m in ranges(run, in: ns) {
            let t = decode(ns.substring(with: m.range(at: 1))) as NSString
            let mine = NSRange(location: pos, length: t.length)
            pos += t.length
            let cut = NSIntersectionRange(mine, hit)
            guard cut.length > 0 else { continue }
            let local = NSRange(location: cut.location - mine.location, length: cut.length)
            edits.append((m.range, "<w:t xml:space=\"preserve\">" + encode(t.replacingCharacters(in: local, with: placed ? "" : new)) + "</w:t>"))
            placed = true
        }
        for (r, t) in edits.reversed() { out = (out as NSString).replacingCharacters(in: r, with: t) }
        return out
    }

    /// A new paragraph that looks like `p`.
    private static func clone(_ p: String, _ line: String) -> String {
        let ns = p as NSString
        let style = ranges("<w:pPr>.*?</w:pPr>", in: ns).first.map { ns.substring(with: $0.range) } ?? ""
        let font = ranges("<w:r(?: [^>]*)?>\\s*(<w:rPr>.*?</w:rPr>)", in: ns).first.map { ns.substring(with: $0.range(at: 1)) } ?? ""
        let noBreaks = ranges("<w:sectPr.*?</w:sectPr>", in: style as NSString).reversed().reduce(style) { ($0 as NSString).replacingCharacters(in: $1.range, with: "") }
        return "<w:p>\(noBreaks)<w:r>\(font)<w:t xml:space=\"preserve\">\(encode(line))</w:t></w:r></w:p>"
    }
}

private extension NSString {
    func range(of s: String, from: Int) -> NSRange? {
        guard from <= length, !s.isEmpty else { return nil }
        let r = range(of: s, options: [], range: NSRange(location: from, length: length - from))
        return r.location == NSNotFound ? nil : r
    }
}

// MARK: - Cards

/// A picture-style answer: a title and blocks (flowchart, chart, quiz…), kept as Claude's JSON and drawn by card.html.
public struct Card: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    /// The whole card as JSON.
    public var json: String
    public var date: Date

    public init(title: String, json: String) { id = UUID(); self.title = title; self.json = json; date = Date() }

    public init?(_ object: Any?) {
        guard let d = object as? [String: Any], let blocks = d["blocks"] as? [[String: Any]], !blocks.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: d), let s = String(data: data, encoding: .utf8) else { return nil }
        self.init(title: (d["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Persona.current.name, json: s)
    }

    /// Claude's {"say":…,"card":{…}}. Either part may be missing.
    public static func decode(_ text: String) -> (say: String, card: Card?)? {
        guard let d = AssistantPlan.jsonObjectText(in: text).data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let card = Card(o["card"]), say = o["say"] as? String ?? ""
        return card == nil && say.isEmpty ? nil : (say, card)
    }
}

// MARK: - Slides and spreadsheets (reading only)

public enum SheetText {
    private static func all(_ pattern: String, _ s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }

    /// The lines on a PowerPoint slide.
    public static func words(_ slide: String) -> [String] {
        all("<a:p>.*?</a:p>|<a:p .*?</a:p>", slide).map { p in all("<a:t>(.*?)</a:t>", p[0]).map { WordText.decode($0[1]) }.joined() }.filter { !$0.isEmpty }
    }

    /// An Excel sheet as comma-separated rows (at most 2,000).
    public static func csv(_ sheet: String, shared: String) -> String {
        let strings = all("<si>(.*?)</si>", shared).map { s in all("<t(?: [^>]*)?>(.*?)</t>", s[1]).map { WordText.decode($0[1]) }.joined() }
        return all("<row[^>]*>(.*?)</row>", sheet).prefix(2000).map { row in
            var cells: [String] = []
            for c in all("<c ([^>]*?)(?:/>|>(.*?)</c>)", row[1]) {
                // "C7" is the third column; empty cells before it are left out of the file.
                let col = (all("r=\"([A-Z]+)", c[1]).first?[1] ?? "").unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
                while cells.count < min(col, 200) - 1 { cells.append("") }
                let v = all("<v>(.*?)</v>", c[2]).first?[1] ?? all("<t(?: [^>]*)?>(.*?)</t>", c[2]).first?[1] ?? ""
                let t = c[1].contains("t=\"s\"") ? Int(v).flatMap { strings.indices.contains($0) ? strings[$0] : nil } ?? "" : WordText.decode(v)
                cells.append(t.contains(",") || t.contains("\n") || t.contains("\"") ? "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : t)
            }
            return cells.joined(separator: ",")
        }.joined(separator: "\n")
    }
}

// MARK: - Asking first

/// When Jarvis checks with you before acting (Settings › Jarvis › Asking first).
public enum AskMode: String, CaseIterable, Identifiable, Sendable {
    case never, risky, always
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .never: return "Never ask"
        case .risky: return "Only risky steps"
        case .always: return "Always ask"
        }
    }

    /// Only looks or answers, so there's nothing to approve.
    static let harmless: Set<String> = ["tell", "look_up", "weather", "calculate", "show_visual", "read_screen", "read_file", "list_folder", "list_reminders", "show_me", "close_card", "show_island"]

    /// The one question to ask before a plan starts, or nil. Risky steps have their own, more exact question later.
    public func question(for actions: [AssistantAction]) -> String? {
        guard self == .always else { return nil }
        let todo = actions.filter { !Self.harmless.contains($0.name) && !ActionCatalog.isRisky($0) }.map(ActionCatalog.describe)
        guard let first = todo.first else { return nil }
        let text = todo.count == 1 ? first : todo.dropLast().joined(separator: ", ") + " and " + todo[todo.count - 1]
        return text.prefix(1).uppercased() + text.dropFirst() + "?"
    }
}

extension ActionCatalog {
    /// An action in a few plain words, for asking: "open Safari".
    public static func describe(_ a: AssistantAction) -> String {
        func v(_ k: String, _ fallback: String = "it") -> String {
            let s = (a[k] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return s.isEmpty ? fallback : s.count > 140 ? s.prefix(140) + "…" : s
        }
        let on = ["true", "yes", "on", "1", ""].contains((a["on"] ?? "").lowercased())
        switch a.name {
        case "set_volume": return "set the volume to \(v("percent").filter(\.isNumber))%"
        case "change_volume": return "turn the volume \(v("direction", "up"))"
        case "mute": return on ? "mute the sound" : "turn the sound on"
        case "set_brightness": return "set the brightness to \(v("percent").filter(\.isNumber))%"
        case "change_brightness": return "turn the brightness \(v("direction", "up"))"
        case "set_keyboard_light": return "set the keyboard light to \(v("percent").filter(\.isNumber))%"
        case "mic_mute": return on ? "mute the microphone" : "turn the microphone on"
        case "open_app": return "open \(v("app"))"
        case "quit_app": return "quit \(v("app"))"
        case "hide_app": return "hide \(v("app"))"
        case "arrange_window": return "move \(v("app", "the window")) to \(v("position", "full"))"
        case "open_url": return "open \(v("url"))"
        case "web_search": return "search the web for “\(v("query"))”"
        case "open_folder": return "open the \(v("folder", "home")) folder"
        case "find_file": return "open the file “\(v("name"))”"
        case "dark_mode": return on ? "turn on dark mode" : "turn off dark mode"
        case "wifi": return "turn Wi-Fi \(on ? "on" : "off")"
        case "bluetooth": return "turn Bluetooth \(on ? "on" : "off")"
        case "keep_awake": return on ? "keep your Mac awake" : "let your Mac sleep"
        case "run_shortcut": return "run the shortcut “\(v("name"))”"
        case "copy_text": return "copy “\(v("text"))”"
        case "use_mac": return "do this in your apps: \(v("task"))"
        case "write_email": return "write an email\(a["to"].map { " to \($0)" } ?? "")"
        case "new_folder": return "make a folder called “\(v("name"))”"
        case "rename_file": return "rename “\(v("name"))” to “\(v("new_name"))”"
        case "move_file": return "move “\(v("name"))” to \(v("to"))"
        case "copy_file": return "copy “\(v("name"))” to \(v("to"))"
        case "show_file": return "show “\(v("name"))” in Finder"
        case "edit_file": return "change “\(v("name"))”: \(v("change"))"
        case "write_file": return "write a new file called “\(v("name"))”"
        case "edit_selection": return "rewrite the selected text"
        case "remind": return "set a reminder: “\(v("text"))”"
        case "routine": return "schedule this job: “\(v("task"))”"
        case "cancel_reminder": return "cancel the reminder “\(v("text", "all"))”"
        case "set_app": return "use \(v("app")) for \(v("kind"))"
        case "learn": return "remember how to \(v("name"))"
        case "save_card": return "save the card to Downloads"
        case "media": return ["play": "play the music", "pause": "pause the music", "next": "skip to the next track", "previous": "go back a track"][a["command"] ?? ""] ?? "play or pause the music"
        case "timer": return "start a timer"
        case "undo_files": return "undo the last file change"
        default: return a.name.replacingOccurrences(of: "_", with: " ")
        }
    }
}
