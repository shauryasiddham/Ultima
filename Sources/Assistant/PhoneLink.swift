import AppKit
import CoreImage.CIFilterBuiltins
import Network
import UltimaCore

/// Lets your own phone use this Mac's Claude (the Ultron app in android/). Off until you switch it on. Only a phone that scanned the
/// code can talk to it, everything is encrypted, and all it can do is hold a conversation with Claude: no files, no commands, no control of the Mac.
public final class PhoneLink: ObservableObject {
    public static let shared = PhoneLink()
    public static let port: UInt16 = 47823

    @Published public private(set) var on = false
    @Published public private(set) var problem: String?
    @Published public private(set) var lastSeen: Date?

    private var listener: NWListener?
    private var phones: [ObjectIdentifier: PhoneConversation] = [:]
    private let lock = NSLock()
    private let defaults = UserDefaults.standard
    private init() {}

    private var file: URL { Brain.workspace.deletingLastPathComponent().appendingPathComponent("phone-link.key") }
    private func secret() -> Data? {
        if let d = try? Data(contentsOf: file), d.count == 32 { return d }
        var d = Data(count: 32)
        guard d.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess,
              FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600]) else { return nil }
        return d
    }

    public func startIfWanted() { if defaults.bool(forKey: "phoneLink") { start() } }
    public func set(_ v: Bool) { defaults.set(v, forKey: "phoneLink"); v ? start() : stop() }

    /// A new code; phones linked with the old one stop working.
    public func forgetPhones() {
        stop()
        try? FileManager.default.removeItem(at: file)
        lastSeen = nil
        startIfWanted()
    }

    public func start(port: UInt16 = PhoneLink.port) {
        guard listener == nil else { return }
        guard let secret = secret() else { problem = "Couldn't make a code."; return }
        do {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            tcp.enableKeepalive = true
            let p = NWParameters(tls: nil, tcp: tcp)
            p.allowLocalEndpointReuse = true
            let l = try NWListener(using: p, on: NWEndpoint.Port(rawValue: port)!)
            l.service = NWListener.Service(name: nil, type: "_ultron._tcp")
            l.newConnectionHandler = { [weak self] c in self?.welcome(c, secret) }
            l.stateUpdateHandler = { [weak self] s in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch s {
                    case .ready: self.on = true; self.problem = nil
                    case .failed(let e), .waiting(let e):
                        self.problem = "The phone link couldn't start (\(e.localizedDescription))."
                        if case .failed = s { self.listener?.cancel(); self.listener = nil; self.on = false }
                    default: break
                    }
                }
            }
            listener = l
            l.start(queue: .global(qos: .userInitiated))
        } catch { problem = "The phone link couldn't start (\(error.localizedDescription))." }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        on = false
        lock.lock(); let all = phones.values; phones = [:]; lock.unlock()
        all.forEach { $0.close() }
    }

    private func welcome(_ c: NWConnection, _ secret: Data) {
        let p = PhoneConversation(c, secret: secret)
        lock.lock()
        let full = phones.count >= 8
        if !full { phones[ObjectIdentifier(p)] = p }
        lock.unlock()
        guard !full else { c.cancel(); return }
        p.proven = { [weak self] in DispatchQueue.main.async { self?.lastSeen = Date() } }
        p.ended = { [weak self, weak p] in
            guard let self, let p else { return }
            self.lock.lock(); self.phones[ObjectIdentifier(p)] = nil; self.lock.unlock()
        }
        p.start()
    }

    /// This Mac's addresses on the networks it's joined to (Wi-Fi first, then others such as Tailscale).
    static func addresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [String] = []
        for i in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let a = i?.pointee, let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), a.ifa_flags & UInt32(IFF_LOOPBACK) == 0, a.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let name = String(cString: a.ifa_name), ip = String(cString: host)
                if !ip.hasPrefix("169.254") { name.hasPrefix("en") ? out.insert(ip, at: 0) : out.append(ip) }
            }
        }
        return Array(out.prefix(5))
    }

    /// What the code says.
    public func link(hosts: [String]? = nil) -> String? {
        guard let s = secret() else { return nil }
        var c = URLComponents()
        c.scheme = "ultron"
        c.host = "link"
        let k = s.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        c.queryItems = [.init(name: "k", value: k), .init(name: "h", value: (hosts ?? Self.addresses()).joined(separator: ",")), .init(name: "p", value: "\(Self.port)"),
                        .init(name: "n", value: Host.current().localizedName ?? "your Mac")]
        return c.string
    }

    public func code() -> NSImage? {
        guard let text = link() else { return nil }
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let o = f.outputImage?.transformed(by: .init(scaleX: 10, y: 10)), let i = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return NSImage(cgImage: i, size: NSSize(width: o.extent.width / 10, height: o.extent.height / 10))
    }
}

/// One connection from the phone: at most one Claude conversation.
private final class PhoneConversation {
    private let c: NWConnection
    private let secret: Data
    private let queue = DispatchQueue(label: "ultima.phone", qos: .userInitiated)
    private let work = DispatchQueue(label: "ultima.phone.claude", qos: .userInitiated)
    private var crypto: LinkCrypto?
    private var claude: ClaudeSession?
    private var asked = 0
    private var trusted = false
    private var over = false
    var proven: () -> Void = {}
    var ended: () -> Void = {}

    init(_ c: NWConnection, secret: Data) { self.c = c; self.secret = secret }

    func start() {
        c.stateUpdateHandler = { [weak self] s in
            switch s { case .failed, .cancelled: self?.finish(); default: break }
        }
        c.start(queue: queue)
        // Whoever doesn't know the secret gets ten seconds and learns nothing.
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in if let self, !self.trusted { self.c.cancel() } }
        c.receive(minimumIncompleteLength: 20, maximumLength: 20) { [weak self] d, _, _, _ in
            guard let self, let d, d.count == 20, d.prefix(4) == Data("ULT1".utf8) else { self?.c.cancel(); return }
            var mine = Data(count: 16)
            guard mine.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess else { self.c.cancel(); return }
            self.crypto = LinkCrypto(secret: self.secret, phoneNonce: Data(d.suffix(16)), macNonce: mine, phone: false)
            self.c.send(content: mine, completion: .contentProcessed { _ in })
            self.next()
        }
    }

    func close() { c.cancel() }

    private func finish() {
        guard !over else { return }
        over = true
        claude?.close()
        claude = nil
        ended()
    }

    private func next() {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] d, _, _, _ in
            guard let self, let d, d.count == 4 else { self?.c.cancel(); return }
            let n = Int(d.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard n >= 16, n <= (self.trusted ? 8_000_000 : 4096) else { self.c.cancel(); return }
            self.c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] d, _, _, _ in
                guard let self, let d, d.count == n, let plain = try? self.crypto?.open(d),
                      let o = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else { self?.c.cancel(); return }
                if !self.trusted { self.trusted = true; self.proven() }
                self.work.async { [weak self] in
                    guard let self else { return }
                    let answer = self.handle(o)
                    self.queue.async {
                        guard !self.over, let d = try? JSONSerialization.data(withJSONObject: answer), let sealed = try? self.crypto?.seal(d) else { self.c.cancel(); return }
                        let size = withUnsafeBytes(of: UInt32(sealed.count).bigEndian) { Data($0) }
                        self.c.send(content: size + sealed, completion: .contentProcessed { _ in })
                        self.next()
                    }
                }
            }
        }
    }

    private func handle(_ o: [String: Any]) -> [String: Any] {
        func no(_ s: String) -> [String: Any] { ["ok": false, "error": s] }
        switch o["t"] as? String {
        case "hello":
            return ["ok": true, "name": Host.current().localizedName ?? "Mac", "claude": Brain.claudeReady]
        case "open":
            claude?.close()
            guard Brain.claudeReady else { return no("Claude isn't installed on your Mac.") }
            guard let system = o["system"] as? String, system.count < 20_000,
                  let s = ClaudeSession(model: "sonnet", system: system, web: o["web"] as? Bool ?? false, patience: 90) else { return no("Claude wouldn't start on your Mac.") }
            asked = 0
            let gone: Bool = queue.sync { if !over { claude = s }; return over }
            if gone { s.close() }
            return ["ok": true]
        case "ask":
            guard let s = claude, let text = o["text"] as? String else { return no("Something went wrong. Try again?") }
            asked += 1
            guard asked <= 60 else { return no("That's taking too many steps.") }
            switch s.next(text, jpeg: (o["jpeg"] as? String).flatMap { Data(base64Encoded: $0) }) {
            case .success(let t): return ["ok": true, "text": t]
            case .failure(let e): return no(e.signIn ? "Claude needs signing in on your Mac: Ultima › Settings › \(Persona.current.name)." : e.message)
            }
        default:
            return no("Your Mac's Ultima is older than this app. Update it.")
        }
    }
}
