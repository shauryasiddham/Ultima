import SwiftUI
import DesignSystem

/// The island-style command bar's outline: flush with the top of the screen, with small concave shoulders
/// where it meets the screen edge (so it reads as part of the notch) and rounded lower corners.
struct NotchCardShape: Shape {
    var bottomRadius: CGFloat
    var shoulder: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, shoulder) }
        set { bottomRadius = newValue.first; shoulder = newValue.second }
    }

    private let look = Look.current
    init(bottomRadius: CGFloat, shoulder: CGFloat) { self.bottomRadius = bottomRadius; self.shoulder = shoulder }

    func path(in r: CGRect) -> Path {
        let s = max(0, min(shoulder, r.width / 4, r.height / 3))
        let b = max(0, min(bottomRadius, (r.width - 2 * s) / 2, r.height - s))
        if let p = Steps.notch(r, radius: b, shoulder: s, look: look) { return p }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + s, y: r.minY + s), control: CGPoint(x: r.minX + s, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + s, y: r.maxY - b))
        p.addArc(tangent1End: CGPoint(x: r.minX + s, y: r.maxY), tangent2End: CGPoint(x: r.minX + s + b, y: r.maxY), radius: b)
        p.addLine(to: CGPoint(x: r.maxX - s - b, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.maxX - s, y: r.maxY), tangent2End: CGPoint(x: r.maxX - s, y: r.maxY - b), radius: b)
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.minY + s))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - s, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Measures the command bar's content so the island shape can follow its height.
struct CardHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 60
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct CommandBarAccentKey: EnvironmentKey {
    static let defaultValue: [Color]? = nil
}

extension EnvironmentValues {
    /// The island's colours while the command bar uses the island style (nil for classic).
    var commandBarAccent: [Color]? {
        get { self[CommandBarAccentKey.self] }
        set { self[CommandBarAccentKey.self] = newValue }
    }
}
