import SwiftUI
import DesignSystem

// Jarvis in the island: a logo that moves with your voice (three styles), your words as you speak,
// a shimmering edge while it thinks, and the reply with chips for what it did.

struct AssistantRow: View {
    let state: IslandModel.AssistantState
    @ObservedObject var appearance: IslandAppearance
    let voice: VoiceLevel
    let answer: (Bool) -> Void

    /// Extra height below the notch for this state (the island's size uses it too).
    static func height(_ s: IslandModel.AssistantState) -> CGFloat {
        switch s.phase {
        case .listening, .thinking: return 66
        case .confirm: return 76 + CGFloat(min(4, max(1, Int((Double(s.reply.count) / 62).rounded(.up))))) * 18
        case .answer:
            let lines = min(5, max(1, Int((Double(s.reply.count) / 68).rounded(.up))))
            return max(64, 28 + CGFloat(lines) * 19 + (s.done.isEmpty ? 0 : 40))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                JarvisLogo(style: appearance.jarvisLogo, voice: voice, phase: state.phase, colors: [appearance.startColor, appearance.endColor])
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(caption)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                        .textCase(.uppercase)
                    Text(mainText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(state.phase == .listening && state.transcript.isEmpty ? 0.45 : 0.95))
                        .lineLimit(state.phase == .answer ? 5 : (state.phase == .confirm ? 4 : 2))
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .animation(Motion.content, value: mainText)
                }
                Spacer(minLength: 0)
                if state.phase == .listening {
                    VoiceBars(voice: voice, colors: [appearance.startColor, appearance.endColor])
                        .frame(width: 54, height: 26)
                        .transition(.opacity)
                }
            }
            if state.phase == .confirm {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel") { answer(false) }.buttonStyle(IslandButtonStyle())
                    Button("Do it") { answer(true) }.buttonStyle(IslandButtonStyle(prominent: true))
                }
            } else if state.phase == .answer && !state.done.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(state.done.prefix(4).enumerated()), id: \.offset) { _, item in
                        Label(item, systemImage: "checkmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .foregroundStyle(.white.opacity(0.85))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.top, 6)
    }

    private var caption: String {
        switch state.phase {
        case .listening: return "Listening"
        case .thinking: return state.reply.isEmpty ? "Thinking" : "Working · Esc to stop"
        case .answer: return state.transcript.isEmpty ? "Jarvis" : "“\(state.transcript.prefix(60))”"
        case .confirm: return "Should I?"
        }
    }

    private var mainText: String {
        switch state.phase {
        case .listening: return state.transcript.isEmpty ? "Go ahead, I'm listening…" : state.transcript
        case .thinking: return state.reply.isEmpty ? state.transcript : state.reply
        case .answer, .confirm: return state.reply
        }
    }
}

/// Jarvis's logo, drawn with hard edges in the island's colours. Moves with your voice, runs while it works, and
/// stands still otherwise. Pick a style in Settings › Jarvis.
public struct JarvisLogo: View {
    public enum Style: String, CaseIterable, Identifiable {
        case reactor, bars, hexagon
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .reactor: return "Reactor ring"
            case .bars: return "Voice bars"
            case .hexagon: return "Hexagon"
            }
        }
    }

    let style: Style
    @ObservedObject var voice: VoiceLevel
    let phase: IslandModel.AssistantState.Phase
    let colors: [Color]

    public init(style: Style, voice: VoiceLevel, phase: IslandModel.AssistantState.Phase, colors: [Color]) {
        self.style = style
        self.voice = voice
        self.phase = phase
        self.colors = colors
    }

    private var still: Bool { phase == .answer || phase == .confirm }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: still)) { context in
            let t = still ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
            let level = phase == .listening ? voice.level : 0
            Canvas { c, size in
                let side = min(size.width, size.height)
                c.translateBy(x: size.width / 2, y: size.height / 2)
                let paint = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [colors.first ?? .blue, colors.last ?? .cyan]),
                    startPoint: CGPoint(x: -side / 2, y: -side / 2), endPoint: CGPoint(x: side / 2, y: side / 2))
                switch style {
                case .reactor: reactor(&c, side / 2, t, level, paint)
                case .bars: bars(&c, side, t, level, paint)
                case .hexagon: hexagon(&c, side / 2, t, level, paint)
                }
            }
        }
        .accessibilityLabel("Jarvis")
    }

    private func arc(_ r: CGFloat, _ from: Double, _ to: Double) -> Path {
        var p = Path()
        p.addArc(center: .zero, radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        return p
    }

    /// Three heavy outer segments, a ring of ticks turning the other way, and a solid core.
    private func reactor(_ c: inout GraphicsContext, _ r: CGFloat, _ t: Double, _ level: Double, _ paint: GraphicsContext.Shading) {
        let spin = phase == .thinking ? t * 240 : t * 40
        let w = r * 0.17
        for n in 0..<3 {
            let a = Double(n) * 120 + spin - 90
            c.stroke(arc(r - w / 2, a + 9, a + 111), with: paint, style: StrokeStyle(lineWidth: w, lineCap: .butt))
        }
        for n in 0..<12 {
            let a = Double(n) * 30 - spin * 0.6
            let lit = phase == .listening ? Double(n) / 12 < level * 1.3 : (phase == .thinking ? (n + Int(t * 14)) % 4 == 0 : n % 3 == 0)
            c.stroke(arc(r * 0.64, a + 5, a + 25), with: .color(.white.opacity(lit ? 1 : 0.32)), style: StrokeStyle(lineWidth: r * 0.1, lineCap: .butt))
        }
        let core = r * (0.34 + 0.13 * level + (phase == .thinking ? 0.03 * sin(t * 9) : 0))
        c.fill(Path(ellipseIn: CGRect(x: -core, y: -core, width: core * 2, height: core * 2)), with: .color(.white))
        let eye = core * 0.45
        c.fill(Path(ellipseIn: CGRect(x: -eye, y: -eye, width: eye * 2, height: eye * 2)), with: paint)
    }

    /// Five square-cut bars.
    private func bars(_ c: inout GraphicsContext, _ side: CGFloat, _ t: Double, _ level: Double, _ paint: GraphicsContext.Shading) {
        let rest: [Double] = [0.34, 0.68, 1, 0.68, 0.34]
        let w = side * 0.13, gap = side * 0.0875
        for n in 0..<5 {
            let h: Double
            switch phase {
            case .listening: h = 0.18 + 0.82 * min(1, level * 1.25) * rest[n] * (0.72 + 0.28 * sin(t * (11 + Double(n) * 2.3)))
            case .thinking: h = 0.28 + 0.6 * pow(max(0, sin(t * 6 - Double(n) * 0.75)), 2)
            default: h = rest[n]
            }
            let x = (CGFloat(n) - 2) * (w + gap), tall = side * CGFloat(h)
            c.fill(Path(CGRect(x: x - w / 2, y: -tall / 2, width: w, height: tall)), with: n == 2 ? .color(.white) : paint)
        }
    }

    /// A faceted hexagon with a bright cut across the middle.
    private func hexagon(_ c: inout GraphicsContext, _ r: CGFloat, _ t: Double, _ level: Double, _ paint: GraphicsContext.Shading) {
        func corner(_ n: Int, _ r: CGFloat) -> CGPoint {
            let a = (Double(n) * 60 - 90) * .pi / 180
            return CGPoint(x: r * CGFloat(cos(a)), y: r * CGFloat(sin(a)))
        }
        let inner = r * (0.46 + 0.16 * level)
        let shade: [Double] = [1, 0.78, 0.5, 0.36, 0.55, 0.85]
        let lead = Int(t * 10) % 6
        for n in 0..<6 {
            var p = Path()
            p.move(to: corner(n, r)); p.addLine(to: corner(n + 1, r)); p.addLine(to: corner(n + 1, inner)); p.addLine(to: corner(n, inner))
            p.closeSubpath()
            c.opacity = phase == .thinking ? [1, 0.3, 0.3, 0.3, 0.45, 0.7][(n - lead + 6) % 6] : shade[n]
            c.fill(p, with: paint)
            c.opacity = 1
            c.stroke(p, with: .color(.black), style: StrokeStyle(lineWidth: r * 0.06, lineJoin: .miter))
        }
        // The cut: a slim white blade from lower left to upper right.
        let k = inner * 0.86, b = r * (0.1 + 0.08 * level)
        var blade = Path()
        blade.move(to: CGPoint(x: -k * 0.62, y: k * 0.62 + b)); blade.addLine(to: CGPoint(x: -k * 0.62 + b * 0.4, y: k * 0.3))
        blade.addLine(to: CGPoint(x: k * 0.62, y: -k * 0.62 - b)); blade.addLine(to: CGPoint(x: k * 0.62 - b * 0.4, y: -k * 0.3))
        blade.closeSubpath()
        c.fill(blade, with: .color(.white))
    }
}

/// Live voice bars from the microphone level history.
struct VoiceBars: View {
    @ObservedObject var voice: VoiceLevel
    let colors: [Color]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(voice.history.suffix(12).enumerated()), id: \.offset) { _, v in
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .bottom, endPoint: .top))
                    .frame(width: 3, height: 3 + 23 * v)
            }
        }
        .animation(.easeOut(duration: 0.08), value: voice.history)
    }
}

/// A light that runs around the island's edge while Jarvis listens or thinks.
struct AssistantGlow: View {
    let shape: IslandShape
    let colors: [Color]
    let thinking: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            shape
                .stroke(AngularGradient(colors: colors + [.cyan, .white, colors.first ?? .blue], center: .center,
                                        angle: .degrees(t * (thinking ? 220 : 110))), lineWidth: 2)
                .blur(radius: 1)
                .mask(LinearGradient(colors: [.clear, .white, .white], startPoint: .top, endPoint: .bottom))
        }
        .allowsHitTesting(false)
    }
}
