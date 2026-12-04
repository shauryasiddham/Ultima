import SwiftUI
import DesignSystem

// Jarvis in the island: a living orb that breathes with your voice, your words as you speak,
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
        case .confirm: return 92
        case .answer:
            let lines = min(5, max(1, Int((Double(s.reply.count) / 68).rounded(.up))))
            return max(64, 28 + CGFloat(lines) * 19 + (s.done.isEmpty ? 0 : 40))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                JarvisOrb(voice: voice, phase: state.phase, colors: [appearance.startColor, appearance.endColor])
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(caption)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                        .textCase(.uppercase)
                    Text(mainText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(state.phase == .listening && state.transcript.isEmpty ? 0.45 : 0.95))
                        .lineLimit(state.phase == .answer ? 5 : 2)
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
        case .thinking: return "Thinking"
        case .answer: return state.transcript.isEmpty ? "Jarvis" : "“\(state.transcript.prefix(60))”"
        case .confirm: return "Should I?"
        }
    }

    private var mainText: String {
        switch state.phase {
        case .listening: return state.transcript.isEmpty ? "Go ahead, I'm listening…" : state.transcript
        case .thinking: return state.transcript
        case .answer, .confirm: return state.reply
        }
    }
}

/// A glowing orb: slow swirl while idle, swells with your voice, spins faster while thinking.
struct JarvisOrb: View {
    @ObservedObject var voice: VoiceLevel
    let phase: IslandModel.AssistantState.Phase
    let colors: [Color]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: phase == .answer || phase == .confirm)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let speed = phase == .thinking ? 2.4 : 0.8
            let swell = phase == .listening ? voice.level * 0.38 : (phase == .thinking ? 0.06 * sin(t * 5) : 0)
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: colors + [.cyan, colors.first ?? .blue], center: .center,
                                          angle: .degrees(t * 90 * speed)))
                    .blur(radius: 6)
                    .opacity(0.9)
                    .scaleEffect(1 + swell)
                Circle()
                    .fill(AngularGradient(colors: [.white.opacity(0.9), .cyan, colors.last ?? .purple, .white.opacity(0.9)],
                                          center: .center, angle: .degrees(-t * 120 * speed)))
                    .scaleEffect(0.62 + swell * 0.5)
                    .blur(radius: 2.5)
                Circle()
                    .fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: 9))
                    .scaleEffect(0.8 + swell)
                    .blendMode(.plusLighter)
            }
        }
        .compositingGroup()
        .shadow(color: (colors.first ?? .blue).opacity(0.7), radius: 10)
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
