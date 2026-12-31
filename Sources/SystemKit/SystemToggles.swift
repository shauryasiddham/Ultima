import AppKit
import Foundation

/// On/off switches for system features.
public enum SystemToggles {

    // MARK: Wi-Fi (networksetup needs no admin rights for power on/off)

    public static func wifiDevice() -> String? {
        guard let out = Shell.output("/usr/sbin/networksetup", ["-listallhardwareports"]) else { return nil }
        let lines = out.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() where line.contains("Wi-Fi") || line.contains("AirPort") {
            if i + 1 < lines.count, let dev = lines[i + 1].components(separatedBy: "Device: ").last {
                return dev.trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    public static func isWiFiOn() -> Bool? {
        guard let dev = wifiDevice(), let out = Shell.output("/usr/sbin/networksetup", ["-getairportpower", dev]) else { return nil }
        return out.contains(": On")
    }

    public static func setWiFi(_ on: Bool?) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let dev = wifiDevice() else { return }
            let target = on ?? !(isWiFiOn() ?? true)
            Shell.run("/usr/sbin/networksetup", ["-setairportpower", dev, target ? "on" : "off"])
        }
    }

    // MARK: Bluetooth (IOBluetooth's preference functions; no public API exists)

    private typealias GetPower = @convention(c) () -> Int32
    private typealias SetPower = @convention(c) (Int32) -> Void
    private static let bluetooth = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY)

    public static func isBluetoothOn() -> Bool? {
        guard let h = bluetooth, let sym = dlsym(h, "IOBluetoothPreferenceGetControllerPowerState") else { return nil }
        return unsafeBitCast(sym, to: GetPower.self)() != 0
    }

    public static func setBluetooth(_ on: Bool?) {
        guard let h = bluetooth, let sym = dlsym(h, "IOBluetoothPreferenceSetControllerPowerState") else { return }
        let target = on ?? !(isBluetoothOn() ?? true)
        unsafeBitCast(sym, to: SetPower.self)(target ? 1 : 0)
    }

    // MARK: Dark mode, sound

    public static func setDarkMode(_ on: Bool?) {
        let value = on.map { $0 ? "true" : "false" } ?? "not dark mode"
        AppleScript.run("tell application \"System Events\" to tell appearance preferences to set dark mode to \(value)")
    }

    public static func setMuted(_ muted: Bool?) {
        let value = muted.map { $0 ? "true" : "false" } ?? "not (output muted of (get volume settings))"
        AppleScript.run("set volume output muted \(value)")
    }

    // MARK: Keep awake (caffeinate)

    private static var caffeinate: Process?

    public static var isKeepingAwake: Bool { caffeinate?.isRunning ?? false }

    /// Prevents display and system sleep until toggled off or Ultima quits.
    public static func toggleKeepAwake() {
        isKeepingAwake ? stopKeepAwake() : keepAwake(for: nil)
    }

    /// Keeps the Mac awake for `seconds`, or until stopped when nil. Replaces any earlier keep-awake.
    public static func keepAwake(for seconds: TimeInterval?) {
        stopKeepAwake()
        // -w ties it to Ultima's lifetime, so it can never outlive the app; -t ends it on its own.
        var args = ["-di", "-w", "\(ProcessInfo.processInfo.processIdentifier)"]
        if let seconds { args += ["-t", "\(Int(seconds))"] }
        caffeinate = Shell.run("/usr/bin/caffeinate", args)
    }

    public static func stopKeepAwake() {
        if let p = caffeinate, p.isRunning { p.terminate() }
        caffeinate = nil
    }

    // MARK: Finder

    public static func toggleHiddenFiles() {
        // Off the main thread: `defaults` is a separate program and the command bar shouldn't wait for it.
        DispatchQueue.global(qos: .userInitiated).async {
            let current = Shell.output("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"])?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let on = !(current == "1" || current == "true" || current == "yes")
            _ = Shell.output("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", on ? "true" : "false"])
            DispatchQueue.main.async { restartApp(bundleID: "com.apple.finder") }
        }
    }

    public static func ejectAllDisks() {
        AppleScript.run("tell application \"Finder\" to eject (every disk whose ejectable is true)")
    }

    /// Quits politely and reopens.
    public static func restartApp(bundleID: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let url = app.bundleURL else { return }
        app.terminate()
        DispatchQueue.global().async {
            for _ in 0..<50 where !app.isTerminated { usleep(100_000) }
            DispatchQueue.main.async {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    // MARK: Network info

    /// The Mac's local IPv4 address on Wi-Fi/Ethernet.
    public static func localIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var best: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            if name == "en0" { return ip }
            best = best ?? ip
        }
        return best
    }
}
