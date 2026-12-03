import AppKit
import SwiftUI
import UltimaCore
import SystemKit
import CommandBar
import DesignSystem
import Updates
import Clipboard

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
    private(set) var commandBar: CommandBarController!
    private let hotKey = HotKey(id: 1)
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if preferences.clipboardHistory { clipboard.start() }
        commandBar = CommandBarController(services: CommandBarServices(
            usage: usage, clipboard: clipboard, snippets: snippets, commands: customCommands,
            openSettings: { [weak self] in self?.showSettings() }))
        hotKey.onPress = { [weak self] in self?.commandBar.toggle() }
        applyHotKey()
        setUpStatusItem()

        // Dev launch flags (see DevHooks) skip onboarding so it can't steal focus from what's being checked.
        if !preferences.hasOnboarded && !DevHooks.isActive {
            showOnboarding()
        }
        DevHooks.run(self)
    }

    /// Re-registers the global shortcut. Returns false if another app already owns it.
    @discardableResult
    func applyHotKey() -> Bool {
        hotKey.register(preferences.hotKey)
    }

    // MARK: - Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: "Ultima")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        let open = NSMenuItem(title: "Open Command Bar", action: #selector(openCommandBar), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let update = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        menu.addItem(update)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Ultima", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func openCommandBar() { commandBar.show() }
    @objc private func openSettingsFromMenu() { showSettings() }
    @objc private func checkForUpdates() { updates.checkForUpdates() }

    // MARK: - Windows

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(engine: commandBar.engine, updates: updates, clipboard: clipboard,
                                    snippets: snippets, commands: customCommands,
                                    applyHotKey: { [weak self] in self?.applyHotKey() ?? false })
            settingsWindow = Self.makeWindow(title: "Ultima Settings", size: NSSize(width: 760, height: 560), content: view)
        }
        present(settingsWindow!)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(applyHotKey: { [weak self] in self?.applyHotKey() ?? false }) { [weak self] in
                guard let self else { return }
                self.preferences.hasOnboarded = true
                self.onboardingWindow?.close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.commandBar.show() }
            }
            let w = Self.makeWindow(title: "Welcome to Ultima", size: NSSize(width: 560, height: 520), content: view)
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
