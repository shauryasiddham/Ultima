import AppKit
import AVFoundation
import SwiftUI
import UltimaCore
import DesignSystem

// MARK: - Volume / brightness pop-up (closed island)

struct HUDRow: View {
    let hud: IslandModel.HUD
    @ObservedObject var appearance: IslandAppearance
    /// Width of the camera housing (the "Notch" style puts its content either side of it).
    let notchWidth: CGFloat

    private static let segments = 16

    /// Extra height below the notch for each style (the island's size uses this too).
    static func height(_ style: IslandAppearance.HUDStyle) -> CGFloat {
        switch style {
        case .segments, .bar: return 42
        case .wings: return 0
        case .slim: return 14
        case .big: return 66
        }
    }

    var body: some View {
        Group {
            if hud.kind == .mic {
                micRow
            } else {
                switch appearance.hudStyle {
                case .segments: row { segmentBar }
                case .bar: row { smoothBar(height: 7) }
                case .wings: wings
                case .slim: slim
                case .big: big
                }
            }
        }
        .foregroundStyle(Color.ink)
    }

    // MARK: Styles

    private func row<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        HStack(spacing: 12) {
            icon.uiFont(17, .semibold).frame(width: 26)
            bar()
            if appearance.hudShowsPercent { percent(size: 13).frame(width: 42, alignment: .trailing) }
        }
        .padding(.horizontal, 20)
        .frame(height: 40)
    }

    private var micRow: some View {
        HStack(spacing: 12) {
            icon.uiFont(17, .semibold).frame(width: 26)
            Text(hud.muted ? "Microphone off" : "Microphone on").uiFont(13, .semibold)
            Spacer(minLength: 0)
            Dot().fill(hud.muted ? Color.red : Color.green).frame(width: 8, height: 8)
                .shadow(color: hud.muted ? .red : .green, radius: 4)
        }
        .padding(.horizontal, 20)
        .frame(height: 40)
    }

    /// Notch-sized: icon on the left wing, a filling ring (or the number) on the right.
    private var wings: some View {
        HStack(spacing: 0) {
            icon.uiFont(13, .semibold)
                .frame(width: IslandView.Layout.wing - 8, alignment: .leading)
            Spacer(minLength: notchWidth)
            ZStack {
                Dot(ring: true).stroke(Color.white.opacity(0.16), lineWidth: 2.6)
                Dot(ring: true).trim(from: 0, to: max(0.001, shown))
                    .stroke(fill, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: glow, radius: 3)
            }
            .frame(width: 17, height: 17)
            .animation(Motion.content, value: shown)
            .frame(width: IslandView.Layout.wing - 8, alignment: .trailing)
        }
        .padding(.horizontal, 12 + IslandView.Layout.compactShoulder)
    }

    /// A thin glowing line under the notch.
    private var slim: some View {
        smoothBar(height: 4)
            .padding(.horizontal, 22)
            .frame(height: 12)
    }

    private var big: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                icon.uiFont(20, .semibold)
                Text(title).uiFont(13, .semibold).foregroundStyle(Color.ink.opacity(0.7))
                Spacer(minLength: 0)
                percent(size: 28)
            }
            smoothBar(height: 6)
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .frame(height: 62)
    }

    // MARK: Pieces

    private var shown: Double { hud.muted ? 0 : hud.value }

    private var title: String {
        switch hud.kind {
        case .volume: return hud.muted ? "Muted" : "Volume"
        case .brightness: return "Brightness"
        case .keyboard: return "Keyboard light"
        case .mic: return "Microphone"
        }
    }

    private func percent(size: CGFloat) -> some View {
        Text(hud.muted ? "Off" : "\(Int((hud.value * 100).rounded()))%")
            .uiFont(size, .semibold, rounded: size > 20, digits: true)
            // No .numericText content transition here: SwiftUI kept ~0.7 MB per change for it and never gave it back,
            // so a few days of volume keys grew Ultima past 300 MB (measured with --stress … --phases hudsame).
    }

    @ViewBuilder private var icon: some View {
        switch hud.kind {
        case .volume:
            Glyph(hud.muted || hud.value == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", value: hud.value)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(appearance.hudColor == .white ? AnyShapeStyle(Color.white) : AnyShapeStyle(fill))
        case .brightness:
            Glyph(hud.value < 0.5 ? "sun.min.fill" : "sun.max.fill")
                .foregroundStyle(appearance.hudColor == .white ? AnyShapeStyle(Color.white) : AnyShapeStyle(fill))
                .contentTransition(.symbolEffect(.replace))
        case .keyboard:
            Glyph(hud.value < 0.5 ? "light.min" : "light.max")
                .foregroundStyle(appearance.hudColor == .white ? AnyShapeStyle(Color.white) : AnyShapeStyle(fill))
                .contentTransition(.symbolEffect(.replace))
        case .mic:
            Glyph(hud.muted ? "mic.slash.fill" : "mic.fill")
                .foregroundStyle(hud.muted ? .red : .green)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private var segmentBar: some View {
        let lit = Int((shown * Double(Self.segments)).rounded())
        return HStack(spacing: 3) {
            ForEach(0..<Self.segments, id: \.self) { i in
                Pill()
                    .fill(i < lit ? AnyShapeStyle(fill) : AnyShapeStyle(Color.white.opacity(0.16)))
                    .frame(height: i < lit ? 12 : 8)
                    .shadow(color: i < lit ? glow : .clear, radius: 3)
            }
        }
        .frame(height: 14)
        .animation(Motion.content, value: lit)
    }

    /// A bar that glides to its new length (never jumps), with a soft glow at its tip.
    private func smoothBar(height: CGFloat) -> some View {
        GeometryReader { g in
            let w = max(height, g.size.width * shown)
            ZStack(alignment: .leading) {
                Pill().fill(Color.white.opacity(0.14))
                Pill().fill(fill)
                    .frame(width: w)
                    .shadow(color: glow, radius: height)
            }
            .animation(Motion.content, value: shown)
        }
        .frame(height: height)
    }

    private var fill: LinearGradient {
        switch appearance.hudColor {
        case .white:
            return LinearGradient(colors: [.white.opacity(0.85), .white], startPoint: .leading, endPoint: .trailing)
        case .accent:
            return LinearGradient(colors: [appearance.startColor, appearance.endColor], startPoint: .leading, endPoint: .trailing)
        case .vivid:
            switch hud.kind {
            case .brightness: return LinearGradient(colors: [.orange, .yellow], startPoint: .leading, endPoint: .trailing)
            case .keyboard: return LinearGradient(colors: [.blue, .cyan], startPoint: .leading, endPoint: .trailing)
            default: return LinearGradient(colors: [Color(red: 0.55, green: 0.75, blue: 1), .white], startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    private var glow: Color {
        switch appearance.hudColor {
        case .white: return .white.opacity(0.45)
        case .accent: return appearance.startColor.opacity(0.7)
        case .vivid:
            switch hud.kind {
            case .brightness: return .yellow.opacity(0.6)
            case .keyboard: return .cyan.opacity(0.6)
            default: return .white.opacity(0.5)
            }
        }
    }
}

// MARK: - Cleaning mode (closed island)

struct CleaningRow: View {
    let cleaning: IslandModel.Cleaning
    let now: Date
    let controls: SystemControls
    let appearance: IslandAppearance
    @State private var shimmer = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Dot().fill(appearance.gradient).frame(width: 38, height: 38)
                Glyph("sparkles")
                    .uiFont(17, .semibold)
                    .symbolEffect(.pulse, options: .repeating)
            }
            .scaleEffect(shimmer ? 1.06 : 0.96)
            .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { shimmer = true } }
            VStack(alignment: .leading, spacing: 1) {
                Text("Cleaning mode").uiFont(13, .semibold)
                Text("Keyboard is off · \(DurationText.clock(max(0, cleaning.ends.timeIntervalSince(now))))")
                    .uiFont(11, digits: true)
                    .foregroundStyle(Color.ink.opacity(0.65))
            }
            Spacer(minLength: 0)
            Button("+1 min") { controls.addCleaningTime() }.buttonStyle(IslandButtonStyle())
            Button("Done") { controls.stopCleaning() }.buttonStyle(IslandButtonStyle(prominent: true))
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 22)
        .frame(height: 56)
    }
}

// MARK: - Tab bar under the open island

struct IslandTabBar: View {
    @ObservedObject var model: IslandModel
    let appearance: IslandAppearance
    @Namespace private var ns

    private var tabs: [(IslandModel.Page, String, String)] {
        [(.home, "house.fill", "Home")]
            + (appearance.showControlsPage ? [(.controls, "slider.horizontal.3", "Controls")] : [])
            + (appearance.showAppsPage ? [(.apps, "square.grid.2x2.fill", "Apps")] : [])
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.0) { tab in
                let (page, symbol, title) = tab
                let selected = model.page == page || (page == .apps && model.page == .camera)
                Button {
                    withAnimation(Motion.island) { model.page = page }
                    Haptics.tick()
                } label: {
                    Glyph(symbol)
                        .uiFont(13, .semibold)
                        .foregroundStyle(Color.ink.opacity(selected ? 1 : 0.6))
                        .frame(width: 44, height: 30)
                        .background {
                            if selected {
                                Pill().fill(appearance.gradient.opacity(0.9))
                                    .matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        // The gaps around the tabs belong to them too, so a click in the bar always lands on one.
                        .padding(.horizontal, 2)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandPressStyle())
                .help(title)
                .accessibilityLabel(title)
            }
        }
        .padding(.horizontal, 3)
        .background(IslandChrome(shape: Pill()))
        .environment(\.colorScheme, .dark)
    }
}

/// Dark frosted surface for things that float outside the island (the tab bar).
struct IslandChrome<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        ZStack {
            switch Look.current {
            case .classic, .fancy:
                if #available(macOS 26.0, *) {
                    shape.fill(Color.black.opacity(0.55)).glassEffect(.regular, in: shape)
                } else {
                    GlassBackground(.hudWindow).clipShape(shape)
                    shape.fill(Color.black.opacity(0.55))
                }
                if Look.current == .fancy {
                    shape.fill(LinearGradient(colors: [Theme.startColor.opacity(0.4), Theme.endColor.opacity(0.4)], startPoint: .leading, endPoint: .trailing))
                }
                shape.strokeBorder(Color.white.opacity(Look.current == .fancy ? 0.28 : 0.12), lineWidth: 1)
            case .pixel:
                shape.fill(Color.black.opacity(0.5)).offset(y: 5)
                shape.fill(Color(red: 0.055, green: 0.055, blue: 0.085))
                shape.strokeBorder(Color.white.opacity(0.9), lineWidth: 2)
            case .terminal:
                shape.fill(Color(red: 0.012, green: 0.016, blue: 0.014))
                shape.strokeBorder(Color.neon.opacity(0.8), lineWidth: 1)
            case .minimal:
                shape.fill(Color(white: 0.055))
                shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(Look.current == .pixel ? 0 : 0.3), radius: 12, y: 6)
    }
}

// MARK: - Controls page

struct ControlsPage: View {
    @ObservedObject var controls: SystemControls
    @ObservedObject var model: IslandModel
    let appearance: IslandAppearance

    var body: some View {
        VStack(spacing: IslandView.Layout.gap) {
            VStack(spacing: 10) {
                IslandSlider(symbol: controls.muted ? "speaker.slash.fill" : "speaker.wave.3.fill",
                             value: controls.muted ? 0 : controls.volume, available: controls.volumeAvailable,
                             unavailable: "This output has no volume control", tint: appearance.gradient) { controls.setVolume($0) }
                IslandSlider(symbol: "sun.max.fill", value: controls.brightness ?? 0, available: controls.brightness != nil,
                             unavailable: "No built-in display", tint: LinearGradient(colors: [.orange, .yellow], startPoint: .leading, endPoint: .trailing)) {
                    controls.setBrightness($0)
                }
                IslandSlider(symbol: "light.max", value: controls.keyboard ?? 0, available: controls.keyboard != nil,
                             unavailable: "Keyboard light not available", tint: LinearGradient(colors: [.cyan, .blue], startPoint: .leading, endPoint: .trailing)) {
                    controls.setKeyboard($0)
                }
            }
            .padding(12)
            .frame(height: IslandView.Layout.sliders)
            .islandCard()

            HStack(spacing: 0) {
                ControlTile(symbol: controls.micMuted ? "mic.slash.fill" : "mic.fill", title: controls.micMuted ? "Mic Off" : "Mic On",
                            on: controls.micMuted, tint: LinearGradient(colors: [.red, .pink], startPoint: .top, endPoint: .bottom)) { controls.toggleMic() }
                ControlTile(symbol: "dot.radiowaves.left.and.right", title: "Bluetooth", on: controls.bluetoothOn == true,
                            tint: LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom)) { controls.toggleBluetooth() }
                ControlTile(symbol: "circle.lefthalf.filled", title: "Dark Mode", on: controls.darkMode,
                            tint: LinearGradient(colors: [.gray, .black], startPoint: .top, endPoint: .bottom)) { controls.toggleDarkMode() }
                ControlTile(symbol: "cup.and.saucer.fill", title: "Keep Awake", on: controls.keepAwake,
                            tint: LinearGradient(colors: [.brown, .orange], startPoint: .top, endPoint: .bottom)) { controls.toggleKeepAwake() }
                ControlTile(symbol: "sparkles", title: "Clean Keys", on: false, tint: appearance.gradient) { controls.startCleaning() }
                ControlTile(symbol: "speedometer", title: speedTitle, on: controls.speed == .running,
                            tint: LinearGradient(colors: [.mint, .green], startPoint: .top, endPoint: .bottom)) { controls.runSpeedTest() }
            }
            .padding(.vertical, 10)
            .frame(height: IslandView.Layout.tiles)
            .islandCard()
        }
        .onAppear { controls.refreshBluetooth() }
    }

    private var speedTitle: String {
        switch controls.speed {
        case .idle, .failed: return "Speed Test"
        case .running: return "Testing…"
        case .done(let down, _, _): return SystemControls.mbps(down)
        }
    }
}

/// A wide pill slider (drag anywhere on it), like Control Center's.
struct IslandSlider: View {
    let symbol: String
    let value: Double
    let available: Bool
    let unavailable: String
    let tint: LinearGradient
    let set: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { g in
            let v = dragging ?? value
            ZStack(alignment: .leading) {
                Pill().fill(Color.white.opacity(0.09))
                if available {
                    Pill().fill(tint)
                        .frame(width: max(32, g.size.width * v))
                        .shadow(color: .black.opacity(0.25), radius: 4, x: 2)
                }
                HStack {
                    Glyph(symbol, value: v)
                        .uiFont(13, .semibold)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 32)
                    if available {
                        Spacer()
                        Text("\(Int((v * 100).rounded()))%")
                            .uiFont(11, .semibold, digits: true)   // no .numericText: it leaks
                            .shadow(color: .black.opacity(v > 0.9 ? 0.7 : 0), radius: 2)   // over a bright fill
                            .opacity(0.85)
                            .padding(.trailing, 12)
                    } else {
                        Text(unavailable).uiFont(11).foregroundStyle(Color.ink.opacity(0.45))
                        Spacer()
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard available else { return }
                    let nv = min(1, max(0, d.location.x / max(1, g.size.width)))
                    if dragging == nil { Haptics.tick() }
                    dragging = nv
                    set(nv)
                }
                .onEnded { _ in dragging = nil })
            .scaleEffect(y: dragging == nil ? 1 : 1.08)
            .animation(Motion.snappy, value: dragging == nil)
            .animation(dragging == nil ? Motion.smooth : nil, value: value)
        }
        .frame(height: 30)
    }
}

struct ControlTile: View {
    let symbol: String
    let title: String
    let on: Bool
    let tint: LinearGradient
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Dot().fill(Color.white.opacity(0.1))
                    Dot().fill(tint).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.4)
                    Glyph(symbol)
                        .uiFont(16, .semibold)
                        .symbolEffect(.bounce, value: on)
                }
                .frame(width: 42, height: 42)
                .overlay(Dot().strokeBorder(Color.white.opacity(0.08)))
                .animation(Motion.island, value: on)
                Text(title)
                    .uiFont(10.5, .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Color.ink.opacity(0.85))
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
    }
}

// MARK: - Apps page (also replaces the menu bar icon)

struct AppsPage: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var controls: SystemControls
    let appearance: IslandAppearance

    var body: some View {
        let a = model.actions
        let paused = a.autoQuitPaused()
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                AppTile(symbol: "magnifyingglass", title: "Search", colors: [.blue, .indigo]) { model.close(); a.openCommandBar() }
                AppTile(symbol: "sparkles", title: "Ask AI", colors: [.purple, .pink]) { model.close(); a.askAI() }
                AppTile(symbol: "doc.on.clipboard.fill", title: "Clipboard", colors: [.orange, .yellow]) { model.close(); a.openClipboard() }
                AppTile(symbol: "camera.fill", title: "Mirror", colors: [Color(white: 0.45), Color(white: 0.15)]) {
                    withAnimation(Motion.island) { model.page = .camera }
                }
                AppTile(symbol: "speedometer", title: controls.speed == .running ? "Testing…" : "Speed Test", colors: [.mint, .teal]) {
                    controls.runSpeedTest()
                }
            }
            HStack(spacing: 0) {
                AppTile(symbol: "keyboard.fill", title: "Clean Keys", colors: [.cyan, .blue]) { controls.startCleaning() }
                AppTile(symbol: paused ? "play.fill" : "moon.zzz.fill", title: paused ? "Resume Quit" : "Pause Quit", colors: [.indigo, .purple]) {
                    a.toggleAutoQuitPause()
                    model.objectWillChange.send()
                }
                AppTile(symbol: "arrow.triangle.2.circlepath", title: "Updates", colors: [.green, .teal]) { model.close(); a.checkForUpdates() }
                AppTile(symbol: "gearshape.fill", title: "Settings", colors: [Color(white: 0.55), Color(white: 0.3)]) { model.close(); a.openSettings() }
                AppTile(symbol: "power", title: "Quit Ultima", colors: [.red, Color(red: 0.6, green: 0, blue: 0.1)]) { a.quitUltima() }
            }
        }
        .frame(height: IslandView.Layout.apps)
    }
}

struct AppTile: View {
    let symbol: String
    let title: String
    let colors: [Color]
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                TileSurface(colors: colors, radius: 14)
                    .overlay(Glyph(symbol).uiFont(21, .semibold).foregroundStyle(Look.current == .terminal ? Color.neon : .white)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1))
                    .frame(width: 50, height: 50)
                    .shadow(color: Look.current == .minimal || Look.current == .pixel ? .clear : (colors.first?.opacity(hover ? 0.6 : 0.3) ?? .clear), radius: hover ? 10 : 6, y: 3)
                    .scaleEffect(hover ? 1.08 : 1)
                Text(title)
                    .uiFont(10.5, .semibold)
                    .foregroundStyle(Color.ink.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .onHover { h in withAnimation(Motion.snappy) { hover = h } }
    }
}

// MARK: - Camera mirror

struct CameraPage: View {
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        ZStack {
            switch status {
            case .authorized:
                CameraMirror()
                    .clipShape(Box(18))
            case .notDetermined:
                message("Use the camera as a mirror?", detail: "Video stays on this Mac and stops when the island closes.", button: "Allow Camera") {
                    AVCaptureDevice.requestAccess(for: .video) { _ in
                        DispatchQueue.main.async { status = AVCaptureDevice.authorizationStatus(for: .video) }
                    }
                }
            default:
                message("Camera access is off", detail: "Turn on Ultima in System Settings › Privacy & Security › Camera.", button: "Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
            }
        }
        .frame(height: IslandView.Layout.camera)
        .frame(maxWidth: .infinity)
        .islandCard()
    }

    private func message(_ title: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Glyph("camera.fill").uiFont(26).foregroundStyle(Color.ink.opacity(0.7))
            Text(title).uiFont(14, .semibold)
            Text(detail).uiFont(11).foregroundStyle(Color.ink.opacity(0.6)).multilineTextAlignment(.center)
            Button(button, action: action).buttonStyle(IslandButtonStyle(prominent: true))
        }
        .padding()
    }
}

struct CameraMirror: NSViewRepresentable {
    func makeNSView(context: Context) -> CameraView { CameraView(frame: .zero) }
    func updateNSView(_ view: CameraView, context: Context) {}
    static func dismantleNSView(_ view: CameraView, coordinator: ()) { view.stop() }
}

/// A mirrored live preview. The session runs only while this view is on screen.
final class CameraView: NSView {
    private let session = AVCaptureSession()
    private let preview: AVCaptureVideoPreviewLayer
    private let queue = DispatchQueue(label: "ultima.camera")

    override init(frame: NSRect) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
        queue.async { [session, preview] in
            session.beginConfiguration()
            session.sessionPreset = .medium
            if let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
            }
            session.commitConfiguration()
            DispatchQueue.main.async {
                if let c = preview.connection, c.isVideoMirroringSupported {
                    c.automaticallyAdjustsVideoMirroring = false
                    c.isVideoMirrored = true
                }
            }
            session.startRunning()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        CATransaction.commit()
    }

    func stop() {
        queue.async { [session] in session.stopRunning() }
    }
}
