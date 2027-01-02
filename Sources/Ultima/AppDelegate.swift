import AppKit
import ApplicationServices
import SwiftUI
import Combine
import UltimaCore
import SystemKit
import CommandBar
import DesignSystem
import Updates
import Clipboard
import AI
import Island
import AutoQuit
import Fans
import Assistant

final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences = Preferences.shared
    let usage = UsageStore(fileURL: AppPaths.file("usage.json"))
    let updates = UpdateController()
    let clipboard = ClipboardMonitor(fileURL: AppPaths.file("clipboard.json"))
    let snippets = ListStore<Snippet>(fileURL: AppPaths.file("snippets.json"), defaults: [
        Snippet(name: "Today's Date", keyword: "date", text: "{date}"),
    ])
    let customCommands = ListStore<CustomCommand>(fileURL: AppPaths.file("commands.json"), defaults: [
        CustomCommand(name: "Focus Mode", script: "quit Messages\nquit Mail\nturn on dark mode"),
    ])
    let ai = AIService()
    let island = IslandController()
    let autoQuit = AutoQuitManager(fileURL: AppPaths.file("autoquit.json"))
    let quitOnClose = QuitOnClose()
    let fans = FanController()
    private(set) var commandBar: CommandBarController!
    private(set) var jarvis: Assistant!
    private let hotKey = HotKey(id: 1)
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var keyTap: MediaKeyTap?
    private var accessibilityPoll: Timer?

    var controls: SystemControls { island.controls }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 1.5.1: the polished classic panel is the default again; undo 1.5.0's island default once.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "commandBarStyleReset151") {
            defaults.removeObject(forKey: "commandBarStyle")
            defaults.set(true, forKey: "commandBarStyleReset151")
        }
        Fonts.register()
        applyLook()
        island.appearance.onLook = { [weak self] in self?.applyLook() }
        if preferences.clipboardHistory { clipboard.start() }

        var hooks = IslandHooks()
        let model = island.model
        hooks.startTimer = { model.startTimer(seconds: $0, label: $1) }
        hooks.showAnswer = { model.showAnswer($0) }
        hooks.beginActivity = { model.beginActivity($0) }
        hooks.endActivity = { model.endActivity($0) }
        hooks.notify = { symbol, tint, title, subtitle in
            model.showToast(symbol: symbol, tint: tint, title: title, subtitle: subtitle, duration: 2.6)
        }

        var services = CommandBarServices(
            usage: usage, clipboard: clipboard, snippets: snippets, commands: customCommands, ai: ai, island: hooks,
            openSettings: { [weak self] in self?.showSettings() })
        services.appCommands = appCommands()
        services.askAssistant = { [weak self] text in
            guard let jarvis = self?.jarvis, jarvis.enabled else { return false }
            jarvis.ask(text)
            return true
        }
        commandBar = CommandBarController(services: services)
        hotKey.onPress = { [weak self] in self?.commandBar.toggle() }
        applyHotKey()
        migrateMenuBar()

        wireIsland(model)
        island.start()
        controls.allowPrompts = !DevHooks.isActive
        controls.start()

        jarvis = Assistant(model: model, controls: controls)
        jarvis.allowPrompts = !DevHooks.isActive
        if !DevHooks.isActive { PersonaSwitch.introduceUltron(jarvis: jarvis, appearance: island.appearance) }
        jarvis.$persona.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            self.commandBar.engine.setAppCommands(self.appCommands())
        }.store(in: &cancellables)
        jarvis.setShowIsland { [weak self] page in self?.openIsland(page: page) }

        let showQuit: (AutoQuitManager.Event) -> Void = { [weak self] event in
            model.showToast(symbol: "moon.zzz.fill", tint: .indigo, title: "Quit \(event.appName)",
                            subtitle: event.reason.prefix(1).uppercased() + event.reason.dropFirst(),
                            actionTitle: "Reopen", duration: 6) { [weak self] in self?.autoQuit.reopen(event) }
        }
        autoQuit.onQuit = showQuit
        autoQuit.start()
        quitOnClose.onQuit = showQuit
        quitOnClose.isPaused = { [weak self] in self?.autoQuit.isPaused ?? false }

        fans.onHeat = { [weak self] temp in self?.warnAboutHeat(temp) }
        fans.start()

        // Dev launch flags (see DevHooks) skip onboarding and every permission prompt.
        if DevHooks.isActive {
            // Test launches never trigger permission prompts.
        } else if !preferences.hasOnboarded {
            showOnboarding()
        } else {
            startAfterOnboarding()
        }
        DevHooks.run(self)
    }

    /// Things that may show a macOS permission prompt, so they wait until onboarding is done.
    func startAfterOnboarding() {
        island.startDownloadsIfEnabled()
        island.updateDeviceAlerts()
        applyAccessibilityFeatures(ask: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Give the fans back to Apple straight away (the helper would also do this by itself).
        fans.restoreAutomatic()
        // Never leave the keyboard blocked or Bluetooth off.
        controls.shutDown()
        keyTap?.stop()
        jarvis?.shutDown()
        PhoneLink.shared.stop()
    }

    /// Opening Ultima again (from Applications or Spotlight) shows Settings, since there's no menu bar icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    /// Looks that only work on black turn the whole app dark; the others follow the Mac.
    private func applyLook() {
        NSApp.appearance = Look.current.isDark ? NSAppearance(named: .darkAqua) : nil
    }

    /// Re-registers the global shortcut. Returns false if another app already owns it.
    @discardableResult
    func applyHotKey() -> Bool {
        hotKey.register(preferences.hotKey)
    }

    /// 1.2 moved everything from the menu bar into the island. Turn the old temperature readout off once
    /// (it can be turned back on in Settings › Fans).
    private func migrateMenuBar() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "menuBarMovedToIsland") else { return }
        d.set(true, forKey: "menuBarMovedToIsland")
        fans.readout = .off
    }

    // MARK: - Accessibility features (key pop-ups, quit on close)

    /// Starts whatever is switched on and allowed. With `ask`, explains and asks for Accessibility once
    /// if a feature needs it, then starts the features as soon as it's granted.
    func applyAccessibilityFeatures(ask: Bool = false) {
        let wantsKeys = controls.replaceSystemHUD
        let wanted = wantsKeys || quitOnClose.enabled || (jarvis.enabled && jarvis.talkKey != .off)
        if wantsKeys {
            if keyTap == nil { keyTap = MediaKeyTap { [weak self] key, isRepeat, fine in self?.handle(key, fine: fine) ?? false } }
            controls.setKeyTapActive(keyTap?.start() ?? false)
        } else {
            keyTap?.stop()
            keyTap = nil
            controls.setKeyTapActive(false)
        }
        if quitOnClose.enabled { quitOnClose.start() } else { quitOnClose.stop() }
        if !DevHooks.isActive { jarvis.start(); PhoneLink.shared.startIfWanted() }

        guard wanted, !AXIsProcessTrusted() else { return }
        let asked = UserDefaults.standard.bool(forKey: "askedAccessibilityForControls")
        if ask && !asked {
            UserDefaults.standard.set(true, forKey: "askedAccessibilityForControls")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                Permissions.ensure(.accessibility)
                self?.waitForAccessibility()
            }
        }
    }

    func requestAccessibility() {
        Permissions.ensure(.accessibility) { [weak self] in self?.applyAccessibilityFeatures() }
        waitForAccessibility()
    }

    /// Checks every 2 s for up to 3 minutes whether Accessibility was turned on, then starts the features.
    private func waitForAccessibility() {
        accessibilityPoll?.invalidate()
        var tries = 0
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            tries += 1
            if AXIsProcessTrusted() {
                timer.invalidate()
                self?.applyAccessibilityFeatures()
            } else if tries > 90 {
                timer.invalidate()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        accessibilityPoll = t
    }

    private func handle(_ key: MediaKey, fine: Bool) -> Bool {
        switch key {
        case .soundUp: return controls.stepVolume(up: true, fine: fine)
        case .soundDown: return controls.stepVolume(up: false, fine: fine)
        case .mute:
            guard SoundControl.canSetVolume else { return false }
            controls.toggleMute(hud: true)
            return true
        case .brightnessUp: return controls.stepBrightness(up: true, fine: fine)
        case .brightnessDown: return controls.stepBrightness(up: false, fine: fine)
        case .illuminationUp: return controls.stepKeyboard(up: true, fine: fine)
        case .illuminationDown: return controls.stepKeyboard(up: false, fine: fine)
        case .illuminationToggle: return controls.stepKeyboard(up: nil, fine: fine)
        }
    }

    // MARK: - Island

    private func wireIsland(_ model: IslandModel) {
        var actions = IslandModel.Actions()
        actions.setFanProfile = { [weak self] profile in
            guard let self else { return }
            if profile != .automatic && !self.fans.helperReachable {
                model.showToast(symbol: "fan.fill", tint: .cyan, title: "\(profile.title) needs the fan helper",
                                subtitle: "Temperatures still show. Set it up in Settings › Fans.",
                                actionTitle: "Open", duration: 6) { [weak self] in self?.showSettings(pane: .fans) }
                return
            }
            self.fans.profile = profile
        }
        actions.openCommandBar = { [weak self] in self?.commandBar.show() }
        actions.askAI = { [weak self] in self?.commandBar.show() }
        actions.openClipboard = { [weak self] in
            self?.commandBar.show()
            self?.commandBar.engine.query = "clip "
        }
        actions.toggleDarkMode = { [weak self] in self?.controls.toggleDarkMode() }
        actions.lockScreen = { SystemActions.lockScreen() }
        actions.openSettings = { [weak self] in self?.showSettings() }
        actions.checkForUpdates = { [weak self] in self?.updates.checkForUpdates() }
        actions.toggleAutoQuitPause = { [weak self] in
            guard let self else { return }
            if self.autoQuit.isPaused {
                self.autoQuit.resume()
                model.showToast(symbol: "moon.zzz.fill", tint: .indigo, title: "Auto-Quit is back on", duration: 2.5)
            } else {
                self.autoQuit.pause(for: 3600)
                model.showToast(symbol: "pause.circle.fill", tint: .indigo, title: "Auto-Quit paused for 1 hour", duration: 2.5)
            }
        }
        actions.autoQuitPaused = { [weak self] in self?.autoQuit.isPaused ?? false }
        actions.quitUltima = { NSApp.terminate(nil) }
        model.actions = actions

        controls.requestAccessibility = { [weak self] in self?.requestAccessibility() }
        controls.onSettingsChanged = { [weak self] in
            guard let self, self.preferences.hasOnboarded || DevHooks.isActive else { return }
            self.applyAccessibilityFeatures(ask: false)
            if !DevHooks.isActive { self.island.updateDeviceAlerts() }
        }

        // Temperatures and fan speed, rounded so the island only redraws when something visibly changes.
        fans.$thermals.combineLatest(fans.$fans, fans.$profile, fans.$helperReachable)
            .receive(on: RunLoop.main)
            .sink { [weak model] thermals, fans, profile, helper in
                let status = IslandModel.SystemStatus(
                    cpu: thermals.cpu.map { $0.rounded() }, gpu: thermals.gpu.map { $0.rounded() },
                    fanRPM: fans.first.map { ($0.rpm / 50).rounded() * 50 }, profile: profile, helperInstalled: helper)
                if model?.system != status { model?.system = status }
            }
            .store(in: &cancellables)
    }

    /// Ultima's own actions in the command bar (they used to live in the menu bar icon).
    private func appCommands() -> [AppCommand] {
        [
            AppCommand(id: "jarvis", title: "Talk to \(Persona.current.name)", subtitle: "Or hold your talk key anywhere", symbol: "waveform",
                       tint: .purple, keywords: ["jarvis", "ultron", "assistant", "siri", "voice", "ai", "ask"]) { [weak self] in
                           DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.jarvis.startListening() } },
            AppCommand(id: "typejarvis", title: "Type to \(Persona.current.name)", subtitle: "Or tap your talk key twice", symbol: "keyboard",
                       tint: .purple, keywords: ["jarvis", "ultron", "assistant", "text", "write", "chat", "ask"]) { [weak self] in
                           DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.jarvis.startTyping() } },
            AppCommand(id: "settings", title: "Ultima Settings", subtitle: "Change shortcuts, the island, fans and more", symbol: "gearshape.fill",
                       tint: .gray, keywords: ["preferences", "options", "ultima"]) { [weak self] in self?.showSettings() },
            AppCommand(id: "updates", title: "Check for Ultima Updates", subtitle: "", symbol: "arrow.triangle.2.circlepath",
                       tint: .green, keywords: ["update", "version", "upgrade"]) { [weak self] in self?.updates.checkForUpdates() },
            AppCommand(id: "quit", title: "Quit Ultima", subtitle: "Open Ultima again from Applications", symbol: "power",
                       tint: .red, keywords: ["exit", "close ultima"]) { NSApp.terminate(nil) },
            AppCommand(id: "pauseautoquit", title: "Pause Auto-Quit for 1 Hour", subtitle: "Run again to resume", symbol: "moon.zzz.fill",
                       tint: .indigo, keywords: ["auto quit", "pause"]) { [weak self] in self?.island.model.actions.toggleAutoQuitPause() },
            AppCommand(id: "clean", title: "Clean Keyboard", subtitle: "Turns the keyboard off for a couple of minutes", symbol: "sparkles",
                       tint: .cyan, keywords: ["cleaning mode", "wipe", "disable keyboard"]) { [weak self] in self?.controls.startCleaning() },
            AppCommand(id: "speedtest", title: "Internet Speed Test", subtitle: "Uses Apple's built-in test (about 15 seconds)", symbol: "speedometer",
                       tint: .green, keywords: ["speed", "bandwidth", "wifi speed", "network"]) { [weak self] in self?.controls.runSpeedTest() },
            AppCommand(id: "micmute", title: "Toggle Microphone", subtitle: "Mute or unmute the microphone", symbol: "mic.slash.fill",
                       tint: .red, keywords: ["mic", "mute mic", "microphone"]) { [weak self] in self?.controls.toggleMic() },
            AppCommand(id: "mirror", title: "Mirror", subtitle: "Camera preview in the island", symbol: "camera.fill",
                       tint: .gray, keywords: ["camera", "selfie", "how do i look"]) { [weak self] in self?.openIsland(page: .camera) },
            AppCommand(id: "controls", title: "Island Controls", subtitle: "Volume, brightness and keyboard light", symbol: "slider.horizontal.3",
                       tint: .blue, keywords: ["volume", "brightness", "keyboard light", "backlight"]) { [weak self] in self?.openIsland(page: .controls) },
        ]
    }

    func openIsland(page: IslandModel.Page) {
        island.model.page = page
        island.open()
    }

    // MARK: - Heat

    private func warnAboutHeat(_ temp: Double) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let rows = SystemParsers.processes(fromPS: ProcessControl.listProcesses()).sorted { $0.cpu > $1.cpu }
            let top = rows.first { $0.cpu > 40 }
            DispatchQueue.main.async {
                guard let self else { return }
                let app = top.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
                let name = app?.localizedName ?? top?.name
                let subtitle = top.map { "\(name ?? $0.name) is using \(Int($0.cpu))% CPU" } ?? "Nothing in particular is busy"
                if let app, app.activationPolicy == .regular, let name {
                    self.island.model.showToast(symbol: "thermometer.high", tint: .red, title: "Your Mac is running hot (\(Int(temp))°)",
                                                subtitle: subtitle, actionTitle: "Quit \(name)", duration: 10) { app.terminate() }
                } else {
                    self.island.model.showToast(symbol: "thermometer.high", tint: .red, title: "Your Mac is running hot (\(Int(temp))°)",
                                                subtitle: subtitle, duration: 8)
                }
            }
        }
    }

    // MARK: - Windows

    func showSettings(pane: SettingsView.Pane? = nil) {
        if settingsWindow == nil {
            let view = SettingsView(app: self, initialPane: pane)
            settingsWindow = Self.makeWindow(title: "Ultima Settings", size: NSSize(width: 780, height: 600), content: view)
        }
        present(settingsWindow!)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(applyHotKey: { [weak self] in self?.applyHotKey() ?? false }) { [weak self] in
                guard let self else { return }
                self.preferences.hasOnboarded = true
                self.onboardingWindow?.close()
                self.startAfterOnboarding()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.commandBar.show() }
            }
            let w = Self.makeWindow(title: "Welcome to Ultima", size: NSSize(width: 560, height: 560), content: view)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            onboardingWindow = w
        }
        present(onboardingWindow!)
    }

    private func present(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    static func makeWindow<V: View>(title: String, size: NSSize, content: V) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = title
        w.contentView = NSHostingView(rootView: content)
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }
}
