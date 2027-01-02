import SwiftUI
import AppKit

// Ultima's design system. Every screen pulls spacing, type, color and motion from here,
// so a design change is a one-line edit that propagates everywhere.

// MARK: - Spacing (4-pt grid)

public enum Space {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let xxxl: CGFloat = 48
}

// MARK: - Corner radius (always continuous / squircle)

public enum Radius {
    public static let small: CGFloat = 6
    public static let medium: CGFloat = 10
    public static let row: CGFloat = 10
    public static let large: CGFloat = 16
    public static let panel: CGFloat = 22
}

// MARK: - Type scale (SF Pro via system fonts)

public enum Typography {
    // Worked out each time, because the font depends on the look (Settings › Look).
    public static var display: Font { .ui(30, .semibold) }
    public static var title: Font { .ui(20, .semibold) }
    public static var headline: Font { .ui(15, .semibold) }
    public static var searchField: Font { .ui(22) }
    public static var answer: Font { .ui(26, .medium, rounded: true).monospacedDigit() }
    public static var body: Font { .ui(13.5) }
    public static var rowTitle: Font { .ui(14) }
    public static var rowTitleEmphasis: Font { .ui(14, .semibold) }
    public static var rowSubtitle: Font { .ui(12) }
    public static var caption: Font { .ui(11.5, .medium) }
    public static var sectionHeader: Font { .ui(11, .semibold) }
    public static var keycap: Font { .ui(11, .medium, rounded: true) }
    public static let mono = Font.system(size: 12.5, design: .monospaced)
}

// MARK: - Color

public enum Palette {
    /// The theme colour, made readable on light and on dark.
    public static var accent: Color { Color(light: Theme.accent(dark: false), dark: Theme.accent(dark: true)) }
    public static var accentSoft: Color { accent.opacity(0.16) }

    public static var textPrimary: Color { Look.current == .terminal ? .ink : .primary }
    public static var textSecondary: Color { Look.current == .terminal ? .ink.opacity(0.68) : .secondary }
    public static var textTertiary: Color { Look.current == .classic || Look.current == .minimal ? Color(nsColor: .tertiaryLabelColor) : textPrimary.opacity(0.55) }

    /// Row highlight in lists (selection glides between rows).
    public static let selection = Color(light: .init(white: 0, alpha: 0.075),
                                        dark: .init(white: 1, alpha: 0.11))
    public static let hairline = Color(light: .init(white: 0, alpha: 0.09),
                                       dark: .init(white: 1, alpha: 0.09))
    /// Thin inner stroke that gives glass panels a crisp edge.
    public static let panelStroke = Color(light: .init(white: 1, alpha: 0.55),
                                          dark: .init(white: 1, alpha: 0.12))
    public static let keycapFill = Color(light: .init(white: 0, alpha: 0.06),
                                         dark: .init(white: 1, alpha: 0.1))

    public static let success = Color.green
    public static let warning = Color.orange
    public static let danger = Color.red
}

public extension Color {
    /// A color that adapts to light and dark mode.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? dark : light
        })
    }
}

// MARK: - Shadows

public enum Elevation {
    public struct Shadow {
        public let color: Color
        public let radius: CGFloat
        public let y: CGFloat
    }
    public static let panel = Shadow(color: .black.opacity(0.28), radius: 28, y: 14)
    public static let card = Shadow(color: .black.opacity(0.12), radius: 10, y: 4)
}

public extension View {
    func elevation(_ s: Elevation.Shadow) -> some View {
        shadow(color: s.color, radius: s.radius, x: 0, y: s.y)
    }
}

// MARK: - Motion

public enum Motion {
    /// Selection moves, small state changes. Fast and crisp.
    public static let snappy = Animation.spring(response: 0.26, dampingFraction: 0.86)
    /// Panels appearing, layout changes.
    public static let smooth = Animation.spring(response: 0.36, dampingFraction: 0.9)
    /// The Dynamic Island's morph. Settings › Island › Motion swaps it (smooth, bouncy or snappy).
    public static var island: Animation {
        get { Look.current == .fancy && islandMayLinger ? chosen.speed(0.82) : chosen }
        set { chosen = newValue }
    }
    /// Fancy slows the island down a little, but never when you asked for snappy or bouncy.
    public static var islandMayLinger = true
    private static var chosen = Animation.spring(duration: 0.5, bounce: 0.16)
    /// Content inside the island (sliders, numbers, rows): quick and never bouncy.
    public static let content = Animation.spring(duration: 0.32, bounce: 0)
    /// Fades for content swaps.
    public static let fade = Animation.easeOut(duration: 0.14)

    /// Honors System Settings › Accessibility › Display › Reduce motion.
    public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public static func adaptive(_ a: Animation) -> Animation {
        reduceMotion ? .easeOut(duration: 0.12) : a
    }
}

// MARK: - Haptics

public enum Haptics {
    /// Subtle trackpad tick. Only felt on Force Touch trackpads, and only while the user is touching it.
    public static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    public static func confirm() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}
