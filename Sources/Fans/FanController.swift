import AppKit
import Combine
import UltimaCore
import Sensors

/// Talks to the optional root fan helper over its local socket. One short connection per request.
public enum FanHelperClient {
    public static let socketPath = "/var/run/io.github.shauryasiddham.ultima.fans.sock"
    public static let installedPath = "/Library/PrivilegedHelperTools/io.github.shauryasiddham.ultima.fanhelper"

    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: socketPath) }

    /// Sends one command and returns the reply line, or nil if the helper isn't reachable.
    @discardableResult
    public static func send(_ command: String) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in socketPath.utf8.enumerated() where i < buf.count - 1 { buf[i] = b }
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { return nil }
        let line = command + "\n"
        guard line.withCString({ write(fd, $0, strlen($0)) }) > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 256)
        let n = read(fd, &buffer, buffer.count - 1)
        guard n > 0 else { return nil }
        return String(decoding: buffer[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Fan and temperature monitor, profile engine, menu bar readout and heat alerts.
///
/// Reading needs no permissions. Changing fan speed needs the helper; without it, every profile
/// except Silent (Apple's automatic control) simply isn't available, and Ultima says so.
public final class FanController: ObservableObject {
    public enum Readout: String, CaseIterable, Identifiable {
        case off, temperature, temperatureAndFan
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .off: return "Off"
            case .temperature: return "Temperature"
            case .temperatureAndFan: return "Temperature and fan"
            }
        }
    }

    @Published public private(set) var fans: [FanReading] = []
    @Published public private(set) var thermals = ThermalReading()
    @Published public private(set) var available = true
    @Published public private(set) var helperReachable = false
    @Published public private(set) var controlling = false
    @Published public private(set) var lastError: String?
    @Published public private(set) var testResult: String?
    @Published public private(set) var testing = false
    @Published public private(set) var installing = false
    @Published public private(set) var installMessage: String?

    @Published public var profile: FanProfile { didSet { save(); applyNow() } }
    @Published public var curve: FanCurve { didSet { save(); applyNow() } }
    @Published public var readout: Readout { didSet { save(); updateStatusItem() } }
    @Published public var heatAlerts: Bool { didSet { save() } }

    /// Called (on the main thread) when the Mac has been hot for a while. Argument: temperature.
    public var onHeat: ((Double) -> Void)?

    private var sensors: HardwareSensors?
    private let queue = DispatchQueue(label: "ultima.fans", qos: .utility)
    private var timer: Timer?
    private var statusItem: NSStatusItem?
    private var heat = HeatWatch()
    private var lastSent: Double?
    private var lastPing = Date.distantPast
    private let defaults = UserDefaults.standard

    public init() {
        profile = FanProfile(rawValue: defaults.string(forKey: "fanProfile") ?? "") ?? .automatic
        curve = FanCurve(startTemp: defaults.object(forKey: "fanCurveStart") as? Double ?? 65,
                         fullTemp: defaults.object(forKey: "fanCurveFull") as? Double ?? 90)
        readout = Readout(rawValue: defaults.string(forKey: "fanReadout") ?? "") ?? .off
        heatAlerts = defaults.object(forKey: "heatAlerts") as? Bool ?? true
    }

    private func save() {
        defaults.set(profile.rawValue, forKey: "fanProfile")
        defaults.set(curve.startTemp, forKey: "fanCurveStart")
        defaults.set(curve.fullTemp, forKey: "fanCurveFull")
        defaults.set(readout.rawValue, forKey: "fanReadout")
        defaults.set(heatAlerts, forKey: "heatAlerts")
    }

    public func start() {
        queue.async { [weak self] in
            let s = try? HardwareSensors()
            DispatchQueue.main.async {
                guard let self else { return }
                self.sensors = s
                self.available = s != nil
                self.tick()
                self.reschedule()
            }
        }
    }

    /// Reads every 3 s while someone's looking (menu bar readout or Settings) or a profile is active, otherwise every 10 s.
    public var watching = false { didSet { reschedule() } }

    private func reschedule() {
        timer?.invalidate()
        let fast = watching || readout != .off || profile != .automatic
        let t = Timer(timeInterval: fast ? 3 : 10, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = fast ? 0.5 : 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let sensors else { return }
        queue.async { [weak self] in
            let fans = sensors.fans()
            let thermals = sensors.thermals()
            let reachable = FanHelperClient.isInstalled
            DispatchQueue.main.async {
                guard let self else { return }
                self.fans = fans
                self.thermals = thermals
                self.helperReachable = reachable
                self.updateStatusItem()
                self.apply()
                if self.heatAlerts, let t = thermals.cpu, self.heat.update(temperature: t) { self.onHeat?(t) }
            }
        }
    }

    // MARK: Control

    private func applyNow() {
        lastSent = nil
        reschedule()
        apply()
    }

    private func apply() {
        guard !testing, let fan = fans.first else { return }
        let target = FanPolicy.target(profile: profile, curve: curve, temperature: thermals.cpu, min: fan.min, max: fan.max)
        let wasControlling = controlling, lastSent = self.lastSent, lastPing = self.lastPing
        let fanIDs = fans.map(\.id), profileTitle = profile.title
        if target != nil && Date().timeIntervalSince(lastPing) > 5 { self.lastPing = Date() }
        queue.async { [weak self] in
            guard let self else { return }
            guard let target else {
                if wasControlling || fan.isManual {
                    FanHelperClient.send("auto")
                    DispatchQueue.main.async { self.controlling = false; self.lastSent = nil }
                }
                return
            }
            guard FanHelperClient.isInstalled else {
                DispatchQueue.main.async { self.lastError = "Install the fan helper to use \(profileTitle)." }
                return
            }
            var reply: String?
            if lastSent.map({ abs($0 - target) > 50 }) ?? true {
                for id in fanIDs { reply = FanHelperClient.send("set \(id) \(Int(target))") }
            } else if Date().timeIntervalSince(lastPing) > 5 {
                reply = FanHelperClient.send("ping")
            }
            DispatchQueue.main.async {
                if let reply {
                    if reply.hasPrefix("ok") {
                        self.lastError = nil
                        self.controlling = true
                        if reply != "ok" { self.lastSent = target }
                    } else {
                        self.lastError = reply.replacingOccurrences(of: "error ", with: "")
                        self.controlling = false
                    }
                }
            }
        }
    }

    /// Hands control back to Apple. Called when Ultima quits (the helper also does this by itself
    /// if Ultima disappears without saying goodbye).
    public func restoreAutomatic() {
        if FanHelperClient.isInstalled { FanHelperClient.send("auto") }
        controlling = false
    }

    /// Supervised test: raises fan 0 to about a third of its range for 8 seconds, watches the real speed,
    /// then returns to automatic. Raising speed can't harm the hardware.
    public func runControlTest(completion: ((String) -> Void)? = nil) {
        guard FanHelperClient.isInstalled, let sensors, let fan = sensors.fans().first else {
            let msg = "The fan helper isn't installed."
            testResult = msg
            completion?(msg)
            return
        }
        testing = true
        testResult = "Testing… the fan should speed up for a few seconds."
        let target = (fan.min + (fan.max - fan.min) * 0.35).rounded()
        queue.async { [weak self] in
            let reply = FanHelperClient.send("set \(fan.id) \(Int(target))") ?? "no reply"
            var peak = 0.0
            if reply.hasPrefix("ok") {
                for _ in 0..<8 {
                    Thread.sleep(forTimeInterval: 1)
                    FanHelperClient.send("ping")
                    peak = max(peak, sensors.fans().first?.rpm ?? 0)
                }
            }
            FanHelperClient.send("auto")
            Thread.sleep(forTimeInterval: 1)
            let backToAuto = !(sensors.fans().first?.isManual ?? true)
            let worked = reply.hasPrefix("ok") && peak >= target * 0.8
            let msg = worked
                ? "Fan control works: asked for \(Int(target)) rpm, the fan reached \(Int(peak)) rpm. Back on automatic\(backToAuto ? "" : " (pending)")."
                : "Fan control didn't take effect (helper said “\(reply)”, peak \(Int(peak)) rpm). Ultima will stay read-only on this Mac."
            DispatchQueue.main.async {
                guard let self else { return }
                self.testing = false
                self.testResult = msg
                self.defaults.set(worked, forKey: "fanControlVerified")
                completion?(msg)
            }
        }
    }

    public var controlVerified: Bool { defaults.bool(forKey: "fanControlVerified") }

    // MARK: Menu bar readout

    private func updateStatusItem() {
        guard readout != .off, available, let t = thermals.cpu else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem?.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            statusItem?.button?.toolTip = "Ultima: temperature and fan"
        }
        var text = "\(Int(t.rounded()))°"
        if readout == .temperatureAndFan, let fan = fans.first {
            text += fan.rpm < 100 ? " · fan off" : " · \(Int((fan.rpm / 100).rounded() * 100)) rpm"
        }
        if statusItem?.button?.title != text { statusItem?.button?.title = text }
    }

    public func setMenu(_ menu: NSMenu?) {
        statusItem?.menu = menu
    }

    /// Installs (or removes) the helper with macOS's own administrator password window, no Terminal needed.
    /// Runs the same signed install script as the Terminal command; on success the fan test runs by itself.
    public func installHelper(uninstall: Bool = false) {
        guard !installing else { return }
        installing = true
        installMessage = nil
        let script = Bundle.main.bundlePath + "/Contents/Resources/install-fan-helper.sh"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            // The script path is passed as an argument and quoted by AppleScript, never pasted into code.
            p.arguments = ["-e", "on run argv",
                           "-e", "do shell script (quoted form of item 1 of argv) & item 2 of argv with prompt \"Ultima wants to \" & item 3 of argv with administrator privileges",
                           "-e", "end run",
                           script, uninstall ? " --uninstall" : "",
                           uninstall ? "remove its fan helper." : "install its fan helper. It only ever speeds the fan up, within Apple's limits."]
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            var message: String
            var ok = false
            do {
                try p.run()
                p.waitUntilExit()
                let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let error = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                ok = p.terminationStatus == 0
                if ok {
                    message = text.split(separator: "\n").last.map(String.init) ?? "Done."
                } else if error.contains("-128") {
                    message = "Cancelled. Nothing was changed."
                } else {
                    message = "Couldn't \(uninstall ? "remove" : "install") the helper: " + (error.split(separator: "\n").last.map(String.init) ?? "unknown error")
                }
            } catch {
                message = "Couldn't ask for your password: \(error.localizedDescription)"
            }
            // Give the helper a moment to open its socket before checking.
            Thread.sleep(forTimeInterval: ok && !uninstall ? 1.5 : 0.3)
            let reachable = FanHelperClient.isInstalled
            DispatchQueue.main.async {
                guard let self else { return }
                self.installing = false
                self.helperReachable = reachable
                if ok && !uninstall && !reachable {
                    message = "Installed, but the helper hasn't started yet. Try Test Fan Control in a few seconds."
                }
                self.installMessage = message
                if ok && !uninstall && reachable && !self.controlVerified { self.runControlTest() }
                if uninstall { self.defaults.set(false, forKey: "fanControlVerified") }
            }
        }
    }

    /// The command to install or remove the helper, for the user to paste into Terminal.
    public static func installCommand(appPath: String = Bundle.main.bundlePath) -> String {
        "sudo \"\(appPath)/Contents/Resources/install-fan-helper.sh\""
    }

    public static func uninstallCommand(appPath: String = Bundle.main.bundlePath) -> String {
        "sudo \"\(appPath)/Contents/Resources/install-fan-helper.sh\" --uninstall"
    }
}
