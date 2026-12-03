import AppKit
import IOBluetooth
import IOKit.ps
import SwiftUI
import UltimaCore

/// Animated alerts in the island when things connect: Bluetooth devices (with their battery when
/// they report it), the charger, low battery, and USB drives. All event-driven, no polling.
final class DeviceSource: NSObject {
    private weak var model: IslandModel?
    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    private var startedAt = Date()
    private var powerSource: CFRunLoopSource?
    private var lastAC: Bool?
    private var warnedLevels = Set<Int>()
    private var observers: [NSObjectProtocol] = []
    private(set) var running = false

    init(model: IslandModel) {
        self.model = model
    }

    func start() {
        guard !running else { return }
        running = true
        startedAt = Date()
        // Bluetooth: macOS calls back for devices that are already connected too; those are ignored (startedAt).
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))

        // Charger and battery level.
        lastAC = IslandModel.readBattery()?.onAC
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<DeviceSource>.fromOpaque(ctx).takeUnretainedValue().powerChanged()
        }, context)?.takeRetainedValue() {
            powerSource = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }

        // Drives.
        let wnc = NSWorkspace.shared.notificationCenter
        observers.append(wnc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] n in
            guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            self?.mounted(url)
        })
    }

    func stop() {
        guard running else { return }
        running = false
        connectNote?.unregister()
        connectNote = nil
        disconnectNotes.values.forEach { $0.unregister() }
        disconnectNotes = [:]
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        powerSource = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
    }

    // MARK: Bluetooth

    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let key = device.addressString ?? device.name ?? UUID().uuidString
        disconnectNotes[key]?.unregister()
        disconnectNotes[key] = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        guard Date().timeIntervalSince(startedAt) > 3 else { return }
        announce(device)
    }

    /// The "connected" alert: shows at once, then fills in the battery ring when the device reports it.
    /// Apple accessories report through IOBluetooth; most other headphones (Baseus, Dyson, Sony…) only
    /// through macOS's Bluetooth report, which is read in the background a couple of seconds later.
    func announce(_ device: IOBluetoothDevice, subtitle: String = "Connected") {
        let name = device.name ?? "Bluetooth device"
        let kind = Self.kind(of: device)
        let tint = Self.tint(kind)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let model = self.model else { return }
            let quick = Self.battery(of: device)
            model.showToast(symbol: DeviceIcon.symbol(kind, name: name), tint: tint, title: name, subtitle: subtitle,
                            duration: 4.5, ring: quick.map { Double($0) / 100 }, pulse: true)
            guard quick == nil, let id = model.currentToastID, let address = device.addressString else { return }
            Self.reportBattery(address: address, after: 1.6) { level in
                guard let level else { return }
                model.updateToast(id, ring: Double(level) / 100)
            }
        }
    }

    static func kind(of device: IOBluetoothDevice) -> DeviceIcon.Kind {
        DeviceIcon.kind(name: device.name ?? "", major: device.deviceClassMajor, minor: device.deviceClassMinor)
    }

    static func tint(_ kind: DeviceIcon.Kind) -> Color {
        switch kind {
        case .earbuds, .headphones: return Color(red: 0.45, green: 0.7, blue: 1)
        case .speaker: return .purple
        case .keyboard, .mouse, .trackpad: return .mint
        case .controller: return .pink
        default: return .blue
        }
    }

    /// Battery from `system_profiler` (off the main thread; about a second). Calls back on the main thread.
    static func reportBattery(address: String, after delay: TimeInterval, done: @escaping (Int?) -> Void) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["-json", "-detailLevel", "basic", "SPBluetoothDataType"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            var level: Int?
            if (try? p.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                level = BluetoothReport.battery(in: data, address: address)
            }
            DispatchQueue.main.async { done(level) }
        }
    }

    /// Settings › Controls › Preview: replays the alert with your most recently used Bluetooth device.
    func preview() {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let audio = devices.filter { [.earbuds, .headphones, .speaker].contains(Self.kind(of: $0)) }
        let pick = (audio.isEmpty ? devices : audio).max { ($0.recentAccessDate() ?? .distantPast) < ($1.recentAccessDate() ?? .distantPast) }
        if let pick {
            announce(pick, subtitle: pick.isConnected() ? "Connected" : "Preview")
        } else {
            model?.showToast(symbol: "headphones", tint: Self.tint(.headphones), title: "Your headphones", subtitle: "Preview",
                             duration: 4.5, ring: 0.8, pulse: true)
        }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let key = device.addressString ?? device.name ?? ""
        disconnectNotes[key]?.unregister()
        disconnectNotes[key] = nil
        let kind = Self.kind(of: device)
        model?.showToast(symbol: DeviceIcon.symbol(kind, name: device.name ?? ""), tint: .gray, title: device.name ?? "Bluetooth device",
                         subtitle: "Disconnected", duration: 2.5)
    }

    /// Battery percentage if the device reports one (AirPods, Magic accessories, many headphones).
    /// These are undocumented properties, so each is checked before it's read.
    static func battery(of device: IOBluetoothDevice) -> Int? {
        var values: [Int] = []
        for key in ["batteryPercentSingle", "batteryPercentCombined", "batteryPercentLeft", "batteryPercentRight"] {
            guard device.responds(to: NSSelectorFromString(key)),
                  let n = device.value(forKey: key) as? NSNumber, n.intValue > 0, n.intValue <= 100 else { continue }
            if key.hasSuffix("Single") || key.hasSuffix("Combined") { return n.intValue }
            values.append(n.intValue)
        }
        return values.min()
    }

    // MARK: Power

    private func powerChanged() {
        guard let b = IslandModel.readBattery() else { return }
        model?.refreshBattery()
        if let last = lastAC, last != b.onAC {
            if b.onAC {
                model?.showToast(symbol: "bolt.fill", tint: .green, title: b.percent >= 100 ? "Fully charged" : "Charging",
                                 subtitle: "\(b.percent)%", duration: 3, ring: Double(b.percent) / 100, pulse: true)
            } else {
                model?.showToast(symbol: "battery.75percent", tint: .white, title: "On battery",
                                 subtitle: "\(b.percent)%", duration: 2.5, ring: Double(b.percent) / 100)
            }
            warnedLevels = []
        }
        lastAC = b.onAC
        if !b.onAC {
            for level in [20, 10, 5] where b.percent <= level && !warnedLevels.contains(level) {
                warnedLevels.insert(level)
                model?.showToast(symbol: "battery.25percent", tint: .red, title: "Battery low",
                                 subtitle: "\(b.percent)% left · plug in soon", duration: 6, ring: Double(b.percent) / 100)
                break
            }
        }
    }

    // MARK: Drives

    private func mounted(_ url: URL) {
        let values = try? url.resourceValues(forKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeLocalizedNameKey])
        guard values?.volumeIsInternal != true, values?.volumeIsRemovable == true || values?.volumeIsEjectable == true else { return }
        let name = values?.volumeLocalizedName ?? url.lastPathComponent
        model?.showToast(symbol: "externaldrive.fill", tint: .orange, title: name, subtitle: "Drive connected",
                         actionTitle: "Eject", duration: 4) {
            try? NSWorkspace.shared.unmountAndEjectDevice(at: url)
        }
    }
}
