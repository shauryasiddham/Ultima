import AppKit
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

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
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
    let fans = FanController()
    private(set) var commandBar: CommandBarController!
    private let hotKey = HotKey(id: 1)
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if preferences.clipboardHistory { clipboard.start() }

        var hooks = IslandHooks()
        let model = island.model
        hooks.startTimer = { model.startTimer(seconds: $0, label: $1) }
        hooks.showAnswer = { model.showAnswer($0) }
        hooks.beginActivity = { model.beginActivity($0) }
        hooks.endActivity = { model.endActivity($0) }

        commandBar = CommandBarController(services: CommandBarServices(
            usage: usage, clipboard: clipboard, snippets: snippets, commands: customCommands, ai: ai, island: hooks,
            openSettings: { [weak self] in self?.showSettings() }))
        hotKey.onPress = { [weak self] in self?.commandBar.toggle() }
        applyHotKey()
        setUpStatusItem()

        wireIsland(model)
        island.start()
        autoQuit.onQuit = { event in
            model.showToast(symbol: "moon.zzz.fill", tint: .indigo, title: "Quit \(event.appName)",
                            subtitle: event.reason.prefix(1).uppercased() + event.reason.dropFirst(),
                            actionTitle: "Reopen", duration: 6) { [weak self] in self?.autoQuit.reopen(event) }
        }
        autoQuit.start()
        fans.onHeat = { [weak self] temp in self?.warnAboutHeat(temp) }
        fans.start()

        // Dev launch flags (see DevHooks) skip onboarding so it can't steal focus from what's being checked.
        if DevHooks.isActive {
            // Test launches never trigger permission prompts.
        } else if !preferences.hasOnboarded {
            showOnboarding()
        } else {
            island.startDownloadsIfEnabled()
        }
        DevHooks.run(self)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Give the fans back to Apple straight away (the helper would also do this by itself).
        fans.restoreAutomatic()
    }

    /// Re-registers the global shortcut. Returns false if another app already owns it.
    @discardableResult
    func applyHotKey() -> Bool {
        hotKey.register(preferences.hotKey)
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
        actions.toggleDarkMode = { SystemActions.toggleDarkMode() }
        actions.lockScreen = { SystemActions.lockScreen() }
        model.actions = actions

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

    // MARK: - Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: "Ultima")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        fans.setMenu(menu)
    }

    /// Rebuilt each time it opens, so it always reflects the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            menu.addItem(i)
            return i
        }
        item("Open Command Bar", #selector(openCommandBar))

        if let cpu = fans.thermals.cpu {
            menu.addItem(.separator())
            var line = "CPU \(Int(cpu.rounded()))°"
            if let gpu = fans.thermals.gpu { line += "  ·  GPU \(Int(gpu.rounded()))°" }
            if let fan = fans.fans.first { line += fan.rpm < 100 ? "  ·  Fan off" : "  ·  Fan \(Int(fan.rpm)) rpm" }
            let info = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
        }

        menu.addItem(.separator())
        if autoQuit.enabled {
            if autoQuit.isPaused {
                item("Resume Auto-Quit", #selector(resumeAutoQuit))
            } else {
                item("Pause Auto-Quit for 1 Hour", #selector(pauseAutoQuit))
            }
        }
        menu.addItem(.separator())
        item("Settings…", #selector(openSettingsFromMenu), key: ",")
        item("Check for Updates…", #selector(checkForUpdates))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Ultima", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func openCommandBar() { commandBar.show() }
    @objc private func openSettingsFromMenu() { showSettings() }
    @objc private func checkForUpdates() { updates.checkForUpdates() }
    @objc private func pauseAutoQuit() { autoQuit.pause(for: 3600) }
    @objc private func resumeAutoQuit() { autoQuit.resume() }

    // MARK: - Windows

    func showSettings(pane: SettingsView.Pane? = nil) {
        if settingsWindow == nil {
            let view = SettingsView(app: self, initialPane: pane)
            settingsWindow = Self.makeWindow(title: "Ultima Settings", size: NSSize(width: 780, height: 580), content: view)
        }
        present(settingsWindow!)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(applyHotKey: { [weak self] in self?.applyHotKey() ?? false }) { [weak self] in
                guard let self else { return }
                self.preferences.hasOnboarded = true
                self.onboardingWindow?.close()
                self.island.startDownloadsIfEnabled()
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
