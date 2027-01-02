import AppKit
import SwiftUI
import Island
import DesignSystem
import Assistant

/// Developer-only launch flags so changes can be checked without touching the keyboard.
/// Inert unless Ultima is launched with these arguments (normal launches never pass them).
///
///   --show-command-bar           open the command bar
///   --query "text"               type text into it
///   --move N                     move the selection N rows
///   --show-settings              open Settings (add --settings-pane "Command Bar" to pick a pane)
///   --show-onboarding            open the welcome window
///   --check-updates              run a visible update check
///   --island-demo                fill the island with a timer, a song and a toast
///   --expand-island              open the island as if hovered
///   --island-page NAME           home, controls, apps or camera (with --expand-island)
///   --hud KIND                   show the pop-up: volume, brightness, keyboard or mic
///   --hud-style STYLE            pop-up style for --hud: segments, bar, wings, slim, big (saved)
///   --device-demo                show a "device connected" alert with a battery ring
///   --cleaning-demo              show the cleaning-mode banner (does NOT block the keyboard)
///   --ask "question"             open the command bar and ask the AI (Tab)
///   --assistant "request"        give Jarvis a typed request (it really runs it; use harmless ones)
///   --assistant-demo PHASE       show Jarvis in the island: listening, thinking, answer or confirm
///   --screen-test FILE|read      log what Jarvis sees of the app in front, or play back steps from a JSON list of
///                                replies (no Claude; anything that would ask first is answered "no")
///   --spoken                     with --assistant: treat the request as dictated (words may be misheard)
///   --dictation-test DIR         run the recordings (.caf) in a folder through the old and new dictation, log both, quit
///   --type-test TEXT             open Jarvis's text box, type TEXT into it, log who has the keyboard, then send it
///   --card-test FILE             show a card from a JSON file
///   --card-picture FILE          save the card on screen as a picture at the end of --wait (with --card-test or --assistant)
///   --ready                      with --assistant: start Claude 2.5 s before asking, as holding the talk key does
///   --get-voice                    download the natural voice and quit
///   --click-test                   press every button (centre and corners) and slide off again, so nothing happens; lists the dead ones
///   --motion-test DIR            film the real island opening, closing, popping up and answering; log stutters and typing focus
///   --voice-test FILE.caf        save what the assistant's voice sounds like, silently
///   --real                       with --snapshot: also save each window as the screen shows it
///   --tall                       with --snapshot: stretch the settings window so the whole pane shows
///   --ring-test                  ring a spot on screen, as "show me how" does
///   --reminder-test TEXT         show a reminder as if it were due now
///   --fan-test                   run the supervised fan-control test and print the result
///   --autoquit-test BUNDLE_ID    pretend an hour passed and run that one app's auto-quit rule
///   --onboarding-step N          open the welcome tour at step N (with --show-onboarding)
///   --snapshot /path/to/dir      after a moment, save each visible Ultima window as a PNG
///                                (renders Ultima's own views; needs no Screen Recording permission)
enum DevHooks {
    static let args = ProcessInfo.processInfo.arguments
    static var isActive: Bool {
        args.contains { $0.hasPrefix("--show-") || ["--snapshot", "--island-demo", "--expand-island", "--ask", "--fan-test", "--autoquit-test", "--hud", "--device-demo", "--cleaning-demo", "--island-page", "--assistant", "--assistant-demo", "--fullscreen-test", "--hud-fullscreen-test", "--page-test", "--mic-test", "--stress", "--screen-test", "--dictation-test", "--type-test", "--card-test", "--ring-test", "--reminder-test", "--voice-test", "--motion-test", "--get-voice", "--click-test", "--phone-link"].contains($0) }
    }

    static func value(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func run(_ app: AppDelegate) {
        var delay = 0.6
        if args.contains("--show-onboarding") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.showOnboarding() }
        }
        if args.contains("--check-updates") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.updates.checkForUpdates() }
            delay += 4
        }
        if args.contains("--show-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.showSettings() }
        }
        if args.contains("--show-command-bar") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                app.commandBar.show()
                if let q = value("--query") { app.commandBar.engine.query = q }
            }
            delay += 0.8
            if let n = value("--move").flatMap(Int.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.commandBar.engine.move(n) }
                delay += 0.4
            }
            if args.contains("--enter") {   // presses Return on the selected row (really runs it: use harmless ones)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    if app.commandBar.engine.perform(.primary) { app.commandBar.hide() }
                }
                delay += 1.0
            }
        }
        if args.contains("--island-demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let m = app.island.model
                m.startTimer(seconds: 299, label: "Tea")
                m.nowPlaying = IslandModel.NowPlaying(player: .music, title: "Clair de Lune", artist: "Claude Debussy",
                                                      isPlaying: true, artwork: nil)
            }
            delay = max(delay, 1.2 + (value("--wait").flatMap(Double.init) ?? 0))
        }
        if args.contains("--expand-island") {
            let page = value("--island-page").flatMap(IslandModel.Page.init(rawValue:)) ?? .home
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                app.island.model.page = page
                app.island.open()
            }
            delay += 1.2
        }
        if let style = value("--hud-style").flatMap(IslandAppearance.HUDStyle.init(rawValue:)) {
            app.island.appearance.hudStyle = style   // saved like a Settings change; scripts reset it afterwards
        }
        if let kind = value("--hud") {
            let k: IslandModel.HUD.Kind = ["brightness": .brightness, "keyboard": .keyboard, "mic": .mic][kind] ?? .volume
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.island.model.showHUD(k, value: 0.62, muted: k == .mic) }
            delay -= 0.5   // it is gone again after about a second
        }
        if args.contains("--device-demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                app.island.model.showToast(symbol: "headphones", tint: Color(red: 0.45, green: 0.7, blue: 1), title: "Dyson Ontrac",
                                           subtitle: "Connected", duration: 6, ring: 0.7, pulse: true)
            }
            delay += 1.6
        }
        if args.contains("--cleaning-demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.island.model.previewCleaning(seconds: 105) }
            delay += 1.0
        }
        if let q = value("--ask") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                app.commandBar.show()
                app.commandBar.engine.query = q
                app.commandBar.engine.askAI()
            }
            delay += Double(value("--wait").flatMap(Double.init) ?? 8)
        }
        if let phase = value("--assistant-demo") {
            let p: IslandModel.AssistantState.Phase = ["typing": .typing, "listening": .listening, "thinking": .thinking, "confirm": .confirm][phase] ?? .answer
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.jarvis.preview(p) }
            delay += 1.0
        }
        if let q = value("--assistant") {
            app.jarvis.logSteps { FileHandle.standardError.write(("jarvis: " + $0 + "\n").data(using: .utf8)!) }
            if args.contains("--ready") { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.jarvis.testGetReady() }; delay += 2.5 }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let spoken = args.contains("--spoken")
                if spoken { app.jarvis.prepareDictation() }   // loads the app names, as holding the talk key does
                DispatchQueue.main.asyncAfter(deadline: .now() + (spoken ? 1 : 0)) { app.jarvis.ask(q, spoken: spoken) }
            }
            delay += Double(value("--wait").flatMap(Double.init) ?? 8)
        }
        if args.contains("--get-voice") {   // downloads the natural voice, as the button in Settings does
            NaturalVoice.shared.install()
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                FileHandle.standardError.write("natural voice: \(NaturalVoice.shared.state)\n".data(using: .utf8)!)
                switch NaturalVoice.shared.state { case .ready, .failed: NSApp.terminate(nil); default: break }
            }
        }
        if let f = value("--voice-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                app.jarvis.saveVoice("Put the kettle on and remind me to call the dentist at four thirty tomorrow afternoon. The weather in Singapore is thirty one degrees.", to: URL(fileURLWithPath: f)) {
                    FileHandle.standardError.write("voice: \($0)\n".data(using: .utf8)!)
                    app.jarvis.testPlaying { FileHandle.standardError.write("voice: \($0)\n".data(using: .utf8)!) }
                }
            }
            delay += 3
        }
        if let f = value("--card-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.jarvis.logSteps { FileHandle.standardError.write(("jarvis: " + $0 + "\n").data(using: .utf8)!) }; app.jarvis.cards.testShow(f) }
            delay += 2.5
        }
        if args.contains("--ring-test") { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.jarvis.testRing() }; delay += 1.2 }
        if let t = value("--reminder-test") { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.jarvis.testReminder(t) }; delay += 2 }
        if let f = value("--card-picture") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { app.jarvis.cards.testPicture(f) { FileHandle.standardError.write("card picture: \($0)\n".data(using: .utf8)!) } }
            delay += 1.5
        }
        if let file = value("--screen-test") {
            let script = FileManager.default.contents(atPath: file)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }?
                .compactMap { (try? JSONSerialization.data(withJSONObject: $0)).flatMap { String(data: $0, encoding: .utf8) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                app.jarvis.testScreen(script: script, log: { FileHandle.standardError.write(($0 + "\n").data(using: .utf8)!) }) { NSApp.terminate(nil) }
            }
        }
        let note: (String) -> Void = { FileHandle.standardError.write(($0 + "\n").data(using: .utf8)!) }
        if let dir = value("--dictation-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { app.jarvis.testDictation(dir, log: note) { NSApp.terminate(nil) } }
        }
        if let text = value("--type-test") {
            let steps: [(Double, String, () -> Void)] = [
                (1.5, "before", { app.jarvis.startTyping() }),
                (2.5, "open", { app.island.testType(text, enter: false) }),
                (4.5, "typed: \(text)", { app.island.testType("", enter: true) }),
                (5.0, "sent", {}), (6.5, "after", {}),
            ]
            for (t, name, act) in steps {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { note("\(name): \(app.island.typingState)"); act() }
            }
            delay = max(delay, 2.4)
        }
        if args.contains("--fan-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                app.fans.runControlTest { result in
                    FileHandle.standardError.write("fan-test: \(result)\n".data(using: .utf8)!)
                }
            }
        }
        if let id = value("--autoquit-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                app.autoQuit.check(only: id)
                app.autoQuit.check(now: Date().addingTimeInterval(3600), only: id)
                let r = app.autoQuit.recent.first.map { "asked \($0.appName) to quit (\($0.reason))" } ?? "nothing quit"
                FileHandle.standardError.write("autoquit-test: \(r)\n".data(using: .utf8)!)
            }
        }
        if args.contains("--fullscreen-test") { fullScreenTest(app) }
        if let dir = value("--hud-fullscreen-test") { hudFullScreenTest(app, dir: dir) }
        if let dir = value("--page-test") { pageTest(app, dir: dir) }
        if let f = value("--phone-link") {   // the link for an emulator or a phone on a cable, without scanning
            PhoneLink.shared.start()
            try? PhoneLink.shared.link(hosts: ["10.0.2.2", "127.0.0.1"])?.write(toFile: f, atomically: true, encoding: .utf8)
        }
        if args.contains("--click-test") { clickTest(app) }
        if let dir = value("--motion-test") { motionTest(app, dir: dir) }
        if let rounds = value("--stress").flatMap(Int.init) { stressTest(app, rounds: rounds) }
        if args.contains("--mic-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                Assistant.microphoneSelfTest(cycles: 4) { FileHandle.standardError.write("mic-test: \($0)\n".data(using: .utf8)!) }
            }
        }
        if let dir = value("--snapshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.8) { snapshot(to: dir) }
        }
    }

    /// Memory used by this process right now, in MB (the same number Activity Monitor shows).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// Repeats everyday actions many times and logs memory after each kind, to find what makes memory grow.
    /// Phases: island open/close with page switches, volume pop-ups, toasts, command bar searches.
    static func stressTest(_ app: AppDelegate, rounds: Int) {
        func log(_ s: String) { FileHandle.standardError.write("stress: \(s)\n".data(using: .utf8)!) }
        let m = app.island.model
        let queries = ["saf", "2*(3+4)", "settings", "clip", "timer 5m", "keep awake", "define cat", "ps", "win", "@a"]
        let phases: [(String, Double, (Int) -> Void)] = [
            ("island", 0.5, { i in
                if i % 2 == 0 { app.island.open() } else { withAnimation(Motion.island) { m.expanded = false } }
                m.page = [.home, .controls, .apps][i % 3]
            }),
            ("hud", 0.12, { i in m.showHUD(i % 2 == 0 ? .volume : .brightness, value: Double(i % 16) / 16) }),
            ("hudsame", 0.12, { i in m.showHUD(.volume, value: Double(i % 16) / 16) }),
            ("hudgap", 1.3, { i in m.showHUD(.volume, value: Double(i % 16) / 16) }),
            ("toast", 0.3, { i in m.showToast(symbol: "checkmark.circle.fill", tint: .green, title: "Test \(i)", subtitle: "Stress", duration: 0.25) }),
            ("commandbar", 0.35, { i in
                if i % 2 == 0 { app.commandBar.show(); app.commandBar.engine.query = queries[(i / 2) % queries.count] }
                else { app.commandBar.hide() }
            }),
            ("cbshow", 0.35, { i in i % 2 == 0 ? app.commandBar.show() : app.commandBar.hide() }),
            ("cbquery", 0.2, { i in
                if !app.commandBar.isVisible { app.commandBar.show() }
                app.commandBar.engine.query = queries[i % queries.count]
            }),
        ]
        // --phases a,b picks some phases (default: all), in the order given.
        let wanted = value("--phases")?.split(separator: ",").map(String.init)
        let chosen = wanted.map { w in w.compactMap { n in phases.first { $0.0 == n } } } ?? phases
        var t = 1.5
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { log(String(format: "start %.1f MB", footprintMB())) }
        for (name, step, action) in chosen {
            for i in 0..<rounds {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { action(i) }
                t += step
            }
            t += 2
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { log(String(format: "after %@ x%d: %.1f MB", name, rounds, footprintMB())) }
            t += 0.5
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 1) { log("done"); NSApp.terminate(nil) }
    }

    /// Opens the island and clicks through its tabs, saving island frames every 30 ms to DIR, to check page transitions.
    static func pageTest(_ app: AppDelegate, dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let start = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { app.island.open() }
        for (t, page) in [(1.4, IslandModel.Page.controls), (2.6, .apps), (3.8, .home)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { withAnimation(Motion.island) { app.island.model.page = page } }
        }
        var frame = 0
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            let t = Date().timeIntervalSince(start)
            guard t > 1.3, t < 4.6 else { return }
            for window in NSApp.windows where window is NSPanel && window.isVisible && String(describing: type(of: window)).contains("Island") {
                guard let view = window.contentView else { continue }
                // Just the island itself (top centre), so frames come fast enough to see the motion.
                let b = view.bounds, h: CGFloat = 330
                let area = NSRect(x: b.midX - 280, y: view.isFlipped ? 0 : b.maxY - h, width: 560, height: h)
                guard let rep = view.bitmapImageRepForCachingDisplay(in: area) else { continue }
                view.cacheDisplay(in: area, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: String(format: "%@/f%03d-%.2f.png", dir, frame, t)))
                }
            }
            frame += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { NSApp.terminate(nil) }
    }

    /// Presses every button of the island and Settings at its centre and corners, then slides off it so nothing happens.
    /// Launch with `open -n -g … --args --click-test --tall`, so that reading the buttons uses Ultima's own permission.
    static func clickTest(_ app: AppDelegate) {
        let out = value("--click-test") ?? "/tmp/click-test.txt"
        FileManager.default.createFile(atPath: out, contents: nil)
        let file = FileHandle(forWritingAtPath: out)
        func log(_ s: String) { file?.write((s + "\n").data(using: .utf8)!) }
        var presses = 0, places: [(String, String, NSPoint)] = []
        PressProbe.seen = { presses += 1 }

        @MainActor func buttons(in window: NSWindow) -> [(String, CGRect)] {
            var found: [(String, CGRect)] = [], roles: [String: Int] = [:], native = 0
            func walk(_ e: Any, _ depth: Int) {
                guard let o = e as? NSObject, depth < 60 else { return }
                func get(_ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
                let role = (get("accessibilityRole") as? String) ?? "-"
                roles[role, default: 0] += 1
                if ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSlider"].contains(role), let b = (get("accessibilityFrame") as? NSValue)?.rectValue {
                    let name = ["accessibilityLabel", "accessibilityTitle", "accessibilityHelp"].compactMap { get($0) as? String }.first { !$0.isEmpty } ?? "?"
                    guard name != "?" else { return }   // parts of scroll bars
                    // Apple's own controls: is the control itself on top there?
                    if role != "AXButton" || String(describing: type(of: o)).hasPrefix("NS") {
                        let p = NSPoint(x: b.midX - window.frame.minX, y: b.midY - window.frame.minY)
                        let hit = window.contentView?.superview?.hitTest(p)
                        places.append((role, name, p))
                        if !(hit is NSControl) { log("?    \(role) \(name) \(Int(b.width))x\(Int(b.height)) at \(Int(p.x)),\(Int(p.y)): hits \(hit.map { String(describing: type(of: $0)) } ?? "nothing") (is \(type(of: o)))") } else { native += 1 }
                        return
                    }
                    found.append((name, b.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)))
                    return
                }
                for c in get("accessibilityChildren") as? [Any] ?? [] { walk(c, depth + 1) }
            }
            if let v = window.contentView?.superview ?? window.contentView { walk(v, 0) }
            log("   \(native) of Apple's controls ok (\(roles.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", ")))")
            return found
        }
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint, _ w: NSWindow) {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
        }
        @MainActor func check(_ name: String, _ w: NSWindow) async {
            let all = buttons(in: w)
            for b in all { places.append(("AXButton", b.0, NSPoint(x: b.1.midX, y: b.1.midY))) }
            log("== \(name): \(all.count) buttons")
            for (title, b) in all where b.width > 4 && b.height > 4 {
                let spots = [("centre", b.midX, b.midY), ("top left", b.minX + 3, b.maxY - 3), ("top right", b.maxX - 3, b.maxY - 3),
                             ("bottom left", b.minX + 3, b.minY + 3), ("bottom right", b.maxX - 3, b.minY + 3)]
                var dead: [String] = []
                for (spot, x, y) in spots {
                    let before = presses
                    for hold in [45, 200] where presses == before {   // once more, slower, in case the app was busy
                        mouse(.leftMouseDown, NSPoint(x: x, y: y), w)
                        try? await Task.sleep(for: .milliseconds(hold))
                        mouse(.leftMouseDragged, NSPoint(x: -900, y: -900), w)
                        try? await Task.sleep(for: .milliseconds(15))
                        mouse(.leftMouseUp, NSPoint(x: -900, y: -900), w)
                        try? await Task.sleep(for: .milliseconds(25))
                    }
                    if presses == before { dead.append(spot) }
                }
                // Apple's own buttons don't report presses; being on top is what counts.
                if dead.count == 5, let hit = w.contentView?.superview?.hitTest(NSPoint(x: b.midX, y: b.midY)), String(describing: type(of: hit)).contains("AppKitButton") {
                    log("apple \(title)\((hit as? NSControl)?.isEnabled == false ? " (switched off)" : "")"); continue
                }
                log("\(dead.isEmpty ? "ok  " : dead.count == 5 ? "DEAD" : "part") \(title) \(Int(b.width))x\(Int(b.height))\(dead.isEmpty || dead.count == 5 ? "" : " dead: " + dead.joined(separator: ", "))")
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            // SwiftUI only describes its buttons once something asks for them, as VoiceOver would.
            let me = getpid()
            _ = await Task.detached { () -> Int in
                let e = AXUIElementCreateApplication(me)
                AXUIElementSetAttributeValue(e, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                var v: AnyObject?
                return Int(AXUIElementCopyAttributeValue(e, kAXWindowsAttribute as CFString, &v).rawValue)
            }.value
            app.island.open()
            app.island.model.startTimer(seconds: 299, label: "Tea")
            try? await Task.sleep(for: .seconds(6))   // the timer's own pop-up goes first
            if let w = NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("IslandPanel") }) {
                for page in [IslandModel.Page.home, .controls, .apps] {
                    app.island.open()
                    app.island.model.page = page
                    try? await Task.sleep(for: .seconds(1))
                    await check("Island \(page)", w)
                }
            }
            app.showSettings()
            try? await Task.sleep(for: .seconds(1.2))
            NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }?.setContentSize(NSSize(width: 780, height: 3600))
            for pane in SettingsView.Pane.allCases {
                NotificationCenter.default.post(name: SettingsView.goTo, object: pane)
                try? await Task.sleep(for: .seconds(0.9))
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { continue }
                places = []
                await check("Settings \(pane.title)", w)
                func click(_ p: NSPoint) async {
                    mouse(.leftMouseDown, p, w); try? await Task.sleep(for: .milliseconds(40)); mouse(.leftMouseUp, p, w)
                    try? await Task.sleep(for: .milliseconds(500))
                }
                if pane == .island {   // really switch every widget and its size, then put your layout back
                    let a = app.island.appearance, mine = a.layout
                    for (role, name, p) in places where (role == "AXCheckBox" && mine.contains { $0.kind.title == name }) || name == "Small" || name == "Wide" {
                        let before = a.layout.map { "\($0.kind) \($0.enabled) \($0.wide)" }
                        await click(p)
                        let changed = before != a.layout.map { "\($0.kind) \($0.enabled) \($0.wide)" }
                        log("real click \(name) at \(Int(p.y)): \(changed ? "works" : "no change")")
                        a.layout = mine
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                }
                if pane == .ai {
                    let mine = app.ai.preferred
                    for (role, name, p) in places where role == "AXRadioButton" { await click(p); log("real click \(name): now \(app.ai.preferred)") }
                    app.ai.preferred = mine
                }
                if pane == .general, let p = places.first(where: { $0.1 == "Show Welcome Tour" })?.2 {
                    let n = NSApp.windows.filter(\.isVisible).count
                    await click(p)
                    log("real click Show Welcome Tour: \(NSApp.windows.filter(\.isVisible).count > n ? "opens" : "nothing")")
                    NSApp.windows.first { $0.isVisible && $0.title.contains("Welcome") }?.orderOut(nil)
                }
                if pane == .updates || pane == .jarvis || pane == .general {
                    for (_, name, p) in places where ["Show Welcome Tour", "Check Now", "Preview Voice", "Clear Memory…"].contains(name) {
                        log("\(name) has \(w.contentView?.superview?.hitTest(p).map { String(describing: type(of: $0)) } ?? "nothing") on top")
                    }
                }
            }
            // Real clicks down the menu: does each one open its page?
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
                w.setContentSize(NSSize(width: 780, height: 600))
                try? await Task.sleep(for: .seconds(0.6))
                for pane in SettingsView.Pane.allCases.reversed() {
                    var spot: NSRect?
                    func find(_ e: Any, _ depth: Int) {
                        guard spot == nil, let o = e as? NSObject, depth < 60 else { return }
                        func get(_ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
                        let words = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { get($0) as? String }
                        if words.contains(pane.title), let b = (get("accessibilityFrame") as? NSValue)?.rectValue, b.maxX - w.frame.minX < 200 { spot = b; return }
                        for c in get("accessibilityChildren") as? [Any] ?? [] { find(c, depth + 1) }
                    }
                    if let v = w.contentView { find(v, 0) }
                    // The Original look's menu is one of Apple's lists.
                    func list(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(list).first }
                    if spot == nil, let t = w.contentView.flatMap(list), let i = SettingsView.Pane.allCases.firstIndex(of: pane), i < t.numberOfRows {
                        spot = w.convertToScreen(t.convert(t.rect(ofRow: i), to: nil))
                    }
                    guard let b = spot else { log("menu \(pane.title): not found"); continue }
                    let p = NSPoint(x: b.midX - w.frame.minX, y: b.midY - w.frame.minY)
                    mouse(.leftMouseDown, p, w); try? await Task.sleep(for: .milliseconds(40)); mouse(.leftMouseUp, p, w)
                    try? await Task.sleep(for: .seconds(0.5))
                    log("menu \(pane.title): \(w.title == pane.title ? "opens" : "DEAD, still \(w.title)")")
                }
            }
            log("done")
            NSApp.terminate(nil)
        }
    }

    /// Films the island as the screen shows it, logs every stutter, and checks the command bar can be typed in after a change of look.
    static func motionTest(_ app: AppDelegate, dir: String) {
        func log(_ s: String) { FileHandle.standardError.write("motion: \(s)\n".data(using: .utf8)!) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(f, to: Capture.self)
        let film = dir != "none"
        var shots: [(String, CGImage)] = [], now = "start", since = Date(), last = Date()
        let m = app.island.model
        func at(_ t: Double, _ name: String, _ act: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                now = name; since = Date()
                act()
                log(String(format: "%@: the action itself took %.0f ms", name, Date().timeIntervalSince(since) * 1000))
            }
        }
        at(1.0, "open") { app.island.open() }
        at(2.4, "page") { withAnimation(Motion.island) { m.page = .controls } }
        at(3.6, "close") { withAnimation(Motion.island) { m.expanded = false } }
        at(5.0, "hud") { m.showHUD(.volume, value: 0.4) }
        at(7.2, "answer") { app.jarvis.preview(.answer); app.jarvis.testPlaying { _ in } }
        at(9.5, "done") {}
        Timer.scheduledTimer(withTimeInterval: film ? 0.025 : 0.004, repeats: true) { _ in
            let t = Date(), gap = t.timeIntervalSince(last)
            if gap > (film ? 0.06 : 0.02) { log(String(format: "stutter %.0f ms, %.2f s into %@", gap * 1000, t.timeIntervalSince(since), now)) }
            last = t
            guard film, now != "start", now != "done", t.timeIntervalSince(since) < (now == "hud" ? 1.6 : 0.8) else { return }
            guard let w = NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("Island") }) else { return }
            if let i = capture(.null, 8, UInt32(w.windowNumber), 1 | 16)?.takeRetainedValue() { shots.append((String(format: "%@-%.3f", now, t.timeIntervalSince(since)), i)) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            for (name, i) in shots { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png")) }
            let usual = Look.current
            app.commandBar.show()
            func typing() -> String {
                guard let w = NSApp.windows.first(where: { $0.isKeyWindow }) else { return "no window" }
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                            context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6) { w.sendEvent(e) }
                return "\(type(of: w)), focus \(w.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"), typed z -> \"\(app.commandBar.engine.query)\""
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                log("command bar: \(typing())"); app.commandBar.hide()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    Look.current = usual == .pixel ? .fancy : .pixel
                    app.commandBar.show()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { log("command bar after a new look: \(typing())"); NSApp.terminate(nil) }
                }
            }
        }
    }

    /// Puts a test window in and out of full screen a few times and logs whether the island is on screen.
    static func fullScreenTest(_ app: AppDelegate) {
        func log(_ s: String) { FileHandle.standardError.write("fullscreen-test: \(s)\n".data(using: .utf8)!) }
        let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 300), styleMask: [.titled, .resizable, .closable],
                         backing: .buffered, defer: false)
        w.title = "Ultima full-screen test"
        w.collectionBehavior = [.fullScreenPrimary]
        w.isReleasedWhenClosed = false
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        var t = 1.5
        log("start: \(app.island.debugState())")
        for round in 1...4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { w.toggleFullScreen(nil) }
            for dt in [0.3, 1.0, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t + dt) { log("round \(round) full +\(dt)s: \(app.island.debugState())") }
            }
            t += 3.5
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { w.toggleFullScreen(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 2.5) { log("round \(round) windowed: \(app.island.debugState())") }
            t += 3.5
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.5) { log("done"); NSApp.terminate(nil) }
    }

    /// Volume/brightness pop-ups while a test window goes in and out of full screen (never touches the real volume).
    /// Logs main-thread stalls and saves island frames to `dir`.
    static func hudFullScreenTest(_ app: AppDelegate, dir: String) {
        func log(_ s: String) { FileHandle.standardError.write("hud-test: \(s)\n".data(using: .utf8)!) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 300), styleMask: [.titled, .resizable, .closable],
                         backing: .buffered, defer: false)
        w.title = "Ultima HUD test"
        w.collectionBehavior = [.fullScreenPrimary]
        w.isReleasedWhenClosed = false
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        let start = Date()
        var last = Date()
        Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            let now = Date()
            let gap = now.timeIntervalSince(last)
            if gap > 0.08 { log(String(format: "stall %.0f ms at %.2f s", gap * 1000, now.timeIntervalSince(start))) }
            last = now
        }
        let nc = NotificationCenter.default
        _ = nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            let sc = NSScreen.screens.map { "top=\($0.safeAreaInsets.top) visible=\($0.visibleFrame.maxY)/\($0.frame.maxY)" }
            log(String(format: "screen parameters changed at %.2f s: ", Date().timeIntervalSince(start)) + sc.joined(separator: ", "))
        }
        _ = nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { n in
            guard let win = n.object as? NSWindow, String(describing: type(of: win)).contains("Island") else { return }
            log(String(format: "island occlusion visible=%@ at %.2f s", win.occlusionState.contains(.visible) ? "yes" : "no",
                       Date().timeIntervalSince(start)))
        }
        let m = app.island.model
        let before = app.island.panelNumbers
        var value = 0.3
        func burst(at t: Double, kind: IslandModel.HUD.Kind, presses: Int) {
            for i in 0..<presses {
                DispatchQueue.main.asyncAfter(deadline: .now() + t + Double(i) * 0.11) {
                    value = min(1, max(0, value + (i % 7 < 5 ? 0.0625 : -0.0625)))
                    m.showHUD(kind, value: value)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { log("enter full screen"); w.toggleFullScreen(nil) }
        burst(at: 1.6, kind: .volume, presses: 8)      // during the space switch
        burst(at: 3.5, kind: .volume, presses: 12)
        burst(at: 5.4, kind: .brightness, presses: 6)
        burst(at: 6.35, kind: .volume, presses: 4)     // right as the previous one is leaving
        burst(at: 7.6, kind: .brightness, presses: 10)
        DispatchQueue.main.asyncAfter(deadline: .now() + 9.2) { log("exit full screen"); w.toggleFullScreen(nil) }
        burst(at: 9.25, kind: .volume, presses: 8)
        var frame = 0
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            let t = Date().timeIntervalSince(start)
            guard dir != "none", t > 1.4, t < 11.5 else { return }
            for window in NSApp.windows where window is NSPanel && window.isVisible && String(describing: type(of: window)).contains("Island") {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: String(format: "%@/f%03d-%.2f.png", dir, frame, t)))
                }
            }
            frame += 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { log("done, \(frame) frames; island windows \(before == app.island.panelNumbers ? "kept" : "REBUILT") \(before) -> \(app.island.panelNumbers)"); NSApp.terminate(nil) }
    }

    /// One of Ultima's own windows as the screen shows it (shadows, glass). An app may always do this with its own windows.
    private static func onScreen(_ w: NSWindow) -> Data? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let image = unsafeBitCast(f, to: Capture.self)(.null, 8, UInt32(w.windowNumber), 1 | 8)?.takeRetainedValue()   // this window only, sharp, no frame
        return image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    static func snapshot(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if CommandLine.arguments.contains("--tall") {
            for w in NSApp.windows where w.isVisible && !(w is NSPanel) && !w.title.isEmpty { w.setContentSize(NSSize(width: 780, height: 3600)); w.displayIfNeeded() }
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        var n = 0
        // Only real content windows (skip menu bar and status-item helper windows).
        for window in NSApp.windows where window.isVisible && (window is NSPanel || !window.title.isEmpty) {
            guard let view = window.contentView, view.bounds.width > 10,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { continue }
            let kind = String(describing: type(of: window))
            let name = kind.contains("Island") ? "island" : window is NSPanel ? "commandbar" : window.title
            let file = "\(dir)/\(n)-\(name.replacingOccurrences(of: " ", with: "_")).png"
            try? png.write(to: URL(fileURLWithPath: file))
            if args.contains("--real"), let real = onScreen(window) {
                try? real.write(to: URL(fileURLWithPath: file.replacingOccurrences(of: ".png", with: "-real.png")))
            }
            n += 1
        }
        FileHandle.standardError.write("snapshot: wrote \(n) image(s) to \(dir)\n".data(using: .utf8)!)
    }
}
