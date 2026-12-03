import AppKit
import SwiftUI
import Combine
import DesignSystem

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
        Preset(name: "Aurora", start: 0x7C3AED, end: 0x0891B2),
        Preset(name: "Sunset", start: 0xF97316, end: 0xBE185D),
        Preset(name: "Ocean", start: 0x0284C7, end: 0x312E81),
        Preset(name: "Forest", start: 0x059669, end: 0x064E3B),
        Preset(name: "Grape", start: 0xA855F7, end: 0x581C87),
        Preset(name: "Ember", start: 0xE11D48, end: 0x7C2D12),
        Preset(name: "Graphite", start: 0x71717A, end: 0x18181B),
    ]

    private let defaults = UserDefaults.standard

    @Published public var style: Style { didSet { defaults.set(style.rawValue, forKey: "islandStyle") } }
    @Published public var start: UInt32 { didSet { defaults.set(Int(start), forKey: "islandColorStart") } }
    @Published public var end: UInt32 { didSet { defaults.set(Int(end), forKey: "islandColorEnd") } }
    /// How solid the surface is, 0.35 (see-through) … 1 (opaque).
    @Published public var opacity: Double { didSet { defaults.set(opacity, forKey: "islandOpacity") } }
    /// A thin coloured edge and a soft glow under the open island.
    @Published public var glow: Bool { didSet { defaults.set(glow, forKey: "islandGlow") } }
    @Published public var showSystem: Bool { didSet { defaults.set(showSystem, forKey: "islandShowSystem") } }
    @Published public var showQuickActions: Bool { didSet { defaults.set(showQuickActions, forKey: "islandShowQuick") } }
    /// Seconds the pointer rests on the notch before the island opens, and after leaving before it closes.
    @Published public var openDelay: Double { didSet { defaults.set(openDelay, forKey: "islandOpenDelay") } }
    @Published public var closeDelay: Double { didSet { defaults.set(closeDelay, forKey: "islandCloseDelay") } }

    public init() {
        let d = UserDefaults.standard
        style = Style(rawValue: d.string(forKey: "islandStyle") ?? "") ?? .gradient
        start = (d.object(forKey: "islandColorStart") as? Int).map { UInt32($0) } ?? Self.presets[0].start
        end = (d.object(forKey: "islandColorEnd") as? Int).map { UInt32($0) } ?? Self.presets[0].end
        opacity = d.object(forKey: "islandOpacity") as? Double ?? 0.94
        glow = d.object(forKey: "islandGlow") as? Bool ?? true
        showSystem = d.object(forKey: "islandShowSystem") as? Bool ?? true
        showQuickActions = d.object(forKey: "islandShowQuick") as? Bool ?? true
        openDelay = d.object(forKey: "islandOpenDelay") as? Double ?? 0.15
        closeDelay = d.object(forKey: "islandCloseDelay") as? Double ?? 0.3
    }

    public var startColor: Color { Self.color(start) }
    public var endColor: Color { Self.color(end) }
    public var gradient: LinearGradient {
        LinearGradient(colors: [startColor, endColor], startPoint: .topLeading, endPoint: .bottomTrailing)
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

    public var body: some View {
        let shape = IslandShape(bottomRadius: bottomRadius, shoulder: shoulder)
        ZStack {
            surface(shape)
            if emphasis > 0 {
                VStack(spacing: 0) {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.55),
                                           .init(color: .black.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: notchHeight + 22)
                    Spacer(minLength: 0)
                }
                .clipShape(shape)
            }
        }
        .overlay {
            if appearance.glow && emphasis > 0 {
                shape.stroke(LinearGradient(colors: [appearance.startColor, appearance.endColor], startPoint: .leading, endPoint: .trailing),
                             lineWidth: 1.5)
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .center))
                    .opacity(0.8)
            }
        }
        .shadow(color: (appearance.glow ? appearance.startColor : Color.black).opacity(0.4 * emphasis), radius: 24, y: 10)
    }

    @ViewBuilder private func surface(_ shape: IslandShape) -> some View {
        switch emphasis > 0 ? appearance.style : .solid {
        case .solid:
            shape.fill(Color.black.opacity(emphasis > 0 ? appearance.opacity : 1))
        case .gradient:
            ZStack {
                shape.fill(Color.black.opacity(appearance.opacity))
                shape.fill(appearance.gradient).opacity(0.72 * appearance.opacity)
                shape.fill(RadialGradient(colors: [Color.white.opacity(0.10), .clear], center: .bottom, startRadius: 0, endRadius: 300))
            }
        case .glass:
            glass(shape)
        }
    }

    @ViewBuilder private func glass(_ shape: IslandShape) -> some View {
        if #available(macOS 26.0, *) {
            shape.fill(Color.black.opacity(0.5 * appearance.opacity))
                .glassEffect(.regular.tint(appearance.startColor.opacity(0.28)), in: shape)
        } else {
            GlassBackground(.hudWindow)
                .clipShape(shape)
                .overlay(shape.fill(Color.black.opacity(0.45 * appearance.opacity)))
        }
    }
}
