import AppKit
import SwiftUI
import UltimaCore
import SystemKit
import DesignSystem

/// Turns what you type into ranked rows. In-memory sources (apps, settings, commands, answers)
/// are computed synchronously on every keystroke (well under a millisecond for a few hundred
/// items); Spotlight file results stream in a moment later and merge in without moving your selection.
public final class SearchEngine: ObservableObject {
    @Published public var query: String = "" { didSet { if query != oldValue { queryChanged() } } }
    @Published public private(set) var items: [SearchItem] = []
    @Published public var selectedIndex: Int = 0
    @Published public private(set) var confirmingID: String?

    public let usage: UsageStore
    public let apps = AppIndex()
    private let files = FileSearch()
    private let openSettings: () -> Void

    private struct Entry {
        let candidate: RankCandidate
        let make: () -> SearchItem
    }
    private var entries: [String: Entry] = [:]
    private var candidates: [RankCandidate] = []
    private var fileItems: [SearchItem] = []

    public init(usage: UsageStore, openSettings: @escaping () -> Void) {
        self.usage = usage
        self.openSettings = openSettings
        apps.onChange = { [weak self] in self?.rebuildEntries() }
        rebuildEntries()
    }

    // MARK: - Lifecycle

    public func prepareForShow() {
        apps.refreshIfStale()
        confirmingID = nil
        if query.isEmpty { queryChanged() } else { query = "" }
    }

    public var selectedItem: SearchItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    public func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        confirmingID = nil
        selectedIndex = max(0, min(items.count - 1, selectedIndex + delta))
    }

    public func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        if index != selectedIndex { confirmingID = nil }
        selectedIndex = index
    }

    /// Runs the selected row's action for the given modifier. Returns true if the bar should close.
    @discardableResult
    public func perform(_ trigger: SearchItem.Action.Trigger, at index: Int? = nil) -> Bool {
        let i = index ?? selectedIndex
        guard items.indices.contains(i) else { return false }
        let item = items[i]
        guard let action = item.action(for: trigger) ?? (trigger == .primary ? item.actions.first : nil) else { return false }

        if item.needsConfirmation && trigger == .primary && confirmingID != item.id {
            selectedIndex = i
            withAnimation(Motion.snappy) { confirmingID = item.id }
            return false
        }
        confirmingID = nil
        if item.learns {
            let q = query
            usage.update { $0.recordOpen(id: item.id, query: q) }
        }
        action.perform()
        return !action.keepsOpen
    }

    // MARK: - Alias support (used by Settings)

    public struct Target: Identifiable, Hashable {
        public let id: String
        public let title: String
    }

    public var aliasTargets: [Target] {
        entries.values
            .map { Target(id: $0.candidate.id, title: $0.candidate.title.original) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func title(forID id: String) -> String? {
        entries[id]?.candidate.title.original
    }

    // MARK: - Index

    private func rebuildEntries() {
        var map: [String: Entry] = [:]

        for app in apps.apps {
            let id = app.id
            map[id] = Entry(candidate: RankCandidate(id: id, title: app.name, keywords: AppIndex.keywords(for: app), kindBoost: 0.06)) {
                Self.appItem(app)
            }
        }
        for pane in StaticCatalog.panes {
            let id = "pane:" + pane.target
            map[id] = Entry(candidate: RankCandidate(id: id, title: pane.title, keywords: pane.keywords + ["settings"], kindBoost: 0)) {
                SearchItem(id: id, title: pane.title, subtitle: "System Settings", icon: .symbol(pane.symbol, pane.tint),
                           kind: "Settings", actions: [.init("Open") { NSWorkspace.shared.open(StaticCatalog.url(for: pane)) }])
            }
        }
        for cmd in StaticCatalog.commands(openSettings: openSettings) {
            map[cmd.id] = Entry(candidate: RankCandidate(id: cmd.id, title: cmd.title, keywords: cmd.keywords, kindBoost: 0.02)) {
                var item = SearchItem(id: cmd.id, title: cmd.title, subtitle: cmd.subtitle.isEmpty ? nil : cmd.subtitle,
                                      icon: .symbol(cmd.symbol, cmd.tint), kind: "Command", actions: [.init("Run", perform: cmd.perform)])
                item.needsConfirmation = cmd.dangerous
                return item
            }
        }
        entries = map
        candidates = map.values.map(\.candidate)
        queryChanged()
    }

    static func appItem(_ app: AppIndex.App) -> SearchItem {
        let running = app.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        var actions: [SearchItem.Action] = [
            .init("Open") {
                NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
            },
            .init("Show in Finder", .command) { NSWorkspace.shared.activateFileViewerSelecting([app.url]) },
        ]
        if let running {
            // Polite quit: the app gets to ask about unsaved documents.
            actions.append(.init("Quit", .option) { running.terminate() })
        }
        return SearchItem(id: app.id, title: app.name, subtitle: running != nil ? "Running" : nil,
                          icon: .path(app.url.path), kind: "Application", actions: actions)
    }

    // MARK: - Query

    private func queryChanged() {
        confirmingID = nil
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            showSuggestions()
            return
        }

        let ranked = Ranker.rank(query: q, candidates: candidates, usage: usage.data, limit: 30)
        let answers = InstantAnswers.items(for: q)
        let web = webItem(q)
        fileItems = []
        publish(answers: answers, ranked: materialize(ranked), web: web)

        files.search(q) { [weak self] hits in
            guard let self, self.query.trimmingCharacters(in: .whitespaces) == q else { return }
            self.fileItems = self.makeFileItems(hits, query: q, usage: self.usage.data)
            self.publish(answers: answers, ranked: self.materialize(ranked), web: web)
        }
    }

    private func materialize(_ ranked: [RankedResult]) -> [SearchItem] {
        ranked.compactMap { r in
            guard var item = entries[r.id]?.make() else { return nil }
            item.titleMatches = r.titleMatches
            item.score = r.score
            return item
        }
    }

    private func publish(answers: [SearchItem], ranked: [SearchItem], web: SearchItem) {
        let previousID = selectedItem?.id
        let keepSelection = selectedIndex > 0
        var merged = (ranked + fileItems).sorted { $0.score > $1.score }
        if merged.count > 40 { merged.removeLast(merged.count - 40) }
        let all = answers + merged + [web]
        items = all
        if keepSelection, let previousID, let i = all.firstIndex(where: { $0.id == previousID }) {
            selectedIndex = i
        } else {
            selectedIndex = 0
        }
    }

    private func makeFileItems(_ hits: [FileSearch.Hit], query: String, usage: UsageData) -> [SearchItem] {
        let prepared = PreparedText(query)
        return hits.enumerated().map { i, hit in
            let id = "file:" + hit.url.path
            let m = FuzzyMatcher.match(prepared, in: PreparedText(hit.name))
            let recency = 0.05 * (1 - Double(i) / Double(max(hits.count, 1)))
            let score = (m?.score ?? 0.4) * 0.9 - 0.05 + recency
                + Ranker.Weight.frecency * usage.frecency(for: id)
                + Ranker.Weight.affinity * usage.affinity(for: id, query: query)
            var item = SearchItem(id: id, title: hit.name, subtitle: Self.displayPath(hit.url.deletingLastPathComponent()),
                                  icon: .path(hit.url.path), kind: hit.isFolder ? "Folder" : "Document",
                                  actions: SearchItem.fileActions(hit.url))
            item.titleMatches = m?.matchedIndices ?? []
            item.score = score
            return item
        }
    }

    private func showSuggestions() {
        let now = Date()
        let data = usage.data
        let top = data.records.keys
            .compactMap { id -> (String, Double)? in
                entries[id] == nil ? nil : (id, data.frecency(for: id, now: now))
            }
            .sorted { $0.1 > $1.1 }
            .prefix(5)
        let suggestions: [SearchItem] = top.compactMap { id, _ in
            guard var item = entries[id]?.make() else { return nil }
            item.section = "Suggestions"
            return item
        }
        items = suggestions
        selectedIndex = 0

        files.recents { [weak self] hits in
            guard let self, self.query.isEmpty else { return }
            let recent = hits.map { hit -> SearchItem in
                var item = SearchItem(id: "file:" + hit.url.path, title: hit.name,
                                      subtitle: Self.displayPath(hit.url.deletingLastPathComponent()),
                                      icon: .path(hit.url.path), kind: "Document", actions: SearchItem.fileActions(hit.url))
                item.section = "Recent Files"
                return item
            }
            self.items = suggestions + recent
        }
    }

    private func webItem(_ q: String) -> SearchItem {
        var item = SearchItem(id: "web:google", title: "Search the web for “\(q)”", subtitle: "Google",
                              icon: .symbol("globe", .blue), kind: "Web",
                              actions: [.init("Search") {
                                  var c = URLComponents(string: "https://www.google.com/search")!
                                  c.queryItems = [URLQueryItem(name: "q", value: q)]
                                  if let url = c.url { NSWorkspace.shared.open(url) }
                              }])
        item.learns = false
        return item
    }

    static func displayPath(_ url: URL) -> String {
        let home = NSHomeDirectory()
        let p = url.path
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }
}

/// Calculator and unit-conversion rows that appear above everything else.
enum InstantAnswers {
    static func items(for q: String) -> [SearchItem] {
        if let v = Calculator.evaluate(q) {
            let pretty = NumberDisplay.pretty(v)
            let plain = NumberDisplay.plain(v)
            var item = SearchItem(id: "answer:calc", title: pretty, subtitle: q, icon: .symbol("equal", Palette.accent),
                                  kind: "Calculator", style: .answer,
                                  actions: [.init("Copy Answer") { SystemActions.copyToClipboard(plain) }])
            item.learns = false
            item.score = 100
            return [item]
        }
        if let r = UnitConverter.convert(q) {
            let text = "\(NumberDisplay.pretty(r.value)) \(r.toSymbol)"
            var item = SearchItem(id: "answer:unit", title: text, subtitle: "\(NumberDisplay.pretty(r.fromValue)) \(r.fromSymbol)",
                                  icon: .symbol("arrow.left.arrow.right", Palette.accent), kind: "Conversion", style: .answer,
                                  actions: [.init("Copy Answer") { SystemActions.copyToClipboard(NumberDisplay.plain(r.value)) },
                                            .init("Copy with Unit", .command) { SystemActions.copyToClipboard(text) }])
            item.learns = false
            item.score = 100
            return [item]
        }
        return []
    }
}
