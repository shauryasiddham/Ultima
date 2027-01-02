import SwiftUI
import AppKit

// MARK: - Glass background

/// Real behind-window vibrancy (the frosted look of Spotlight and Control Center).
public struct GlassBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blending: NSVisualEffectView.BlendingMode

    public init(_ material: NSVisualEffectView.Material = .popover, blending: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blending = blending
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        // Always active: Ultima's panels float over other apps while Ultima itself isn't frontmost.
        v.state = .active
        v.isEmphasized = true
        return v
    }

    public func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = blending
    }
}

/// The standard Ultima floating surface: glass, continuous corners, crisp edge, soft shadow.
public struct PanelSurface: ViewModifier {
    var radius: CGFloat
    public func body(content: Content) -> some View {
        let shape = Box(radius)
        content
            .background(GlassBackground(.popover))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.panelStroke, lineWidth: 0.75))
            .overlay(shape.stroke(Color.black.opacity(0.18), lineWidth: 0.5))
            .elevation(Elevation.panel)
    }
}

public extension View {
    func panelSurface(radius: CGFloat = Radius.panel) -> some View {
        modifier(PanelSurface(radius: radius))
    }
}

// MARK: - Keycap

/// A small key glyph, e.g. ⌘ or ↩, used in hints and shortcut displays.
public struct Keycap: View {
    let label: String
    public init(_ label: String) { self.label = label }

    public var body: some View {
        Text(label)
            .font(Typography.keycap)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 18)
            .background(Box(5).fill(Palette.keycapFill))
    }
}

/// "Open ↩" style hint for footers.
public struct ShortcutHint: View {
    let title: String
    let keys: [String]
    public init(_ title: String, keys: [String]) {
        self.title = title
        self.keys = keys
    }

    public var body: some View {
        HStack(spacing: Space.xs) {
            Text(title)
                .font(Typography.caption)
                .foregroundStyle(Palette.textSecondary)
            HStack(spacing: 2) {
                ForEach(Array(keys.enumerated()), id: \.offset) { Keycap($0.element) }
            }
        }
    }
}

// MARK: - Section header

public struct SectionHeader: View {
    let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        Text(title.uppercased())
            .font(Typography.sectionHeader)
            .tracking(0.6)
            .foregroundStyle(Palette.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.m)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xxs)
    }
}

// MARK: - Buttons

/// Lets `--click-test` see that a press arrived, without the button doing anything.
public enum PressProbe {
    public static var seen: (() -> Void)?
}

public extension View {
    /// Goes on everything in a button style that reacts to presses.
    func reportsPress(_ down: Bool) -> some View {
        onChange(of: down) { _, d in if d { PressProbe.seen?() } }
    }
}

/// A button drawn by its own label. Its whole box takes the click, not just what's painted in it (which is all `.plain`
/// does), and it dims while pressed. `least` gives small symbols a comfortable target.
public struct BoxButtonStyle: ButtonStyle {
    let least: CGFloat
    public init(least: CGFloat = 0) { self.least = least }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: least, minHeight: least)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
            .reportsPress(configuration.isPressed)
    }
}

public struct PrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.s + 2)
            .background(
                Box(Radius.medium)
                    .fill(Palette.accent)
            )
            .contentShape(Rectangle())
            .reportsPress(configuration.isPressed)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

public struct QuietButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.body.weight(.medium))
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .background(
                Box(Radius.medium)
                    .fill(configuration.isPressed ? Palette.selection : .clear)
            )
            .contentShape(Rectangle())
            .reportsPress(configuration.isPressed)
    }
}

// MARK: - Symbol tile

/// A rounded tile holding an SF Symbol, used for actions and settings rows.
public struct SymbolTile: View {
    let symbol: String
    let tint: Color
    let size: CGFloat
    public init(_ symbol: String, tint: Color = Palette.accent, size: CGFloat = 26) {
        self.symbol = symbol
        self.tint = tint
        self.size = size
    }
    public var body: some View {
        TileSurface(colors: [tint.opacity(0.82), tint], radius: size * 0.26)
            .frame(width: size, height: size)
            .overlay(
                Glyph(symbol)
                    .uiFont(size * 0.5, .semibold)
                    .foregroundStyle(Look.current == .terminal ? Color.neon : .white)
            )
    }
}

/// TEMPORARY: today's behaviour with the probe.
public struct OldPlain: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label.reportsPress(configuration.isPressed) }
}
