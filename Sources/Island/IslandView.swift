import AppKit
import SwiftUI
import UltimaCore
import DesignSystem
import AI

/// Black shape that grows out of the notch: flat top, soft outward flares, rounded bottom.
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var flare: CGFloat = 7

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let f = min(flare, rect.width / 4)
        let r = min(bottomRadius, (rect.width - 2 * f) / 2, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.minY + f), control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f + r, y: rect.maxY), control: CGPoint(x: rect.minX + f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.maxY - r), control: CGPoint(x: rect.maxX - f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.minY + f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    let geometry: NotchGeometry
    let control: (NowPlayingSource.Command, IslandModel.NowPlaying.Player) -> Void

    static let expandedWidth: CGFloat = 440
    static let wing: CGFloat = 48

    /// The island's current size; also used by the controller for hover hit-testing.
    static func size(for model: IslandModel, geometry g: NotchGeometry) -> CGSize {
        let base = max(g.width, g.hasNotch ? 0 : 150)
        if model.expanded {
            return CGSize(width: max(expandedWidth, g.width + 160), height: g.height + expandedContentHeight(model) + 14)
        }
        if model.toast != nil {
            return CGSize(width: max(base + 2 * 110, 360), height: g.height + 50)
        }
        if model.compact != .none {
            return CGSize(width: base + 2 * wing + (model.compact == .timer || model.compact == .event ? 18 : 0), height: g.height)
        }
        return CGSize(width: g.width, height: g.height)
    }

    static func expandedContentHeight(_ m: IslandModel) -> CGFloat {
        var h: CGFloat = 0
        if m.toast != nil { h += 52 }
        if m.answer != nil { h += 170 }
        if m.nowPlaying != nil { h += 78 }
        h += CGFloat(m.timers.count) * 40
        h += CGFloat(m.activities.count) * 44
        if m.nextEvent != nil { h += 46 }
        if h == 0 { h = 58 }   // clock and date
        return min(h, 380)
    }

    private var size: CGSize { Self.size(for: model, geometry: geometry) }
    private var visible: Bool { geometry.hasNotch || model.hasAnything || model.expanded }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                IslandShape(bottomRadius: model.expanded ? 24 : (model.toast != nil ? 18 : 10))
                    .fill(Color.black)
                    .shadow(color: .black.opacity(model.expanded ? 0.35 : 0), radius: 18, y: 8)
                if model.expanded {
                    expandedContent
                        .padding(.top, geometry.height + 4)
                        .padding(.horizontal, 18)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                } else if let toast = model.toast {
                    toastRow(toast)
                        .padding(.top, geometry.height + 2)
                        .padding(.horizontal, 20)
                        .transition(.opacity)
                } else {
                    compactContent
                        .frame(height: geometry.height)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .opacity(visible ? 1 : 0)
            .environment(\.colorScheme, .dark)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.adaptive(Motion.island), value: size)
    }

    // MARK: Compact

    @ViewBuilder private var compactContent: some View {
        let side = Self.wing - 14
        HStack(spacing: 0) {
            Group {
                switch model.compact {
                case .music:
                    artwork(model.nowPlaying?.artwork, size: 22, radius: 5)
                case .timer:
                    Image(systemName: "timer").foregroundStyle(.orange)
                case .answer:
                    Image(systemName: "sparkles").foregroundStyle(Palette.accent)
                case .activity:
                    Image(systemName: model.activities.first?.symbol ?? "gearshape.2.fill").foregroundStyle(.blue)
                case .event:
                    Image(systemName: "calendar").foregroundStyle(.red)
                case .none:
                    EmptyView()
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .frame(width: side, alignment: .leading)
            Spacer(minLength: geometry.width)
            Group {
                switch model.compact {
                case .music:
                    Waveform(playing: model.nowPlaying?.isPlaying ?? false)
                case .timer:
                    if let t = model.timers.min(by: { $0.ends < $1.ends }) {
                        Text(DurationText.clock(t.ends.timeIntervalSince(model.now)))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                case .answer:
                    if model.answer?.isBusy == true { ProgressView().controlSize(.mini).tint(.white) }
                    else { Image(systemName: "checkmark").foregroundStyle(.green) }
                case .activity:
                    if let p = model.activities.first?.progress { ProgressRing(progress: p) }
                    else { ProgressView().controlSize(.mini).tint(.white) }
                case .event:
                    if let e = model.nextEvent {
                        Text(e.start <= model.now ? "now" : "in \(max(1, Int(e.start.timeIntervalSince(model.now) / 60)))m")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.red)
                    }
                case .none:
                    EmptyView()
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(width: side + (model.compact == .timer || model.compact == .event ? 18 : 0), alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .foregroundStyle(.white)
    }

    // MARK: Toast

    private func toastRow(_ t: IslandModel.Toast) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: t.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(t.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let s = t.subtitle {
                    Text(s).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let title = t.actionTitle, let action = t.action {
                Button(title) { action(); model.dismissToast() }
                    .buttonStyle(IslandButtonStyle())
            }
        }
        .foregroundStyle(.white)
        .frame(height: 44)
    }

    // MARK: Expanded

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let t = model.toast { toastRow(t) }
            if let answer = model.answer { AnswerCard(service: answer) { model.dismissAnswer() } }
            if let np = model.nowPlaying { nowPlayingCard(np) }
            ForEach(model.timers) { timer in
                HStack {
                    Image(systemName: "timer").foregroundStyle(.orange)
                    Text(timer.label).font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text(DurationText.clock(timer.ends.timeIntervalSince(model.now)))
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                    Button { model.cancelTimer(timer.id) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5))
                }
                .frame(height: 30)
            }
            ForEach(model.activities) { a in
                HStack(spacing: Space.m) {
                    Image(systemName: a.symbol).foregroundStyle(.blue).font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(a.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Spacer()
                            if let d = a.detail { Text(d).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.55)) }
                        }
                        if let p = a.progress {
                            ProgressView(value: p).tint(.blue)
                        } else {
                            ProgressView().progressViewStyle(.linear).tint(.blue)
                        }
                    }
                }
                .frame(height: 34)
            }
            if let e = model.nextEvent { eventRow(e) }
            if model.answer == nil && model.nowPlaying == nil && model.timers.isEmpty && model.activities.isEmpty
                && model.nextEvent == nil && model.toast == nil {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.now, format: .dateTime.hour().minute())
                        .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    Text(model.now, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                }
                .frame(height: 44)
            }
        }
        .foregroundStyle(.white)
    }

    private func nowPlayingCard(_ np: IslandModel.NowPlaying) -> some View {
        HStack(spacing: Space.m) {
            artwork(np.artwork, size: 56, radius: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(np.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(np.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Text(np.player.rawValue).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.35))
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                controlButton("backward.fill") { control(.previous, np.player) }
                controlButton(np.isPlaying ? "pause.fill" : "play.fill", size: 22) { control(.playpause, np.player) }
                controlButton("forward.fill") { control(.next, np.player) }
            }
        }
        .frame(height: 66)
    }

    private func controlButton(_ symbol: String, size: CGFloat = 16, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
    }

    private func eventRow(_ e: IslandModel.Event) -> some View {
        HStack(spacing: Space.m) {
            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: e.color ?? .systemRed)).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(eventTime(e)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer()
        }
        .frame(height: 36)
    }

    private func eventTime(_ e: IslandModel.Event) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        let range = "\(f.string(from: e.start)) – \(f.string(from: e.end))"
        if e.start <= model.now { return "Now · until \(f.string(from: e.end))" }
        let mins = Int(e.start.timeIntervalSince(model.now) / 60)
        let soon = mins < 60 ? "In \(max(1, mins)) min · " : ""
        return soon + range + (e.location.map { " · \($0)" } ?? "")
    }

    @ViewBuilder private func artwork(_ image: NSImage?, size: CGFloat, radius: CGFloat) -> some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color.pink, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
                .frame(width: size, height: size)
        }
    }
}

/// AI answer handed off from the command bar.
struct AnswerCard: View {
    @ObservedObject var service: AIService
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(Palette.accent)
                Text(service.task?.title ?? "Answer").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                if service.isBusy { ProgressView().controlSize(.mini).tint(.white) }
                Button("Copy") {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(service.text, forType: .string)
                }
                .buttonStyle(IslandButtonStyle())
                .disabled(service.text.isEmpty)
                Button { service.cancel(); dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5))
            }
            ScrollView {
                Text(answerText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 128)
        }
    }

    private var answerText: AttributedString {
        if case .failed(let m) = service.phase { return AttributedString(m) }
        let text = service.text.isEmpty ? "Thinking…" : service.text
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

struct Waveform: View {
    let playing: Bool
    @State private var phase = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(LinearGradient(colors: [.pink, .orange], startPoint: .bottom, endPoint: .top))
                    .frame(width: 3, height: playing ? (phase ? [10, 16, 7, 13][i] : [14, 6, 15, 8][i]) : 3)
            }
        }
        .frame(height: 16)
        .onAppear { if playing { animate() } }
        .onChange(of: playing) { _, p in if p { animate() } }
    }

    private func animate() {
        withAnimation(.easeInOut(duration: 0.42).repeatForever(autoreverses: true)) { phase.toggle() }
    }
}

struct ProgressRing: View {
    let progress: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
            Circle().trim(from: 0, to: progress).stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}

struct IslandButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.25 : 0.15)))
            .foregroundStyle(.white)
    }
}

struct IslandPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}
