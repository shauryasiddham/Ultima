import AppKit
import ApplicationServices
import UltimaCore
import SystemKit
import Island

/// Carries out Jarvis's actions with Ultima's own controls. Every action is a fixed, known operation:
/// nothing here runs arbitrary scripts or shell commands. Quitting is always polite (apps ask to save).
final class Executor {
    struct Outcome {
        /// A chip in the island ("Volume 30%").
        var chip: String?
        /// Something to say (answers to "tell", or what went wrong).
        var say: String?
        var failed = false
    }

    struct Hooks {
        var showIsland: (IslandModel.Page) -> Void = { _ in }
        var forgetMemory: () -> Void = {}
    }

    let controls: SystemControls
    let model: IslandModel
    var hooks = Hooks()
    let files = FileWork()
    var allowPrompts = true

    /// Works out the question for a risky action, looking up exactly who or what it's about, and returns the
    /// action to run if the answer is yes. Calls back on the main thread.
    func prepare(_ a: AssistantAction, done: @escaping (Result<(question: String, action: AssistantAction), Brain.BrainError>) -> Void) {
        switch a.name {
        case "send_message":
            let text = (a["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { done(.failure(.init("What should the message say?", tryApple: false))); return }
            Messaging.find(a["to"] ?? "", .phone, allowPrompts: allowPrompts) { r in
                done(r.map { p in
                    let who = p.name.filter(\.isNumber) == p.address.filter(\.isNumber) || p.name == p.address ? p.name : "\(p.name) (\(p.address))"
                    return ("Text \(who): “\(text)”?", AssistantAction("send_message", ["name": p.name, "address": p.address, "text": text]))
                })
            }
        case "trash_file": files.trashQuestion(a, done: done)
        default: done(.success((label(a), a)))
        }
    }

    /// Runs any action except use_mac, calling back on the main thread when it's finished.
    func perform(_ a: AssistantAction, done: @escaping (Outcome) -> Void) {
        if FileWork.names.contains(a.name) { files.run(a, done: done); return }
        switch a.name {
        case "send_message":
            guard let address = a["address"], let text = a["text"] else { done(Outcome(failed: true)); return }
            Messaging.send(text, to: .init(name: a["name"] ?? address, address: address), done: done)
        case "write_email":
            let open = { (p: Messaging.Person?, note: String?) in
                let ok = Messaging.compose(to: p?.address, subject: a["subject"] ?? "", body: a["body"] ?? "")
                // Give the mail app a moment, in case the next step works in it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { done(ok ? Outcome(chip: "Email ready", say: note) : Outcome(say: "I couldn't open your mail app.", failed: true)) }
            }
            guard let to = a["to"], !to.isEmpty else { open(nil, nil); return }
            Messaging.find(to, .email, allowPrompts: allowPrompts) { r in
                switch r {
                case .success(let p): open(p, nil)
                case .failure(let e): open(nil, e.message + " I've left the address empty.")
                }
            }
        case "run_shortcut":
            Shortcuts.ready { done(self.run(a)) }
        default: done(run(a))
        }
    }

    init(controls: SystemControls, model: IslandModel) {
        self.controls = controls
        self.model = model
    }

    func label(_ a: AssistantAction) -> String {
        switch a.name {
        case "quit_all_apps": return a["except"].map { "Quit all apps except \($0)?" } ?? "Quit all open apps?"
        case "empty_trash": return "Empty the Trash? This can't be undone."
        case "restart": return "Restart your Mac now?"
        case "shut_down": return "Shut down your Mac now?"
        case "log_out": return "Log out now?"
        case "forget_memory": return "Forget everything I've remembered?"
        default: return "Go ahead with \(a.name.replacingOccurrences(of: "_", with: " "))?"
        }
    }

    func run(_ a: AssistantAction) -> Outcome {
        func pct(_ key: String = "percent") -> Double? { a[key].flatMap { Double($0.filter { $0.isNumber || $0 == "." }) }.map { min(100, max(0, $0)) / 100 } }
        func flag(_ key: String = "on") -> Bool { ["true", "yes", "on", "1"].contains((a[key] ?? "true").lowercased()) }

        switch a.name {
        case "set_volume":
            guard let v = pct() else { return Outcome(say: "What volume?", failed: true) }
            controls.setVolume(v, hud: true)
            return Outcome(chip: "Volume \(Int(v * 100))%")
        case "change_volume":
            let up = (a["direction"] ?? "up") != "down"
            controls.stepVolume(up: up, fine: false)
            controls.stepVolume(up: up, fine: false)
            return Outcome(chip: up ? "Louder" : "Quieter")
        case "mute":
            let on = flag()
            if SoundControl.isMuted() != on { controls.toggleMute(hud: true) }
            return Outcome(chip: on ? "Muted" : "Sound on")
        case "set_brightness":
            guard let v = pct() else { return Outcome(say: "What brightness?", failed: true) }
            controls.setBrightness(v, hud: true)
            return Outcome(chip: "Brightness \(Int(v * 100))%")
        case "change_brightness":
            let up = (a["direction"] ?? "up") != "down"
            controls.stepBrightness(up: up, fine: false)
            controls.stepBrightness(up: up, fine: false)
            return Outcome(chip: up ? "Brighter" : "Dimmer")
        case "set_keyboard_light":
            guard let v = pct() else { return Outcome(failed: true) }
            controls.setKeyboard(v, hud: true)
            return Outcome(chip: "Keyboard light \(Int(v * 100))%")
        case "mic_mute":
            if controls.micMuted != flag() { controls.toggleMic() }
            return Outcome(chip: flag() ? "Mic off" : "Mic on")
        case "open_app":
            guard let name = a["app"], let url = Apps.open(name) else { return Outcome(say: "I couldn't find an app called \(a["app"] ?? "that").", failed: true) }
            return Outcome(chip: "Opened \(Apps.displayName(url))")
        case "quit_app":
            guard let app = Apps.running(a["app"] ?? "") else { return Outcome(say: "\(a["app"]?.capitalized ?? "That app") isn't open.", failed: true) }
            let name = app.localizedName ?? "it"
            app.terminate()
            return Outcome(chip: "Quit \(name)")
        case "quit_all_apps":
            let keep = (a["except"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            var count = 0
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                let n = (app.localizedName ?? "").lowercased()
                guard app.bundleIdentifier != Bundle.main.bundleIdentifier, app.bundleIdentifier != "com.apple.finder",
                      !keep.contains(where: { n == $0 || n.contains($0) }) else { continue }
                if app.terminate() { count += 1 }
            }
            return Outcome(chip: "Quit \(count) app\(count == 1 ? "" : "s")")
        case "hide_app":
            guard let app = Apps.running(a["app"] ?? "") else { return Outcome(failed: true) }
            app.hide()
            return Outcome(chip: "Hid \(app.localizedName ?? "it")")
        case "arrange_window":
            let pos = a["position"] ?? "full"
            if let err = Windows.arrange(appName: a["app"], position: pos) { return Outcome(say: err, failed: true) }
            return Outcome(chip: "Window \(pos)")
        case "open_url":
            guard var s = a["url"]?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return Outcome(failed: true) }
            if !s.contains("://") { s = "https://" + s }
            guard let url = URL(string: s), ["http", "https"].contains(url.scheme ?? "") else { return Outcome(failed: true) }
            Apps.browse(url)
            return Outcome(chip: "Opened \(url.host ?? s)")
        case "web_search":
            let q = a["query"] ?? ""
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: q)]
            if let url = c.url { Apps.browse(url) }
            return Outcome(chip: "Searched")
        case "open_folder":
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let f = (a["folder"] ?? "home").lowercased()
            let url: URL
            switch f {
            case "downloads": url = home.appendingPathComponent("Downloads")
            case "documents": url = home.appendingPathComponent("Documents")
            case "desktop": url = home.appendingPathComponent("Desktop")
            case "applications": url = URL(fileURLWithPath: "/Applications")
            case "trash": url = home.appendingPathComponent(".Trash")
            case "home": url = home
            default: url = URL(fileURLWithPath: (f as NSString).expandingTildeInPath)
            }
            guard !ScreenSafety.isProtected(url.path) else { return Outcome(say: "I'm not allowed to open that folder.", failed: true) }
            NSWorkspace.shared.open(url)
            return Outcome(chip: "Opened \(url.lastPathComponent)")
        case "dark_mode":
            SystemToggles.setDarkMode(flag())
            return Outcome(chip: flag() ? "Dark mode" : "Light mode")
        case "wifi":
            SystemToggles.setWiFi(flag())
            return Outcome(chip: "Wi-Fi \(flag() ? "on" : "off")")
        case "bluetooth":
            SystemToggles.setBluetooth(flag())
            return Outcome(chip: "Bluetooth \(flag() ? "on" : "off")")
        case "keep_awake":
            if SystemToggles.isKeepingAwake != flag() { controls.toggleKeepAwake() }
            return Outcome(chip: flag() ? "Staying awake" : "Can sleep")
        case "media":
            let cmd = (a["command"] ?? "playpause").lowercased()
            let playing = model.nowPlaying?.isPlaying
            if (cmd == "play" && playing == true) || (cmd == "pause" && playing == false) { return Outcome(chip: cmd == "play" ? "Playing" : "Paused") }
            MediaKeys.press(cmd == "next" ? .next : cmd == "previous" ? .previous : .playPause)
            return Outcome(chip: ["next": "Next track", "previous": "Previous track", "pause": "Paused"][cmd] ?? "Playing")
        case "timer":
            guard let secs = a["seconds"].flatMap(Double.init), secs >= 1 else { return Outcome(failed: true) }
            model.startTimer(seconds: min(secs, 86_400), label: a["label"] ?? "")
            return Outcome(chip: "Timer \(DurationText.clock(secs))")
        case "lock_screen":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { SystemActions.lockScreen() }
            return Outcome(chip: "Locking")
        case "sleep":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { SystemActions.sleep() }
            return Outcome(chip: "Sleeping")
        case "screenshot":
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Screenshot \(df.string(from: Date())).png").path
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { _ = Shell.run("/usr/sbin/screencapture", ["-i", path]) }
            return Outcome(chip: "Screenshot")
        case "cleaning_mode":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [controls] in controls.startCleaning() }
            return Outcome(chip: "Cleaning mode")
        case "speed_test":
            controls.runSpeedTest()
            return Outcome(chip: "Speed test")
        case "run_shortcut":
            guard let name = a["name"], let real = Shortcuts.match(name) else { return Outcome(say: "I couldn't find a shortcut called \(a["name"] ?? "that").", failed: true) }
            _ = Shell.run("/usr/bin/shortcuts", ["run", real])
            return Outcome(chip: "Ran \(real)")
        case "copy_text":
            SystemActions.copyToClipboard(a["text"] ?? "")
            return Outcome(chip: "Copied")
        case "show_island":
            let page: IslandModel.Page = ["controls": .controls, "apps": .apps][a["page"] ?? ""] ?? .home
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [hooks] in hooks.showIsland(page) }
            return Outcome(chip: "Island")
        case "tell":
            return Outcome(say: tell(a["what"] ?? ""))
        case "empty_trash":
            SystemActions.emptyTrash()
            return Outcome(chip: "Trash emptied")
        case "restart":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SystemActions.restart() }
            return Outcome(chip: "Restarting")
        case "shut_down":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SystemActions.shutDown() }
            return Outcome(chip: "Shutting down")
        case "log_out":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SystemActions.logOut() }
            return Outcome(chip: "Logging out")
        case "forget_memory":
            hooks.forgetMemory()
            return Outcome(chip: "Memory cleared")
        default:
            return Outcome(say: "I can't do that yet.", failed: true)
        }
    }

    private func tell(_ what: String) -> String {
        let w = what.lowercased()
        let f = DateFormatter()
        if w.contains("time") { f.timeStyle = .short; f.dateStyle = .none; return "It's \(f.string(from: Date()))." }
        if w.contains("date") || w.contains("day") { f.dateStyle = .full; f.timeStyle = .none; return "It's \(f.string(from: Date()))." }
        if w.contains("battery") {
            model.refreshBatteryNow()
            guard let b = model.battery else { return "This Mac has no battery." }
            return "Battery's at \(b.percent)%\(b.charging ? " and charging" : (b.onAC ? ", plugged in" : ""))."
        }
        if w.contains("volume") { controls.refresh(); return controls.muted ? "Sound is muted." : "Volume is at \(Int((controls.volume * 100).rounded()))%." }
        if w.contains("bright") { controls.refresh(); return controls.brightness.map { "Brightness is at \(Int(($0 * 100).rounded()))%." } ?? "I can't read the brightness." }
        if w.contains("app") {
            let names = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
            return "Open now: " + names.joined(separator: ", ") + "."
        }
        if w.contains("wifi") || w.contains("wi-fi") { return SystemToggles.isWiFiOn() == true ? "Wi-Fi is on." : "Wi-Fi is off." }
        return "I'm not sure."
    }
}

// MARK: - Apps

enum Apps {
    static let aliases: [String: String] = [
        "chrome": "Google Chrome", "vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "code": "Visual Studio Code",
        "settings": "System Settings", "system preferences": "System Settings", "preferences": "System Settings",
        "word": "Microsoft Word", "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint", "outlook": "Microsoft Outlook",
        "teams": "Microsoft Teams", "app store": "App Store", "facetime": "FaceTime", "imessage": "Messages", "messages": "Messages",
        "terminal": "Terminal", "activity monitor": "Activity Monitor", "photoshop": "Adobe Photoshop", "edge": "Microsoft Edge",
        "itunes": "Music", "apple music": "Music", "calculator": "Calculator", "claude": "Claude",
    ]

    /// Your choice of app for each kind of job (Settings › Jarvis › My apps).
    static let choicesKey = "jarvisApps"
    static var choices: MyApps { MyApps(UserDefaults.standard.dictionary(forKey: choicesKey) as? [String: String] ?? [:]) }

    /// "notes" → your notes app, "chrome" → Google Chrome.
    static func real(_ name: String) -> String {
        let n = choices.resolve(name)
        return aliases[n.lowercased()] ?? n
    }

    /// Opens a page in your chosen browser, or the Mac's default one.
    static func browse(_ url: URL) {
        if let name = choices.chosen["browser"], let app = find(name) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.open(url) }
    }

    static func running(_ name: String) -> NSRunningApplication? {
        let n = real(name).lowercased()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return apps.first { ($0.localizedName ?? "").lowercased() == n }
            ?? apps.first { ($0.localizedName ?? "").lowercased().hasPrefix(n) }
            ?? apps.first { ($0.localizedName ?? "").lowercased().contains(n) }
    }

    static func find(_ name: String) -> URL? {
        if let r = running(name), let url = r.bundleURL { return url }
        let n = real(name).lowercased()
        let fm = FileManager.default
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                    fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var best: (URL, Int)?
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let base = String(item.dropLast(4)).lowercased()
                let score = base == n ? 3 : base.hasPrefix(n) ? 2 : (base.contains(n) ? 1 : 0)
                if score > (best?.1 ?? 0) { best = (URL(fileURLWithPath: dir).appendingPathComponent(item), score) }
            }
        }
        return best?.0
    }

    /// Every app in the usual folders, by name.
    static func installedNames(appleToo: Bool = true) -> [String] {
        let fm = FileManager.default
        return (["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
                + (appleToo ? ["/System/Applications", "/System/Applications/Utilities"] : [])).flatMap { dir in
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }.sorted()
        }
    }

    /// Opens an app or brings it forward (even if all its windows are closed), and returns where it lives.
    static func open(_ name: String) -> URL? {
        guard let url = find(name) else { return nil }
        NSWorkspace.shared.runningApplications.first { $0.bundleURL == url }?.unhide()
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return url
    }

    static func sameApp(_ app: NSRunningApplication, _ name: String) -> Bool {
        let n = real(name).lowercased(), shown = (app.localizedName ?? "").lowercased()
        let file = app.bundleURL.map { displayName($0).lowercased() } ?? ""
        return shown.contains(n) || file.contains(n)
    }

    static func displayName(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
}

// MARK: - Shortcuts

enum Shortcuts {
    /// `shortcuts list` takes about a second, and actions run on the main thread, so the list is loaded in the
    /// background while you talk (`warm()`) and only fetched on the spot if it isn't ready yet.
    private static var cached: [String] = []
    private static let queue = DispatchQueue(label: "ultima.shortcuts", qos: .utility)

    static func warm() {
        queue.async {
            let list = load()
            DispatchQueue.main.async { if !list.isEmpty { cached = list } }
        }
    }

    private static func load() -> [String] {
        guard let out = Shell.output("/usr/bin/shortcuts", ["list"]) else { return [] }
        return out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Calls back on the main thread once the list is there, without making the island wait for it.
    static func ready(_ done: @escaping () -> Void) {
        guard cached.isEmpty else { done(); return }
        queue.async {
            let list = load()
            DispatchQueue.main.async { if !list.isEmpty { cached = list }; done() }
        }
    }

    static func match(_ name: String) -> String? {
        let all = cached.isEmpty ? load() : cached
        if cached.isEmpty { cached = all }
        let n = name.lowercased()
        return all.first { $0.lowercased() == n } ?? all.first { $0.lowercased().hasPrefix(n) } ?? all.first { $0.lowercased().contains(n) }
    }
}

// MARK: - Media keys (whatever is playing: Music, Spotify, a browser…)

enum MediaKeys {
    enum Key: Int32 { case playPause = 16, next = 17, previous = 18 }

    static func press(_ key: Key) {
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key.rawValue << 16) | ((down ? 0xA : 0xB) << 8))
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            e?.cgEvent?.post(tap: .cghidEventTap)
        }
        post(down: true)
        post(down: false)
    }
}

// MARK: - Windows (Accessibility)

enum Windows {
    /// Moves the app's front window to a half of the screen, fills it, or centers it. Returns an error to say, or nil.
    static func arrange(appName: String?, position: String) -> String? {
        let app = appName.flatMap { Apps.running($0) } ?? NSWorkspace.shared.frontmostApplication
        guard let app else { return "I couldn't find that window." }
        guard AXIsProcessTrusted() else { return "I need Accessibility to move windows." }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.8)
        var value: CFTypeRef?
        var window: AXUIElement?
        if AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &value) == .success, let v = value {
            window = (v as! AXUIElement)
        } else if AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &value) == .success, let list = value as? [AXUIElement] {
            window = list.first
        }
        guard let window else { return "\(app.localizedName ?? "That app") has no window open." }
        guard let screen = NSScreen.main ?? NSScreen.screens.first, let primary = NSScreen.screens.first else { return "No screen." }
        let v = screen.visibleFrame
        var r: CGRect
        switch position {
        case "left": r = CGRect(x: v.minX, y: v.minY, width: v.width / 2, height: v.height)
        case "right": r = CGRect(x: v.midX, y: v.minY, width: v.width / 2, height: v.height)
        case "top": r = CGRect(x: v.minX, y: v.midY, width: v.width, height: v.height / 2)
        case "bottom": r = CGRect(x: v.minX, y: v.minY, width: v.width, height: v.height / 2)
        case "center": r = CGRect(x: v.midX - v.width * 0.35, y: v.midY - v.height * 0.4, width: v.width * 0.7, height: v.height * 0.8)
        default: r = v
        }
        // Accessibility uses a top-left origin on the primary screen.
        var origin = CGPoint(x: r.minX, y: primary.frame.height - r.maxY)
        var size = CGSize(width: r.width, height: r.height)
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
        if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s) }
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
        app.activate()
        return nil
    }
}
