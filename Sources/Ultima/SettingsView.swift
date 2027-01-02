import SwiftUI
import ApplicationServices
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

/// One window, a few panes: General, Look, Command Bar, Island, Controls, Jarvis, Fans, Auto-Quit, AI, Updates.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case look = "Look"
        case commandBar = "Command Bar"
        case island = "Island"
        case controls = "Controls"
        case jarvis = "Jarvis"
        case fans = "Fans"
        case autoQuit = "Auto-Quit"
        case ai = "AI"
        case updates = "Updates"
        var id: String { rawValue }
        /// The assistant's pane goes by its name.
        var title: String { self == .jarvis ? Persona.current.name : rawValue }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .look: return "paintpalette"
            case .commandBar: return "command"
            case .island: return "capsule.tophalf.filled"
            case .controls: return "slider.horizontal.3"
            case .jarvis: return "waveform"
            case .fans: return "fan"
            case .autoQuit: return "moon.zzz"
            case .ai: return "sparkles"
            case .updates: return "arrow.triangle.2.circlepath"
            }
        }
    }

    /// For tests: shows the pane in the notification.
    static let goTo = Notification.Name("ultima.settings.pane")

    let app: AppDelegate
    @State private var pane: Pane?
    @ObservedObject private var appearance: IslandAppearance
    @ObservedObject private var jarvis: Assistant

    init(app: AppDelegate, initialPane: Pane? = nil) {
        self.app = app
        appearance = app.island.appearance
        jarvis = app.jarvis
        _pane = State(initialValue: initialPane ?? DevHooks.value("--settings-pane").flatMap(Pane.init(rawValue:)) ?? .general)
    }

    var body: some View {
        Group {
            if appearance.look == .classic {
                NavigationSplitView {
                    List(Pane.allCases, selection: $pane) { label($0).tag($0) }.navigationSplitViewColumnWidth(180)
                } detail: {
                    detail.navigationTitle((pane ?? .general).title)
                }
            } else {
                // Our own two columns. Inside a split view, macOS laid its title bar over the first rows of a menu that isn't a
                // List: "General" and half of "Look" couldn't be clicked.
                HStack(spacing: 0) {
                    VStack(spacing: Space.xxs) { ForEach(Pane.allCases) { row($0) }; Spacer(minLength: 0) }
                        .padding(Space.s + 2)
                        .padding(.top, Space.s)
                        .frame(width: 190)
                        .background { Color.black.opacity(appearance.look.isDark ? 0.25 : 0.04).ignoresSafeArea() }
                    Rectangle().fill(Palette.hairline).frame(width: 1).ignoresSafeArea()
                    VStack(alignment: .leading, spacing: 0) {
                        Text((pane ?? .general).title).uiFont(20, .bold).padding(.horizontal, 20).padding(.top, Space.s).padding(.bottom, Space.xs)
                        detail
                    }
                }
            }
        }
        .background(WindowChrome(plain: appearance.look != .classic, title: (pane ?? .general).title))
        .onReceive(NotificationCenter.default.publisher(for: Self.goTo)) { if let p = $0.object as? Pane { pane = p } }
        .uiFont(13)
        .foregroundStyle(Palette.textPrimary)
        .tint(Palette.accent)
        .background(WindowBackdrop().ignoresSafeArea())
        .frame(minWidth: 740, minHeight: 540)
    }

    private var detail: some View {
        Group {
            switch pane ?? .general {
            case .general: GeneralPane(applyHotKey: { app.applyHotKey() }, showOnboarding: { app.showOnboarding() })
            case .look: LookPane(appearance: appearance)
            case .commandBar: CommandBarPane(engine: app.commandBar.engine, clipboard: app.clipboard,
                                             snippets: app.snippets, commands: app.customCommands)
            case .island: IslandPane(island: app.island)
            case .controls: ControlsPane(controls: app.island.controls, applyAccessibility: { app.applyAccessibilityFeatures() },
                                         requestAccessibility: { app.requestAccessibility() },
                                         previewDevice: { app.island.previewDeviceAlert() })
            case .jarvis: JarvisPane(jarvis: app.jarvis, appearance: app.island.appearance, applyAccessibility: { app.applyAccessibilityFeatures() },
                                     requestAccessibility: { app.requestAccessibility() })
            case .fans: FansPane(fans: app.fans)
            case .autoQuit: AutoQuitPane(manager: app.autoQuit, quitOnClose: app.quitOnClose) {
                app.applyAccessibilityFeatures()
                if app.quitOnClose.enabled && !AXIsProcessTrusted() { app.requestAccessibility() }
            }
            case .ai: AIPane(ai: app.ai)
            case .updates: UpdatesPane(updates: app.updates)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(appearance.look == .classic ? .automatic : .hidden)
        .id("\(pane?.rawValue ?? "") \(appearance.look.rawValue) \(jarvis.persona.rawValue)")
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
        .animation(Motion.adaptive(.easeOut(duration: 0.2)), value: pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func label(_ p: Pane) -> some View {
        Label { Text(p.title).uiFont(13) } icon: { Glyph(p.symbol).uiFont(13, .medium).foregroundStyle(Palette.accent) }
    }

    private func row(_ p: Pane) -> some View {
        let chosen = (pane ?? .general) == p
        return Button { pane = p } label: {
            HStack(spacing: Space.s) {
                Glyph(p.symbol).uiFont(13, .medium).foregroundStyle(Palette.accent).frame(width: 20)
                Text(p.title).uiFont(13, chosen ? .semibold : .regular)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .frame(height: 30)
            .background { if chosen { Box(8).fill(Palette.accent.opacity(0.2)).overlay(Box(8).strokeBorder(Palette.accent.opacity(0.7), lineWidth: appearance.look == .pixel ? 2 : 1)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(BoxButtonStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Gives the window a bare title bar (our own looks draw the title themselves) or the usual one.
private struct WindowChrome: NSViewRepresentable {
    let plain: Bool
    let title: String

    final class Anchor: NSView {
        var apply: (NSWindow) -> Void = { _ in }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window.map(apply) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ v: Anchor, context: Context) {
        let plain = plain, title = title
        v.apply = { w in
            w.title = title
            w.titlebarAppearsTransparent = plain
            w.titleVisibility = plain ? .hidden : .visible
            if plain, w.toolbar != nil { w.toolbar = nil }
        }
        // After SwiftUI has finished with the window itself.
        DispatchQueue.main.async { [weak v] in if let v { v.window.map(v.apply) } }
    }
}

struct GeneralPane: View {
    @ObservedObject var prefs = Preferences.shared
    let applyHotKey: () -> Bool
    let showOnboarding: () -> Void

    var body: some View {
        Form {
            Section {
                LabeledContent("Open command bar") {
                    ShortcutRecorder(combo: $prefs.hotKey) { _ in applyHotKey() }
                }
                Toggle("Open Ultima at login", isOn: Binding(
                    get: { prefs.launchAtLogin },
                    set: { prefs.launchAtLogin = $0 }
                ))
            }
            Section {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")
                Button("Show Welcome Tour") { showOnboarding() }
            } footer: {
                Text("Ultima keeps everything on this Mac. No accounts, no tracking.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct CommandBarPane: View {
    let engine: SearchEngine
    let clipboard: ClipboardMonitor
    let snippets: ListStore<Snippet>
    let commands: ListStore<CustomCommand>
    @ObservedObject var prefs = Preferences.shared
    @State private var confirmClear = false
    @State private var aliases: [(alias: String, id: String)] = []
    @State private var newAlias = ""
    @State private var newTarget: String = ""
    @State private var confirmReset = false
    @AppStorage("commandBarStyle") private var barStyle = CommandBarStyle.classic.rawValue

    var body: some View {
        Form {
            Section {
                Picker("Style", selection: $barStyle) {
                    ForEach(CommandBarStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            } footer: {
                FormNote("Classic is the floating glass panel, with a soft glow and selection in your island colours. Island grows the command bar out of the notch instead.")
            }
            Section {
                ForEach(aliases, id: \.alias) { entry in
                    HStack {
                        Keycap(entry.alias)
                        Glyph("arrow.right").foregroundStyle(Palette.textTertiary)
                        Text(engine.title(forID: entry.id) ?? entry.id)
                        Spacer()
                        Button {
                            engine.usage.update { $0.removeAlias(entry.alias) }
                            reload()
                        } label: { Glyph("minus.circle.fill").foregroundStyle(Palette.textTertiary) }
                        .buttonStyle(BoxButtonStyle(least: 24))
                    }
                }
                HStack {
                    TextField("Alias", text: $newAlias)
                        .frame(width: 80)
                    Picker("", selection: $newTarget) {
                        Text("Choose…").tag("")
                        ForEach(engine.aliasTargets) { Text($0.title).tag($0.id) }
                    }
                    .labelsHidden()
                    Button("Add") {
                        let a = newAlias.trimmingCharacters(in: .whitespaces)
                        guard !a.isEmpty, !newTarget.isEmpty else { return }
                        engine.usage.update { $0.setAlias(a, for: newTarget) }
                        newAlias = ""
                        newTarget = ""
                        reload()
                    }
                    .disabled(newAlias.trimmingCharacters(in: .whitespaces).isEmpty || newTarget.isEmpty)
                }
            } header: {
                Text("Aliases")
            } footer: {
                Text("Type an alias in the command bar and its target always comes first. For example, “c” for Chrome.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            SnippetsSection(store: snippets)
            CustomCommandsSection(store: commands)

            Section {
                Toggle("Keep clipboard history", isOn: Binding(
                    get: { prefs.clipboardHistory },
                    set: { on in
                        prefs.clipboardHistory = on
                        if on { clipboard.start() } else { clipboard.stop() }
                    }
                ))
                Button("Clear Clipboard History…") { confirmClear = true }
            } header: {
                Text("Clipboard")
            } footer: {
                Text("Type “clip ” in the command bar to search what you've copied. Stored only on this Mac; passwords from password managers are skipped.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Button("Forget What Ultima Has Learned…") { confirmReset = true }
            } footer: {
                Text("Ultima ranks results by what you actually open. Resetting keeps your aliases.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear(perform: reload)
        .confirmationDialog("Forget learned rankings?", isPresented: $confirmReset) {
            Button("Forget", role: .destructive) { engine.usage.update { $0.forgetLearning() } }
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { clipboard.clear() }
        }
    }

    private func reload() {
        aliases = engine.usage.data.aliases.map { ($0.key, $0.value) }.sorted { $0.alias < $1.alias }
    }
}

struct UpdatesPane: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed version", value: updates.currentVersion)
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updates.automaticallyChecks },
                    set: { updates.automaticallyChecks = $0 }
                ))
                HStack {
                    if let last = updates.lastCheck {
                        Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                            .font(Typography.caption)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Button("Check Now") { updates.checkForUpdates() }
                        .disabled(!updates.canCheck)
                }
            } footer: {
                Text("Ultima checks GitHub when it starts and every few hours. Updates are verified with Ultima's signature before they install.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
