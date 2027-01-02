import Foundation

// The assistant ("Jarvis") in plain logic: the actions it can take, the instant phrase matcher that
// handles everyday requests without any AI, and reading Claude's structured replies. No UI here.

/// One thing to do, e.g. `set_volume {"percent": "30"}`.
public struct AssistantAction: Equatable, Codable, Sendable {
    public var name: String
    public var args: [String: String]

    public init(_ name: String, _ args: [String: String] = [:]) {
        self.name = name
        self.args = args
    }

    public subscript(_ key: String) -> String? { args[key] }

    // Claude may send numbers or booleans; keep everything as text.
    enum CodingKeys: String, CodingKey { case name, args }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        var out: [String: String] = [:]
        if let raw = try? c.decode([String: AnyJSON].self, forKey: .args) {
            for (k, v) in raw { out[k] = v.text }
        }
        args = out
    }
}

/// What to do and what to say about it.
public struct AssistantPlan: Equatable, Sendable {
    public var say: String
    public var actions: [AssistantAction]
    /// A fact to remember for later conversations ("my work app is Slack").
    public var remember: String?

    public init(say: String, actions: [AssistantAction] = [], remember: String? = nil) {
        self.say = say
        self.actions = actions
        self.remember = remember
    }

    /// Reads Claude Code's `--output-format json` envelope (uses `structured_output`, or `result` as JSON or text).
    public static func decode(claudeEnvelope data: Data) -> AssistantPlan? {
        guard let env = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // "Failed to authenticate…" arrives looking like an answer. It isn't one.
        if env["is_error"] as? Bool == true { return nil }
        if let structured = env["structured_output"], let d = try? JSONSerialization.data(withJSONObject: structured),
           let plan = decode(planJSON: d) { return plan }
        if let result = env["result"] as? String {
            if let d = Self.jsonObjectText(in: result).data(using: .utf8), let plan = decode(planJSON: d) { return plan }
            let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : AssistantPlan(say: text)
        }
        return nil
    }

    public static func decode(planJSON data: Data) -> AssistantPlan? {
        struct Raw: Decodable { var say: String?; var actions: [AssistantAction]?; var remember: String? }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data), raw.say != nil || raw.actions != nil else { return nil }
        let remember = raw.remember?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AssistantPlan(say: raw.say ?? "", actions: raw.actions ?? [], remember: remember?.isEmpty == false ? remember : nil)
    }

    /// The outermost {...} in a reply that may have prose or code fences around it.
    static func jsonObjectText(in s: String) -> String {
        guard let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b else { return s }
        return String(s[a...b])
    }
}

/// Any JSON value, read as text (for action arguments).
struct AnyJSON: Decodable {
    let text: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { text = s }
        else if let b = try? c.decode(Bool.self) { text = b ? "true" : "false" }
        else if let i = try? c.decode(Int.self) { text = String(i) }
        else if let d = try? c.decode(Double.self) { text = String(d) }
        else { text = "" }
    }
}

/// Everything the assistant is allowed to do. Claude is shown this list and can only pick from it.
public enum ActionCatalog {
    public struct Spec: Sendable {
        public let name: String
        public let args: String
        public let summary: String
        /// Asks "Should I?" first (can't be undone, or reaches other people).
        public let risky: Bool
    }

    public static let all: [Spec] = [
        Spec(name: "set_volume", args: "percent 0-100", summary: "Set the output volume", risky: false),
        Spec(name: "change_volume", args: "direction up|down", summary: "Nudge the volume", risky: false),
        Spec(name: "mute", args: "on true|false", summary: "Mute or unmute the sound", risky: false),
        Spec(name: "set_brightness", args: "percent 0-100", summary: "Set the screen brightness", risky: false),
        Spec(name: "change_brightness", args: "direction up|down", summary: "Nudge the brightness", risky: false),
        Spec(name: "set_keyboard_light", args: "percent 0-100", summary: "Set the keyboard backlight", risky: false),
        Spec(name: "mic_mute", args: "on true|false", summary: "Mute or unmute the microphone", risky: false),
        Spec(name: "open_app", args: "app", summary: "Open (or bring forward) an app by name", risky: false),
        Spec(name: "quit_app", args: "app", summary: "Quit an app politely (it asks to save unsaved work itself)", risky: false),
        Spec(name: "quit_all_apps", args: "except (comma-separated app names, optional)", summary: "Quit every open app except the ones listed", risky: true),
        Spec(name: "hide_app", args: "app", summary: "Hide an app", risky: false),
        Spec(name: "arrange_window", args: "position left|right|top|bottom|full|center, app (optional, default front app)", summary: "Move and size an app's front window", risky: false),
        Spec(name: "open_url", args: "url", summary: "Open a website", risky: false),
        Spec(name: "web_search", args: "query", summary: "Search the web in the default browser", risky: false),
        Spec(name: "open_folder", args: "folder downloads|documents|desktop|applications|home|trash or a path", summary: "Show a folder in Finder", risky: false),
        Spec(name: "find_file", args: "name", summary: "Find files by name and open the best match", risky: false),
        Spec(name: "dark_mode", args: "on true|false", summary: "Turn dark mode on or off", risky: false),
        Spec(name: "wifi", args: "on true|false", summary: "Turn Wi-Fi on or off", risky: false),
        Spec(name: "bluetooth", args: "on true|false", summary: "Turn Bluetooth on or off", risky: false),
        Spec(name: "keep_awake", args: "on true|false", summary: "Stop the Mac from sleeping", risky: false),
        Spec(name: "media", args: "command play|pause|playpause|next|previous", summary: "Control Music or Spotify", risky: false),
        Spec(name: "timer", args: "seconds, label (optional)", summary: "Start a timer in the island", risky: false),
        Spec(name: "lock_screen", args: "", summary: "Lock the screen", risky: false),
        Spec(name: "sleep", args: "", summary: "Put the Mac to sleep", risky: false),
        Spec(name: "screenshot", args: "", summary: "Take a screenshot of an area you pick", risky: false),
        Spec(name: "cleaning_mode", args: "", summary: "Turn the keyboard off so it can be wiped", risky: false),
        Spec(name: "speed_test", args: "", summary: "Test the internet speed", risky: false),
        Spec(name: "run_shortcut", args: "name", summary: "Run one of the user's Apple Shortcuts", risky: false),
        Spec(name: "copy_text", args: "text", summary: "Put text on the clipboard", risky: false),
        Spec(name: "show_island", args: "page home|controls|apps", summary: "Open the island on a page", risky: false),
        Spec(name: "tell", args: "what time|date|battery|volume|brightness|apps|wifi", summary: "Look up a fact about the Mac and say it", risky: false),
        Spec(name: "use_mac", args: "task (a full description of the goal, with every name, text and detail needed)", summary: "Operate any app or website like a person would: look at the screen, click, type, scroll, use menus. For anything the other actions can't do", risky: false),
        Spec(name: "write_email", args: "to (name or address, optional), subject, body", summary: "Open a new email, filled in and ready to check. Does not send it", risky: false),
        Spec(name: "send_message", args: "to (contact name, phone number or email), text", summary: "Send a text with the Messages app", risky: true),
        Spec(name: "look_up", args: "question, visual true|false (also draw a card)", summary: "Search the live web and answer. For news, prices, sport, people, products, anything recent or that you're not sure of", risky: false),
        Spec(name: "weather", args: "place (a city; leave out for the user's own), day today|tomorrow|week|monday…|YYYY-MM-DD, rain true|false (true: they asked whether it will rain)", summary: "Say the forecast, instantly. Always use this for weather, never look_up", risky: false),
        Spec(name: "calculate", args: "expression (numbers and + - * / ^ % ( ) sqrt, or a unit change like 5 miles to km)", summary: "Work out a sum exactly and say the answer. Use this for any arithmetic instead of working it out yourself or opening Calculator", risky: false),
        Spec(name: "show_visual", args: "request (everything to draw, in full), from none|web|screen|area|file, file (if from file), folder (optional), change true|false (true: change the card on screen)", summary: "Draw a card beside the user's work: flowchart, mind map, timeline, bar/line/pie chart, table, labelled diagram, worked maths, steps, 3D model or quiz", risky: false),
        Spec(name: "read_screen", args: "question, area true|false (true: the user drags over the part they mean)", summary: "Read what's on screen (page, document, app) and answer about it: explain, summarise, translate, find", risky: false),
        Spec(name: "show_me", args: "task", summary: "Teach the user to do something in an app: rings each button on their real screen and waits for them to click it", risky: false),
        Spec(name: "read_file", args: "name, folder (optional), question", summary: "Read a document (PDF, Word, text, spreadsheet CSV, code, picture) and answer about it", risky: false),
        Spec(name: "edit_file", args: "name, folder (optional), change (exactly what to change)", summary: "Change the text inside a Word, text, Markdown, CSV, RTF or code file, keeping its formatting. Can be undone", risky: false),
        Spec(name: "write_file", args: "name, kind word|pdf|text|markdown|csv|webpage, folder (default desktop), request (what it should contain, in full), from none|web|screen|file, file (if from file)", summary: "Write a new document and save it", risky: false),
        Spec(name: "edit_selection", args: "change", summary: "Rewrite the text the user has selected, in place, in any app (fix, shorten, translate, change tone)", risky: false),
        Spec(name: "save_card", args: "format picture|pdf", summary: "Save the card on screen to Downloads", risky: false),
        Spec(name: "close_card", args: "", summary: "Close the card on screen", risky: false),
        Spec(name: "remind", args: "text (what to say when it's due), at (YYYY-MM-DD HH:MM), every (optional: day|weekday|week|month|hour|N minutes|N hours|N days|monday, thursday)", summary: "Set a reminder, once or repeating", risky: false),
        Spec(name: "routine", args: "task (the full request to carry out each time), at (YYYY-MM-DD HH:MM of the first time), every (as in remind)", summary: "Schedule a job for you to do yourself, such as a news summary every weekday at 8", risky: false),
        Spec(name: "list_reminders", args: "", summary: "Show all reminders and routines", risky: false),
        Spec(name: "cancel_reminder", args: "text (words from it, or all)", summary: "Cancel a reminder or routine", risky: false),
        Spec(name: "set_app", args: "kind \(MyApps.kinds.map(\.id).joined(separator: "|")), app", summary: "Remember which app the user wants for a kind of job", risky: false),
        Spec(name: "learn", args: "name (short), how (numbered steps, with app and button names)", summary: "Keep a how-to for later, when the user says to remember how something is done", risky: false),
        Spec(name: "new_folder", args: "name, folder (where; default desktop)", summary: "Make a folder", risky: false),
        Spec(name: "rename_file", args: "name, new_name, folder (optional)", summary: "Rename a file or folder", risky: false),
        Spec(name: "move_file", args: "name, to (folder), folder (where it is now, optional)", summary: "Move a file or folder", risky: false),
        Spec(name: "copy_file", args: "name, to (folder), folder (where it is now, optional)", summary: "Copy a file or folder", risky: false),
        Spec(name: "trash_file", args: "name, folder (optional)", summary: "Move a file or folder to the Trash", risky: true),
        Spec(name: "show_file", args: "name, folder (optional)", summary: "Show a file in Finder", risky: false),
        Spec(name: "list_folder", args: "folder", summary: "Say what's in a folder", risky: false),
        Spec(name: "undo_files", args: "", summary: "Undo the last change to a file: edit, rename, move, copy, new file or folder", risky: false),
        Spec(name: "empty_trash", args: "", summary: "Empty the Trash", risky: true),
        Spec(name: "restart", args: "", summary: "Restart the Mac", risky: true),
        Spec(name: "shut_down", args: "", summary: "Shut down the Mac", risky: true),
        Spec(name: "log_out", args: "", summary: "Log out", risky: true),
        Spec(name: "forget_memory", args: "", summary: "Forget everything the assistant remembered", risky: true),
    ]

    public static func spec(_ name: String) -> Spec? { all.first { $0.name == name } }
    public static func isRisky(_ a: AssistantAction) -> Bool { spec(a.name)?.risky ?? true }

    /// The list as Claude sees it.
    public static var promptList: String {
        all.map { "- \($0.name)(\($0.args)): \($0.summary)\($0.risky ? " [asks the user first]" : "")" }.joined(separator: "\n")
    }

    /// JSON Schema for Claude's reply (`--json-schema`).
    public static let replySchema = """
    {"type":"object","properties":{\
    "say":{"type":"string","description":"Short spoken reply, one or two sentences"},\
    "actions":{"type":"array","items":{"type":"object","properties":{"name":{"type":"string"},"args":{"type":"object","additionalProperties":{"type":"string"}}},"required":["name"]}},\
    "remember":{"type":"string","description":"A lasting fact about the user to remember, only if they shared one"}},\
    "required":["say","actions"]}
    """
}

/// Understands everyday requests instantly, on the Mac, with no AI ("turn it down", "open Safari",
/// "put Notes on the left", "timer for 10 minutes"). Anything it doesn't recognise goes to Claude.
public enum QuickIntent {
    private static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: "^" + pattern + "$", options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : (s as NSString).substring(with: m.range(at: $0)) }
    }

    /// "Remind me to stretch in 10 minutes", "use Folio for notes".
    private static func reminderOrApp(_ raw: String) -> AssistantPlan? {
        let s = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        let amount = "in (an?|half an|\\d+) (second|minute|min|hour)s?"
        var what: String?, n = "", unit = ""
        if let g = groups("remind me " + amount + " (?:to |about |that )?(.+)", s) { (n, unit, what) = (g[0], g[1], g[2]) }
        else if let g = groups("remind me (?:to |about |that )?(.+) " + amount, s) { (what, n, unit) = (g[0], g[1], g[2]) }
        if let what, !what.isEmpty {
            let count = n.lowercased() == "half an" ? 0.5 : Double(n) ?? 1
            let secs = Int(count * (unit.lowercased().hasPrefix("s") ? 1 : unit.lowercased().hasPrefix("h") ? 3600 : 60))
            return AssistantPlan(say: "", actions: [.init("remind", ["text": what.prefix(1).uppercased() + what.dropFirst(), "in": "\(max(1, secs))"])])
        }
        if !s.lowercased().contains(" and "), let g = groups("(?:always |please )*use (.+?) (?:for|as) (?:my |the )?(?:default )?(.+?)(?: instead of .+| from now on)?", s), let k = MyApps.kind(g[1]) {
            return AssistantPlan(say: "", actions: [.init("set_app", ["kind": k.id, "app": g[0]])])
        }
        return nil
    }

    public static func parse(_ raw: String) -> AssistantPlan? {
        let t = normalize(raw)
        guard !t.isEmpty else { return nil }
        if let p = reminderOrApp(raw) { return p }
        if let sum = SpokenMath.answer(raw) { return AssistantPlan(say: sum) }
        if let w = WeatherQuestion.parse(t) { return AssistantPlan(say: "", actions: [.init("weather", ["place": w.place, "day": w.day, "rain": w.rain ? "true" : "false"])]) }
        // These mention things like "volume" or "timer" without being about them.
        let topics = ["remind me", "every ", "draw ", "show me how", "how do i", "how can i", "how to ", "quiz me", "write ", "explain ", "summarise", "summarize", "translate "]
        if topics.contains(where: { t.hasPrefix($0) }) { return nil }
        // Requests that chain several things ("and then", "and open…") are left to Claude.
        if t.contains(" and ") || t.contains(" then ") || t.contains(" except ") { return nil }

        // Volume
        if let n = percent(in: t), t.contains("volume") || t.hasPrefix("set sound") {
            return AssistantPlan(say: "Volume \(n)%.", actions: [.init("set_volume", ["percent": "\(n)"])])
        }
        let aboutMic = t.contains("microphone") || t.hasPrefix("mic ") || t.hasSuffix(" mic")
        if !aboutMic && (t == "unmute" || t.contains("unmute")) { return AssistantPlan(say: "Sound on.", actions: [.init("mute", ["on": "false"])]) }
        if !aboutMic && (t == "mute" || t.hasPrefix("mute the") || t == "mute sound" || t == "be quiet") { return AssistantPlan(say: "Muted.", actions: [.init("mute", ["on": "true"])]) }
        if matches(t, ["louder", "volume up", "turn it up", "turn up the volume", "turn the volume up", "raise the volume", "increase the volume", "increase volume"]) {
            return AssistantPlan(say: "", actions: [.init("change_volume", ["direction": "up"])])
        }
        if matches(t, ["quieter", "softer", "volume down", "turn it down", "turn down the volume", "turn the volume down", "lower the volume", "decrease the volume", "decrease volume"]) {
            return AssistantPlan(say: "", actions: [.init("change_volume", ["direction": "down"])])
        }

        // Microphone
        if aboutMic {
            let off = t.contains("off") || (t.contains("mute") && !t.contains("unmute"))
            return AssistantPlan(say: off ? "Microphone off." : "Microphone on.", actions: [.init("mic_mute", ["on": off ? "true" : "false"])])
        }

        // Keyboard light (before brightness: "keyboard brightness")
        if t.contains("keyboard light") || t.contains("keyboard backlight") || t.contains("keyboard brightness") || t.contains("backlight") {
            if let n = percent(in: t) { return AssistantPlan(say: "Keyboard light \(n)%.", actions: [.init("set_keyboard_light", ["percent": "\(n)"])]) }
            if t.contains("off") { return AssistantPlan(say: "Keyboard light off.", actions: [.init("set_keyboard_light", ["percent": "0"])]) }
            if t.contains("on") || t.contains("max") { return AssistantPlan(say: "Keyboard light on.", actions: [.init("set_keyboard_light", ["percent": t.contains("max") ? "100" : "60"])]) }
        }

        // Brightness
        if t.contains("brightness"), let n = percent(in: t) {
            return AssistantPlan(say: "Brightness \(n)%.", actions: [.init("set_brightness", ["percent": "\(n)"])])
        }
        if matches(t, ["brighter", "brightness up", "turn up the brightness", "increase brightness", "increase the brightness", "make the screen brighter", "make it brighter"]) {
            return AssistantPlan(say: "", actions: [.init("change_brightness", ["direction": "up"])])
        }
        if matches(t, ["dimmer", "darker", "brightness down", "turn down the brightness", "decrease brightness", "decrease the brightness", "dim the screen", "make the screen darker", "make it darker"]) {
            return AssistantPlan(say: "", actions: [.init("change_brightness", ["direction": "down"])])
        }

        // Switches
        if t.contains("dark mode") || t.contains("light mode") {
            let on = t.contains("light mode") ? (t.contains("off") || t.contains("disable")) : !(t.contains("off") || t.contains("disable"))
            return AssistantPlan(say: on ? "Dark mode on." : "Light mode on.", actions: [.init("dark_mode", ["on": on ? "true" : "false"])])
        }
        if t.contains("wifi") || t.contains("wi fi") {
            if let on = onOff(t) { return AssistantPlan(say: "Wi-Fi \(on ? "on" : "off").", actions: [.init("wifi", ["on": on ? "true" : "false"])]) }
        }
        if t.contains("bluetooth") {
            if let on = onOff(t) { return AssistantPlan(say: "Bluetooth \(on ? "on" : "off").", actions: [.init("bluetooth", ["on": on ? "true" : "false"])]) }
        }
        if t.contains("awake") || t.contains("caffeinate") {
            let off = t.hasPrefix("stop") || t.contains("let it sleep") || t.contains("don't keep") || t.contains("dont keep")
            return AssistantPlan(say: off ? "Your Mac can sleep again." : "I'll keep your Mac awake.", actions: [.init("keep_awake", ["on": off ? "false" : "true"])])
        }

        // Media
        if let cmd = mediaCommand(t) {
            return AssistantPlan(say: "", actions: [.init("media", ["command": cmd])])
        }

        // Timer
        if let timer = timer(in: t) {
            let mins = Int(timer.seconds / 60), secs = Int(timer.seconds) % 60
            let spoken = mins > 0 ? "\(mins) minute\(mins == 1 ? "" : "s")\(secs > 0 ? " \(secs) seconds" : "")" : "\(secs) seconds"
            var args = ["seconds": "\(Int(timer.seconds))"]
            if !timer.label.isEmpty { args["label"] = timer.label }
            return AssistantPlan(say: "Timer set for \(spoken).", actions: [.init("timer", args)])
        }

        // System
        if matches(t, ["lock the screen", "lock screen", "lock my mac", "lock the mac", "lock my computer", "lock"]) {
            return AssistantPlan(say: "", actions: [.init("lock_screen")])
        }
        if matches(t, ["go to sleep", "sleep", "put my mac to sleep", "put the mac to sleep", "sleep my mac"]) {
            return AssistantPlan(say: "Good night.", actions: [.init("sleep")])
        }
        if t.contains("screenshot") || t.contains("screen shot") {
            return AssistantPlan(say: "Drag over the area you want.", actions: [.init("screenshot")])
        }
        if t.contains("cleaning mode") || matches(t, ["clean my keyboard", "clean the keyboard", "clean keyboard"]) {
            return AssistantPlan(say: "Keyboard off. Wipe away.", actions: [.init("cleaning_mode")])
        }
        if t.contains("speed test") || t.contains("internet speed") || t.contains("how fast is my internet") {
            return AssistantPlan(say: "Testing your internet speed.", actions: [.init("speed_test")])
        }
        if matches(t, ["empty the trash", "empty trash", "empty my trash"]) {
            return AssistantPlan(say: "", actions: [.init("empty_trash")])
        }
        if matches(t, ["restart", "restart my mac", "restart the mac", "reboot"]) { return AssistantPlan(say: "", actions: [.init("restart")]) }
        if matches(t, ["shut down", "shutdown", "shut down my mac", "turn off my mac", "power off"]) { return AssistantPlan(say: "", actions: [.init("shut_down")]) }
        if matches(t, ["log out", "sign out"]) { return AssistantPlan(say: "", actions: [.init("log_out")]) }

        // Questions about the Mac
        if matches(t, ["what time is it", "what's the time", "whats the time", "time", "tell me the time"]) { return AssistantPlan(say: "", actions: [.init("tell", ["what": "time"])]) }
        if matches(t, ["what's the date", "whats the date", "what day is it", "what's today's date", "date"]) { return AssistantPlan(say: "", actions: [.init("tell", ["what": "date"])]) }
        if t.contains("battery") && (t.hasPrefix("how") || t.hasPrefix("what") || t == "battery") { return AssistantPlan(say: "", actions: [.init("tell", ["what": "battery"])]) }

        // Shortcuts
        if let name = after(t, ["run shortcut ", "run the shortcut ", "run my shortcut "]) ?? between(t, "run ", " shortcut") {
            return AssistantPlan(say: "", actions: [.init("run_shortcut", ["name": name])])
        }

        // Windows: "put safari on the left", "move this window right", "maximize notes"
        if let w = window(t) { return AssistantPlan(say: "", actions: [.init("arrange_window", w)]) }

        // Web
        if let q = after(t, ["search the web for ", "search google for ", "google ", "search for ", "look up ", "search "]) {
            return AssistantPlan(say: "Searching for \(q).", actions: [.init("web_search", ["query": q])])
        }

        // Memory
        if let fact = after(t, ["remember that ", "remember "]) {
            return AssistantPlan(say: "Got it, I'll remember that.", remember: fact)
        }
        if matches(t, ["forget everything", "forget what you know", "clear your memory"]) {
            return AssistantPlan(say: "", actions: [.init("forget_memory")])
        }

        // Files
        if matches(t, ["undo that", "undo the move", "undo the rename", "put it back", "move it back"]) { return AssistantPlan(say: "", actions: [.init("undo_files")]) }

        // Folders and apps
        if let target = after(t, ["open ", "launch ", "start ", "show me ", "show ", "go to ", "switch to "]) {
            let folders = ["downloads", "documents", "desktop", "applications", "home", "trash"]
            let bare = target.replacingOccurrences(of: "my ", with: "").replacingOccurrences(of: " folder", with: "")
            if folders.contains(bare) { return AssistantPlan(say: "", actions: [.init("open_folder", ["folder": bare])]) }
            if looksLikeURL(target) { return AssistantPlan(say: "", actions: [.init("open_url", ["url": target])]) }
            // "show me the controls" → island page
            if bare == "controls" || bare == "the controls" { return AssistantPlan(say: "", actions: [.init("show_island", ["page": "controls"])]) }
            guard !t.hasPrefix("show"), target.split(separator: " ").count <= 4 else { return nil }
            return AssistantPlan(say: "", actions: [.init("open_app", ["app": target])])
        }
        if let app = after(t, ["quit ", "close ", "exit "]), app.split(separator: " ").count <= 4,
           !["everything", "all apps", "all my apps", "all", "every app", "this window", "window", "it", "this"].contains(app) {
            return AssistantPlan(say: "", actions: [.init("quit_app", ["app": app])])
        }
        if let app = after(t, ["hide "]), app.split(separator: " ").count <= 4 {
            return AssistantPlan(say: "", actions: [.init("hide_app", ["app": app])])
        }
        return nil
    }

    // MARK: Pieces (internal for tests)

    /// Lowercase, no punctuation, no wake words or politeness.
    static func normalize(_ raw: String) -> String {
        var t = raw.lowercased()
        t = t.replacingOccurrences(of: "%", with: " percent")
        t = String(t.map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "'" || $0 == "." || $0 == ":" || $0 == "-" ? $0 : " " })
        t = t.replacingOccurrences(of: "wi-fi", with: "wifi")
        t = t.split(separator: " ").joined(separator: " ")
        while t.hasSuffix(".") { t.removeLast() }
        let lead = Persona.calls.flatMap { ["hey \($0) ", "ok \($0) ", "\($0) "] } + ["hey ", "please ", "can you ", "could you ", "would you ", "will you ",
                    "i want you to ", "i'd like you to ", "go ahead and ", "just "]
        var changed = true
        while changed {
            changed = false
            for p in lead where t.hasPrefix(p) { t.removeFirst(p.count); changed = true }
        }
        for s in [" please", " for me", " thanks", " thank you", " now"] + Persona.calls.map({ " " + $0 }) where t.hasSuffix(s) { t.removeLast(s.count) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func matches(_ t: String, _ phrases: [String]) -> Bool { phrases.contains(t) }

    static func after(_ t: String, _ prefixes: [String]) -> String? {
        for p in prefixes where t.hasPrefix(p) {
            var rest = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("the ") && !p.hasSuffix("for ") && !p.hasPrefix("remember") { rest.removeFirst(4) }
            if !rest.isEmpty { return rest }
        }
        return nil
    }

    static func between(_ t: String, _ start: String, _ end: String) -> String? {
        guard t.hasPrefix(start), t.hasSuffix(end) else { return nil }
        let mid = t.dropFirst(start.count).dropLast(end.count).trimmingCharacters(in: .whitespaces)
        let cleaned = mid.hasPrefix("my ") ? String(mid.dropFirst(3)) : (mid.hasPrefix("the ") ? String(mid.dropFirst(4)) : mid)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func onOff(_ t: String) -> Bool? {
        let words = Set(t.split(separator: " ").map(String.init))
        if words.contains("off") || words.contains("disable") || words.contains("disconnect") { return false }
        if words.contains("on") || words.contains("enable") || words.contains("connect") { return true }
        return nil
    }

    /// "30", "30 percent", "thirty", "to max", "half".
    static func percent(in t: String) -> Int? {
        let words = t.split(separator: " ").map(String.init)
        for (i, w) in words.enumerated() {
            if let n = Int(w), (0...100).contains(n), i > 0 { return n }
            if let n = numberWord(Array(words[i...])), i > 0 { return n }
        }
        if t.hasSuffix(" max") || t.hasSuffix(" maximum") || t.hasSuffix(" full") || t.contains("all the way up") { return 100 }
        if t.hasSuffix(" half") || t.hasSuffix(" halfway") { return 50 }
        if t.hasSuffix(" minimum") || t.hasSuffix(" zero") { return 0 }
        return nil
    }

    static let units = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                        "seventeen": 17, "eighteen": 18, "nineteen": 19]
    static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    /// "thirty five", "seventy", "one hundred", "a hundred".
    static func numberWord(_ words: [String]) -> Int? {
        guard let first = words.first else { return nil }
        if first == "hundred" || (first == "one" || first == "a") && words.dropFirst().first == "hundred" { return 100 }
        if let t = tens[first] {
            if let next = words.dropFirst().first, let u = units[next], u < 10 { return t + u }
            if let next = words.dropFirst().first, next.contains("-") { return nil }
            return t
        }
        if first.contains("-") {
            let parts = first.split(separator: "-").map(String.init)
            if parts.count == 2, let t = tens[parts[0]], let u = units[parts[1]] { return t + u }
        }
        if let u = units[first], first != "one" || words.count == 1 || words.dropFirst().first == "percent" { return u }
        return nil
    }

    static func mediaCommand(_ t: String) -> String? {
        if matches(t, ["play", "play music", "resume", "resume music", "start the music", "play some music", "continue playing"]) { return "play" }
        if matches(t, ["pause", "pause music", "pause the music", "stop the music", "stop music", "stop playing"]) { return "pause" }
        if matches(t, ["next", "next song", "next track", "skip", "skip this song", "skip song", "skip track", "skip this"]) { return "next" }
        if matches(t, ["previous", "previous song", "previous track", "go back a song", "last song", "play the last song"]) { return "previous" }
        return nil
    }

    static func timer(in t: String) -> TimerRequest? {
        guard t.contains("timer") || t.hasPrefix("remind me in") || t.hasPrefix("countdown") else { return nil }
        // "set a timer for 10 minutes for pasta" → "timer 10 minutes pasta"
        var s = t
        for p in ["set a timer for ", "set timer for ", "start a timer for ", "start timer for ", "timer for ", "set a ", "start a ",
                  "remind me in ", "countdown "] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)); break }
        s = s.replacingOccurrences(of: " timer", with: "").replacingOccurrences(of: "timer ", with: "")
        // Words to digits for the duration ("ten minutes", "an hour", "half an hour").
        if s.hasPrefix("half an hour") { s = "30 minutes" + s.dropFirst("half an hour".count) }
        var words = s.split(separator: " ").map(String.init)
        if words.first == "an" || words.first == "a" { words[0] = "1" }
        if let n = numberWord(words), !words.isEmpty {
            let used = (tens[words[0]] != nil && words.count > 1 && units[words[1]] != nil) ? 2 : 1
            words = ["\(n)"] + words.dropFirst(used)
        }
        let joined = words.joined(separator: " ")
            .replacingOccurrences(of: " and a half minutes", with: ".5 minutes")
            .replacingOccurrences(of: " for ", with: " ")
            .replacingOccurrences(of: " called ", with: " ")
        return TimerParser.parse("timer " + joined)
    }

    /// "put safari on the left", "move this window to the right half", "maximize notes", "center the window".
    static func window(_ t: String) -> [String: String]? {
        let positions: [(String, String)] = [("left", "left"), ("right", "right"), ("top", "top"), ("bottom", "bottom"),
                                             ("full screen", "full"), ("fullscreen", "full"), ("maximize", "full"), ("maximise", "full"),
                                             ("center", "center"), ("centre", "center"), ("middle", "center")]
        let verbs = ["put ", "move ", "snap ", "send ", "maximize ", "maximise ", "center ", "centre ", "make "]
        guard verbs.contains(where: { t.hasPrefix($0) }) else { return nil }
        guard let pos = positions.first(where: { t.contains($0.0) })?.1 else { return nil }
        var rest = t
        for v in verbs where rest.hasPrefix(v) { rest = String(rest.dropFirst(v.count)); break }
        for cut in [" on the ", " to the ", " on ", " to ", " in the ", " left", " right", " full", " top", " bottom", " center", " centre", " middle"] {
            if let r = rest.range(of: cut) { rest = String(rest[..<r.lowerBound]) }
        }
        for word in ["maximize", "maximise", "center", "centre", "fullscreen", "full screen"] where rest == word { rest = "" }
        rest = rest.replacingOccurrences(of: "the ", with: "")
        var args = ["position": pos]
        if !["", "this window", "window", "this", "it", "this app", "my window"].contains(rest) {
            args["app"] = rest.replacingOccurrences(of: " window", with: "")
        }
        return args
    }

    static func looksLikeURL(_ s: String) -> Bool {
        guard !s.contains(" ") else { return false }
        let tlds = [".com", ".org", ".net", ".io", ".dev", ".app", ".co", ".edu", ".gov", ".ai", ".me", ".tv", ".uk", ".in"]
        return s.hasPrefix("http") || tlds.contains { s.hasSuffix($0) || s.contains($0 + "/") }
    }
}

/// Lays out the open island's home widgets: wide widgets take a whole row; compact ones pair up side by side.
public enum WidgetLayout {
    public static func rows<ID: Equatable>(_ items: [(id: ID, compact: Bool)]) -> [[ID]] {
        var rows: [[ID]] = []
        var pending: ID?
        for item in items {
            if item.compact {
                if let p = pending { rows.append([p, item.id]); pending = nil } else { pending = item.id }
            } else {
                if let p = pending { rows.append([p]); pending = nil }
                rows.append([item.id])
            }
        }
        if let p = pending { rows.append([p]) }
        return rows
    }
}
