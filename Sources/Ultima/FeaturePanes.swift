import SwiftUI
import AppKit
import UltimaCore
import DesignSystem
import AI
import Island
import AutoQuit
import Fans
import Sensors

/// Small grey explanation under a settings section.
struct FormNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(Typography.caption)
            .foregroundStyle(Palette.textTertiary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A command to paste into Terminal, with a Copy button.
struct CommandToCopy: View {
    let command: String
    @State private var copied = false
    var body: some View {
        HStack(spacing: Space.s) {
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.selection.opacity(0.6)))
            Button(copied ? "Copied" : "Copy") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(command, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
        }
    }
}

// MARK: - Island

struct IslandPane: View {
    let island: IslandController
    @State private var enabled = true
    @State private var allDisplays = false
    @State private var calendar = false
    @State private var downloads = true

    var body: some View {
        Form {
            Section {
                Toggle("Show the island", isOn: $enabled)
                    .onChange(of: enabled) { _, v in island.enabled = v }
                Toggle("Also show on displays without a notch", isOn: $allDisplays)
                    .onChange(of: allDisplays) { _, v in island.allDisplays = v }
            } footer: {
                FormNote("Hover over the notch to open it. It hides by itself when an app is full screen.")
            }
            Section {
                LabeledContent("Music and Spotify") { Text("Always on").foregroundStyle(Palette.textSecondary) }
                LabeledContent("Timers") { Text("Type “timer 5m” in the command bar").foregroundStyle(Palette.textSecondary) }
                Toggle("Next calendar event", isOn: $calendar)
                    .onChange(of: calendar) { _, v in island.showCalendar = v }
                Toggle("Download progress", isOn: $downloads)
                    .onChange(of: downloads) { _, v in island.showDownloads = v }
            } header: {
                Text("What it shows")
            } footer: {
                FormNote("Calendar events stay on this Mac; macOS asks once for access when you turn it on. The island also shows Ultima's own events: AI answers, auto-quit, heat warnings. macOS doesn't let apps read other apps' notifications, so those can't appear here.")
            }
        }
        .onAppear {
            enabled = island.enabled
            allDisplays = island.allDisplays
            calendar = island.showCalendar && island.calendarAuthorized
            downloads = island.showDownloads
        }
    }
}

// MARK: - Fans

struct FansPane: View {
    @ObservedObject var fans: FanController

    var body: some View {
        Form {
            Section {
                if !fans.available {
                    Text("Ultima couldn't read this Mac's sensors.").foregroundStyle(Palette.textSecondary)
                } else {
                    LabeledContent("CPU") { reading(fans.thermals.cpu) }
                    LabeledContent("GPU") { reading(fans.thermals.gpu) }
                    ForEach(fans.fans) { fan in
                        LabeledContent(fans.fans.count > 1 ? "Fan \(fan.id + 1)" : "Fan") {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(fan.rpm < 100 ? "Resting (off)" : "\(Int(fan.rpm)) rpm").monospacedDigit()
                                Text("Range \(Int(fan.min))–\(Int(fan.max)) rpm").font(Typography.caption).foregroundStyle(Palette.textTertiary)
                            }
                        }
                    }
                }
            } header: {
                Text("Right now")
            }

            Section {
                Picker("Profile", selection: $fans.profile) {
                    ForEach(FanProfile.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                FormNote(fans.profile.explanation)
                if fans.profile == .custom {
                    LabeledContent("Start speeding up at") {
                        HStack {
                            Slider(value: Binding(get: { fans.curve.startTemp }, set: { v in
                                fans.curve = FanCurve(startTemp: v, fullTemp: max(fans.curve.fullTemp, v + 5))
                            }), in: 40...90, step: 1)
                            Text("\(Int(fans.curve.startTemp))°").monospacedDigit().frame(width: 36)
                        }
                    }
                    LabeledContent("Full speed at") {
                        HStack {
                            Slider(value: Binding(get: { fans.curve.fullTemp }, set: { v in
                                fans.curve = FanCurve(startTemp: min(fans.curve.startTemp, v - 5), fullTemp: v)
                            }), in: 50...100, step: 1)
                            Text("\(Int(fans.curve.fullTemp))°").monospacedDigit().frame(width: 36)
                        }
                    }
                }
                if fans.profile != .automatic {
                    if let error = fans.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
                    } else if fans.controlling {
                        Label("Ultima is guiding the fan. Apple's control takes over again if Ultima quits.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Palette.success)
                    } else {
                        Label("Apple's control is in charge until it gets warm enough for this profile.", systemImage: "info.circle")
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            } header: {
                Text("Profile")
            } footer: {
                FormNote("Ultima never slows a fan below what Apple chooses and never goes past the fan's own limits. If Ultima quits or crashes, Apple's automatic control comes back within 20 seconds.")
            }

            Section {
                if fans.helperReachable {
                    Label("Fan helper installed", systemImage: "checkmark.seal.fill").foregroundStyle(Palette.success)
                    HStack {
                        Button(fans.testing ? "Testing…" : "Test Fan Control") { fans.runControlTest() }
                            .disabled(fans.testing)
                        Spacer()
                    }
                    if let result = fans.testResult { FormNote(result) }
                    DisclosureGroup("Remove the helper") {
                        CommandToCopy(command: FanController.uninstallCommand())
                    }
                } else {
                    Text("Changing fan speed needs a tiny helper with administrator rights. Paste this into Terminal once (it asks for your Mac password):")
                        .font(Typography.rowSubtitle)
                    CommandToCopy(command: FanController.installCommand())
                }
            } header: {
                Text("Fan control")
            } footer: {
                FormNote("Reading temperatures needs nothing. Apple hasn't documented fan control on M5 Macs, so Ultima tests it carefully (it only speeds the fan up) before relying on it.")
            }

            Section {
                Picker("Menu bar", selection: $fans.readout) {
                    ForEach(FanController.Readout.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Warn me when my Mac stays hot", isOn: $fans.heatAlerts)
            } footer: {
                FormNote("Heat warnings appear in the island after 45 seconds above 90°, with the app that's working hardest.")
            }
        }
        .onAppear { fans.watching = true }
        .onDisappear { fans.watching = false }
    }

    private func reading(_ v: Double?) -> some View {
        Text(v.map { "\(Int($0.rounded()))°C" } ?? "—").monospacedDigit()
    }
}

// MARK: - Auto-Quit

struct AutoQuitPane: View {
    @ObservedObject var manager: AutoQuitManager
    @State private var rules: [AutoQuitRule] = []

    static let windowChoices = [2, 5, 10, 15, 30, 60]
    static let idleChoices = [10, 15, 30, 60, 120, 240]

    var body: some View {
        Form {
            Section {
                Toggle("Quit apps I'm not using", isOn: $manager.enabled)
                if manager.enabled {
                    HStack {
                        if manager.isPaused, let until = manager.pausedUntil {
                            Text(until == .distantFuture ? "Paused" : "Paused until \(until.formatted(date: .omitted, time: .shortened))")
                                .foregroundStyle(Palette.warning)
                            Spacer()
                            Button("Resume") { manager.resume() }
                        } else {
                            Text("Running").foregroundStyle(Palette.textSecondary)
                            Spacer()
                            Button("Pause for 1 Hour") { manager.pause(for: 3600) }
                        }
                    }
                }
            } footer: {
                FormNote("Apps are asked to quit the normal way, so they can save your work or ask first. Ultima never force-quits, and never quits the app you're using or one that's playing sound.")
            }

            Section {
                ForEach($rules) { $rule in
                    RuleRow(rule: $rule, remove: { remove(rule) })
                        .onChange(of: rule) { _, r in manager.rules.upsert(r) }
                }
                Menu("Add App…") {
                    ForEach(addableApps, id: \.bundleIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "App") { add(app) }
                    }
                    Divider()
                    Button("Choose from Applications…") { chooseApp() }
                }
                .fixedSize()
            } header: {
                Text("Rules")
            }

            if !manager.recent.isEmpty {
                Section {
                    ForEach(manager.recent) { e in
                        HStack {
                            Text(e.appName)
                            Text("\(e.reason) · \(e.date.formatted(date: .omitted, time: .shortened))")
                                .font(Typography.caption).foregroundStyle(Palette.textTertiary)
                            Spacer()
                            Button("Reopen") { manager.reopen(e) }.buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Recently quit")
                }
            }
        }
        .onAppear { rules = manager.rules.items }
    }

    private var addableApps: [NSRunningApplication] {
        let existing = Set(rules.map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && !existing.contains($0.bundleIdentifier!) }
            .filter { !AutoQuitPolicy.protected.contains($0.bundleIdentifier!) }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private func add(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier else { return }
        append(AutoQuitRule(bundleID: id, appName: app.localizedName ?? id, noWindowsMinutes: 10))
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              !rules.contains(where: { $0.bundleID == id }) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        append(AutoQuitRule(bundleID: id, appName: name, noWindowsMinutes: 10))
    }

    private func append(_ rule: AutoQuitRule) {
        manager.rules.upsert(rule)
        rules = manager.rules.items
    }

    private func remove(_ rule: AutoQuitRule) {
        manager.rules.remove(id: rule.id)
        rules = manager.rules.items
    }
}

struct RuleRow: View {
    @Binding var rule: AutoQuitRule
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Space.m) {
            Toggle("", isOn: $rule.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22, height: 22)
            }
            Text(rule.appName).frame(minWidth: 90, alignment: .leading)
            Spacer()
            Picker("No windows", selection: $rule.noWindowsMinutes) {
                Text("—").tag(Int?.none)
                ForEach(AutoQuitPane.windowChoices, id: \.self) { Text("No windows \($0) min").tag(Int?.some($0)) }
            }
            .labelsHidden()
            .frame(width: 160)
            Picker("Unused", selection: $rule.idleMinutes) {
                Text("—").tag(Int?.none)
                ForEach(AutoQuitPane.idleChoices, id: \.self) { m in
                    Text(m >= 60 ? "Unused \(m / 60) hr" : "Unused \(m) min").tag(Int?.some(m))
                }
            }
            .labelsHidden()
            .frame(width: 130)
            Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(Palette.textTertiary) }
                .buttonStyle(.plain)
        }
        .opacity(rule.enabled ? 1 : 0.55)
    }
}

// MARK: - AI

struct AIPane: View {
    @ObservedObject var ai: AIService
    @State private var tried = false

    var body: some View {
        Form {
            Section {
                Picker("Answer with", selection: $ai.preferred) {
                    ForEach(AIProviderKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.radioGroup)
                FormNote(ai.preferred.privacy)
            } footer: {
                FormNote("No API keys. Apple's model is built into macOS. Gemini and Claude use their own apps' sign-in, so they count against your existing plans.")
            }

            Section {
                ForEach(AIProviderKind.allCases) { kind in
                    let status = ai.status(kind)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: status.isReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                                .foregroundStyle(status.isReady ? Palette.success : Palette.warning)
                            Text(kind.shortName)
                            Spacer()
                            Text(status.isReady ? "Ready" : "Needs setup").foregroundStyle(Palette.textSecondary)
                        }
                        if case .needsSetup(let how) = status { setupHelp(kind, how) }
                    }
                }
            } header: {
                Text("Status")
            }

            Section {
                HStack {
                    Button(ai.isBusy && tried ? "Asking…" : "Try It") {
                        tried = true
                        ai.run(.ask("Introduce yourself in one short, friendly sentence."))
                    }
                    .disabled(ai.isBusy)
                    if let p = ai.activeProvider, tried { Text("using \(p.shortName)").foregroundStyle(Palette.textTertiary) }
                    Spacer()
                }
                if tried {
                    switch ai.phase {
                    case .failed(let m): Text(m).foregroundStyle(Palette.warning)
                    case .thinking: Text("Thinking…").foregroundStyle(Palette.textSecondary)
                    default: Text(ai.text).textSelection(.enabled)
                    }
                }
            } footer: {
                FormNote("In the command bar, type a question and press Tab. Or copy some text and run “Summarize Clipboard”, “Rewrite Clipboard Politely”, “Fix Grammar in Clipboard”, “Explain Error in Clipboard” or “Translate Clipboard to English”. Nothing is sent until you choose one of these.")
            }
        }
    }

    @ViewBuilder private func setupHelp(_ kind: AIProviderKind, _ how: String) -> some View {
        switch kind {
        case .apple:
            FormNote(how)
        case .gemini:
            if CLIAvailability.has("gemini") {
                FormNote("Sign in once with your Google account (the one with AI Pro): paste this into Terminal, choose “Sign in with Google”, then quit it with Ctrl-C.")
                CommandToCopy(command: "gemini")
            } else {
                FormNote("Install Google's Gemini tool by pasting this into Terminal, then sign in with the command “gemini”.")
                CommandToCopy(command: "brew install gemini-cli")
            }
        case .claude:
            FormNote("Install Claude Code by pasting this into Terminal, then run “claude” once to sign in.")
            CommandToCopy(command: "curl -fsSL https://claude.ai/install.sh | bash")
        }
    }
}

enum CLIAvailability {
    static func has(_ name: String) -> Bool {
        ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin"].contains {
            FileManager.default.isExecutableFile(atPath: "\($0)/\(name)")
        }
    }
}
