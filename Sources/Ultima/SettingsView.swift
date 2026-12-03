import SwiftUI
import UltimaCore
import SystemKit
import CommandBar
import DesignSystem

/// One window, a few panes. Panes appear here only once their feature ships.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case commandBar = "Command Bar"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .commandBar: return "command"
            }
        }
    }

    let engine: SearchEngine
    let applyHotKey: () -> Bool
    @State private var pane: Pane? = .general

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label(p.rawValue, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: GeneralPane(applyHotKey: applyHotKey)
                case .commandBar: CommandBarPane(engine: engine)
                }
            }
            .formStyle(.grouped)
            .navigationTitle((pane ?? .general).rawValue)
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

struct GeneralPane: View {
    @ObservedObject var prefs = Preferences.shared
    let applyHotKey: () -> Bool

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
            } footer: {
                Text("Ultima keeps everything on this Mac. No accounts, no tracking.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }
}

struct CommandBarPane: View {
    let engine: SearchEngine
    @State private var aliases: [(alias: String, id: String)] = []
    @State private var newAlias = ""
    @State private var newTarget: String = ""
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                ForEach(aliases, id: \.alias) { entry in
                    HStack {
                        Keycap(entry.alias)
                        Image(systemName: "arrow.right").foregroundStyle(Palette.textTertiary)
                        Text(engine.title(forID: entry.id) ?? entry.id)
                        Spacer()
                        Button {
                            engine.usage.update { $0.removeAlias(entry.alias) }
                            reload()
                        } label: { Image(systemName: "minus.circle.fill").foregroundStyle(Palette.textTertiary) }
                        .buttonStyle(.plain)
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
            }

            Section {
                Button("Forget What Ultima Has Learned…") { confirmReset = true }
            } footer: {
                Text("Ultima ranks results by what you actually open. Resetting keeps your aliases.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .onAppear(perform: reload)
        .confirmationDialog("Forget learned rankings?", isPresented: $confirmReset) {
            Button("Forget", role: .destructive) { engine.usage.update { $0.forgetLearning() } }
        }
    }

    private func reload() {
        aliases = engine.usage.data.aliases.map { ($0.key, $0.value) }.sorted { $0.alias < $1.alias }
    }
}
