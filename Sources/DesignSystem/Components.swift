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
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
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
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Palette.keycapFill))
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

public struct PrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.s + 2)
            .background(
                RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                    .fill(Palette.accent)
            )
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
                RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                    .fill(configuration.isPressed ? Palette.selection : .clear)
            )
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
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}
