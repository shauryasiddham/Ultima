import AppKit
import SwiftUI
import UltimaCore
import DesignSystem
import AI
import SystemKit

/// Grows out of the notch: soft concave shoulders at the top, smooth rounded corners at the bottom.
public struct IslandShape: Shape {
    public var bottomRadius: CGFloat
    public var shoulder: CGFloat

    public init(bottomRadius: CGFloat, shoulder: CGFloat = 8) {
        self.bottomRadius = bottomRadius
        self.shoulder = shoulder
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, shoulder) }
        set { bottomRadius = newValue.first; shoulder = newValue.second }
    }

    public func path(in rect: CGRect) -> Path {
        let s = max(0, min(shoulder, rect.width / 6, rect.height / 3))
        let r = max(0, min(bottomRadius, (rect.width - 2 * s) / 2, rect.height - s))
        let k: CGFloat = 0.56   // close to a circle, slightly softer
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s),
                   control1: CGPoint(x: rect.minX + s * k, y: rect.minY),
                   control2: CGPoint(x: rect.minX + s, y: rect.minY + s * (1 - k)))
        p.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - r))
        p.addCurve(to: CGPoint(x: rect.minX + s + r, y: rect.maxY),
                   control1: CGPoint(x: rect.minX + s, y: rect.maxY - r * (1 - k)),
                   control2: CGPoint(x: rect.minX + s + r * (1 - k), y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - s - r, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - r),
                   control1: CGPoint(x: rect.maxX - s - r * (1 - k), y: rect.maxY),
                   control2: CGPoint(x: rect.maxX - s, y: rect.maxY - r * (1 - k)))
        p.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                   control1: CGPoint(x: rect.maxX - s, y: rect.minY + s * (1 - k)),
                   control2: CGPoint(x: rect.maxX - s * k, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var appearance: IslandAppearance
    @ObservedObject var controls: SystemControls
    /// The real camera housing; `geometry` is it with the size adjustments from Settings.
    let notch: NotchGeometry
    var geometry: NotchGeometry { appearance.adjusted(notch) }
    let control: (NowPlayingSource.Command, IslandModel.NowPlaying.Player) -> Void

    enum Layout {
        static let expandedWidth: CGFloat = 600
        static let wing: CGFloat = 46
        static let compactShoulder: CGFloat = 6
        static let openShoulder: CGFloat = 12
        static let main: CGFloat = 108
        static let quick: CGFloat = 38
        static let toast: CGFloat = 54
        static let answer: CGFloat = 170
        static let row: CGFloat = 50
        static let gap: CGFloat = 10
        static let bottom: CGFloat = 16
        static let hud: CGFloat = 42
        static let cleaning: CGFloat = 62
        static let sliders: CGFloat = 134
        static let tiles: CGFloat = 84
        static let apps: CGFloat = 164
        static let camera: CGFloat = 250
        /// The tab bar floating under the open island (part of its hover area).
        static let tabBar: CGFloat = 40
        static let tabGap: CGFloat = 8
        static let controlsWidget: CGFloat = 86
        static let assistantWidget: CGFloat = 56
        static let batteryWidget: CGFloat = 92
    }

    /// Height of one home widget.
    static func widgetHeight(_ kind: IslandAppearance.HomeWidget, _ a: IslandAppearance) -> CGFloat {
        switch kind {
        case .music, .system: return Layout.main + CGFloat(a.openHeight)
        case .timers, .actions: return Layout.quick
        case .controls: return Layout.controlsWidget
        case .calendar: return Layout.row
        case .assistant: return Layout.assistantWidget
        case .battery: return Layout.batteryWidget
        }
    }

    /// The home page's rows, skipping widgets with nothing to show (no upcoming event).
    static func homeRows(_ m: IslandModel, _ a: IslandAppearance) -> [[IslandAppearance.HomeWidget]] {
        let items = a.layout.filter { $0.enabled && ($0.kind != .calendar || m.nextEvent != nil) }
        return WidgetLayout.rows(items.map { (id: $0.kind, compact: !$0.wide) })
    }

    static func headerHeight(_ g: NotchGeometry) -> CGFloat { max(g.height, 30) }

    /// The island's current size; also used by the controller for hover hit-testing.
    static func size(for m: IslandModel, appearance a: IslandAppearance, geometry raw: NotchGeometry) -> CGSize {
        let g = a.adjusted(raw)
        let base = max(g.width, g.hasNotch ? 0 : 150)
        if m.expanded {
            return CGSize(width: max(CGFloat(a.openWidth), g.width + 320), height: expandedHeight(m, a, g))
        }
        if let s = m.assistant {
            return CGSize(width: max(base + 340, 520), height: g.height + AssistantRow.height(s))
        }
        if m.cleaning != nil {
            return CGSize(width: max(base + 300, 460), height: g.height + Layout.cleaning)
        }
        if let hud = m.hud {
            let style = hud.kind == .mic ? .segments : a.hudStyle
            switch style {
            case .wings: return CGSize(width: base + 2 * (Layout.wing + Layout.compactShoulder), height: g.height)
            case .slim: return CGSize(width: max(base + 160, 320), height: g.height + HUDRow.height(.slim))
            case .big: return CGSize(width: max(base + 240, 420), height: g.height + HUDRow.height(.big))
            default: return CGSize(width: max(base + 220, 400), height: g.height + Layout.hud)
            }
        }
        if m.toast != nil {
            return CGSize(width: max(base + 260, 400), height: g.height + 58)
        }
        if m.compact != .none {
            let extra: CGFloat = (m.compact == .timer || m.compact == .event) ? 18 : 0
            return CGSize(width: base + 2 * (Layout.wing + Layout.compactShoulder) + extra, height: g.height)
        }
        return CGSize(width: g.width, height: g.height)
    }

    static func expandedHeight(_ m: IslandModel, _ a: IslandAppearance, _ g: NotchGeometry) -> CGFloat {
        var h = headerHeight(g)
        func add(_ x: CGFloat) { h += Layout.gap + x }
        if m.toast != nil { add(Layout.toast) }
        switch m.page {
        case .home:
            for row in homeRows(m, a) { add(row.map { widgetHeight($0, a) }.max() ?? 0) }
            if m.answer != nil { add(Layout.answer) }
            for _ in m.timers { add(Layout.row) }
            for _ in m.activities { add(Layout.row) }
        case .controls:
            add(Layout.sliders)
            add(Layout.tiles)
        case .apps:
            add(Layout.apps)
        case .camera:
            add(Layout.camera)
        }
        return min(h + Layout.bottom, 620)
    }

    private var visible: Bool { geometry.hasNotch || model.hasAnything || model.expanded }

    var body: some View {
        let size = Self.size(for: model, appearance: appearance, geometry: geometry)
        let open = model.expanded
        let notchHUD = model.hud.map { $0.kind != .mic && appearance.hudStyle == .wings } ?? false
        let toast = !open && (model.toast != nil || (model.hud != nil && !notchHUD) || model.cleaning != nil || model.assistant != nil)
        let slim = !open && model.toast == nil && model.cleaning == nil && model.hud != nil && appearance.hudStyle == .slim && model.hud?.kind != .mic
        let radius: CGFloat = open ? 30 : (slim ? 14 : (toast ? 22 : 13))
        let shoulder: CGFloat = open ? Layout.openShoulder : (toast ? 10 : Layout.compactShoulder)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                IslandBackground(appearance: appearance, bottomRadius: radius, shoulder: shoulder,
                                 emphasis: open || toast ? 1 : 0, notchHeight: geometry.height)
                Group {
                    if open {
                        expandedContent
                            .padding(.horizontal, Layout.openShoulder + 12)
                            .transition(.islandContent(scale: 0.96))
                    } else if let a = model.assistant {
                        AssistantRow(state: a, appearance: appearance, model: model)
                            .padding(.top, geometry.height)
                            .transition(.islandContent(scale: 0.92))
                    } else if let c = model.cleaning {
                        CleaningRow(cleaning: c, now: model.now, controls: controls, appearance: appearance)
                            .padding(.top, geometry.height + 3)
                            .transition(.islandContent(scale: 0.94))
                    } else if let h = model.hud {
                        if notchHUD {
                            HUDRow(hud: h, appearance: appearance, notchWidth: geometry.width)
                                .frame(height: geometry.height)
                                .transition(.islandContent(scale: 0.9))
                        } else {
                            HUDRow(hud: h, appearance: appearance, notchWidth: geometry.width)
                                .padding(.top, geometry.height + 1)
                                .transition(.islandContent(scale: 0.9))
                        }
                    } else if let t = model.toast {
                        toastRow(t)
                            .padding(.top, geometry.height + 6)
                            .padding(.horizontal, 26)
                            .transition(.islandContent(scale: 0.92))
                    } else {
                        compactContent
                            .frame(height: geometry.height)
                            .padding(.horizontal, Layout.compactShoulder)
                            .transition(.islandContent(scale: 0.98))
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(IslandShape(bottomRadius: radius, shoulder: shoulder))
            }
            .overlay {
                if !open, let a = model.assistant, a.phase == .listening || a.phase == .thinking {
                    AssistantGlow(shape: IslandShape(bottomRadius: radius, shoulder: shoulder),
                                  colors: [appearance.startColor, appearance.endColor], thinking: a.phase == .thinking)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .opacity(visible ? 1 : 0)
            .environment(\.colorScheme, .dark)
            if open && appearance.hasTabs {
                IslandTabBar(model: model, appearance: appearance)
                    .padding(.top, Layout.tabGap)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -12)).combined(with: .scale(scale: 0.8, anchor: .top)),
                                            removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .top))))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.adaptive(Motion.island), value: size)
        // A fresh copy after a Space switch: animations caught mid-switch can't stay stuck (see IslandController).
        .id(model.redrawToken)
    }

    // MARK: Compact (closed)

    @ViewBuilder private var compactContent: some View {
        let side = Layout.wing - 10
        HStack(spacing: 0) {
            Group {
                switch model.compact {
                case .music:
                    artwork(model.nowPlaying?.artwork, size: 22, radius: 6)
                case .timer:
                    Image(systemName: "timer").foregroundStyle(.orange)
                case .answer:
                    Image(systemName: "sparkles").foregroundStyle(appearance.gradient)
                case .activity:
                    Image(systemName: model.activities.first?.symbol ?? "gearshape.2.fill").foregroundStyle(.blue)
                case .event:
                    Image(systemName: "calendar").foregroundStyle(.red)
                case .none:
                    EmptyView()
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .frame(width: side, alignment: .leading)
            Spacer(minLength: geometry.width)
            Group {
                switch model.compact {
                case .music:
                    Waveform(playing: model.nowPlaying?.isPlaying ?? false, colors: [appearance.startColor, .pink])
                case .timer:
                    if let t = model.timers.min(by: { $0.ends < $1.ends }) {
                        Text(DurationText.clock(t.ends.timeIntervalSince(model.now)))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                case .answer:
                    if model.answer?.isBusy == true { ProgressView().controlSize(.mini).tint(.white) }
                    else { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                case .activity:
                    if let p = model.activities.first?.progress { ProgressRing(progress: p) }
                    else { ProgressView().controlSize(.mini).tint(.white) }
                case .event:
                    if let e = model.nextEvent {
                        Text(e.start <= model.now ? "now" : "in \(max(1, Int(e.start.timeIntervalSince(model.now) / 60)))m")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.red)
                    }
                case .none:
                    EmptyView()
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(width: side + (model.compact == .timer || model.compact == .event ? 18 : 0), alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .foregroundStyle(.white)
    }

    // MARK: Toast

    private func toastRow(_ t: IslandModel.Toast) -> some View {
        HStack(spacing: Space.m) {
            ToastIcon(symbol: t.symbol, tint: t.tint, pulse: t.pulse)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let s = t.subtitle {
                    Text(s).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let title = t.actionTitle, let action = t.action {
                Button(title) { action(); model.dismissToast() }
                    .buttonStyle(IslandButtonStyle())
            }
            if let ring = t.ring {
                LevelRing(value: ring, tint: t.tint == .white || t.tint == .gray ? .green : t.tint)
            }
        }
        .foregroundStyle(.white)
        .frame(height: 44)
    }

    // MARK: Open

    private var expandedContent: some View {
        VStack(spacing: Layout.gap) {
            header.frame(height: Self.headerHeight(geometry))
            if let t = model.toast {
                toastRow(t).padding(.horizontal, 10).frame(height: Layout.toast).islandCard()
            }
            Group {
                switch model.page {
                case .home: homePage
                case .controls: ControlsPage(controls: controls, model: model, appearance: appearance)
                case .apps: AppsPage(model: model, controls: controls, appearance: appearance)
                case .camera: CameraPage()
                }
            }
            .transition(.islandPage(forward: model.pageForward))
            Spacer(minLength: 0)
        }
        .padding(.bottom, Layout.bottom)
        .foregroundStyle(.white)
    }

    private var homePage: some View {
        VStack(spacing: Layout.gap) {
            ForEach(Array(Self.homeRows(model, appearance).enumerated()), id: \.offset) { _, row in
                HStack(spacing: Layout.gap) {
                    ForEach(row, id: \.self) { kind in widget(kind, paired: row.count > 1) }
                }
                .frame(height: row.map { Self.widgetHeight($0, appearance) }.max() ?? 0)
            }
            if let answer = model.answer {
                AnswerCard(service: answer, accent: appearance.gradient) { model.dismissAnswer() }
                    .padding(12)
                    .frame(height: Layout.answer)
                    .islandCard()
            }
            ForEach(model.timers) { timerRow($0).frame(height: Layout.row) }
            ForEach(model.activities) { activityRow($0).frame(height: Layout.row) }
        }
    }

    @ViewBuilder private func widget(_ kind: IslandAppearance.HomeWidget, paired: Bool) -> some View {
        switch kind {
        case .music:
            mediaCard
        case .system:
            if paired { systemCard.frame(width: 212) } else { systemCard }
        case .timers:
            timersRow.frame(maxWidth: .infinity, alignment: .leading)
        case .actions:
            if paired { actionsRow.fixedSize() } else { actionsRow.frame(maxWidth: .infinity, alignment: .trailing) }
        case .controls:
            controlsWidget
        case .calendar:
            if let e = model.nextEvent { eventRow(e) }
        case .assistant:
            assistantWidget
        case .battery:
            batteryWidget
        }
    }

    // MARK: Battery

    private var batteryWidget: some View {
        HStack(spacing: 14) {
            if let b = model.battery {
                BatteryRing(percent: b.percent, charging: b.charging, onAC: b.onAC)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Self.batteryHeadline(b, model.batteryDetails))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                    Text(Self.batteryHealthLine(model.batteryDetails))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(model.batteryDetails?.condition == nil ? .white.opacity(0.6) : .orange)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                energyList
            } else {
                Image(systemName: "powerplug.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.green)
                Text("This Mac runs on mains power (no battery)").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .islandCard()
        .onAppear { model.refreshBatteryDetails() }
    }

    private var energyList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("USING THE MOST ENERGY")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            if let apps = model.batteryDetails?.topApps {
                if apps.isEmpty {
                    Text("Nothing is using much").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
                ForEach(apps) { app in
                    HStack(spacing: 6) {
                        if let path = app.iconPath {
                            Image(nsImage: IconCache.shared.icon(forPath: path)).resizable().frame(width: 15, height: 15)
                        } else {
                            Image(systemName: "app.fill").font(.system(size: 11)).frame(width: 15, height: 15)
                        }
                        Text(app.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    }
                    .transition(.opacity)
                }
            } else {
                Text("Checking…").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 168, alignment: .leading)
        .animation(Motion.content, value: model.batteryDetails?.topApps)
    }

    static func batteryHeadline(_ b: IslandModel.BatteryStatus, _ d: IslandModel.BatteryDetails?) -> String {
        if b.charging {
            return d?.minutesToFull.map { "Charging · full in \(BatteryMath.duration(minutes: $0))" } ?? "Charging · \(b.percent)%"
        }
        if b.onAC { return b.percent >= 99 ? "Fully charged" : "Plugged in · not charging" }
        return d?.minutesToEmpty.map { "\(BatteryMath.duration(minutes: $0)) left" } ?? "Working out time left…"
    }

    static func batteryHealthLine(_ d: IslandModel.BatteryDetails?) -> String {
        guard let d else { return " " }
        var parts: [String] = []
        if let h = d.healthPercent { parts.append("Health \(h)%") }
        if let c = d.cycles { parts.append("\(c) cycles") }
        if d.condition != nil { parts.append("Service recommended") }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    private var controlsWidget: some View {
        VStack(spacing: 10) {
            IslandSlider(symbol: controls.muted ? "speaker.slash.fill" : "speaker.wave.3.fill",
                         value: controls.muted ? 0 : controls.volume, available: controls.volumeAvailable,
                         unavailable: "This output has no volume control", tint: appearance.gradient) { controls.setVolume($0) }
            IslandSlider(symbol: "sun.max.fill", value: controls.brightness ?? 0, available: controls.brightness != nil,
                         unavailable: "No built-in display", tint: LinearGradient(colors: [.orange, .yellow], startPoint: .leading, endPoint: .trailing)) {
                controls.setBrightness($0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    /// A text box to click into, and a microphone to talk instead.
    private var assistantWidget: some View {
        HStack(spacing: 10) {
            JarvisLogo(style: appearance.jarvisLogo, voice: model.voice, phase: .answer, colors: [appearance.startColor, appearance.endColor])
                .frame(width: 30, height: 30)
            Button { model.actions.typeToAssistant() } label: {
                Text("Ask Jarvis…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .padding(.horizontal, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 34)
                    .background(Capsule().fill(.white.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressStyle())
            .focusEffectDisabled()
            .help("Type to Jarvis")
            Button { model.actions.toggleAssistant() } label: {
                Image(systemName: "mic.fill").font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(appearance.gradient))
                    .contentShape(Circle())
            }
            .buttonStyle(IslandPressStyle())
            .help(model.actions.assistantHint())
            .accessibilityLabel("Talk to Jarvis")
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(model.now, format: .dateTime.hour().minute())
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
            Text(model.now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            Spacer(minLength: geometry.width + 16)
            if let t = model.system.cpu {
                HStack(spacing: 3) {
                    Image(systemName: "thermometer.medium").foregroundStyle(TempRing.color(t))
                    Text("\(Int(t))°").monospacedDigit()
                }
            }
            if let b = model.battery {
                HStack(spacing: 4) {
                    Image(systemName: Self.batterySymbol(b))
                        .foregroundStyle(b.charging || b.onAC ? .green : (b.percent <= 20 ? .red : .white))
                    Text("\(b.percent)%").monospacedDigit()
                }
            }
        }
        .font(.system(size: 12, weight: .semibold))
    }

    static func batterySymbol(_ b: IslandModel.BatteryStatus) -> String {
        if b.charging { return "battery.100percent.bolt" }
        switch b.percent {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    // MARK: Media

    private static let spotifyInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil

    private var mediaCard: some View {
        Group {
            if let np = model.nowPlaying {
                HStack(spacing: 12) {
                    artwork(np.artwork, size: 84 + CGFloat(appearance.openHeight), radius: 16)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(np.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(np.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        Spacer(minLength: 0)
                        HStack(spacing: 18) {
                            controlButton("backward.fill") { control(.previous, np.player) }
                            controlButton(np.isPlaying ? "pause.fill" : "play.fill", size: 21) { control(.playpause, np.player) }
                            controlButton("forward.fill") { control(.next, np.player) }
                            Spacer(minLength: 0)
                            Waveform(playing: np.isPlaying, colors: [appearance.startColor, .pink])
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(appearance.gradient.opacity(0.55))
                        .overlay(Image(systemName: "music.note").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white.opacity(0.9)))
                        .frame(width: 84 + CGFloat(appearance.openHeight), height: 84 + CGFloat(appearance.openHeight))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nothing playing").font(.system(size: 14, weight: .semibold))
                        Text("Music and Spotify show up here").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        Spacer(minLength: 0)
                        HStack(spacing: 6) {
                            Button("Music") { Self.openApp("com.apple.Music") }.buttonStyle(IslandButtonStyle())
                            if Self.spotifyInstalled {
                                Button("Spotify") { Self.openApp("com.spotify.client") }.buttonStyle(IslandButtonStyle())
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .islandCard()
    }

    static func openApp(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Temperatures and fan

    private var systemCard: some View {
        let s = model.system
        return VStack(spacing: 9) {
            HStack(spacing: 10) {
                TempRing(label: "CPU", value: s.cpu)
                TempRing(label: "GPU", value: s.gpu)
                VStack(alignment: .leading, spacing: 1) {
                    FanGlyph(spinning: (s.fanRPM ?? 0) >= 100)
                    Text(Self.fanText(s.fanRPM)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                    Text("fan").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 3) {
                ForEach([FanProfile.automatic, .balanced, .max], id: \.self) { p in
                    Button { model.actions.setFanProfile(p) } label: {
                        Text(p.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 22)
                            .background(Capsule().fill(s.profile == p ? AnyShapeStyle(appearance.gradient) : AnyShapeStyle(Color.white.opacity(0.07))))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(IslandPressStyle())
                    .help(p == .automatic ? "Apple's automatic fan control" : (s.helperInstalled ? p.explanation : "Needs the fan helper (Settings › Fans)"))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    static func fanText(_ rpm: Double?) -> String {
        guard let rpm else { return "—" }
        if rpm < 100 { return "Off" }
        return rpm >= 1000 ? String(format: "%.1fk", rpm / 1000) : "\(Int(rpm))"
    }

    // MARK: Quick actions

    private var timersRow: some View {
        HStack(spacing: 8) {
            ForEach([5, 15, 25], id: \.self) { m in
                Button { model.startTimer(seconds: TimeInterval(m * 60), label: "") } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "timer").foregroundStyle(.orange)
                        Text("\(m) min")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.07)))
                    .contentShape(Capsule())
                }
                .buttonStyle(IslandPressStyle())
                .help("Start a \(m)-minute timer")
            }
        }
    }

    private var actionsRow: some View {
        HStack(spacing: 8) {
            quickAction("magnifyingglass", "Open the command bar") { model.close(); model.actions.openCommandBar() }
            quickAction("waveform", "Talk to Jarvis") { model.actions.toggleAssistant() }
            quickAction("circle.lefthalf.filled", "Switch light / dark mode") { model.actions.toggleDarkMode() }
            quickAction("lock.fill", "Lock screen") { model.close(); model.actions.lockScreen() }
        }
    }

    private func quickAction(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(IslandPressStyle())
        .help(help)
    }

    // MARK: Rows

    private func timerRow(_ t: IslandModel.IslandTimer) -> some View {
        let remaining = t.ends.timeIntervalSince(model.now)
        return HStack(spacing: 12) {
            Image(systemName: "timer").font(.system(size: 16, weight: .semibold)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(t.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                IslandBar(value: 1 - remaining / max(1, t.total), color: .orange)
            }
            Text(DurationText.clock(remaining))
                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                .foregroundStyle(.orange)
            Button { model.cancelTimer(t.id) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .islandCard()
    }

    private func activityRow(_ a: IslandModel.Activity) -> some View {
        HStack(spacing: 12) {
            Image(systemName: a.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(a.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer()
                    if let d = a.detail { Text(d).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.55)) }
                }
                if let p = a.progress {
                    IslandBar(value: p, color: .blue)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(.blue).frame(height: 4)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .islandCard()
    }

    private func eventRow(_ e: IslandModel.Event) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: e.color ?? .systemRed)).frame(width: 4, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(eventTime(e)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer()
            Image(systemName: "calendar").foregroundStyle(.white.opacity(0.4))
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .islandCard()
    }

    private func eventTime(_ e: IslandModel.Event) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        let range = "\(f.string(from: e.start)) – \(f.string(from: e.end))"
        if e.start <= model.now { return "Now · until \(f.string(from: e.end))" }
        let mins = Int(e.start.timeIntervalSince(model.now) / 60)
        let soon = mins < 60 ? "In \(max(1, mins)) min · " : ""
        return soon + range + (e.location.map { " · \($0)" } ?? "")
    }

    private func controlButton(_ symbol: String, size: CGFloat = 15, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
    }

    @ViewBuilder private func artwork(_ image: NSImage?, size: CGFloat, radius: CGFloat) -> some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color.pink, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: "music.note").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white))
                .frame(width: size, height: size)
        }
    }
}

extension View {
    /// A soft frosted card inside the open island.
    func islandCard(radius: CGFloat = 18) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        )
    }
}

/// The battery widget's ring: green, then orange under 20%, red under 10%; a bolt while charging.
struct BatteryRing: View {
    let percent: Int
    let charging: Bool
    let onAC: Bool

    private var tint: Color { charging || onAC || percent > 20 ? .green : (percent > 10 ? .orange : .red) }

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 4.5)
            Circle().trim(from: 0, to: max(0.02, Double(percent) / 100))
                .stroke(tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.5), radius: 3)
            VStack(spacing: -1) {
                if charging {
                    Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(tint)
                }
                Text("\(percent)%").font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
            }
        }
        .frame(width: 50, height: 50)
        .animation(Motion.content, value: percent)
    }
}

/// AI answer handed off from the command bar.
struct AnswerCard: View {
    @ObservedObject var service: AIService
    let accent: LinearGradient
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(accent)
                Text(service.task?.title ?? "Answer").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                if service.isBusy { ProgressView().controlSize(.mini).tint(.white) }
                Button("Copy") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(service.text, forType: .string)
                }
                .buttonStyle(IslandButtonStyle())
                .disabled(service.text.isEmpty)
                Button { service.cancel(); dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5))
            }
            ScrollView {
                Text(answerText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    private var answerText: AttributedString {
        if case .failed(let m) = service.phase { return AttributedString(m) }
        let text = service.text.isEmpty ? "Thinking…" : service.text
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// Temperature as a ring: green when cool, orange when warm, red when hot.
struct TempRing: View {
    let label: String
    let value: Double?

    static func color(_ t: Double) -> Color {
        t < 60 ? .mint : (t < 80 ? .orange : .red)
    }

    var body: some View {
        let v = value ?? 0
        let fraction = value == nil ? 0 : min(1, max(0.04, (v - 25) / 75))
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Self.color(v), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(value.map { "\(Int($0.rounded()))°" } ?? "—").font(.system(size: 12, weight: .bold).monospacedDigit())
                Text(label).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: 46, height: 46)
    }
}

struct FanGlyph: View {
    let spinning: Bool
    @State private var angle = 0.0

    var body: some View {
        Image(systemName: "fan.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.cyan)
            .rotationEffect(.degrees(angle))
            .onAppear { spin(spinning) }
            .onChange(of: spinning) { _, s in spin(s) }
    }

    private func spin(_ on: Bool) {
        if on {
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { angle = 360 }
        } else {
            withAnimation(.easeOut(duration: 0.6)) { angle = 0 }
        }
    }
}

struct IslandBar: View {
    let value: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 4)
    }
}

struct Waveform: View {
    let playing: Bool
    var colors: [Color] = [.pink, .orange]
    @State private var phase = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .bottom, endPoint: .top))
                    .frame(width: 3, height: playing ? (phase ? [10, 16, 7, 13][i] : [14, 6, 15, 8][i]) : 3)
            }
        }
        .frame(height: 16)
        .onAppear { if playing { animate() } }
        .onChange(of: playing) { _, p in if p { animate() } }
    }

    private func animate() {
        withAnimation(.easeInOut(duration: 0.42).repeatForever(autoreverses: true)) { phase.toggle() }
    }
}

struct ProgressRing: View {
    let progress: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
            Circle().trim(from: 0, to: progress).stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}

struct IslandButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(prominent ? Color.white.opacity(configuration.isPressed ? 0.75 : 0.92)
                                                 : Color.white.opacity(configuration.isPressed ? 0.25 : 0.14)))
            .foregroundStyle(prominent ? Color.black : Color.white)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

/// A percentage ring that fills up when it appears (device battery, charge level).
struct LevelRing: View {
    let value: Double
    let tint: Color
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.15), lineWidth: 3.5)
            Circle().trim(from: 0, to: shown)
                .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.6), radius: 3)
            Text("\(Int((value * 100).rounded()))")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .frame(width: 34, height: 34)
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.15)) { shown = value } }
        .onChange(of: value) { _, v in withAnimation(Motion.smooth) { shown = v } }
    }
}

struct IslandPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

// MARK: - Fluid transitions

/// Squashes, blurs and nudges content, always from the top edge (where the notch is).
private struct Stretch: ViewModifier {
    var x: CGFloat = 1
    var y: CGFloat = 1
    var blur: CGFloat = 0
    var offset: CGFloat = 0
    func body(content: Content) -> some View {
        content.blur(radius: blur).scaleEffect(x: x, y: y, anchor: .top).offset(y: offset)
    }
}

/// Reveals content from the top down, like a blind rolling open.
private struct Reveal: ViewModifier {
    let progress: CGFloat
    func body(content: Content) -> some View {
        content.mask(alignment: .top) {
            Rectangle().scaleEffect(x: 1, y: max(progress, 0.001), anchor: .top)
        }
    }
}

extension AnyTransition {
    /// Switching pages on the open island: the new page glides in from the side of the tab you picked
    /// while the old one dissolves in place (so the two never collide while the island resizes).
    static func islandPage(forward: Bool) -> AnyTransition {
        let arrive = AnyTransition.modifier(active: Stretch(x: 0.98, y: 0.98, blur: 6), identity: Stretch())
            .combined(with: .offset(x: forward ? 34 : -34))
            .combined(with: .opacity)
            .animation(Motion.adaptive(.spring(duration: 0.38, bounce: 0.1)).delay(0.03))
        let leave = AnyTransition.modifier(active: Stretch(x: 0.98, y: 0.98, blur: 6), identity: Stretch())
            .combined(with: .opacity)
            .animation(Motion.adaptive(.easeIn(duration: 0.12)))
        return .asymmetric(insertion: arrive, removal: leave)
    }

    /// Content arriving in and leaving the island, in the style chosen in Settings › Island.
    /// Arrivals start a beat after the shape begins to grow; departures are quick so the content is gone
    /// before the shape tucks back into the notch.
    static func islandContent(scale: CGFloat) -> AnyTransition {
        let settled = Stretch()
        let leave = AnyTransition.modifier(active: Stretch(x: 0.97, y: 0.82, blur: 8, offset: -4), identity: settled)
            .combined(with: .opacity).animation(Motion.adaptive(.easeIn(duration: 0.14)))
        switch IslandAppearance.OpenStyle.current {
        case .morph:
            // Pulled out of the notch: starts narrow and flat, stretches to full size.
            let arrive = AnyTransition.modifier(active: Stretch(x: 0.72, y: 0.3, blur: 12), identity: settled)
                .combined(with: .opacity).animation(Motion.adaptive(Motion.island).delay(0.04))
            return .asymmetric(insertion: arrive, removal: leave)
        case .unfold:
            // Rolls down from the notch, then rolls back up.
            let arrive = AnyTransition.modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1))
                .combined(with: .modifier(active: Stretch(blur: 4, offset: -10), identity: settled))
                .combined(with: .opacity).animation(Motion.adaptive(Motion.island).delay(0.03))
            let rollUp = AnyTransition.modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1))
                .combined(with: .opacity).animation(Motion.adaptive(.easeIn(duration: 0.18)))
            return .asymmetric(insertion: arrive, removal: rollUp)
        case .liquid:
            // Pops out of a droplet with a little bounce.
            let arrive = AnyTransition.modifier(active: Stretch(x: 0.3, y: 0.3, blur: 18, offset: -8), identity: settled)
                .combined(with: .opacity).animation(Motion.adaptive(.spring(duration: 0.55, bounce: 0.34)).delay(0.03))
            return .asymmetric(insertion: arrive, removal: leave)
        case .fade:
            return .modifier(active: Stretch(x: scale, y: scale, blur: 6), identity: settled).combined(with: .opacity)
        }
    }
}

/// The toast's icon. Device toasts send out two soft rings, like a signal finding its device.
struct ToastIcon: View {
    let symbol: String
    let tint: Color
    var pulse = false
    @State private var wave = false
    @State private var landed = false

    var body: some View {
        ZStack {
            if pulse {
                ForEach(0..<2, id: \.self) { i in
                    Circle()
                        .stroke(tint.opacity(0.7), lineWidth: 1.5)
                        .scaleEffect(wave ? 1.9 : 0.9)
                        .opacity(wave ? 0 : 0.9)
                        .animation(.easeOut(duration: 1.3).delay(Double(i) * 0.35).repeatCount(2, autoreverses: false), value: wave)
                }
            }
            Circle().fill(tint.opacity(0.2))
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: landed)
        }
        .frame(width: 32, height: 32)
        .scaleEffect(landed || !pulse ? 1 : 0.6)
        .onAppear {
            guard pulse else { return }
            withAnimation(.spring(duration: 0.5, bounce: 0.4).delay(0.08)) { landed = true }
            wave = true
        }
    }
}
