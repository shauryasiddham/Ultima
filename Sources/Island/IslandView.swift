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

    private let look = Look.current

    public func path(in rect: CGRect) -> Path {
        let s = max(0, min(shoulder, rect.width / 6, rect.height / 3))
        let r = max(0, min(bottomRadius * (look == .minimal ? 0.7 : 1), (rect.width - 2 * s) / 2, rect.height - s))
        if let p = Steps.notch(rect, radius: r, shoulder: s, look: look) { return p }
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
        static let controlsWidget: CGFloat = 94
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
                // A stack, not a Group: a Group hands the frame and the clipping to each page separately, so a page on its
                // way out kept its old size and hung below the shrinking island.
                ZStack(alignment: .top) {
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
                .lookGlow()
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
                                            removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .top)).animation(Motion.adaptive(.easeIn(duration: 0.1)))))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.adaptive(Motion.island), value: size)
        // A fresh copy after a Space switch: animations caught mid-switch can't stay stuck (see IslandController).
        .id("\(model.redrawToken) \(appearance.look.rawValue)")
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
                    Glyph("timer").foregroundStyle(.orange)
                case .answer:
                    Glyph("sparkles").foregroundStyle(appearance.gradient)
                case .activity:
                    Glyph(model.activities.first?.symbol ?? "gearshape.2.fill").foregroundStyle(.blue)
                case .event:
                    Glyph("calendar").foregroundStyle(.red)
                case .none:
                    EmptyView()
                }
            }
            .uiFont(14, .semibold)
            .frame(width: side, alignment: .leading)
            Spacer(minLength: geometry.width)
            Group {
                switch model.compact {
                case .music:
                    Waveform(playing: model.nowPlaying?.isPlaying ?? false, colors: [appearance.startColor, .pink])
                case .timer:
                    if let t = model.timers.min(by: { $0.ends < $1.ends }) {
                        Text(DurationText.clock(t.ends.timeIntervalSince(model.now)))
                            .uiFont(13, .semibold, digits: true)
                            .foregroundStyle(.orange)
                    }
                case .answer:
                    if model.answer?.isBusy == true { ProgressView().controlSize(.mini).tint(.white) }
                    else { Glyph("checkmark.circle.fill").foregroundStyle(.green) }
                case .activity:
                    if let p = model.activities.first?.progress { ProgressRing(progress: p) }
                    else { ProgressView().controlSize(.mini).tint(.white) }
                case .event:
                    if let e = model.nextEvent {
                        Text(e.start <= model.now ? "now" : "in \(max(1, Int(e.start.timeIntervalSince(model.now) / 60)))m")
                            .uiFont(12, .semibold, digits: true)
                            .foregroundStyle(.red)
                    }
                case .none:
                    EmptyView()
                }
            }
            .uiFont(13, .semibold)
            .frame(width: side + (model.compact == .timer || model.compact == .event ? 18 : 0), alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .foregroundStyle(Color.ink)
    }

    // MARK: Toast

    private func toastRow(_ t: IslandModel.Toast) -> some View {
        HStack(spacing: Space.m) {
            ToastIcon(symbol: t.symbol, tint: t.tint, pulse: t.pulse)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).uiFont(13, .semibold).lineLimit(1)
                if let s = t.subtitle {
                    Text(s).uiFont(11).foregroundStyle(Color.ink.opacity(0.6)).lineLimit(1)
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
        .foregroundStyle(Color.ink)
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
        .foregroundStyle(Color.ink)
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
                        .uiFont(13, .semibold, digits: true)
                        .lineLimit(1)
                    Text(Self.batteryHealthLine(model.batteryDetails))
                        .uiFont(11, digits: true)
                        .foregroundStyle(model.batteryDetails?.condition == nil ? .white.opacity(0.6) : .orange)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                energyList
            } else {
                Glyph("powerplug.fill").uiFont(18, .semibold).foregroundStyle(.green)
                Text("This Mac runs on mains power (no battery)").uiFont(12, .semibold)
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
                .uiFont(9, .semibold)
                .foregroundStyle(Color.ink.opacity(0.45))
            if let apps = model.batteryDetails?.topApps {
                if apps.isEmpty {
                    Text("Nothing is using much").uiFont(11).foregroundStyle(Color.ink.opacity(0.6))
                }
                ForEach(apps) { app in
                    HStack(spacing: 6) {
                        if let path = app.iconPath {
                            Image(nsImage: IconCache.shared.icon(forPath: path)).resizable().frame(width: 15, height: 15)
                        } else {
                            Glyph("app.fill").uiFont(11).frame(width: 15, height: 15)
                        }
                        Text(app.name).uiFont(11, .semibold).lineLimit(1)
                    }
                    .transition(.opacity)
                }
            } else {
                Text("Checking…").uiFont(11).foregroundStyle(Color.ink.opacity(0.6))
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
                Text("Ask \(Persona.current.name)…")
                    .uiFont(13, .medium)
                    .foregroundStyle(Color.ink.opacity(0.55))
                    .lineLimit(1)
                    .padding(.horizontal, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 34)
                    .background(Box(17).fill(.white.opacity(0.1)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle())
            .focusEffectDisabled()
            .help("Type to \(Persona.current.name)")
            Button { model.actions.toggleAssistant() } label: {
                Glyph("mic.fill").uiFont(14, .semibold)
                    .frame(width: 34, height: 34)
                    .background(Dot().fill(appearance.gradient))
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle())
            .help(model.actions.assistantHint())
            .accessibilityLabel("Talk to \(Persona.current.name)")
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(model.now, format: .dateTime.hour().minute())
                .uiFont(15, .semibold, digits: true)
            Text(model.now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                .uiFont(12, .medium)
                .foregroundStyle(Color.ink.opacity(0.55))
            Spacer(minLength: geometry.width + 16)
            if let t = model.system.cpu {
                HStack(spacing: 3) {
                    Glyph("thermometer.medium").foregroundStyle(TempRing.color(t))
                    Text("\(Int(t))°").monospacedDigit()
                }
            }
            if let b = model.battery {
                HStack(spacing: 4) {
                    Glyph(Self.batterySymbol(b))
                        .foregroundStyle(b.charging || b.onAC ? .green : (b.percent <= 20 ? .red : .white))
                    Text("\(b.percent)%").monospacedDigit()
                }
            }
        }
        .uiFont(12, .semibold)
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
                        Text(np.title).uiFont(14, .semibold).lineLimit(1)
                        Text(np.artist).uiFont(12).foregroundStyle(Color.ink.opacity(0.6)).lineLimit(1)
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
                    Box(16)
                        .fill(appearance.gradient.opacity(0.55))
                        .overlay(Glyph("music.note").uiFont(30, .semibold).foregroundStyle(Color.ink.opacity(0.9)))
                        .frame(width: 84 + CGFloat(appearance.openHeight), height: 84 + CGFloat(appearance.openHeight))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nothing playing").uiFont(14, .semibold)
                        Text("Music and Spotify show up here").uiFont(11).foregroundStyle(Color.ink.opacity(0.55))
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
                    Text(Self.fanText(s.fanRPM)).uiFont(12, .semibold, digits: true)
                    Text("fan").uiFont(9, .semibold).foregroundStyle(Color.ink.opacity(0.5))
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 3) {
                ForEach([FanProfile.automatic, .balanced, .max], id: \.self) { p in
                    Button { model.actions.setFanProfile(p) } label: {
                        Text(p.title)
                            .uiFont(10.5, .semibold)
                            .frame(maxWidth: .infinity)
                            .frame(height: 22)
                            .background(Pill().fill(s.profile == p ? AnyShapeStyle(appearance.gradient) : AnyShapeStyle(Color.white.opacity(0.07))))
                            .contentShape(Rectangle())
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
                        Glyph("timer").foregroundStyle(.orange)
                        Text("\(m) min")
                    }
                    .uiFont(12, .semibold)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Pill().fill(Color.white.opacity(0.08)))
                    .overlay(Pill().strokeBorder(Color.white.opacity(0.07)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressStyle())
                .help("Start a \(m)-minute timer")
            }
        }
    }

    private var actionsRow: some View {
        HStack(spacing: 8) {
            quickAction("magnifyingglass", "Open the command bar") { model.close(); model.actions.openCommandBar() }
            quickAction("waveform", "Talk to \(Persona.current.name)") { model.actions.toggleAssistant() }
            quickAction("circle.lefthalf.filled", "Switch light / dark mode") { model.actions.toggleDarkMode() }
            quickAction("lock.fill", "Lock screen") { model.close(); model.actions.lockScreen() }
        }
    }

    private func quickAction(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Glyph(symbol)
                .uiFont(13, .semibold)
                .frame(width: 34, height: 34)
                .background(Dot().fill(Color.ink.opacity(0.08)))
                .overlay(Dot().strokeBorder(Color.white.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .help(help)
    }

    // MARK: Rows

    private func timerRow(_ t: IslandModel.IslandTimer) -> some View {
        let remaining = t.ends.timeIntervalSince(model.now)
        return HStack(spacing: 12) {
            Glyph("timer").uiFont(16, .semibold).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(t.label).uiFont(12, .semibold).lineLimit(1)
                IslandBar(value: 1 - remaining / max(1, t.total), color: .orange)
            }
            Text(DurationText.clock(remaining))
                .uiFont(18, .semibold, digits: true)
                .foregroundStyle(.orange)
            Button { model.cancelTimer(t.id) } label: { Glyph("xmark.circle.fill").uiFont(15) }
                .buttonStyle(BoxButtonStyle(least: 26)).foregroundStyle(Color.ink.opacity(0.45))
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .islandCard()
    }

    private func activityRow(_ a: IslandModel.Activity) -> some View {
        HStack(spacing: 12) {
            Glyph(a.symbol).uiFont(16, .semibold).foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(a.title).uiFont(12, .semibold).lineLimit(1)
                    Spacer()
                    if let d = a.detail { Text(d).uiFont(11, digits: true).foregroundStyle(Color.ink.opacity(0.55)) }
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
            Box(2).fill(Color(nsColor: e.color ?? .systemRed)).frame(width: 4, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).uiFont(13, .semibold).lineLimit(1)
                Text(eventTime(e)).uiFont(11).foregroundStyle(Color.ink.opacity(0.6)).lineLimit(1)
            }
            Spacer()
            Glyph("calendar").foregroundStyle(Color.ink.opacity(0.4))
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
            Glyph(symbol).uiFont(size, .semibold).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
    }

    @ViewBuilder private func artwork(_ image: NSImage?, size: CGFloat, radius: CGFloat) -> some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(Box(radius))
        } else {
            Box(radius)
                .fill(LinearGradient(colors: [Color.pink, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Glyph("music.note").uiFont(size * 0.42, .semibold).foregroundStyle(Color.ink))
                .frame(width: size, height: size)
        }
    }
}

extension View {
    /// A soft frosted card inside the open island.
    func islandCard(radius: CGFloat = 18) -> some View {
        lookCard(radius: radius)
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
            Dot(ring: true).stroke(Color.white.opacity(0.12), lineWidth: 4.5)
            Dot(ring: true).trim(from: 0, to: max(0.02, Double(percent) / 100))
                .stroke(tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.5), radius: 3)
            VStack(spacing: -1) {
                if charging {
                    Glyph("bolt.fill").uiFont(9, .bold).foregroundStyle(tint)
                }
                Text("\(percent)%").uiFont(12, .bold, rounded: true, digits: true)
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
                Glyph("sparkles").foregroundStyle(accent)
                Text(service.task?.title ?? "Answer").uiFont(12, .semibold).lineLimit(1)
                Spacer()
                if service.isBusy { ProgressView().controlSize(.mini).tint(.white) }
                Button("Copy") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(service.text, forType: .string)
                }
                .buttonStyle(IslandButtonStyle())
                .disabled(service.text.isEmpty)
                Button { service.cancel(); dismiss() } label: { Glyph("xmark.circle.fill") }
                    .buttonStyle(BoxButtonStyle(least: 26)).foregroundStyle(Color.ink.opacity(0.5))
            }
            ScrollView {
                Text(answerText)
                    .uiFont(12)
                    .foregroundStyle(Color.ink.opacity(0.88))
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
            Dot(ring: true).stroke(Color.white.opacity(0.12), lineWidth: 4)
            Dot(ring: true)
                .trim(from: 0, to: fraction)
                .stroke(Self.color(v), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(value.map { "\(Int($0.rounded()))°" } ?? "—").uiFont(12, .bold, digits: true)
                Text(label).uiFont(8, .semibold).foregroundStyle(Color.ink.opacity(0.5))
            }
        }
        .frame(width: 46, height: 46)
    }
}

struct FanGlyph: View {
    let spinning: Bool
    @State private var angle = 0.0

    var body: some View {
        Glyph("fan.fill")
            .uiFont(15, .semibold)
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
                Pill().fill(Color.white.opacity(0.12))
                Pill().fill(color).frame(width: max(4, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 4)
    }
}

/// The dancing bars next to the music. Core Animation moves them, so they cost nothing; as a SwiftUI animation they
/// redrew the island 60 times a second and never stopped, not even when the music did.
struct Waveform: View {
    let playing: Bool
    var colors: [Color] = [.pink, .orange]

    var body: some View {
        WaveformBars(playing: playing && !Motion.reduceMotion, colors: colors, square: [.pixel, .terminal].contains(Look.current))
            .frame(width: 18, height: 16)
            .accessibilityHidden(true)
    }
}

private struct WaveformBars: NSViewRepresentable {
    let playing: Bool
    let colors: [Color]
    let square: Bool

    func makeNSView(context: Context) -> Bars { Bars() }
    func updateNSView(_ v: Bars, context: Context) { v.show(playing: playing, colors: colors.map { NSColor($0).cgColor }, square: square) }

    final class Bars: NSView {
        private let bars = (0..<4).map { _ in CAGradientLayer() }
        private var playing = false

        init() {
            super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 16))
            wantsLayer = true
            for (i, b) in bars.enumerated() {
                b.startPoint = CGPoint(x: 0.5, y: 0); b.endPoint = CGPoint(x: 0.5, y: 1)
                b.bounds = CGRect(x: 0, y: 0, width: 3, height: 3)
                b.position = CGPoint(x: 1.5 + CGFloat(i) * 5, y: 8)
                layer?.addSublayer(b)
            }
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(playing now: Bool, colors: [CGColor], square: Bool) {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for b in bars {
                if b.colors as? [CGColor] != colors { b.colors = colors }
                b.cornerRadius = square ? 0 : 1.5
            }
            CATransaction.commit()
            if now != playing { playing = now; dance() }
        }

        private func dance() {
            for (i, b) in bars.enumerated() {
                let height = b.presentation()?.bounds.height ?? 3
                b.removeAllAnimations()
                if playing {
                    guard window != nil else { continue }
                    let a = CABasicAnimation(keyPath: "bounds.size.height")
                    a.fromValue = [14, 6, 15, 8][i]
                    a.toValue = [10, 16, 7, 13][i]
                    a.duration = 0.42
                    a.autoreverses = true
                    a.repeatCount = .infinity
                    a.isRemovedOnCompletion = false
                    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    b.add(a, forKey: "dance")
                } else if height > 3 {
                    let a = CABasicAnimation(keyPath: "bounds.size.height")
                    a.fromValue = height
                    a.duration = 0.25
                    b.add(a, forKey: "rest")
                }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            dance()
        }
    }
}

struct ProgressRing: View {
    let progress: Double
    var body: some View {
        ZStack {
            Dot(ring: true).stroke(Color.white.opacity(0.2), lineWidth: 2.5)
            Dot(ring: true).trim(from: 0, to: progress).stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}

struct IslandButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed, look = Look.current
        // Prominent buttons are white, or filled with the theme colour in the looks that are about colour.
        let themed = look == .pixel || look == .terminal || look == .fancy
        return configuration.label
            .uiFont(11, .semibold)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background {
                if prominent && themed {
                    Pill().fill(Theme.gradient(look == .terminal ? .neon : Theme.startColor, Theme.endColor)).opacity(down ? 0.75 : 1)
                } else {
                    Pill().fill(prominent ? Color.white.opacity(down ? 0.75 : 0.92) : Color.ink.opacity(down ? 0.25 : (look == .terminal ? 0.06 : 0.14)))
                }
            }
            .overlay {
                if look == .fancy || look == .terminal || look == .pixel {
                    Pill().strokeBorder(look == .terminal ? Color.neon.opacity(0.6) : Color.white.opacity(look == .pixel ? 0.5 : 0.22), lineWidth: look == .pixel ? 2 : 1)
                }
            }
            .foregroundStyle(prominent && (!themed || look == .terminal) ? Color.black : Color.ink)
            .contentShape(Rectangle())
            .reportsPress(down)
            .scaleEffect(down ? 0.94 : 1)
            .animation(Motion.snappy, value: down)
    }
}

/// A percentage ring that fills up when it appears (device battery, charge level).
struct LevelRing: View {
    let value: Double
    let tint: Color
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Dot(ring: true).stroke(Color.white.opacity(0.15), lineWidth: 3.5)
            Dot(ring: true).trim(from: 0, to: shown)
                .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.6), radius: 3)
            Text("\(Int((value * 100).rounded()))")
                .uiFont(11, .bold, digits: true)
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
            .foregroundStyle(Color.ink)
            .reportsPress(configuration.isPressed)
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
                    Dot(ring: true)
                        .stroke(tint.opacity(0.7), lineWidth: 1.5)
                        .scaleEffect(wave ? 1.9 : 0.9)
                        .opacity(wave ? 0 : 0.9)
                        .animation(.easeOut(duration: 1.3).delay(Double(i) * 0.35).repeatCount(2, autoreverses: false), value: wave)
                }
            }
            Dot().fill(tint.opacity(0.2))
            Glyph(symbol)
                .uiFont(16, .semibold)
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
