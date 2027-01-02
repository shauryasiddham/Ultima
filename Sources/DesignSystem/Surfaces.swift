import SwiftUI
import AppKit

// What panels, cards and tiles are made of in each look.

// MARK: - Effects

/// A wheel of colours that the graphics chip turns by itself. Painting a turned `AngularGradient` for every frame took
/// 40% of a processor core and made the whole app stutter, so never do that: mask one of these instead.
public struct ColorWheel: NSViewRepresentable {
    let colors: [Color]
    /// Seconds for one turn; nil stands still.
    let period: Double?
    public init(_ colors: [Color], period: Double?) { self.colors = colors; self.period = period }

    public func makeNSView(context: Context) -> Wheel { Wheel() }
    public func updateNSView(_ v: Wheel, context: Context) {
        v.paint(colors.map { NSColor($0).cgColor })
        v.turn(Motion.reduceMotion ? nil : period)
    }

    public final class Wheel: NSView {
        private let wheel = CAGradientLayer()
        private var period: Double?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            wheel.type = .conic
            wheel.startPoint = CGPoint(x: 0.5, y: 0.5)
            wheel.endPoint = CGPoint(x: 1, y: 0.5)
            layer?.addSublayer(wheel)
        }
        required init?(coder: NSCoder) { fatalError() }

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func paint(_ colors: [CGColor]) {
            guard wheel.colors as? [CGColor] != colors else { return }
            still { wheel.colors = colors }
        }

        func turn(_ new: Double?) {
            guard new != period else { return }
            period = new
            start()
        }

        private func start() {
            let angle = (wheel.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double) ?? 0
            wheel.removeAnimation(forKey: "turn")
            guard let period, window != nil else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = angle
            a.toValue = angle - 2 * Double.pi
            a.duration = period
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            wheel.add(a, forKey: "turn")
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            start()
        }

        public override func layout() {
            super.layout()
            still {
                // Only ever grows, so an edge that changes size doesn't repaint it each time.
                let side = max(wheel.bounds.width, ceil(hypot(bounds.width, bounds.height)))
                wheel.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                wheel.position = CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }

        private func still(_ change: () -> Void) {
            CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
        }
    }
}

/// Light that wanders slowly around an edge (Fancy).
public struct RunningLight<S: Shape>: View {
    let shape: S
    let colors: [Color]
    let width: CGFloat
    let paused: Bool
    public init(shape: S, colors: [Color], width: CGFloat = 1.5, paused: Bool = false) { self.shape = shape; self.colors = colors; self.width = width; self.paused = paused }

    public var body: some View {
        let a = colors.first ?? .purple, b = colors.last ?? .cyan, room: CGFloat = 20
        ColorWheel([a, .white.opacity(0.9), b, b.opacity(0.25), a.opacity(0.25), a], period: paused ? nil : 12)
            .padding(-room)
            .mask {
                ZStack {
                    shape.stroke(.white, lineWidth: width * 3).blur(radius: 6).opacity(0.55)
                    shape.stroke(.white, lineWidth: width)
                }
            }
            .allowsHitTesting(false)
    }
}

/// Faint lines of an old screen (Terminal).
public struct Scanlines: View {
    public init() {}
    public var body: some View {
        let color = Color.neon
        Canvas { c, size in
            var p = Path()
            for y in stride(from: CGFloat(0), to: size.height, by: 3) { p.addRect(CGRect(x: 0, y: y, width: size.width, height: 1)) }
            c.fill(p, with: .color(color.opacity(0.055)))
        }
        .allowsHitTesting(false)
    }
}

/// A fade made of ever fewer squares, from the bottom up (Pixelated).
public struct Dither: View {
    let color: Color
    let block: CGFloat
    public init(_ color: Color, block: CGFloat = 6) { self.color = color; self.block = block }
    private static let order: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    public var body: some View {
        Canvas { c, size in
            let rows = Int(size.height * 0.6 / block), columns = Int(size.width / block) + 1
            guard rows > 0 else { return }
            var p = Path()
            for y in 0..<rows {
                let amount = pow(1 - Double(y) / Double(rows), 1.6)
                for x in 0..<columns where (Self.order[(y % 4) * 4 + x % 4] + 0.5) / 16 < amount {
                    p.addRect(CGRect(x: CGFloat(x) * block, y: size.height - CGFloat(y + 1) * block, width: block, height: block))
                }
            }
            c.fill(p, with: .color(color))
        }
        .allowsHitTesting(false)
    }
}

/// The block that waits for you to type (Terminal).
public struct BlinkingCursor: View {
    public init() {}
    public var body: some View {
        TimelineView(.periodic(from: .now, by: 0.55)) { c in
            let on = Motion.reduceMotion || Int(c.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
            Rectangle().fill(Color.neon).frame(width: 8, height: 15).opacity(on ? 1 : 0)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Floating panels

/// The body of a floating panel (the command bar, previews) in a look: fill, edge and shadow.
public struct PanelBackdrop<S: InsettableShape>: View {
    let shape: S
    let colors: [Color]
    let look: Look
    /// Small drawings of a panel (Settings) have no window behind them to blur.
    let drawn: Bool
    @Environment(\.colorScheme) private var scheme

    public init(shape: S, colors: [Color] = Theme.colors, look: Look = .current, drawn: Bool = false) {
        self.shape = shape; self.colors = colors; self.look = look; self.drawn = drawn
    }

    private var a: Color { colors.first ?? .purple }
    private var b: Color { colors.last ?? .cyan }
    private var k: CGFloat { drawn ? 0.35 : 1 }

    @ViewBuilder private var glass: some View {
        if drawn { Color(white: scheme == .dark ? 0.17 : 0.93).opacity(0.94) } else { GlassBackground(.popover) }
    }

    public var body: some View {
        switch look {
        case .classic:
            glass
                .overlay { LinearGradient(colors: [a.opacity(0.10), .clear], startPoint: .top, endPoint: .center) }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08), .white.opacity(0.04)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .overlay { shape.stroke(Color.black.opacity(0.22), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.16), radius: 6 * k, y: 3 * k)
                .shadow(color: .black.opacity(0.26), radius: 34 * k, y: 20 * k)
                .shadow(color: a.opacity(0.20), radius: 48 * k, y: 16 * k)
        case .fancy:
            glass
                .overlay {
                    ZStack {
                        LinearGradient(colors: [a.opacity(0.34), b.opacity(0.14), b.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [a.opacity(0.42), .clear], center: .topLeading, startRadius: 0, endRadius: 420 * k)
                        RadialGradient(colors: [b.opacity(0.34), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 420 * k)
                        LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.22))
                    }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                .overlay {
                    if drawn { shape.strokeBorder(LinearGradient(colors: [a, .white, b], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2) }
                    else { RunningLight(shape: shape, colors: colors) }
                }
                .shadow(color: .black.opacity(0.3), radius: 30 * k, y: 18 * k)
                .shadow(color: a.opacity(0.5), radius: 46 * k, x: -14 * k, y: 10 * k)
                .shadow(color: b.opacity(0.4), radius: 46 * k, x: 14 * k, y: 14 * k)
        case .pixel:
            let line: CGFloat = drawn ? 2 : 3
            ZStack {
                shape.fill(Color.black.opacity(0.55)).offset(x: 8 * k, y: 8 * k)
                shape.fill(Color(red: 0.055, green: 0.055, blue: 0.085))
                Dither(a.opacity(0.16), block: drawn ? 3 : 6).clipShape(shape)
                shape.strokeBorder(Color.white.opacity(0.9), lineWidth: line)
                shape.inset(by: line).strokeBorder(a, lineWidth: line)
            }
        case .terminal:
            ZStack {
                shape.fill(Color(red: 0.012, green: 0.016, blue: 0.014).opacity(0.95))
                Scanlines().clipShape(shape)
                shape.strokeBorder(Color.neon.opacity(0.85), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.4), radius: 20 * k, y: 12 * k)
            .shadow(color: a.opacity(0.45), radius: 22 * k)
        case .minimal:
            shape.fill(Color(nsColor: .windowBackgroundColor))
                .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
                .shadow(color: .black.opacity(0.2), radius: 18 * k, y: 8 * k)
        }
    }
}

// MARK: - Cards and tiles on black

public extension View {
    /// A card inside the open island.
    func lookCard(radius: CGFloat = 18) -> some View { background { CardSurface(radius: radius) } }

    /// Terminal: everything glows a little.
    @ViewBuilder func lookGlow(_ strength: Double = 1) -> some View {
        if Look.current == .terminal { shadow(color: Color.neon.opacity(0.55 * strength), radius: 4) } else { self }
    }
}

struct CardSurface: View {
    let radius: CGFloat
    var body: some View {
        let shape = Box(radius)
        switch Look.current {
        case .classic:
            shape.fill(Color.white.opacity(0.07)).overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        case .fancy:
            shape.fill(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.06), .white.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: .black.opacity(0.22), radius: 9, y: 5)
        case .pixel:
            ZStack {
                shape.fill(Color.black.opacity(0.55))
                shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 2)
            }
        case .terminal:
            shape.fill(Color.neon.opacity(0.05)).overlay(shape.strokeBorder(Color.neon.opacity(0.4), lineWidth: 1))
        case .minimal:
            shape.fill(Color.white.opacity(0.055))
        }
    }
}

/// The coloured square behind an app or action icon.
public struct TileSurface: View {
    let colors: [Color]
    let radius: CGFloat
    public init(colors: [Color], radius: CGFloat) { self.colors = colors; self.radius = radius }

    public var body: some View {
        let shape = Box(radius), first = colors.first ?? .gray, last = colors.last ?? first
        switch Look.current {
        case .classic:
            shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        case .fancy:
            shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.42), location: 0), .init(color: .white.opacity(0.06), location: 0.5), .init(color: .clear, location: 0.52)], startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        case .pixel:
            let edge = max(2, (radius / 5).rounded())
            ZStack {
                shape.fill(first)
                // Light from the top left, shade at the bottom right, like a game's buttons.
                shape.fill(Color.black.opacity(0.32)).mask(alignment: .bottom) { Rectangle().frame(height: edge * 1.5) }
                shape.fill(Color.white.opacity(0.4)).mask(alignment: .top) { Rectangle().frame(height: edge) }
            }
        case .terminal:
            shape.fill(Color.neon.opacity(0.1)).overlay(shape.strokeBorder(Color.neon.opacity(0.75), lineWidth: 1))
        case .minimal:
            shape.fill(last.opacity(0.9))
        }
    }
}

/// Behind whole windows (Settings).
public struct WindowBackdrop: View {
    public init() {}
    public var body: some View {
        switch Look.current {
        case .classic: Color.clear
        case .fancy:
            ZStack {
                GlassBackground(.underWindowBackground)
                LinearGradient(colors: [Theme.startColor.opacity(0.26), .clear, Theme.endColor.opacity(0.24)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        case .pixel:
            ZStack(alignment: .bottom) {
                Color(red: 0.055, green: 0.055, blue: 0.085)
                Dither(Theme.startColor.opacity(0.14)).frame(maxHeight: 420)
            }
        case .terminal: ZStack { Color(red: 0.012, green: 0.016, blue: 0.014); Scanlines() }
        case .minimal: Color(nsColor: .windowBackgroundColor)
        }
    }
}
