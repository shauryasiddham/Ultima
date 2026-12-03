import Foundation
import Sensors

// Ultima's fan helper. Runs as root (installed once by the user with sudo), because only root may
// change fan speed. Deliberately tiny and conservative:
//   • Every speed request is clamped to the fan's own minimum and maximum, read fresh from the SMC.
//   • It returns the fans to Apple's automatic control when it starts, when it's told to,
//     when it's stopped, and whenever Ultima hasn't checked in for 20 seconds (e.g. Ultima crashed).
//   • It only accepts requests from the logged-in user (or root), over a local socket.

let socketPath = "/var/run/io.github.shauryasiddham.ultima.fans.sock"
let watchdogTimeout: TimeInterval = 20

setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) { print("[ultima-fans] \(s)") }

guard let smc = try? SMC() else {
    log("cannot open SMC")
    exit(1)
}
let queue = DispatchQueue(label: "ultima.fans")
var manual = false
var lastHeartbeat = Date()

func fanCount() -> Int { Int(smc.readOptional("FNum") ?? 0) }

func modeKey(_ i: Int) -> String? {
    ["F\(i)Md", "F\(i)md"].first { (try? smc.info($0)) != nil }
}

func restoreAutomatic(_ why: String) {
    for i in 0..<fanCount() {
        if let key = modeKey(i) { try? smc.write(key, 0) }
    }
    try? smc.write("Ftst", 0)   // older chips only; ignored where the key doesn't exist
    if manual { log("automatic control restored (\(why))") }
    manual = false
}

func setFan(_ i: Int, rpm requested: Double) -> String {
    guard i >= 0, i < fanCount() else { return "error no such fan" }
    guard let lo = smc.readOptional("F\(i)Mn"), let hi = smc.readOptional("F\(i)Mx"), hi > lo, lo > 0 else {
        return "error fan limits unavailable"
    }
    let rpm = max(lo, min(hi, requested))
    guard let key = modeKey(i) else { return "error fan mode key not found" }
    do {
        do { try smc.write(key, 1) } catch {
            // Some chips need the test-mode unlock before the mode can change.
            try? smc.write("Ftst", 1)
            try smc.write(key, 1)
        }
        try smc.write("F\(i)Tg", rpm)
        manual = true
        return "ok \(Int(rpm))"
    } catch {
        restoreAutomatic("write failed")
        return "error \(error)"
    }
}

func handle(_ line: String) -> String {
    let parts = line.split(separator: " ").map(String.init)
    guard let cmd = parts.first else { return "error empty" }
    lastHeartbeat = Date()
    switch cmd {
    case "ping":
        return "ok"
    case "status":
        return "ok manual=\(manual ? 1 : 0) fans=\(fanCount())"
    case "auto":
        restoreAutomatic("requested")
        return "ok"
    case "set":
        guard parts.count == 3, let i = Int(parts[1]), let rpm = Double(parts[2]), rpm.isFinite else { return "error usage: set FAN RPM" }
        return setFan(i, rpm: rpm)
    default:
        return "error unknown command"
    }
}

/// uid of the user logged in at the screen (owner of /dev/console).
func consoleUID() -> uid_t? {
    var st = stat()
    return stat("/dev/console", &st) == 0 ? st.st_uid : nil
}

// MARK: Start

restoreAutomatic("startup")

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
    source.setEventHandler {
        restoreAutomatic("stopping")
        exit(0)
    }
    source.resume()
    signalSources.append(source)
}

let watchdog = DispatchSource.makeTimerSource(queue: queue)
watchdog.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
watchdog.setEventHandler {
    if manual && Date().timeIntervalSince(lastHeartbeat) > watchdogTimeout {
        restoreAutomatic("Ultima stopped checking in")
    }
}
watchdog.resume()

unlink(socketPath)
let server = socket(AF_UNIX, SOCK_STREAM, 0)
guard server >= 0 else { log("socket failed"); exit(1) }
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &addr.sun_path) { buf in
    let bytes = Array(socketPath.utf8)
    for (i, b) in bytes.enumerated() where i < buf.count - 1 { buf[i] = b }
}
let bound = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard bound == 0, listen(server, 8) == 0 else { log("bind/listen failed: \(errno)"); exit(1) }
chmod(socketPath, 0o666)   // reachable by the user's Ultima; requests are still checked by uid below
log("ready")

Thread.detachNewThread {
    while true {
        let client = accept(server, nil, nil)
        guard client >= 0 else { continue }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == 0 || uid == consoleUID() else {
            close(client); continue
        }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 256)
        let n = read(client, &buffer, buffer.count - 1)
        if n > 0 {
            let line = String(decoding: buffer[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let reply = queue.sync { handle(line) } + "\n"
            _ = reply.withCString { write(client, $0, strlen($0)) }
        }
        close(client)
    }
}

dispatchMain()
