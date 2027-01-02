import SwiftUI
import AppKit
import DesignSystem
import SystemKit
import AI

struct CommandBarView: View {
    @ObservedObject var engine: SearchEngine
    @ObservedObject var presenter: PanelPresenter
    let close: () -> Void

    @FocusState private var fieldFocused: Bool
    @State private var lastMouse: CGPoint = .zero
    @State private var contentHeight: CGFloat = 60
    @Namespace private var selectionSpace

    static let rowHeight: CGFloat = 46
    static let answerHeight: CGFloat = 64
    static let detailHeight: CGFloat = 132
    static let headerHeight: CGFloat = 26

    static func height(for item: SearchItem) -> CGFloat {
        switch item.style {
        case .standard: return rowHeight
        case .answer: return answerHeight
        case .detail: return detailHeight
        }
    }
    static let maxListHeight: CGFloat = 8 * rowHeight + 12

    var body: some View {
        Group {
            if presenter.island { islandBody } else { classicBody }
        }
        .id(presenter.look)
        .onChange(of: presenter.focusToken) {
            fieldFocused = true
            // A change of look rebuilds the box after this, and a new box starts without the cursor.
            DispatchQueue.main.async { fieldFocused = false; fieldFocused = true }
            lastMouse = NSEvent.mouseLocation   // ignore the cursor until it actually moves
        }
    }

    /// The search field, results and footer (the same in both styles).
    private func card(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            searchBar
            if engine.aiActive {
                divider
                AIAnswerView(ai: engine.services.ai)
                    .transition(.opacity)
                aiFooter
            } else if !engine.items.isEmpty {
                divider
                results
                    .transition(.opacity)
                footer
            }
        }
        .frame(width: width)
    }

    /// A hairline that picks up the island colours in the middle and fades out at both ends.
    private var divider: some View {
        let accent = presenter.accent
        return ZStack {
            Rectangle().fill(Palette.hairline)
            LinearGradient(colors: [.clear] + accent.map { $0.opacity(0.55) } + [.clear],
                           startPoint: .leading, endPoint: .trailing)
        }
        .frame(height: 1)
    }

    /// Classic: a floating glass card.
    private var classicBody: some View {
        let open = presenter.isVisible
        let accent = presenter.accent
        let shape = Box(Radius.panel + 4)
        return ZStack(alignment: .top) {
            // The panel itself, sized to the measured content so height changes glide instead of jumping.
            PanelBackdrop(shape: shape, colors: accent)
                .frame(width: CommandPanel.cardWidth, height: contentHeight)
            card(width: CommandPanel.cardWidth)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear.preference(key: CardHeightKey.self, value: g.size.height)
                })
                .frame(width: CommandPanel.cardWidth, height: contentHeight, alignment: .top)
                .lookGlow(0.7)
                .clipShape(shape)
                .blur(radius: open ? 0 : 8)   // only the content: blurring the glass would break its vibrancy
        }
        .environment(\.commandBarAccent, accent)
        .onPreferenceChange(CardHeightKey.self) { contentHeight = $0 }
        .animation(Motion.adaptive(.spring(duration: 0.34, bounce: 0.12)), value: contentHeight)
        .scaleEffect(open ? 1 : 0.94, anchor: .top)
        .offset(y: open ? 0 : -10)
        .opacity(open ? 1 : 0)
        .padding(.top, CommandPanel.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Island: a black island that grows out of the notch, reshapes itself as results come and go,
    /// and tucks back into the notch when it closes.
    private var islandBody: some View {
        let open = presenter.isVisible
        let notch = presenter.notch
        let width = open ? CommandPanel.cardWidth : notch.width
        let height = open ? contentHeight + notch.height : notch.height
        let shape = NotchCardShape(bottomRadius: open ? 30 : 10, shoulder: open ? 14 : 6)
        let accent = presenter.accent
        return ZStack(alignment: .top) {
            shape
                .fill(Color.black)
                .overlay {
                    if Look.current == .pixel { Dither((accent.first ?? .purple).opacity(0.3)).clipShape(shape) }
                    if Look.current == .terminal { Scanlines().clipShape(shape) }
                }
                .overlay {
                    // A thin line of the island's colours along the lower edge.
                    shape.stroke(LinearGradient(colors: accent, startPoint: .leading, endPoint: .trailing), lineWidth: 1.2)
                        .mask(LinearGradient(colors: [.clear, .clear, .white], startPoint: .top, endPoint: .bottom))
                        .opacity(open ? 0.85 : 0)
                }
                .frame(width: width, height: height)
                .shadow(color: .black.opacity(open ? 0.5 : 0), radius: 30, y: 16)
                .shadow(color: (accent.first ?? .purple).opacity(open ? 0.22 : 0), radius: 44, y: 12)
            // Inset from the curved shoulders and corners so nothing touches the edge.
            card(width: CommandPanel.cardWidth - 36)
                .background(GeometryReader { g in
                    Color.clear.preference(key: CardHeightKey.self, value: g.size.height)
                })
                .padding(.top, notch.height)
                .frame(width: width, height: height, alignment: .top)
                .clipShape(shape)
                .opacity(open ? 1 : 0)
                .blur(radius: open ? 0 : 10)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.commandBarAccent, accent)
        .onPreferenceChange(CardHeightKey.self) { contentHeight = $0 }
        .animation(Motion.adaptive(open ? .spring(duration: 0.5, bounce: 0.22) : .spring(duration: 0.34, bounce: 0)), value: open)
        .animation(Motion.adaptive(.spring(duration: 0.38, bounce: 0.14)), value: contentHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Search field

    private var searchBar: some View {
        HStack(spacing: Space.m) {
            let lit = presenter.island || !engine.query.isEmpty
            if Look.current == .terminal {
                HStack(spacing: 3) { Text(">").uiFont(19, .semibold).foregroundStyle(Color.neon); BlinkingCursor() }.frame(width: 24)
            } else {
            Glyph(lit ? "sparkle.magnifyingglass" : "magnifyingglass")
                .uiFont(19, .medium)
                .foregroundStyle(lit
                                 ? AnyShapeStyle(LinearGradient(colors: presenter.accent, startPoint: .topLeading, endPoint: .bottomTrailing))
                                 : AnyShapeStyle(Palette.textSecondary))
                .contentTransition(.symbolEffect(.replace))
                .animation(Motion.adaptive(Motion.snappy), value: lit)
                .frame(width: 24)
            }
            TextField(engine.placeholder, text: $engine.query)
                .textFieldStyle(.plain)
                .font(Typography.searchField)
                .tint(presenter.accent.first)
                .focused($fieldFocused)
                .onSubmit {}   // Return is handled by the panel's key monitor
        }
        .padding(.horizontal, Space.l + 4)
        .frame(height: 60)
    }

    // MARK: Results

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(engine.items.enumerated()), id: \.element.id) { index, item in
                        if let section = item.section, index == 0 || engine.items[index - 1].section != section {
                            SectionHeader(section).frame(height: Self.headerHeight, alignment: .bottom)
                        }
                        ResultRow(item: item,
                                  isSelected: index == engine.selectedIndex,
                                  confirmation: engine.confirming?.id == item.id ? engine.confirming : nil,
                                  selectionSpace: selectionSpace)
                            .frame(height: Self.height(for: item))
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                engine.select(index)
                                if engine.perform(.primary, at: index) { close() }
                            }
                            .onContinuousHover { phase in
                                guard case .active = phase else { return }
                                let now = NSEvent.mouseLocation
                                if now != lastMouse {
                                    lastMouse = now
                                    engine.select(index)
                                }
                            }
                    }
                }
                .padding(.vertical, Space.xs + 2)
                .padding(.horizontal, Space.s)
                .animation(Motion.adaptive(Motion.snappy), value: engine.selectedIndex)
                .animation(Motion.adaptive(.easeOut(duration: 0.16)), value: engine.items.map(\.id))
            }
            .frame(height: listHeight)
            .onChange(of: engine.selectedIndex) { _, newValue in
                guard engine.items.indices.contains(newValue) else { return }
                proxy.scrollTo(engine.items[newValue].id)
            }
        }
    }

    private var listHeight: CGFloat {
        var h: CGFloat = 12
        var lastSection: String?
        for item in engine.items {
            if let s = item.section, s != lastSection { h += Self.headerHeight }
            lastSection = item.section
            h += Self.height(for: item)
            if h > Self.maxListHeight { return Self.maxListHeight }
        }
        return h
    }

    // MARK: Footer

    private var aiFooter: some View {
        AIFooter(ai: engine.services.ai, actions: engine.aiActions)
    }

    private var footer: some View {
        HStack(spacing: Space.l) {
            if engine.query.trimmingCharacters(in: .whitespaces).isEmpty || engine.selectedItem?.id == "ai:ask" {
                HStack(spacing: Space.xs + 1) {
                    Glyph("sparkle.magnifyingglass")
                    Text("Ultima")
                }
                .font(Typography.caption)
                .foregroundStyle(Palette.textTertiary)
            } else {
                ShortcutHint("Ask AI", keys: ["⇥"])
            }
            Spacer()
            if let item = engine.selectedItem {
                ForEach(Array(item.actions.prefix(3).enumerated()), id: \.offset) { _, action in
                    ShortcutHint(action.title, keys: action.keys)
                }
            }
        }
        .padding(.horizontal, Space.l)
        .frame(height: 36)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

/// Behind the chosen row, in the current look.
struct SelectionSurface: View {
    let accent: [Color]
    let warning: Bool
    let dark: Bool

    var body: some View {
        let shape = Box(Radius.row), first = accent.first ?? Palette.accent
        if warning {
            shape.fill(Palette.warning.opacity(0.16))
        } else {
            switch Look.current {
            case .classic:
                shape.fill(LinearGradient(colors: accent.map { $0.opacity(dark ? 0.42 : 0.26) }, startPoint: .leading, endPoint: .trailing))
                    .overlay(shape.strokeBorder(.white.opacity(dark ? 0.12 : 0.35), lineWidth: 1))
            case .fancy:
                shape.fill(LinearGradient(colors: accent.map { $0.opacity(dark ? 0.72 : 0.4) }, startPoint: .leading, endPoint: .trailing))
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)))
                    .overlay(shape.strokeBorder(.white.opacity(0.4), lineWidth: 1))
                    .shadow(color: first.opacity(0.55), radius: 10, y: 3)
            case .pixel:
                shape.fill(first.opacity(0.55)).overlay(shape.strokeBorder(.white.opacity(0.85), lineWidth: 2))
            case .terminal:
                shape.fill(Color.neon.opacity(0.17)).overlay(alignment: .leading) { Rectangle().fill(Color.neon).frame(width: 3) }
            case .minimal:
                shape.fill(Palette.selection)
            }
        }
    }
}

struct ResultRow: View {
    let item: SearchItem
    let isSelected: Bool
    let confirmation: SearchEngine.Confirmation?
    let selectionSpace: Namespace.ID
    /// The command bar's island colours: the selection glows in them.
    @Environment(\.commandBarAccent) private var accent
    @Environment(\.colorScheme) private var scheme

    private var isConfirming: Bool { confirmation != nil }

    var body: some View {
        HStack(alignment: item.style == .detail ? .top : .center, spacing: Space.m) {
            icon
                .padding(.top, item.style == .detail ? Space.s + 2 : 0)
            VStack(alignment: .leading, spacing: item.style == .detail ? 4 : 1) {
                title
                    .lineLimit(1)
                    .truncationMode(.tail)
                if item.style == .detail, let detail = item.detail {
                    Text(detail)
                        .font(Typography.rowSubtitle)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let subtitle = confirmation.map({ "Press \($0.keys) again to confirm · Esc to cancel" }) ?? item.subtitle {
                    Text(subtitle)
                        .font(Typography.rowSubtitle)
                        .foregroundStyle(isConfirming ? Palette.warning : Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.vertical, item.style == .detail ? Space.s + 2 : 0)
            Spacer(minLength: Space.s)
            Text(item.kind)
                .font(Typography.caption)
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(.horizontal, Space.m)
        .frame(maxHeight: .infinity)
        .background {
            if isSelected {
                SelectionSurface(accent: accent ?? [], warning: isConfirming, dark: scheme == .dark)
                    .matchedGeometryEffect(id: "selection", in: selectionSpace)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        let size: CGFloat = item.style == .answer ? 34 : 28
        switch item.icon {
        case .path(let path):
            Image(nsImage: IconCache.shared.icon(forPath: path))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        case .symbol(let name, let tint):
            SymbolTile(name, tint: tint, size: size - 2)
                .frame(width: size, height: size)
        }
    }

    private var title: Text {
        if item.style == .answer {
            return Text(item.title).font(Typography.answer)
        }
        guard !item.titleMatches.isEmpty else {
            return Text(item.title).font(Typography.rowTitle)
        }
        // Matched characters are drawn semibold so you can see why a result matched.
        let matched = Set(item.titleMatches)
        var text = Text("")
        var run = ""
        var runIsMatch = false
        func flush() {
            guard !run.isEmpty else { return }
            text = text + (runIsMatch ? (Look.current == .pixel ? Text(run).foregroundColor(isSelected ? .yellow : .neon) : Text(run).fontWeight(.semibold)) : Text(run))
            run = ""
        }
        for (i, ch) in item.title.enumerated() {
            let isMatch = matched.contains(i)
            if isMatch != runIsMatch { flush(); runIsMatch = isMatch }
            run.append(ch)
        }
        flush()
        return text.font(Typography.rowTitle)
    }
}

/// The answer to Tab / an AI command, streamed in place of the results.
struct AIAnswerView: View {
    @ObservedObject var ai: AIService

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                SymbolTile("sparkles", tint: .purple, size: 22)
                Text(ai.task?.title ?? "Answer")
                    .font(Typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                if ai.isBusy { ProgressView().controlSize(.small) }
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    Text(attributed)
                        .uiFont(14)
                        .foregroundStyle(isError ? Palette.warning : Palette.textPrimary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("end")
                }
                .frame(minHeight: 60, maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: ai.text) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
    }

    private var isError: Bool {
        if case .failed = ai.phase { return true }
        return false
    }

    private var attributed: AttributedString {
        switch ai.phase {
        case .failed(let message): return AttributedString(message)
        case .thinking: return AttributedString("Thinking…")
        default:
            return (try? AttributedString(markdown: ai.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(ai.text)
        }
    }
}

struct AIFooter: View {
    @ObservedObject var ai: AIService
    let actions: [SearchItem.Action]

    var body: some View {
        HStack(spacing: Space.l) {
            Text(ai.usedProvider.map { "\($0.shortName)" + ($0 == .apple ? " · on this Mac" : "") } ?? "")
                .font(Typography.caption)
                .foregroundStyle(Palette.textTertiary)
            Spacer()
            if ai.phase == .done {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, a in ShortcutHint(a.title, keys: a.keys) }
            } else if ai.isBusy {
                ShortcutHint(actions[2].title, keys: actions[2].keys)
            }
            ShortcutHint("Back", keys: ["esc"])
        }
        .padding(.horizontal, Space.l)
        .frame(height: 36)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}
