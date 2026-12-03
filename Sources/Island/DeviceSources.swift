import AppKit
import IOBluetooth
import IOKit.ps
import SwiftUI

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
        // Headphones report their battery a moment after connecting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            let battery = Self.battery(of: device)
            self?.model?.showToast(symbol: Self.symbol(for: device), tint: .blue, title: device.name ?? "Bluetooth device",
                                   subtitle: "Connected", duration: 3.5, ring: battery.map { Double($0) / 100 })
        }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let key = device.addressString ?? device.name ?? ""
        disconnectNotes[key]?.unregister()
        disconnectNotes[key] = nil
        model?.showToast(symbol: Self.symbol(for: device), tint: .gray, title: device.name ?? "Bluetooth device",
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

    static func symbol(for device: IOBluetoothDevice) -> String {
        let name = (device.name ?? "").lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") { return "beats.headphones" }
        if name.contains("keyboard") { return "keyboard" }
        if name.contains("mouse") { return "magicmouse" }
        if name.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if name.contains("controller") || name.contains("dualsense") || name.contains("xbox") { return "gamecontroller.fill" }
        switch device.deviceClassMajor {
        case 0x04: return "headphones"                 // audio
        case 0x05:                                     // peripheral
            return device.deviceClassMinor & 0x10 != 0 ? "keyboard" : "computermouse.fill"
        case 0x02: return "iphone"                     // phone
        default: return "dot.radiowaves.left.and.right"
        }
    }

    // MARK: Power

    private func powerChanged() {
        guard let b = IslandModel.readBattery() else { return }
        model?.refreshBattery()
        if let last = lastAC, last != b.onAC {
            if b.onAC {
                model?.showToast(symbol: "bolt.fill", tint: .green, title: b.percent >= 100 ? "Fully charged" : "Charging",
                                 subtitle: "\(b.percent)%", duration: 3, ring: Double(b.percent) / 100)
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
