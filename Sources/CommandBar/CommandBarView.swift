import SwiftUI
import AppKit
import DesignSystem
import SystemKit

struct CommandBarView: View {
    @ObservedObject var engine: SearchEngine
    @ObservedObject var presenter: PanelPresenter
    let close: () -> Void

    @FocusState private var fieldFocused: Bool
    @State private var lastMouse: CGPoint = .zero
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
        VStack(spacing: 0) {
            searchBar
            if !engine.items.isEmpty {
                Rectangle().fill(Palette.hairline).frame(height: 1)
                results
                footer
            }
        }
        .frame(width: CommandPanel.cardWidth)
        .panelSurface()
        .scaleEffect(presenter.isVisible ? 1 : 0.965, anchor: .top)
        .opacity(presenter.isVisible ? 1 : 0)
        .padding(.top, CommandPanel.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: presenter.focusToken) {
            fieldFocused = true
            lastMouse = NSEvent.mouseLocation   // ignore the cursor until it actually moves
        }
    }

    // MARK: Search field

    private var searchBar: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Palette.textSecondary)
            TextField(engine.placeholder, text: $engine.query)
                .textFieldStyle(.plain)
                .font(Typography.searchField)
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

    private var footer: some View {
        HStack(spacing: Space.l) {
            HStack(spacing: Space.xs + 1) {
                Image(systemName: "sparkle.magnifyingglass")
                Text("Ultima")
            }
            .font(Typography.caption)
            .foregroundStyle(Palette.textTertiary)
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

struct ResultRow: View {
    let item: SearchItem
    let isSelected: Bool
    let confirmation: SearchEngine.Confirmation?
    let selectionSpace: Namespace.ID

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
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .fill(isConfirming ? Palette.warning.opacity(0.16) : Palette.selection)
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
            text = text + (runIsMatch ? Text(run).fontWeight(.semibold) : Text(run))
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
