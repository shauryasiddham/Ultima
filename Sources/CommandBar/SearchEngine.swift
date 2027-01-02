import AppKit
import SwiftUI
import UltimaCore
import SystemKit
import DesignSystem
import Clipboard
import AI

/// Ways the command bar hands things to the Dynamic Island (wired up by the app).
public struct IslandHooks {
    public var startTimer: (TimeInterval, String) -> Void = { _, _ in }
    public var showAnswer: (AIService) -> Void = { _ in }
    public var beginActivity: (String) -> UUID = { _ in UUID() }
    public var endActivity: (UUID) -> Void = { _ in }
    /// A short confirmation on the island after a command that otherwise does its work silently.
    public var notify: (_ symbol: String, _ tint: Color, _ title: String, _ subtitle: String?) -> Void = { _, _, _, _ in }
    public init() {}
}

/// A command the app adds to the command bar (Ultima's own actions: Settings, Quit, cleaning mode…).
public struct AppCommand {
    public var id: String
    public var title: String
    public var subtitle: String
    public var symbol: String
    public var tint: Color
    public var keywords: [String]
    public var perform: () -> Void

    public init(id: String, title: String, subtitle: String, symbol: String, tint: Color, keywords: [String], perform: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.keywords = keywords
        self.perform = perform
    }
}

/// Everything the command bar reads from or acts on, created once by the app.
public struct CommandBarServices {
    public let usage: UsageStore
    public let clipboard: ClipboardMonitor
    public let snippets: ListStore<Snippet>
    public let commands: ListStore<CustomCommand>
    public let ai: AIService
    public let island: IslandHooks
    public let openSettings: () -> Void
    public var appCommands: [AppCommand] = []
    /// Tab hands typed requests to Jarvis when it's on (returns false to fall back to the in-bar AI).
    public var askAssistant: ((String) -> Bool)?

    public init(usage: UsageStore, clipboard: ClipboardMonitor, snippets: ListStore<Snippet>,
                commands: ListStore<CustomCommand>, ai: AIService, island: IslandHooks, openSettings: @escaping () -> Void) {
        self.usage = usage
        self.clipboard = clipboard
        self.snippets = snippets
        self.commands = commands
        self.ai = ai
        self.island = island
        self.openSettings = openSettings
    }
}

/// Turns what you type into ranked rows. In-memory sources (apps, settings, commands, snippets,
/// bookmarks, contacts, answers) are ranked synchronously on every keystroke (well under a millisecond
/// for a few thousand items); Spotlight file results stream in a moment later and merge in without
/// moving your selection. Typing a mode word ("clip ", "win ", "ps ", "port ", "define ", "@")
/// switches to a focused list.
public final class SearchEngine: ObservableObject {
    public struct Confirmation: Equatable {
        public let id: String
        public let trigger: SearchItem.Action.Trigger
        public let keys: String
    }

    @Published public var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            if aiActive { leaveAI(cancel: true) }
            queryChanged()
        }
    }
    @Published public private(set) var items: [SearchItem] = []
    @Published public var selectedIndex: Int = 0
    @Published public private(set) var confirming: Confirmation?
    /// True while an AI answer is showing in place of the results.
    @Published public private(set) var aiActive = false

    public private(set) var services: CommandBarServices
    /// New names for Ultima's own commands (the assistant was renamed).
    public func setAppCommands(_ c: [AppCommand]) { services.appCommands = c; rebuildEntries() }
    public var usage: UsageStore { services.usage }
    public let apps = AppIndex()
    private let files = FileSearch()
    private let extras = PeopleAndBookmarks()
    private let modeQueue = DispatchQueue(label: "ultima.modes", qos: .userInitiated)

    private struct Entry {
        let candidate: RankCandidate
        let make: () -> SearchItem
    }
    private var entries: [String: Entry] = [:]
    private var candidates: [RankCandidate] = []
    private var fileItems: [SearchItem] = []

    public init(services: CommandBarServices) {
        self.services = services
        apps.onChange = { [weak self] in self?.rebuildEntries() }
        extras.onChange = { [weak self] in self?.rebuildEntries() }
        services.snippets.onChange = { [weak self] in self?.rebuildEntries() }
        services.commands.onChange = { [weak self] in self?.rebuildEntries() }
        rebuildEntries()
    }

    // MARK: - Lifecycle

    public func prepareForShow() {
        apps.refreshIfStale()
        extras.refreshIfStale()
        confirming = nil
        if aiActive { leaveAI(cancel: false) }
        if query.isEmpty { queryChanged() } else { query = "" }
    }

    // MARK: - AI

    /// Tab: ask the AI whatever is typed.
    public func askAI() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        run(.ask(q))
    }

    /// Tab: Jarvis does what's typed (it can act, not just answer). True if Jarvis took it.
    public func askAssistant() -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !aiActive, let ask = services.askAssistant else { return false }
        return ask(q)
    }

    public func run(_ task: AITask) {
        confirming = nil
        services.ai.run(task)
        withAnimation(Motion.snappy) { aiActive = true }
    }

    /// Esc / typing: back to the results.
    public func leaveAI(cancel: Bool) {
        if cancel { services.ai.cancel() }
        withAnimation(Motion.snappy) { aiActive = false }
    }

    /// Called when the bar closes. An answer that's still coming (or that you haven't used yet)
    /// moves to the island instead of disappearing.
    public func didHide() {
        guard aiActive else { return }
        if services.ai.isBusy || services.ai.phase == .done { services.island.showAnswer(services.ai) }
        aiActive = false
    }

    /// The three things you can do with an answer.
    public var aiActions: [SearchItem.Action] {
        let ai = services.ai
        let text = ai.text
        let replace = ai.task?.producesReplacement ?? false
        return [
            .init(replace ? "Paste" : "Copy") { replace ? Paster.paste(text) : Paster.setPlainText(text) },
            .init(replace ? "Copy" : "Paste", .command) { replace ? Paster.setPlainText(text) : Paster.paste(text) },
            .init("Send to Island", .option) { [weak self] in
                guard let self else { return }
                self.services.island.showAnswer(ai)
                self.aiActive = false
            },
        ]
    }

    /// Runs one of the answer actions. Returns true if the bar should close.
    public func performAI(_ trigger: SearchItem.Action.Trigger) -> Bool {
        let ai = services.ai
        guard ai.phase == .done || (trigger == .option && ai.isBusy),
              let action = aiActions.first(where: { $0.trigger == trigger }) else { return false }
        action.perform()
        if trigger != .option { aiActive = false }
        return true
    }

    private func clipboardTask(_ make: @escaping (String) -> AITask) -> () -> Void {
        { [weak self] in
            let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let self else { return }
            if text.isEmpty {
                self.setModeItems([], empty: "Copy some text first, then run this again.")
                return
            }
            self.run(make(text))
        }
    }

    public var selectedItem: SearchItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    public func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        confirming = nil
        selectedIndex = max(0, min(items.count - 1, selectedIndex + delta))
    }

    public func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        if index != selectedIndex { confirming = nil }
        selectedIndex = index
    }

    /// Runs the selected row's action for the given modifier. Returns true if the bar should close.
    @discardableResult
    public func perform(_ trigger: SearchItem.Action.Trigger, at index: Int? = nil) -> Bool {
        let i = index ?? selectedIndex
        guard items.indices.contains(i) else { return false }
        let item = items[i]
        guard let action = item.action(for: trigger) ?? (trigger == .primary ? item.actions.first : nil) else { return false }

        let needsConfirm = action.confirm || (item.needsConfirmation && trigger == .primary)
        let pending = Confirmation(id: item.id, trigger: trigger, keys: action.keys.joined())
        if needsConfirm && confirming != pending {
            selectedIndex = i
            withAnimation(Motion.snappy) { confirming = pending }
            return false
        }
        confirming = nil
        if item.learns {
            let q = query
            usage.update { $0.recordOpen(id: item.id, query: q) }
        }
        action.perform()
        return !action.keepsOpen
    }

    public func cancelConfirmation() {
        withAnimation(Motion.snappy) { confirming = nil }
    }

    /// Placeholder for the search field, depending on the current mode.
    public var placeholder: String {
        switch QueryMode.parse(query) {
        case .all: return "Search apps, files, settings, commands…"
        case .clipboard: return "Search clipboard history…"
        case .windows: return "Search open windows…"
        case .processes: return "Search running processes…"
        case .ports: return "Filter by port or process…"
        case .define: return "Type a word…"
        case .contacts: return "Search contacts…"
        case .snippets: return "Search snippets…"
        }
    }

    /// Switches into a mode, e.g. "clip ".
    public func enter(_ prefix: String) {
        query = prefix
    }

    // MARK: - Settings support

    public struct Target: Identifiable, Hashable {
        public let id: String
        public let title: String
    }

    public var aliasTargets: [Target] {
        entries.values
            .filter { !$0.candidate.id.hasPrefix("bm:") && !$0.candidate.id.hasPrefix("person:") }
            .map { Target(id: $0.candidate.id, title: $0.candidate.title.original) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func title(forID id: String) -> String? {
        entries[id]?.candidate.title.original
    }

    public func contactsAccessChanged() {
        extras.forceRefresh()
    }

    // MARK: - Index

    private func rebuildEntries() {
        var map: [String: Entry] = [:]
        func add(_ id: String, _ title: String, _ keywords: [String] = [], boost: Double, make: @escaping () -> SearchItem) {
            map[id] = Entry(candidate: RankCandidate(id: id, title: title, keywords: keywords, kindBoost: boost), make: make)
        }

        for app in apps.apps {
            add(app.id, app.name, AppIndex.keywords(for: app), boost: 0.06) { Self.appItem(app) }
        }
        for pane in StaticCatalog.panes {
            let id = "pane:" + pane.target
            add(id, pane.title, pane.keywords + ["settings"], boost: 0) {
                SearchItem(id: id, title: pane.title, subtitle: "System Settings", icon: .symbol(pane.symbol, pane.tint),
                           kind: "Settings", actions: [.init("Open") { NSWorkspace.shared.open(StaticCatalog.url(for: pane)) }])
            }
        }
        for cmd in StaticCatalog.commands(openSettings: services.openSettings, notify: services.island.notify) {
            add(cmd.id, cmd.title, cmd.keywords, boost: 0.02) {
                var item = SearchItem(id: cmd.id, title: cmd.title, subtitle: cmd.subtitle.isEmpty ? nil : cmd.subtitle,
                                      icon: .symbol(cmd.symbol, cmd.tint), kind: "Command", actions: [.init("Run", perform: cmd.perform)])
                item.needsConfirmation = cmd.dangerous
                return item
            }
        }
        for cmd in services.appCommands {
            let id = "app:" + cmd.id
            add(id, cmd.title, cmd.keywords, boost: 0.02) {
                SearchItem(id: id, title: cmd.title, subtitle: cmd.subtitle.isEmpty ? nil : cmd.subtitle,
                           icon: .symbol(cmd.symbol, cmd.tint), kind: "Ultima", actions: [.init("Run", perform: cmd.perform)])
            }
        }
        for m in StaticCatalog.modes {
            let id = "mode:" + m.prefix
            add(id, m.title, m.keywords, boost: 0.03) { [weak self] in
                var item = SearchItem(id: id, title: m.title, subtitle: "Type “\(m.prefix.trimmingCharacters(in: .whitespaces))” then a space",
                                      icon: .symbol(m.symbol, m.tint), kind: "Mode",
                                      actions: [.init("Open", keepsOpen: true) { self?.enter(m.prefix) }])
                item.learns = true
                return item
            }
        }
        for s in services.snippets.items {
            let id = "snip:" + s.id.uuidString
            add(id, s.name, s.keyword.isEmpty ? [] : [s.keyword], boost: 0.01) { [weak self] in
                self?.snippetItem(s) ?? SearchItem(id: id, title: s.name, icon: .symbol("text.quote", .teal), kind: "Snippet", actions: [])
            }
        }
        for c in services.commands.items {
            let id = "custom:" + c.id.uuidString
            add(id, c.name, [], boost: 0.04) {
                let count = c.parsed.count
                return SearchItem(id: id, title: c.name, subtitle: "Your command · \(count) step\(count == 1 ? "" : "s")",
                                  icon: .symbol("wand.and.stars", Palette.accent), kind: "Command",
                                  actions: [.init("Run") { [weak self] in StepRunner.run(c, island: self?.services.island) }])
            }
        }
        let aiCommands: [(String, String, String, [String], (String) -> AITask)] = [
            ("ai:summarize", "Summarize Clipboard", "text.badge.star", ["ai", "tldr", "summary"], { .summarize($0) }),
            ("ai:polite", "Rewrite Clipboard Politely", "hand.wave.fill", ["ai", "rewrite", "polite", "email"], { .rewritePolitely($0) }),
            ("ai:grammar", "Fix Grammar in Clipboard", "checkmark.seal.fill", ["ai", "spelling", "proofread"], { .fixGrammar($0) }),
            ("ai:error", "Explain Error in Clipboard", "exclamationmark.bubble.fill", ["ai", "debug", "bug"], { .explainError($0) }),
            ("ai:translate", "Translate Clipboard to English", "character.bubble.fill", ["ai", "language"], { .translateToEnglish($0) }),
        ]
        for (id, title, symbol, keywords, make) in aiCommands {
            add(id, title, keywords, boost: 0.02) { [weak self] in
                SearchItem(id: id, title: title, subtitle: "Uses what you copied · AI", icon: .symbol(symbol, .purple), kind: "AI",
                           actions: [.init("Run", keepsOpen: true) { self?.clipboardTask(make)() }])
            }
        }
        for p in extras.people {
            let id = "person:" + p.id
            add(id, p.name, [p.organization] + p.emails, boost: -0.04) { Self.personItem(p) }
        }
        for b in extras.bookmarks {
            let id = "bm:" + b.url.absoluteString
            add(id, b.title, [b.url.host ?? ""], boost: -0.03) { Self.bookmarkItem(b) }
        }

        entries = map
        candidates = map.values.map(\.candidate)
        if case .all = QueryMode.parse(query) { queryChanged() }
    }

    // MARK: - Item builders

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
            if let id = app.bundleID {
                actions.append(.init("Restart", .shift) { SystemToggles.restartApp(bundleID: id) })
            }
        }
        return SearchItem(id: app.id, title: app.name, subtitle: running != nil ? "Running" : nil,
                          icon: .path(app.url.path), kind: "Application", actions: actions)
    }

    private func snippetItem(_ s: Snippet) -> SearchItem {
        let preview = s.text.replacingOccurrences(of: "\n", with: " ⏎ ")
        let expand = { s.expanded(clipboard: NSPasteboard.general.string(forType: .string)) }
        var item = SearchItem(id: "snip:" + s.id.uuidString, title: s.name,
                              subtitle: preview.count > 90 ? String(preview.prefix(90)) + "…" : preview,
                              icon: .symbol("text.quote", .teal), kind: s.keyword.isEmpty ? "Snippet" : "Snippet · \(s.keyword)",
                              actions: [.init("Paste") { Paster.paste(expand()) },
                                        .init("Copy", .command) { Paster.setPlainText(expand()) }])
        item.learns = true
        return item
    }

    static func personItem(_ p: PeopleAndBookmarks.Person) -> SearchItem {
        var actions: [SearchItem.Action] = [.init("Open in Contacts") {
            if let url = URL(string: "addressbook://" + p.id) { NSWorkspace.shared.open(url) }
        }]
        if let email = p.emails.first {
            actions.append(.init("Copy Email", .command) { Paster.setPlainText(email) })
            actions.append(.init("Write Email", .shift) {
                if let url = URL(string: "mailto:" + email) { NSWorkspace.shared.open(url) }
            })
        }
        if let phone = p.phones.first { actions.append(.init("Copy Phone", .option) { Paster.setPlainText(phone) }) }
        let sub = [p.organization, p.emails.first ?? p.phones.first ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return SearchItem(id: "person:" + p.id, title: p.name, subtitle: sub.isEmpty ? nil : sub,
                          icon: .symbol("person.crop.circle.fill", .gray), kind: "Contact", actions: actions)
    }

    static func bookmarkItem(_ b: PeopleAndBookmarks.Bookmark) -> SearchItem {
        SearchItem(id: "bm:" + b.url.absoluteString, title: b.title,
                   subtitle: (b.url.host ?? b.url.absoluteString) + " · " + b.browser,
                   icon: .symbol("bookmark.fill", .orange), kind: "Bookmark",
                   actions: [
                       .init("Open") {
                           if let browser = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.browserBundleID) {
                               NSWorkspace.shared.open([b.url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
                           } else {
                               NSWorkspace.shared.open(b.url)
                           }
                       },
                       .init("Copy Link", .command) { Paster.setPlainText(b.url.absoluteString) },
                   ])
    }

    // MARK: - Query

    private func queryChanged() {
        confirming = nil
        let mode = QueryMode.parse(query)
        guard case .all = mode else {
            files.cancel()
            showMode(mode)
            return
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            showSuggestions()
            return
        }

        let ranked = Ranker.rank(query: q, candidates: candidates, usage: usage.data, limit: 30)
        var answers = InstantAnswers.items(for: q)
        if let timer = TimerParser.parse(q) { answers.insert(timerItem(timer), at: 0) }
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
        let all = answers + merged + [askItem(query.trimmingCharacters(in: .whitespaces)), web]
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

    private func timerItem(_ t: TimerRequest) -> SearchItem {
        let hooks = services.island
        var item = SearchItem(id: "answer:timer", title: "Start \(DurationText.words(t.seconds)) timer",
                              subtitle: t.label.isEmpty ? "Counts down in the island" : t.label,
                              icon: .symbol("timer", .orange), kind: "Timer",
                              actions: [.init("Start") { hooks.startTimer(t.seconds, t.label) }])
        item.learns = false
        item.score = 100
        return item
    }

    private func askItem(_ q: String) -> SearchItem {
        let provider = services.ai.activeProvider?.shortName ?? "AI"
        var item = SearchItem(id: "ai:ask", title: "Ask AI: “\(q)”", subtitle: provider + " · or press Tab",
                              icon: .symbol("sparkles", .purple), kind: "AI",
                              actions: [.init("Ask", keepsOpen: true) { [weak self] in self?.askAI() }])
        item.learns = false
        return item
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

    // MARK: - Modes

    private func showMode(_ mode: QueryMode) {
        let q = query
        switch mode {
        case .all:
            return
        case .clipboard(let f):
            let empty: String
            if !services.clipboard.isRunning { empty = "Clipboard history is off. Turn it on in Settings › Command Bar." }
            else if services.clipboard.history.entries.isEmpty { empty = "Nothing copied yet. Anything you copy from now on shows up here." }
            else { empty = "Nothing in your clipboard history matches." }
            setModeItems(clipboardItems(f), empty: empty)
        case .snippets(let f):
            setModeItems(snippetItems(f), empty: services.snippets.items.isEmpty
                         ? "No snippets yet. Add some in Settings › Command Bar." : "No snippets match.")
        case .define(let word):
            setModeItems(defineItems(word), empty: "No definition found for “\(word)”.")
        case .contacts(let f):
            guard Permission.contacts.isGranted else {
                setModeItems([permissionItem(.contacts)], empty: "")
                return
            }
            let people = Self.fuzzyFilter(extras.people, f) { $0.name + " " + $0.organization }
            setModeItems(people.map(Self.personItem), empty: "No contacts match.")
        case .windows(let f):
            guard Permission.accessibility.isGranted else {
                setModeItems([permissionItem(.accessibility)], empty: "")
                return
            }
            modeQueue.async { [weak self] in
                let windows = WindowList.all()
                DispatchQueue.main.async {
                    guard let self, self.query == q else { return }
                    let matched = Self.fuzzyFilter(windows, f) { $0.title + " " + $0.appName }
                    self.setModeItems(matched.map(Self.windowItem), empty: "No windows match.")
                }
            }
        case .processes(let f):
            modeQueue.async { [weak self] in
                let rows = SystemParsers.processes(fromPS: ProcessControl.listProcesses())
                DispatchQueue.main.async {
                    guard let self, self.query == q else { return }
                    var matched = Self.fuzzyFilter(rows, f) { $0.name }
                    if f.isEmpty { matched.sort { $0.cpu > $1.cpu } }
                    self.setModeItems(matched.prefix(60).map(Self.processItem), empty: "No running process matches.")
                }
            }
        case .ports(let f):
            modeQueue.async { [weak self] in
                let rows = SystemParsers.ports(fromLsofFields: ProcessControl.listListeningPorts())
                DispatchQueue.main.async {
                    guard let self, self.query == q else { return }
                    let matched = f.isEmpty ? rows : rows.filter { String($0.port).hasPrefix(f) || $0.process.localizedCaseInsensitiveContains(f) }
                    self.setModeItems(matched.map(Self.portItem), empty: f.isEmpty ? "Nothing is listening on a port." : "Nothing is listening on \(f).")
                }
            }
        }
    }

    private func setModeItems(_ list: [SearchItem], empty: String) {
        if list.isEmpty && !empty.isEmpty {
            var placeholder = SearchItem(id: "empty", title: empty, icon: .symbol("magnifyingglass", .gray), kind: "", actions: [])
            placeholder.learns = false
            items = [placeholder]
        } else {
            items = list
        }
        selectedIndex = 0
    }

    /// Fuzzy-filters and sorts by match quality; an empty filter keeps the original order.
    static func fuzzyFilter<T>(_ list: [T], _ filter: String, text: (T) -> String) -> [T] {
        let f = filter.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return list }
        let q = PreparedText(f)
        return list.compactMap { item -> (T, Double)? in
            FuzzyMatcher.match(q, in: PreparedText(text(item))).map { (item, $0.score) }
        }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
    }

    private func permissionItem(_ p: Permission) -> SearchItem {
        var item = SearchItem(id: "permission:" + p.rawValue, title: "Allow \(p.title) access",
                              subtitle: p.reason, icon: .symbol("lock.shield", Palette.accent), kind: "Permission",
                              actions: [.init("Continue") { [weak self] in
                                  Permissions.ensure(p) { self?.contactsAccessChanged() }
                              }])
        item.learns = false
        return item
    }

    private func clipboardItems(_ filter: String) -> [SearchItem] {
        let clipboard = services.clipboard
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return clipboard.history.search(filter).prefix(100).map { entry in
            let icon: SearchItem.Icon
            switch entry.kind {
            case .file: icon = .path(entry.text.components(separatedBy: "\n").first ?? entry.text)
            case .link: icon = .symbol("link", .blue)
            case .text: icon = .symbol("doc.plaintext", .gray)
            }
            let when = formatter.localizedString(for: entry.date, relativeTo: Date())
            var item = SearchItem(id: "clip:" + entry.id.uuidString, title: entry.preview,
                                  subtitle: [entry.sourceApp, when].compactMap { $0 }.joined(separator: " · "),
                                  icon: icon, kind: entry.kind == .link ? "Link" : entry.kind == .file ? "File" : "Text",
                                  actions: [
                                      .init("Paste") { Paster.paste(entry.text) },
                                      .init("Copy", .command) { Paster.setPlainText(entry.text) },
                                      .init("Delete", .option, keepsOpen: true) { [weak self] in
                                          clipboard.remove(entry.id)
                                          self?.queryChanged()
                                      },
                                  ])
            item.learns = false
            return item
        }
    }

    private func snippetItems(_ filter: String) -> [SearchItem] {
        Self.fuzzyFilter(services.snippets.items, filter) { $0.name + " " + $0.keyword }.map(snippetItem)
    }

    private func defineItems(_ word: String) -> [SearchItem] {
        guard let def = DictionaryLookup.define(word) else { return [] }
        var clean = def.replacingOccurrences(of: "\n", with: " ")
        // The dictionary repeats the headword first ("serendipity | ˌsɛr… | noun …"); the row title already shows it.
        if clean.lowercased().hasPrefix(word.lowercased()) {
            clean = String(clean.dropFirst(word.count)).trimmingCharacters(in: CharacterSet(charactersIn: " |"))
        }
        var item = SearchItem(id: "define:" + word, title: word, icon: .symbol("character.book.closed.fill", .brown),
                              kind: "Dictionary", style: .detail,
                              actions: [
                                  .init("Open in Dictionary") {
                                      let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
                                      if let url = URL(string: "dict://" + encoded) { NSWorkspace.shared.open(url) }
                                  },
                                  .init("Copy Definition", .command) { Paster.setPlainText(def) },
                              ])
        item.detail = clean
        item.learns = false
        return [item]
    }

    static func windowItem(_ w: WindowList.Window) -> SearchItem {
        var item = SearchItem(id: "win:\(w.pid):\(w.title)", title: w.title,
                              subtitle: w.appName + (w.isMinimized ? " · Minimized" : ""),
                              icon: w.appURL.map { .path($0.path) } ?? .symbol("macwindow", .gray), kind: "Window",
                              actions: [
                                  .init("Switch to Window") { w.focus() },
                                  .init("Close Window", .command, confirm: true) { w.close() },
                                  .init("Quit \(w.appName)", .option, confirm: true) { ProcessControl.quit(pid: w.pid) },
                              ])
        item.learns = false
        return item
    }

    static func processItem(_ p: ProcessInfoRow) -> SearchItem {
        let app = NSRunningApplication(processIdentifier: p.pid)
        let cpu = p.cpu >= 10 ? String(format: "%.0f%%", p.cpu) : String(format: "%.1f%%", p.cpu)
        var item = SearchItem(id: "proc:\(p.pid)", title: app?.localizedName ?? p.name,
                              subtitle: "PID \(p.pid) · \(cpu) CPU · \(SystemParsers.formatMemory(p.memoryMB))",
                              icon: app?.bundleURL.map { .path($0.path) } ?? .symbol("gearshape.2.fill", .gray), kind: "Process",
                              actions: [
                                  .init("Quit", confirm: true) { ProcessControl.quit(pid: p.pid) },
                                  .init("Force Quit", .command, confirm: true) { ProcessControl.forceKill(pid: p.pid) },
                                  .init("Copy PID", .option) { Paster.setPlainText(String(p.pid)) },
                              ])
        item.learns = false
        return item
    }

    static func portItem(_ r: PortRow) -> SearchItem {
        let scope = (r.address == "*" || r.address == "0.0.0.0" || r.address == "::") ? "open to your network" : "this Mac only"
        var item = SearchItem(id: "port:\(r.pid):\(r.port)", title: ":\(r.port)  \(r.process)",
                              subtitle: "PID \(r.pid) · \(scope)", icon: .symbol("point.3.connected.trianglepath.dotted", .purple),
                              kind: "Port",
                              actions: [
                                  .init("Quit Process", confirm: true) { ProcessControl.quit(pid: r.pid) },
                                  .init("Force Quit", .command, confirm: true) { ProcessControl.forceKill(pid: r.pid) },
                                  .init("Open in Browser", .option) {
                                      if let url = URL(string: "http://localhost:\(r.port)") { NSWorkspace.shared.open(url) }
                                  },
                              ])
        item.learns = false
        return item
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
