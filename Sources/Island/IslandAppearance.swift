import AppKit
import SwiftUI
import Combine
import DesignSystem
import UltimaCore

/// How the island looks (Settings › Island › Appearance). Saved in UserDefaults.
public final class IslandAppearance: ObservableObject {
    public enum Style: String, CaseIterable, Identifiable {
        case solid, gradient, glass
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .solid: return "Black"
            case .gradient: return "Gradient"
            case .glass: return "Liquid Glass"
            }
        }
    }

    public struct Preset: Identifiable, Equatable {
        public let name: String
        public let start: UInt32
        public let end: UInt32
        public var id: String { name }
        public var startColor: Color { IslandAppearance.color(start) }
        public var endColor: Color { IslandAppearance.color(end) }
    }

    public static let presets: [Preset] = [
        Preset(name: "Ultron Red", start: 0xE50914, end: 0x5A0308),
        Preset(name: "Aurora", start: 0x7C3AED, end: 0x0891B2),
        Preset(name: "Sunset", start: 0xF97316, end: 0xBE185D),
        Preset(name: "Ocean", start: 0x0284C7, end: 0x312E81),
        Preset(name: "Forest", start: 0x059669, end: 0x064E3B),
        Preset(name: "Grape", start: 0xA855F7, end: 0x581C87),
        Preset(name: "Ember", start: 0xE11D48, end: 0x7C2D12),
        Preset(name: "Graphite", start: 0x71717A, end: 0x18181B),
    ]

    /// How the island moves when it opens, closes and changes shape.
    public enum MotionStyle: String, CaseIterable, Identifiable {
        case smooth, bouncy, snappy
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        public var animation: Animation {
            switch self {
            case .smooth: return .spring(duration: 0.5, bounce: 0.16)
            case .bouncy: return .spring(duration: 0.55, bounce: 0.32)
            case .snappy: return .spring(duration: 0.32, bounce: 0.1)
            }
        }
    }

    /// How the island's content arrives when it opens (or changes) and leaves when it closes.
    public enum OpenStyle: String, CaseIterable, Identifiable {
        case morph, unfold, liquid, fade
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
        /// Read by `AnyTransition.islandContent`; kept in step with `IslandAppearance.openStyle`.
        public static var current: OpenStyle = .morph
    }

    /// The volume / brightness / keyboard-light pop-up.
    public enum HUDStyle: String, CaseIterable, Identifiable {
        case segments, bar, wings, slim, big
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .segments: return "Segments"
            case .bar: return "Bar"
            case .wings: return "Notch"
            case .slim: return "Slim"
            case .big: return "Big"
            }
        }
        public var explanation: String {
            switch self {
            case .segments: return "Sixteen glowing steps, like Apple's."
            case .bar: return "One smooth bar that glides."
            case .wings: return "Stays notch-sized: icon on the left, a ring on the right."
            case .slim: return "A thin glowing line under the notch."
            case .big: return "A large number with a bar under it."
            }
        }
    }

    public enum HUDColor: String, CaseIterable, Identifiable {
        case white, accent, vivid
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .white: return "White"
            case .accent: return "Island colors"
            case .vivid: return "Per control"
            }
        }
    }

    /// A widget on the open island's Home page.
    public enum HomeWidget: String, CaseIterable, Codable, Identifiable {
        case music, system, timers, actions, controls, calendar, assistant, battery
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .music: return "Music"
            case .system: return "Temperatures and fan"
            case .timers: return "Quick timers"
            case .actions: return "Quick actions"
            case .controls: return "Volume and brightness"
            case .calendar: return "Next event"
            case .assistant: return Persona.current.name
            case .battery: return "Battery"
            }
        }
        public var symbol: String {
            switch self {
            case .music: return "music.note"
            case .system: return "thermometer.medium"
            case .timers: return "timer"
            case .actions: return "bolt.fill"
            case .controls: return "slider.horizontal.3"
            case .calendar: return "calendar"
            case .assistant: return "waveform"
            case .battery: return "battery.75percent"
            }
        }
    }

    public struct WidgetSlot: Codable, Equatable, Identifiable {
        public var kind: HomeWidget
        public var enabled: Bool
        /// Wide widgets take a whole row; small ones sit side by side in pairs.
        public var wide: Bool
        public var id: String { kind.rawValue }
        public init(_ kind: HomeWidget, enabled: Bool = true, wide: Bool = false) {
            self.kind = kind
            self.enabled = enabled
            self.wide = wide
        }
    }

    public static let defaultLayout: [WidgetSlot] = [
        WidgetSlot(.music), WidgetSlot(.system), WidgetSlot(.timers), WidgetSlot(.actions),
        WidgetSlot(.calendar, wide: true), WidgetSlot(.battery, wide: true), WidgetSlot(.controls, enabled: false, wide: true),
        WidgetSlot(.assistant, enabled: false, wide: true),
    ]

    private let defaults = UserDefaults.standard

    @Published public var style: Style { didSet { defaults.set(style.rawValue, forKey: "islandStyle") } }
    /// The theme colours, used by all of Ultima.
    @Published public var start: UInt32 { didSet { defaults.set(Int(start), forKey: "islandColorStart"); Theme.start = start } }
    @Published public var end: UInt32 { didSet { defaults.set(Int(end), forKey: "islandColorEnd"); Theme.end = end } }
    /// The whole app's look (Settings › Look). Set here so the island redraws; `onLook` tells everything else.
    @Published public var look: Look { didSet { defaults.set(look.rawValue, forKey: Look.key); Look.current = look; onLook() } }
    public var onLook: () -> Void = {}
    /// How solid the surface is, 0.35 (see-through) … 1 (opaque).
    @Published public var opacity: Double { didSet { defaults.set(opacity, forKey: "islandOpacity") } }
    /// A thin coloured edge and a soft glow under the open island.
    @Published public var glow: Bool { didSet { defaults.set(glow, forKey: "islandGlow") } }
    @Published public var showSystem: Bool { didSet { defaults.set(showSystem, forKey: "islandShowSystem") } }
    @Published public var showQuickActions: Bool { didSet { defaults.set(showQuickActions, forKey: "islandShowQuick") } }
    /// Seconds the pointer rests on the notch before the island opens, and after leaving before it closes.
    @Published public var openDelay: Double { didSet { defaults.set(openDelay, forKey: "islandOpenDelay") } }
    @Published public var closeDelay: Double { didSet { defaults.set(closeDelay, forKey: "islandCloseDelay") } }
    /// How far (points) the pointer can stray outside the open island before it counts as leaving.
    @Published public var hoverReach: Double { didSet { defaults.set(hoverReach, forKey: "islandHoverReach") } }
    @Published public var openStyle: OpenStyle {
        didSet { defaults.set(openStyle.rawValue, forKey: "islandOpenStyle"); OpenStyle.current = openStyle }
    }
    @Published public var motion: MotionStyle { didSet { defaults.set(motion.rawValue, forKey: "islandMotion"); setMotion() } }

    /// Size: points added to (or taken from) the closed island around the camera, and the open island's size.
    @Published public var notchWidth: Double { didSet { defaults.set(notchWidth, forKey: "islandNotchWidth") } }
    @Published public var notchHeight: Double { didSet { defaults.set(notchHeight, forKey: "islandNotchHeight") } }
    @Published public var openWidth: Double { didSet { defaults.set(openWidth, forKey: "islandOpenWidth") } }
    /// Extra height for the open island's main cards (music, temperatures).
    @Published public var openHeight: Double { didSet { defaults.set(openHeight, forKey: "islandOpenHeight") } }
    public static let notchWidthRange: ClosedRange<Double> = -20...80
    public static let notchHeightRange: ClosedRange<Double> = -6...16
    public static let openWidthRange: ClosedRange<Double> = 520...800
    public static let openHeightRange: ClosedRange<Double> = 0...60

    /// Pop-ups for volume, brightness and the keyboard light.
    @Published public var hudStyle: HUDStyle { didSet { defaults.set(hudStyle.rawValue, forKey: "islandHUDStyle") } }
    @Published public var hudColor: HUDColor { didSet { defaults.set(hudColor.rawValue, forKey: "islandHUDColor") } }
    @Published public var hudShowsPercent: Bool { didSet { defaults.set(hudShowsPercent, forKey: "islandHUDPercent") } }
    /// Home page widgets in order (Settings › Island › Layout).
    @Published public var layout: [WidgetSlot] {
        didSet { if let d = try? JSONEncoder().encode(layout) { defaults.set(d, forKey: "islandLayout") } }
    }
    /// The assistant's logo.
    @Published public var jarvisLogo: JarvisLogo.Style { didSet { defaults.set(jarvisLogo.rawValue, forKey: "jarvisLogo") } }
    /// Pages in the tab bar under the open island (Home is always there).
    @Published public var showControlsPage: Bool { didSet { defaults.set(showControlsPage, forKey: "islandControlsPage") } }
    @Published public var showAppsPage: Bool { didSet { defaults.set(showAppsPage, forKey: "islandAppsPage") } }
    public var hasTabs: Bool { showControlsPage || showAppsPage }

    public func slot(_ kind: HomeWidget) -> WidgetSlot? { layout.first { $0.kind == kind && $0.enabled } }

    public func moveWidget(_ kind: HomeWidget, by offset: Int) {
        guard let i = layout.firstIndex(where: { $0.kind == kind }) else { return }
        let j = min(layout.count - 1, max(0, i + offset))
        guard i != j else { return }
        layout.swapAt(i, j)
    }

    public func resetLayout() {
        layout = Self.defaultLayout
        showControlsPage = true
        showAppsPage = true
    }

    /// Seconds the pop-up stays after the last key press.
    @Published public var hudDuration: Double { didSet { defaults.set(hudDuration, forKey: "islandHUDDuration") } }

    public init() {
        let d = UserDefaults.standard
        style = Style(rawValue: d.string(forKey: "islandStyle") ?? "") ?? .gradient
        start = Theme.start
        end = Theme.end
        look = Look.current
        opacity = d.object(forKey: "islandOpacity") as? Double ?? 0.94
        glow = d.object(forKey: "islandGlow") as? Bool ?? true
        showSystem = d.object(forKey: "islandShowSystem") as? Bool ?? true
        showQuickActions = d.object(forKey: "islandShowQuick") as? Bool ?? true
        openDelay = d.object(forKey: "islandOpenDelay") as? Double ?? 0.15
        closeDelay = d.object(forKey: "islandCloseDelay") as? Double ?? 0.3
        hoverReach = d.object(forKey: "islandHoverReach") as? Double ?? 24
        motion = MotionStyle(rawValue: d.string(forKey: "islandMotion") ?? "") ?? .smooth
        openStyle = OpenStyle(rawValue: d.string(forKey: "islandOpenStyle") ?? "") ?? .morph
        notchWidth = d.object(forKey: "islandNotchWidth") as? Double ?? 0
        notchHeight = d.object(forKey: "islandNotchHeight") as? Double ?? 0
        openWidth = d.object(forKey: "islandOpenWidth") as? Double ?? 600
        openHeight = d.object(forKey: "islandOpenHeight") as? Double ?? 0
        hudStyle = HUDStyle(rawValue: d.string(forKey: "islandHUDStyle") ?? "") ?? .segments
        hudColor = HUDColor(rawValue: d.string(forKey: "islandHUDColor") ?? "") ?? .vivid
        hudShowsPercent = d.object(forKey: "islandHUDPercent") as? Bool ?? true
        hudDuration = d.object(forKey: "islandHUDDuration") as? Double ?? 1.6
        jarvisLogo = JarvisLogo.Style(rawValue: d.string(forKey: "jarvisLogo") ?? "") ?? .reactor
        showControlsPage = d.object(forKey: "islandControlsPage") as? Bool ?? true
        showAppsPage = d.object(forKey: "islandAppsPage") as? Bool ?? true
        if let data = d.data(forKey: "islandLayout"), let saved = try? JSONDecoder().decode([WidgetSlot].self, from: data) {
            // Keep the saved order; add any widget a newer version introduced.
            layout = saved + Self.defaultLayout.filter { slot in !saved.contains { $0.kind == slot.kind } }
        } else {
            // First run of 1.4: carry over the old on/off switches.
            let showSystem = d.object(forKey: "islandShowSystem") as? Bool ?? true
            let showQuick = d.object(forKey: "islandShowQuick") as? Bool ?? true
            layout = Self.defaultLayout.map { slot in
                var s = slot
                if s.kind == .system { s.enabled = showSystem }
                if s.kind == .timers || s.kind == .actions { s.enabled = showQuick }
                return s
            }
        }
        setMotion()
        OpenStyle.current = openStyle
    }

    /// The notch outline with the size adjustments applied (screens with a real notch only).
    public func adjusted(_ g: NotchGeometry) -> NotchGeometry {
        guard g.hasNotch else { return g }
        var a = g
        a.width = max(80, g.width + CGFloat(notchWidth))
        a.height = max(20, g.height + CGFloat(notchHeight))
        return a
    }

    public func resetSize() {
        notchWidth = 0; notchHeight = 0; openWidth = 600; openHeight = 0
    }

    public var startColor: Color { Self.color(start) }
    public var endColor: Color { Self.color(end) }
    public var gradient: LinearGradient { Theme.gradient(startColor, endColor) }

    private func setMotion() {
        Motion.island = motion.animation
        Motion.islandMayLinger = motion == .smooth
    }

    public func apply(_ preset: Preset) {
        start = preset.start
        end = preset.end
    }

    public func isSelected(_ preset: Preset) -> Bool { preset.start == start && preset.end == end }

    public var startBinding: Binding<Color> {
        Binding(get: { self.startColor }, set: { self.start = Self.hex($0) })
    }

    public var endBinding: Binding<Color> {
        Binding(get: { self.endColor }, set: { self.end = Self.hex($0) })
    }

    static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static func hex(_ color: Color) -> UInt32 {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
        func byte(_ v: CGFloat) -> UInt32 { UInt32((max(0, min(1, v)) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}

/// The island's surface: black, a colour gradient or Liquid Glass. The strip beside the camera always
/// stays black so the island looks like it grows out of the notch.
public struct IslandBackground: View {
    @ObservedObject var appearance: IslandAppearance
    var bottomRadius: CGFloat
    var shoulder: CGFloat
    /// 0 = closed (plain black, blends with the notch), 1 = open.
    var emphasis: Double
    var notchHeight: CGFloat

    public init(appearance: IslandAppearance, bottomRadius: CGFloat, shoulder: CGFloat, emphasis: Double, notchHeight: CGFloat) {
        self.appearance = appearance
        self.bottomRadius = bottomRadius
        self.shoulder = shoulder
        self.emphasis = emphasis
        self.notchHeight = notchHeight
    }

    private var on: Bool { emphasis > 0 }

    // Every layer is always there and only fades. Swapping one view for another made SwiftUI cross-fade a small island
    // into a big one, a grey ghost hanging under the notch, instead of letting the shape grow.
    public var body: some View {
        let shape = IslandShape(bottomRadius: bottomRadius, shoulder: shoulder)
        ZStack {
            shape.fill(Color.black.opacity(on ? solidity : 1))
            decoration(shape).opacity(on ? 1 : 0)
            Color.clear
                .overlay(alignment: .top) {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.55),
                                           .init(color: .black.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: notchHeight + 22)
                }
                .clipShape(shape)
                .opacity(on ? 1 : 0)
        }
        .overlay {
            if Look.current != .classic {
                lookEdge(shape).opacity(on ? 1 : 0)
            } else if appearance.glow {
                shape.stroke(LinearGradient(colors: [appearance.startColor, appearance.endColor], startPoint: .leading, endPoint: .trailing),
                             lineWidth: 1.5)
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .center))
                    .opacity(on ? 0.8 : 0)
            }
        }
        .shadow(color: (appearance.glow && Look.current != .minimal ? appearance.startColor : Color.black).opacity(Look.current == .pixel ? 0 : 0.4 * emphasis), radius: 24, y: 10)
        .background {
            if Look.current == .pixel { shape.fill(Color.black.opacity(0.5)).offset(y: 7).opacity(on ? 1 : 0) }   // a hard shadow
        }
    }

    /// The edge in every look but the original.
    @ViewBuilder private func lookEdge(_ shape: IslandShape) -> some View {
        let fade = LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4))
        switch Look.current {
        case .fancy:
            // Not along the top, where the island meets the notch.
            RunningLight(shape: shape, colors: [appearance.startColor, appearance.endColor], paused: !on)
                .mask(alignment: .top) {
                    VStack(spacing: 0) { Color.clear.frame(height: notchHeight * 0.5); LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom).frame(height: 26); Color.white }
                        .padding(.horizontal, -12).padding(.bottom, -12)
                }
        case .pixel:
            ZStack {
                shape.stroke(appearance.startColor, lineWidth: 10)
                shape.stroke(Color.white.opacity(0.9), lineWidth: 5)
            }
            .clipShape(shape)
            .mask(alignment: .top) { VStack(spacing: 0) { Color.clear.frame(height: notchHeight * 0.6); Color.white } }
        case .terminal:
            shape.stroke(Color.neon.opacity(0.9), lineWidth: 1).mask(fade)
        default:
            shape.stroke(Color.white.opacity(0.13), lineWidth: 1).mask(fade)
        }
    }

    /// How much of the black shows through what's behind the open island.
    private var solidity: Double {
        switch Look.current {
        case .pixel, .minimal: return 1
        case .terminal: return 0.97
        case .classic, .fancy: return appearance.style == .glass ? 0.5 * appearance.opacity : appearance.opacity
        }
    }

    /// What lies on the black while the island is open.
    @ViewBuilder private func decoration(_ shape: IslandShape) -> some View {
        switch Look.current {
        case .pixel:
            ZStack {
                shape.fill(Color(red: 0.055, green: 0.055, blue: 0.085))
                Dither(appearance.startColor.opacity(0.42)).clipShape(shape)
            }
        case .terminal:
            ZStack {
                shape.fill(Color(red: 0.012, green: 0.016, blue: 0.014))
                Scanlines().clipShape(shape)
            }
        case .minimal:
            shape.fill(Color(white: 0.055))
        case .fancy:
            ZStack {
                plain(shape)
                shape.fill(RadialGradient(colors: [appearance.startColor.opacity(0.75), .clear], center: .bottomLeading, startRadius: 0, endRadius: 360))
                shape.fill(RadialGradient(colors: [appearance.endColor.opacity(0.8), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 360))
                shape.fill(LinearGradient(colors: [.clear, .white.opacity(0.09)], startPoint: .center, endPoint: .bottom))
            }
        case .classic:
            plain(shape)
        }
    }

    @ViewBuilder private func plain(_ shape: IslandShape) -> some View {
        switch appearance.style {
        case .solid:
            EmptyView()
        case .gradient:
            ZStack {
                shape.fill(appearance.gradient).opacity(0.72 * appearance.opacity)
                shape.fill(RadialGradient(colors: [Color.white.opacity(0.10), .clear], center: .bottom, startRadius: 0, endRadius: 300))
            }
        case .glass:
            if on { glass(shape) }   // blurs the screen behind it, so only while it's needed
        }
    }

    @ViewBuilder private func glass(_ shape: IslandShape) -> some View {
        if #available(macOS 26.0, *) {
            shape.fill(Color.clear).glassEffect(.regular.tint(appearance.startColor.opacity(0.28)), in: shape)
        } else {
            GlassBackground(.hudWindow).clipShape(shape).overlay(shape.fill(Color.black.opacity(0.45 * appearance.opacity)))
        }
    }
}
