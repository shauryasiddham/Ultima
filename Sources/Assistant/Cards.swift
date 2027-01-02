import AppKit
import SwiftUI
import WebKit
import PDFKit
import UltimaCore
import SystemKit
import DesignSystem

/// Jarvis's cards: the floating windows with his diagrams, charts, quizzes and web answers. One card is "current"
/// and the next answer replaces it; pinned ones stay. The last 30 are kept on this Mac (cards.json).
public final class Cards: ObservableObject {
    @Published public private(set) var recent: [Card] = []
    private var current: CardPanel?
    private var others: [CardPanel] = []
    private let url = AppPaths.file("cards.json")
    /// False for test launches.
    var keeps = true
    var log: (String) -> Void = { _ in }
    /// A button on one of Jarvis's own cards ("Undo") was pressed.
    var onButton: (String, Card) -> Void = { _, _ in }

    init() {
        if let d = try? Data(contentsOf: url), let c = try? JSONDecoder().decode([Card].self, from: d) { recent = c }
    }

    /// The card on screen, if there is one.
    var showing: Card? { current.flatMap { $0.isVisible ? $0.card : nil } }

    /// `separate` cards (reminders) get their own window and aren't remembered.
    func show(_ card: Card, separate: Bool = false) {
        if !separate {
            recent = ([card] + recent.filter { $0.id != card.id }).prefix(30).map { $0 }
            if keeps, let d = try? JSONEncoder().encode(recent) { try? d.write(to: url, options: .atomic) }
        }
        if !separate, let c = current, c.isVisible, !c.state.pinned { c.show(card); return }
        others.removeAll { !$0.isVisible }
        let p = CardPanel(self)
        p.onButton = { [weak self, weak p] id in
            guard let self, let p, let c = p.card else { return }
            if separate { p.close() }
            self.onButton(id, c)
        }
        if separate { others.append(p) } else {
            if let c = current, c.isVisible { others.append(c) }
            current = p
        }
        p.show(card)
        p.place(avoiding: others.filter { $0 !== p }.map(\.frame) + (separate ? [current?.frame].compactMap { $0 } : []))
        p.orderFrontRegardless()
    }

    /// Keeps the card on screen when the next one comes.
    func pinCurrent() { if let c = current, c.isVisible { c.state.pinned = true } }

    func closeCurrent() -> Bool {
        guard let c = current, c.isVisible else { return false }
        c.close()
        return true
    }

    func clear() {
        recent = []
        try? FileManager.default.removeItem(at: url)
    }

    func save(pdf: Bool, done: @escaping (URL?) -> Void) {
        guard let c = current, c.isVisible else { done(nil); return }
        c.save(pdf: pdf, done: done)
    }

    /// Test launches: a picture of the card as it would be saved.
    public func testPicture(_ path: String, done: @escaping (Bool) -> Void) {
        guard let c = current else { done(false); return }
        c.picture { png in done(png.map { (try? $0.write(to: URL(fileURLWithPath: path))) != nil } ?? false) }
    }

    /// Test launches: shows a card from a JSON file.
    public func testShow(_ path: String) {
        guard let d = FileManager.default.contents(atPath: path), let c = Card(try? JSONSerialization.jsonObject(with: d)) else { return }
        show(c)
    }
}

/// Clicks work straight away, without a first click to wake the window.
private final class CardWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class CardPanel: NSPanel, WKNavigationDelegate, WKScriptMessageHandler {
    final class State: ObservableObject {
        @Published var title = ""
        @Published var pinned = false
        @Published var wide = false
        @Published var saved: String?
    }

    /// The web view holds its handler strongly, so it gets this go-between instead of the window.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var target: CardPanel?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
    }

    static let bar: CGFloat = 42
    let state = State()
    private(set) var card: Card?
    var onButton: (String) -> Void = { _ in }
    private weak var cards: Cards?
    private let web: WKWebView
    private var ready = false
    private var contentHeight: CGFloat = 260

    override var canBecomeKey: Bool { true }

    init(_ cards: Cards) {
        self.cards = cards
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let relay = Relay()
        config.userContentController.add(relay, name: "card")
        web = CardWebView(frame: .zero, configuration: config)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        relay.target = self
        level = .floating
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .utilityWindow
        appearance = NSAppearance(named: .darkAqua)
        title = "\(Persona.current.name) card"

        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        contentView = root
        dress()
        let header = NSHostingView(rootView: CardBar(state: state, cards: cards, act: { [weak self] in self?.act($0) }))
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        for v in [header, web] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor), header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor), header.heightAnchor.constraint(equalToConstant: Self.bar),
            web.topAnchor.constraint(equalTo: header.bottomAnchor), web.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor), web.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        if let page = Bundle.main.url(forResource: "card", withExtension: "html"), let html = try? String(contentsOf: page, encoding: .utf8) {
            web.loadHTMLString(html.replacingOccurrences(of: "__NONCE__", with: UUID().uuidString), baseURL: nil)
        }
    }

    /// The card's own edge and background, in the look chosen in Settings.
    private func dress() {
        guard let l = contentView?.layer else { return }
        let look = Look.current
        l.backgroundColor = Self.paper(look).cgColor
        l.cornerRadius = look == .pixel || look == .terminal ? 0 : (look == .minimal ? 10 : 18)
        l.borderWidth = look == .pixel ? 3 : 1
        let accent = Theme.accent(dark: true)
        l.borderColor = (look == .pixel ? NSColor.white.withAlphaComponent(0.9) : (look == .terminal || look == .fancy ? accent.withAlphaComponent(0.8) : NSColor.white.withAlphaComponent(0.12))).cgColor
        invalidateShadow()
    }

    static func paper(_ look: Look) -> NSColor {
        switch look {
        case .pixel: return NSColor(srgbRed: 0.055, green: 0.055, blue: 0.085, alpha: 1)
        case .terminal: return NSColor(srgbRed: 0.012, green: 0.016, blue: 0.014, alpha: 1)
        default: return NSColor(srgbRed: 0.098, green: 0.098, blue: 0.098, alpha: 1)
        }
    }

    private static func css(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02x%02x%02x", Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()), Int((s.blueComponent * 255).rounded()))
    }

    private static let pixelFont = Bundle.main.url(forResource: "PixelifySans", withExtension: "ttf").flatMap { try? Data(contentsOf: $0) }?.base64EncodedString()

    func show(_ c: Card) {
        card = c
        dress()
        state.title = c.title
        draw()
    }

    private func draw() {
        guard ready, let json = card?.json else { return }
        let look = Look.current
        var args: [String: Any] = ["c": json, "look": look.rawValue, "bg": Self.css(Self.paper(look)), "a": Self.css(Theme.accent(dark: true)), "font": ""]
        if look == .pixel, let f = Self.pixelFont { args["font"] = f }
        web.callAsyncJavaScript("await dress(look,bg,a,font);show(JSON.parse(c))", arguments: args, in: nil, in: .page) { [weak self] r in
            if case .failure(let e) = r { self?.cards?.log("card: \(e)") }
        }
    }

    /// Top right of the screen you're using, moved down past other cards.
    func place(avoiding taken: [NSRect]) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        var x = v.maxX - frame.width - 16
        let y = v.maxY - frame.height - 16
        for _ in 0..<3 where taken.contains(where: { $0.intersects(NSRect(x: x, y: y, width: frame.width, height: frame.height)) }) { x -= 476 }
        setFrameOrigin(NSPoint(x: max(v.minX + 16, x), y: y))
    }

    private func fit(animate: Bool) {
        let v = (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let w: CGFloat = state.wide ? min(860, v.width - 32) : 460
        let h = min(max(90, contentHeight) + Self.bar, v.height * 0.86)
        var f = NSRect(x: frame.maxX - w, y: frame.maxY - h, width: w, height: h)
        f.origin.x = min(max(v.minX + 8, f.minX), v.maxX - w - 8)
        f.origin.y = max(v.minY + 8, f.minY)
        guard f != frame else { return }
        setFrame(f, display: true, animate: animate && isVisible)
        invalidateShadow()
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        super.close()
        // Stops 3D models turning in a window nobody can see.
        web.evaluateJavaScript("stops.forEach(f=>f());stops=[]", completionHandler: nil)
    }

    // MARK: Buttons in the bar

    enum Act { case close, wide, pin, copy, png, pdf }

    private func act(_ a: Act) {
        switch a {
        case .close: close()
        case .pin: state.pinned.toggle()
        case .wide: state.wide.toggle(); fit(animate: true)
        case .copy:
            picture { [weak self] png in
                guard let png else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(png, forType: .png)
                self?.note("Copied")
            }
        case .png, .pdf: save(pdf: a == .pdf) { _ in }
        }
    }

    private func note(_ s: String) {
        state.saved = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if self?.state.saved == s { self?.state.saved = nil } }
    }

    /// The whole card, also what's scrolled out of view.
    private func document(_ done: @escaping (Data?) -> Void) {
        web.evaluateJavaScript("exporting(true)") { [weak self] h, _ in
            guard let self else { return }
            let c = WKPDFConfiguration()
            c.rect = CGRect(x: 0, y: 0, width: self.web.bounds.width, height: (h as? CGFloat) ?? self.web.bounds.height)
            self.web.createPDF(configuration: c) { r in
                self.web.evaluateJavaScript("exporting(false)", completionHandler: nil)
                done(try? r.get())
            }
        }
    }

    func picture(_ done: @escaping (Data?) -> Void) {
        document { d in
            guard let d, let page = PDFDocument(data: d)?.page(at: 0) else { done(nil); return }
            let b = page.bounds(for: .mediaBox), k: CGFloat = 2
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * k), pixelsHigh: Int(b.height * k), bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let g = NSGraphicsContext(bitmapImageRep: rep) else { done(nil); return }
            g.cgContext.setFillColor(Self.paper(.current).cgColor)
            g.cgContext.fill(CGRect(x: 0, y: 0, width: b.width * k, height: b.height * k))
            g.cgContext.scaleBy(x: k, y: k)
            page.draw(with: .mediaBox, to: g.cgContext)
            done(rep.representation(using: .png, properties: [:]))
        }
    }

    func save(pdf: Bool, done: @escaping (URL?) -> Void) {
        let name = FileRules.newName(String((card?.title ?? "Card").prefix(60)), keepingExtensionOf: "") ?? "Card"
        let write = { [weak self] (d: Data?) in
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
            let url = Documents.free(dir, name, pdf ? "pdf" : "png")
            guard let d, (try? d.write(to: url)) != nil else { self?.note("Couldn't save"); done(nil); return }
            self?.note("In Downloads")
            done(url)
        }
        pdf ? document(write) : picture(write)
    }

    // MARK: The page inside

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any], let kind = b["kind"] as? String else { return }
        switch kind {
        case "ready": ready = true; draw()
        case "height":
            guard let h = (b["value"] as? NSNumber)?.doubleValue, h > 0 else { return }
            contentHeight = CGFloat(h)
            fit(animate: false)
        case "open":
            if let s = b["value"] as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") { Apps.browse(u) }
        case "button": if let s = b["value"] as? String { onButton(s) }
        case "problem": cards?.log("card problem: \(b["value"] ?? "")")
        default: break
        }
    }

    /// Only the page Ultima loaded itself. Nothing in a card can lead anywhere else.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.request.url?.absoluteString == "about:blank" && a.navigationType == .other ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { ready = false; close() }
}

private struct CardBar: View {
    @ObservedObject var state: CardPanel.State
    @ObservedObject var cards: Cards
    let act: (CardPanel.Act) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text(state.saved ?? state.title)
                .uiFont(14, .semibold)
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(Motion.content, value: state.saved)
            Spacer(minLength: Space.s)
            Menu {
                if cards.recent.isEmpty { Text("No cards yet") }
                ForEach(cards.recent.prefix(15)) { c in Button(c.title) { cards.show(c) } }
            } label: { Image(systemName: "clock.arrow.circlepath") }
                .frame(width: 28)
                .help("Earlier cards")
            Menu {
                Button("Copy Picture") { act(.copy) }
                Button("Save Picture to Downloads") { act(.png) }
                Button("Save PDF to Downloads") { act(.pdf) }
            } label: { Image(systemName: "square.and.arrow.down") }
                .frame(width: 28)
                .help("Save or copy")
            button(state.pinned ? "pin.fill" : "pin", state.pinned ? "Unpin" : "Keep this card when a new one appears") { act(.pin) }
            button(state.wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", state.wide ? "Smaller" : "Bigger") { act(.wide) }
            button("xmark", "Close") { act(.close) }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .foregroundStyle(.white.opacity(0.85))
        .uiFont(12, .medium)
        .padding(.leading, 20)
        .padding(.trailing, Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
    }

    private func button(_ symbol: String, _ help: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
    }
}
