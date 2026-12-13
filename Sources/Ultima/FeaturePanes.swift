import SwiftUI
import AppKit
import ApplicationServices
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
    @ObservedObject var appearance: IslandAppearance
    @State private var enabled = true
    @State private var allDisplays = false
    @State private var overFullScreen = true
    @State private var calendar = false
    @State private var downloads = true

    init(island: IslandController) {
        self.island = island
        _appearance = ObservedObject(wrappedValue: island.appearance)
    }

    var body: some View {
        Form {
            Section {
                IslandPreview(appearance: appearance)
                    .frame(height: 176)
                    .listRowInsets(EdgeInsets())
                Picker("Style", selection: $appearance.style) {
                    ForEach(IslandAppearance.Style.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Colors") {
                    HStack(spacing: 8) {
                        ForEach(IslandAppearance.presets) { preset in
                            Button { appearance.apply(preset) } label: {
                                Circle()
                                    .fill(LinearGradient(colors: [preset.startColor, preset.endColor], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(appearance.isSelected(preset) ? 0.9 : 0), lineWidth: 2).padding(-3))
                            }
                            .buttonStyle(.plain)
                            .help(preset.name)
                        }
                        Divider().frame(height: 18)
                        ColorPicker("Start color", selection: appearance.startBinding, supportsOpacity: false).labelsHidden()
                        ColorPicker("End color", selection: appearance.endBinding, supportsOpacity: false).labelsHidden()
                    }
                }
                LabeledContent("Transparency") {
                    HStack {
                        Slider(value: Binding(get: { 1 - appearance.opacity }, set: { appearance.opacity = 1 - $0 }), in: 0...0.65)
                        Text("\(Int(((1 - appearance.opacity) * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                    .frame(maxWidth: 260)
                }
                Toggle("Glowing edge", isOn: $appearance.glow)
            } header: {
                Text("Appearance")
            } footer: {
                FormNote("Liquid Glass blurs whatever is behind the island (macOS 26 or later). The strip right next to the camera always stays black so the island blends into the notch.")
            }
            Section {
                sizeSlider("Notch width", value: $appearance.notchWidth, range: IslandAppearance.notchWidthRange, signed: true)
                sizeSlider("Notch height", value: $appearance.notchHeight, range: IslandAppearance.notchHeightRange, signed: true)
                sizeSlider("Open width", value: $appearance.openWidth, range: IslandAppearance.openWidthRange, signed: false)
                sizeSlider("Open height", value: $appearance.openHeight, range: IslandAppearance.openHeightRange, signed: true)
                HStack {
                    Button("Show me") { island.open() }
                    Button("Reset size") { withAnimation(Motion.smooth) { appearance.resetSize() } }
                }
            } header: {
                Text("Size")
            } footer: {
                FormNote("Notch width and height grow (or shrink) the black shape around the camera, which also sizes the pop-ups. Open width and height size the island when you hover over it; the music artwork grows with it.")
            }
            Section {
                Picker("Style", selection: $appearance.hudStyle) {
                    ForEach(IslandAppearance.HUDStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(appearance.hudStyle.explanation).font(Typography.caption).foregroundStyle(Palette.textSecondary)
                Picker("Color", selection: $appearance.hudColor) {
                    ForEach(IslandAppearance.HUDColor.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show the percentage", isOn: $appearance.hudShowsPercent)
                    .disabled(appearance.hudStyle == .wings || appearance.hudStyle == .slim)
                LabeledContent("Stays for") {
                    HStack {
                        Slider(value: Self.rounded($appearance.hudDuration, to: 0.1), in: 0.8...4)
                        Text(String(format: "%.1f s", appearance.hudDuration)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    .frame(maxWidth: 260)
                }
                Button("Preview") { island.previewHUD() }
            } header: {
                Text("Volume and brightness pop-ups")
            } footer: {
                FormNote("What the island shows when you press the volume, brightness or keyboard-light keys. Preview shows your current volume.")
            }
            Section {
                Toggle("Show the island", isOn: $enabled)
                    .onChange(of: enabled) { _, v in island.enabled = v }
                Toggle("Also show on displays without a notch", isOn: $allDisplays)
                    .onChange(of: allDisplays) { _, v in island.allDisplays = v }
                Toggle("Show in full-screen apps", isOn: $overFullScreen)
                    .onChange(of: overFullScreen) { _, v in island.showOverFullScreen = v }
            } footer: {
                FormNote("Hover over the notch to open it. The island follows you to every desktop and full-screen app, sitting in the black strip around the camera. On displays without a notch it always hides when an app is full screen, so it never covers what you're watching.")
            }
            Section {
                LabeledContent("Open after") {
                    HStack {
                        Slider(value: Self.rounded($appearance.openDelay, to: 0.05), in: 0...1)
                        Text(Self.seconds(appearance.openDelay)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    .frame(maxWidth: 260)
                }
                LabeledContent("Stay open within") {
                    HStack {
                        Slider(value: Self.rounded($appearance.hoverReach, to: 2), in: 6...100)
                        Text("\(Int(appearance.hoverReach)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    .frame(maxWidth: 260)
                }
                LabeledContent("Close after") {
                    HStack {
                        Slider(value: Self.rounded($appearance.closeDelay, to: 0.05), in: 0...2)
                        Text(Self.seconds(appearance.closeDelay)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    .frame(maxWidth: 260)
                }
                Picker("Motion", selection: $appearance.motion) {
                    ForEach(IslandAppearance.MotionStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Open animation") {
                    HStack {
                        Picker("", selection: $appearance.openStyle) {
                            ForEach(IslandAppearance.OpenStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        Button("Preview") { island.previewOpen() }
                    }
                }
                .onChange(of: appearance.openStyle) { _, _ in island.previewOpen() }
            } header: {
                Text("Timing")
            } footer: {
                FormNote("How long the pointer rests on the notch before the island opens, how far the pointer can drift outside the open island before it counts as leaving (raise it if the island closes while you reach for the tabs), and how long it waits after you move away before closing. Motion: Smooth glides with a hint of spring, Bouncy springs more, Snappy is quickest. Open animation: Morph stretches the content out of the notch, Unfold rolls it down like a blind, Liquid pops it out of a droplet, Fade blurs it in.")
            }
            Section {
                LayoutPreview(appearance: appearance)
                ForEach(appearance.layout) { slot in
                    WidgetRow(appearance: appearance, slot: slot)
                }
                Toggle("Controls page (sliders and switches)", isOn: $appearance.showControlsPage)
                Toggle("Apps page (your open apps)", isOn: $appearance.showAppsPage)
                Button("Reset Layout") { withAnimation(Motion.snappy) { appearance.resetLayout() } }
            } header: {
                Text("Layout")
            } footer: {
                FormNote("Switch widgets on or off and move them up or down. Small widgets sit side by side in pairs; wide ones take a whole row. The clock and battery are always at the top. With both pages off, the tab bar under the island disappears.")
            }
            Section {
                Toggle("Next calendar event", isOn: $calendar)
                    .onChange(of: calendar) { _, v in island.showCalendar = v }
                Toggle("Download progress", isOn: $downloads)
                    .onChange(of: downloads) { _, v in island.showDownloads = v }
            } header: {
                Text("What it shows")
            } footer: {
                FormNote("Calendar events stay on this Mac; macOS asks once for access when you turn it on. The island also shows Ultima's own events: timers, AI answers, auto-quit and heat warnings. macOS doesn't let apps read other apps' notifications, so those can't appear here.")
            }
        }
        .onAppear {
            enabled = island.enabled
            allDisplays = island.allDisplays
            overFullScreen = island.showOverFullScreen
            calendar = island.showCalendar && island.calendarAuthorized
            downloads = island.showDownloads
        }
    }
}

/// One widget in Settings › Island › Layout: on/off, small or wide, move up or down.
struct WidgetRow: View {
    @ObservedObject var appearance: IslandAppearance
    let slot: IslandAppearance.WidgetSlot

    private var index: Int { appearance.layout.firstIndex { $0.kind == slot.kind } ?? 0 }
    private func update(_ change: (inout IslandAppearance.WidgetSlot) -> Void) {
        guard let i = appearance.layout.firstIndex(where: { $0.kind == slot.kind }) else { return }
        withAnimation(Motion.snappy) { change(&appearance.layout[i]) }
    }

    var body: some View {
        HStack(spacing: Space.m) {
            Toggle(isOn: Binding(get: { slot.enabled }, set: { v in update { $0.enabled = v } })) {
                Label(slot.kind.title, systemImage: slot.kind.symbol)
            }
            .toggleStyle(.checkbox)
            Spacer()
            Picker("", selection: Binding(get: { slot.wide }, set: { v in update { $0.wide = v } })) {
                Text("Small").tag(false)
                Text("Wide").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)
            .disabled(!slot.enabled)
            HStack(spacing: 2) {
                Button { withAnimation(Motion.snappy) { appearance.moveWidget(slot.kind, by: -1) } } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0)
                Button { withAnimation(Motion.snappy) { appearance.moveWidget(slot.kind, by: 1) } } label: { Image(systemName: "chevron.down") }
                    .disabled(index == appearance.layout.count - 1)
            }
            .buttonStyle(.borderless)
        }
        .opacity(slot.enabled ? 1 : 0.55)
    }
}

/// A small drawing of the open island with the current layout, so you can see the arrangement at a glance.
struct LayoutPreview: View {
    @ObservedObject var appearance: IslandAppearance

    private var rows: [[IslandAppearance.HomeWidget]] {
        WidgetLayout.rows(appearance.layout.filter(\.enabled).map { (id: $0.kind, compact: !$0.wide) })
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text("9:41").font(.system(size: 9, weight: .semibold))
                Spacer()
                Capsule().fill(.black).frame(width: 70, height: 12)
                Spacer()
                Image(systemName: "battery.75").font(.system(size: 9))
            }
            .foregroundStyle(.white.opacity(0.7))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 5) {
                    ForEach(row, id: \.self) { kind in
                        HStack(spacing: 4) {
                            Image(systemName: kind.symbol)
                            Text(kind.title).lineLimit(1)
                        }
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.1)))
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
            }
            if appearance.hasTabs {
                HStack(spacing: 10) {
                    Text("Home")
                    if appearance.showControlsPage { Text("Controls") }
                    if appearance.showAppsPage { Text("Apps") }
                }
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(10)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.06)))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .animation(Motion.snappy, value: appearance.layout)
    }
}

extension IslandPane {
    func sizeSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, signed: Bool) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Self.rounded(value, to: 1), in: range)
                Text(signed && value.wrappedValue > 0 ? "+\(Int(value.wrappedValue)) pt" : "\(Int(value.wrappedValue)) pt")
                    .monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            .frame(maxWidth: 260)
        }
    }

    /// A slider binding that snaps to `step` without drawing tick marks.
    static func rounded(_ b: Binding<Double>, to step: Double) -> Binding<Double> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = ($0 / step).rounded() * step })
    }

    static func seconds(_ value: Double) -> String {
        value < 0.01 ? "Instant" : String(format: "%.2f s", value)
    }
}

/// A small mock of the open island over a pretend wallpaper, so style changes show instantly.
struct IslandPreview: View {
    @ObservedObject var appearance: IslandAppearance

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.45), Color(red: 0.45, green: 0.36, blue: 0.85), Color(red: 0.12, green: 0.55, blue: 0.75)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .bottomLeading) {
                    Circle().fill(Color.white.opacity(0.25)).frame(width: 120).offset(x: 40, y: 50)
                }
            ZStack(alignment: .top) {
                IslandBackground(appearance: appearance, bottomRadius: 24, shoulder: 10, emphasis: 1, notchHeight: 22)
                VStack(spacing: 8) {
                    HStack {
                        Text("9:41").font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Image(systemName: "battery.75percent")
                        Text("76%").font(.system(size: 10, weight: .semibold))
                    }
                    .frame(height: 22)
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.gradient).frame(width: 52, height: 52)
                            .overlay(Image(systemName: "music.note").foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Clair de Lune").font(.system(size: 11, weight: .semibold))
                            Text("Debussy").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                            HStack(spacing: 12) {
                                Image(systemName: "backward.fill"); Image(systemName: "pause.fill"); Image(systemName: "forward.fill")
                            }
                            .font(.system(size: 10)).padding(.top, 4)
                        }
                        Spacer()
                        Capsule().fill(appearance.gradient).frame(width: 54, height: 18)
                            .overlay(Text("Silent").font(.system(size: 9, weight: .semibold)))
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
                }
                .padding(.horizontal, 22)
                .foregroundStyle(.white)
                UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 8, bottomTrailing: 8), style: .continuous)
                    .fill(Color.black).frame(width: 96, height: 22)   // the camera housing
            }
            .frame(width: 340, height: 128)
            .environment(\.colorScheme, .dark)
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                    Button(fans.installing ? "Removing…" : "Remove Fan Helper") { fans.installHelper(uninstall: true) }
                        .disabled(fans.installing)
                } else {
                    Text("Changing fan speed needs a tiny helper with administrator rights. Click Install and enter your Mac password in the window that appears.")
                        .font(Typography.rowSubtitle)
                    HStack {
                        Button(fans.installing ? "Installing…" : "Install Fan Helper") { fans.installHelper() }
                            .buttonStyle(.borderedProminent)
                            .disabled(fans.installing)
                        if fans.installing { ProgressView().controlSize(.small) }
                        Spacer()
                    }
                    DisclosureGroup("Or use Terminal") {
                        CommandToCopy(command: FanController.installCommand())
                    }
                }
                if let message = fans.installMessage { FormNote(message) }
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
    @ObservedObject var quitOnClose: QuitOnClose
    let enableAccessibilityFeatures: () -> Void
    @State private var rules: [AutoQuitRule] = []
    @State private var trusted = AXIsProcessTrusted()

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
                Toggle("Quit an app when I close its last window", isOn: $quitOnClose.enabled)
                    .onChange(of: quitOnClose.enabled) { _, _ in enableAccessibilityFeatures(); trusted = AXIsProcessTrusted() }
                if quitOnClose.enabled && !trusted {
                    HStack {
                        Label("Needs Accessibility", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
                        Spacer()
                        Button("Allow…") { enableAccessibilityFeatures() }
                    }
                }
                if quitOnClose.enabled {
                    ForEach(quitOnClose.exceptions, id: \.self) { id in
                        HStack {
                            Text(Self.appName(id))
                            Spacer()
                            Button { quitOnClose.removeException(id) } label: { Image(systemName: "minus.circle.fill") }
                                .buttonStyle(.borderless).foregroundStyle(Palette.textTertiary)
                                .help("Remove from exceptions")
                        }
                    }
                    Menu("Add Exception…") {
                        ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                                    && !quitOnClose.exceptions.contains($0.bundleIdentifier!) }
                                    .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id: \.bundleIdentifier) { app in
                            Button(app.localizedName ?? app.bundleIdentifier ?? "App") { quitOnClose.addException(bundleID: app.bundleIdentifier!) }
                        }
                        Divider()
                        Button("Choose from Applications…") {
                            let panel = NSOpenPanel()
                            panel.directoryURL = URL(fileURLWithPath: "/Applications")
                            panel.allowedContentTypes = [.application]
                            if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
                                quitOnClose.addException(bundleID: id)
                            }
                        }
                    }
                    .fixedSize()
                }
            } header: {
                Text("Quit on close")
            } footer: {
                FormNote("Closing an app's last window quits it, the normal polite way. Apps listed here are left running (they're meant to stay open without a window). Apps playing sound are never quit.")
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

    static func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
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
