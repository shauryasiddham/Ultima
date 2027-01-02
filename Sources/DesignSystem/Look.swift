import SwiftUI
import AppKit
import CoreText

// Ultima's looks (Settings › Look). A look decides shapes, fonts, icons and surfaces; the theme colours come on top.
// Views never ask which look is on: they use Pill, Dot, Box, Glyph, uiFont and the surfaces in Surfaces.swift.
// Everything is read when a view is drawn, so a change is shown by giving the root view a new `.id`.

public enum Look: String, CaseIterable, Identifiable, Sendable {
    case classic, fancy, pixel, terminal, minimal
    public var id: String { rawValue }
    public static let key = "look"
    public static var current = Look(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .classic

    public var title: String {
        switch self {
        case .classic: return "Original"
        case .fancy: return "Fancy"
        case .pixel: return "Pixelated"
        case .terminal: return "Terminal"
        case .minimal: return "Minimal"
        }
    }

    public var about: String {
        switch self {
        case .classic: return "Frosted glass with a soft glow, as Ultima has looked until now."
        case .fancy: return "Deep glass, light running along the edges, rounded letters and slower, springier movement."
        case .pixel: return "An old video game: blocky letters and icons, stepped corners and hard shadows. Always dark."
        case .terminal: return "A hacker's screen: glowing typewriter letters on black, thin lines and a blinking cursor. Always dark."
        case .minimal: return "Flat and quiet: no glass, no glow, thin letters."
        }
    }

    /// Looks that only make sense on black.
    public var isDark: Bool { self == .pixel || self == .terminal }
}

// MARK: - Theme colours

/// The two theme colours, shared by everything Ultima draws (saved with the island's settings).
public enum Theme {
    public static var start = saved("islandColorStart", 0x7C3AED)
    public static var end = saved("islandColorEnd", 0x0891B2)

    public static func saved(_ key: String, _ fallback: UInt32) -> UInt32 {
        // A launch argument (-islandColorStart 123) arrives as text.
        switch UserDefaults.standard.object(forKey: key) {
        case let n as Int: return UInt32(truncatingIfNeeded: n)
        case let s as String: return Int(s).map { UInt32(truncatingIfNeeded: $0) } ?? fallback
        default: return fallback
        }
    }

    public static func color(_ hex: UInt32) -> Color { Color(nsColor: ns(hex)) }
    public static var startColor: Color { color(start) }
    public static var endColor: Color { color(end) }
    public static var colors: [Color] { [startColor, endColor] }

    /// The fill for prominent things: both colours blended, or one flat colour in the flat looks.
    public static func gradient(_ a: Color, _ b: Color, look: Look = .current) -> LinearGradient {
        let flat = look == .pixel || look == .minimal || look == .terminal
        return LinearGradient(colors: flat ? [a, a] : [a, b], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func ns(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func luminance(_ c: NSColor) -> CGFloat {
        func f(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
    }

    private static func mix(_ c: NSColor, _ other: NSColor, _ t: CGFloat) -> NSColor {
        NSColor(srgbRed: c.redComponent + (other.redComponent - c.redComponent) * t, green: c.greenComponent + (other.greenComponent - c.greenComponent) * t,
                blue: c.blueComponent + (other.blueComponent - c.blueComponent) * t, alpha: 1)
    }

    /// The first theme colour, lightened or darkened until it can be read on a dark or light background.
    public static func accent(dark: Bool) -> NSColor {
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        var c = ns(start)
        for _ in 0..<12 {
            let l = luminance(c)
            if dark ? l >= 0.17 : l <= 0.2 { break }
            c = mix(c, dark ? white : black, 0.06)
        }
        return c
    }

    static var inkNS: NSColor { mix(accent(dark: true), NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), 0.62) }
}

public extension Color {
    /// Text and icons on Ultima's black surfaces: white, or a glowing tint of the theme colour in the Terminal look.
    static var ink: Color { Look.current == .terminal ? Color(nsColor: Theme.inkNS) : .white }
    /// The theme colour, bright enough for thin lines on black.
    static var neon: Color { Color(nsColor: Theme.accent(dark: true)) }
}

// MARK: - Fonts

public enum Fonts {
    public static let pixelFamily = "Jersey 10"

    /// Makes the pixel font (SIL Open Font License, shipped inside the app) available. Call before anything is drawn.
    public static func register() {
        guard let url = Bundle.main.url(forResource: "PixelFont", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

public extension Font {
    /// The app's font in the current look.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular, rounded: Bool = false, look: Look = .current) -> Font {
        switch look {
        case .classic: return .system(size: size, weight: weight, design: rounded ? .rounded : .default)
        case .fancy: return .system(size: size, weight: weight, design: .rounded)
        case .pixel: return .custom(Fonts.pixelFamily, fixedSize: size * 1.24)
        case .terminal: return .system(size: size * 0.92, weight: weight == .regular ? .regular : .medium, design: .monospaced)
        case .minimal: return .system(size: size, weight: weight == .bold ? .semibold : (weight == .semibold ? .medium : .regular))
        }
    }
}

private struct GlyphSizeKey: EnvironmentKey { static let defaultValue: CGFloat = 13 }
private struct GlyphWeightKey: EnvironmentKey { static let defaultValue = Font.Weight.regular }

extension EnvironmentValues {
    var glyphSize: CGFloat { get { self[GlyphSizeKey.self] } set { self[GlyphSizeKey.self] = newValue } }
    var glyphWeight: Font.Weight { get { self[GlyphWeightKey.self] } set { self[GlyphWeightKey.self] = newValue } }
}

public extension View {
    /// Sets the font for text and the size for `Glyph`s.
    func uiFont(_ size: CGFloat, _ weight: Font.Weight = .regular, rounded: Bool = false, digits: Bool = false, look: Look = .current) -> some View {
        let f = Font.ui(size, weight, rounded: rounded, look: look)
        return font(digits && look != .pixel ? f.monospacedDigit() : f)   // equal widths squash the pixel digits
            .environment(\.glyphSize, size).environment(\.glyphWeight, weight)
    }
}

// MARK: - Shapes

/// A rounded rectangle, or what the look makes of it: stepped corners, sharp corners…
public struct Box: InsettableShape {
    public var radius: CGFloat
    public var look: Look
    var inset: CGFloat = 0

    public init(_ radius: CGFloat, look: Look = .current) { self.radius = radius; self.look = look }

    public var animatableData: CGFloat { get { radius } set { radius = newValue } }

    public func path(in rect: CGRect) -> Path {
        let q = rect.insetBy(dx: inset, dy: inset)
        guard q.width > 0, q.height > 0 else { return Path() }
        let r = max(0, min(radius - inset, min(q.width, q.height) / 2))
        switch look {
        case .classic, .fancy: return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: q)
        case .minimal: return RoundedRectangle(cornerRadius: r * 0.65, style: .continuous).path(in: q)
        case .terminal: return Path(q)
        case .pixel: return Steps.box(q, r, block: r >= 20 ? 4 : (r >= 12 ? 3 : 2))
        }
    }

    public func inset(by amount: CGFloat) -> Box { var b = self; b.inset += amount; return b }
}

/// A capsule in the current look.
public struct Pill: InsettableShape {
    public var look: Look
    var inset: CGFloat = 0
    public init(look: Look = .current) { self.look = look }

    public func path(in rect: CGRect) -> Path {
        let q = rect.insetBy(dx: inset, dy: inset)
        guard q.width > 0, q.height > 0 else { return Path() }
        switch look {
        case .classic, .fancy, .minimal: return Capsule().path(in: q)
        case .terminal: return Path(q)
        case .pixel: return Steps.box(q, min(8, min(q.width, q.height) / 2), block: 2)
        }
    }

    public func inset(by amount: CGFloat) -> Pill { var p = self; p.inset += amount; return p }
}

/// A circle in the current look. `ring`: a gauge, which stays round in Terminal. Its outline starts at three o'clock
/// and runs clockwise like `Circle`, so it can be trimmed.
public struct Dot: InsettableShape {
    public var look: Look
    var ring: Bool
    var inset: CGFloat = 0
    public init(ring: Bool = false, look: Look = .current) { self.ring = ring; self.look = look }

    public func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) - 2 * inset
        guard side > 0 else { return Path() }
        let q = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        switch look {
        case .classic, .fancy, .minimal: return Circle().path(in: q)
        case .terminal: return ring ? Circle().path(in: q) : Path(q)
        case .pixel: return Steps.box(q, side / 2, block: side >= 30 ? 3 : 2)
        }
    }

    public func inset(by amount: CGFloat) -> Dot { var d = self; d.inset += amount; return d }
}

/// Outlines made of little squares.
public enum Steps {
    /// How far each row of a round corner is pushed in, from the outermost row inwards.
    static func rows(_ r: CGFloat, _ b: CGFloat) -> [CGFloat] {
        let n = Int((r / b).rounded(.down))
        guard n > 0 else { return [] }
        return (0..<n).map { i in
            let y = r - (CGFloat(i) + 0.5) * b
            return ((r - (r * r - y * y).squareRoot()) / b).rounded() * b
        }
    }

    static func box(_ q: CGRect, _ r: CGFloat, block b: CGFloat) -> Path {
        guard min(q.width, q.height) >= 9 else { return Path(q) }
        let rows = rows(r, b)
        var p = Path()
        p.move(to: CGPoint(x: q.maxX, y: q.midY))
        // Each corner from its side towards the next one, clockwise.
        for (i, x) in rows.enumerated().reversed() {
            let y = CGFloat(i) * b
            p.addLine(to: CGPoint(x: q.maxX - x, y: q.maxY - y - b)); p.addLine(to: CGPoint(x: q.maxX - x, y: q.maxY - y))
        }
        if rows.isEmpty { p.addLine(to: CGPoint(x: q.maxX, y: q.maxY)) }
        for (i, x) in rows.enumerated() {
            let y = CGFloat(i) * b
            p.addLine(to: CGPoint(x: q.minX + x, y: q.maxY - y)); p.addLine(to: CGPoint(x: q.minX + x, y: q.maxY - y - b))
        }
        if rows.isEmpty { p.addLine(to: CGPoint(x: q.minX, y: q.maxY)) }
        for (i, x) in rows.enumerated().reversed() {
            let y = CGFloat(i) * b
            p.addLine(to: CGPoint(x: q.minX + x, y: q.minY + y + b)); p.addLine(to: CGPoint(x: q.minX + x, y: q.minY + y))
        }
        if rows.isEmpty { p.addLine(to: CGPoint(x: q.minX, y: q.minY)) }
        for (i, x) in rows.enumerated() {
            let y = CGFloat(i) * b
            p.addLine(to: CGPoint(x: q.maxX - x, y: q.minY + y)); p.addLine(to: CGPoint(x: q.maxX - x, y: q.minY + y + b))
        }
        if rows.isEmpty { p.addLine(to: CGPoint(x: q.maxX, y: q.minY)) }
        p.closeSubpath()
        return p
    }

    /// The outline of something hanging from the notch, for looks that don't use curves (nil for the others).
    /// `s`: the shoulders that flare out at the top edge. `r`: the lower corners.
    public static func notch(_ q: CGRect, radius r: CGFloat, shoulder s: CGFloat, look: Look) -> Path? {
        var right: [CGPoint] = []   // from the top right corner down to the bottom edge
        switch look {
        case .classic, .fancy, .minimal: return nil
        case .terminal:
            let cut = r * 0.45
            right = [CGPoint(x: q.maxX, y: q.minY), CGPoint(x: q.maxX - s, y: q.minY + s), CGPoint(x: q.maxX - s, y: q.maxY - cut), CGPoint(x: q.maxX - s - cut, y: q.maxY)]
        case .pixel:
            let b: CGFloat = r >= 20 ? 4 : (r >= 14 ? 3 : 2)
            let n = Int((s / b).rounded(.down)), wide = CGFloat(n) * b
            right = [CGPoint(x: q.maxX, y: q.minY)]
            for i in 0..<max(0, n) {
                let y = (CGFloat(i) + 0.5) * b
                let x = ((wide * wide - (wide - y) * (wide - y)).squareRoot() / b).rounded() * b
                right.append(CGPoint(x: q.maxX - x, y: q.minY + CGFloat(i) * b)); right.append(CGPoint(x: q.maxX - x, y: q.minY + CGFloat(i + 1) * b))
            }
            right.append(CGPoint(x: q.maxX - wide, y: q.minY + wide))
            for (i, x) in rows(r, b).enumerated().reversed() {
                right.append(CGPoint(x: q.maxX - wide - x, y: q.maxY - CGFloat(i + 1) * b)); right.append(CGPoint(x: q.maxX - wide - x, y: q.maxY - CGFloat(i) * b))
            }
            if r < b { right.append(CGPoint(x: q.maxX - wide, y: q.maxY)) }
        }
        var p = Path()
        p.addLines(right + right.reversed().map { CGPoint(x: q.minX + q.maxX - $0.x, y: $0.y) })
        p.closeSubpath()
        return p
    }
}

// MARK: - Icons

/// An SF Symbol sized by `uiFont`. In the Pixelated look it's redrawn from little squares.
public struct Glyph: View {
    let name: String
    let value: Double?
    let look: Look
    @Environment(\.glyphSize) private var size
    @Environment(\.glyphWeight) private var weight

    public init(_ name: String, value: Double? = nil, look: Look = .current) { self.name = name; self.value = value; self.look = look }

    public var body: some View {
        if look == .pixel, let p = PixelIcons.image(name, size: size, weight: weight, value: value) {
            Image(nsImage: p).resizable().interpolation(.none).renderingMode(.template).frame(width: p.size.width, height: p.size.height)
        } else {
            Image(systemName: name, variableValue: value)
        }
    }
}

enum PixelIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ name: String, size: CGFloat, weight: Font.Weight, value: Double?) -> NSImage? {
        let level = value.map { ($0 * 4).rounded(.up) / 4 }
        let key = "\(name)|\(size)|\(weight)|\(level ?? -1)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        // The size of one square: whole or half points, so each is sharp on a Retina screen.
        let block = size < 16 ? 1 : max(1.5, (size / 11 * 2).rounded() / 2)
        let w: NSFont.Weight = weight == .bold || weight == .semibold ? .bold : .semibold
        let base = level.map { NSImage(systemSymbolName: name, variableValue: $0, accessibilityDescription: nil) } ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)
        guard let symbol = base?.withSymbolConfiguration(.init(pointSize: size * 1.08, weight: w)) else { return nil }
        let across = max(3, Int((symbol.size.width / block).rounded())), down = max(3, Int((symbol.size.height / block).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: across, pixelsHigh: down, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: across * 4, bitsPerPixel: 32),
              let g = NSGraphicsContext(bitmapImageRep: rep), let data = rep.bitmapData else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        g.imageInterpolation = .high
        symbol.draw(in: NSRect(x: 0, y: 0, width: across, height: down))
        g.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        for i in 0..<(across * down) {
            let on: UInt8 = data[i * 4 + 3] > 105 ? 255 : 0
            for k in 0..<4 { data[i * 4 + k] = on }
        }
        let image = NSImage(size: NSSize(width: CGFloat(across) * block, height: CGFloat(down) * block))
        image.addRepresentation(rep)
        image.isTemplate = true
        cache.setObject(image, forKey: key)
        return image
    }
}
