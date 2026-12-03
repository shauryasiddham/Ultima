import AppKit
import SwiftUI
import SystemKit
import DesignSystem
import UltimaCore

/// Volume, brightness, keyboard light, microphone and system switches shown in the island,
/// plus the speed test, cleaning mode and "Bluetooth off while asleep". Saved choices live in UserDefaults.
public final class SystemControls: ObservableObject {
    public enum SpeedTest: Equatable {
        case idle, running
        case done(down: Double, up: Double, latency: Double?)   // Mbps, Mbps, ms
        case failed(String)
    }

    @Published public private(set) var volume: Double = 0.5
    @Published public private(set) var muted = false
    @Published public private(set) var volumeAvailable = true
    @Published public private(set) var brightness: Double?
    @Published public private(set) var keyboard: Double?
    @Published public private(set) var micMuted = false
    @Published public private(set) var bluetoothOn: Bool?
    @Published public private(set) var darkMode = false
    @Published public private(set) var keepAwake = false
    @Published public private(set) var speed: SpeedTest = .idle
    @Published public private(set) var keyTapActive = false

    // Settings
    private let defaults = UserDefaults.standard
    /// Show Ultima's volume and brightness pop-ups instead of Apple's (needs Accessibility).
    @Published public var replaceSystemHUD: Bool { didSet { defaults.set(replaceSystemHUD, forKey: "controlsReplaceHUD"); onSettingsChanged() } }
    @Published public var bluetoothOffWhileAsleep: Bool { didSet { defaults.set(bluetoothOffWhileAsleep, forKey: "controlsBluetoothSleep") } }
    /// Cleaning mode ends by itself after this many minutes.
    @Published public var cleaningMinutes: Double { didSet { defaults.set(cleaningMinutes, forKey: "controlsCleaningMinutes") } }
    @Published public var deviceAlerts: Bool { didSet { defaults.set(deviceAlerts, forKey: "controlsDeviceAlerts"); onSettingsChanged() } }

    /// Set by the app: asks for Accessibility (with an explanation) when a feature needs it.
    public var requestAccessibility: () -> Void = {}
    /// Set by the app: re-applies settings that start or stop things (key tap, device alerts).
    public var onSettingsChanged: () -> Void = {}
    /// False for test launches: nothing that could show a macOS permission prompt (Bluetooth) runs.
    public var allowPrompts = true

    weak var model: IslandModel?
    private var soundWatcher: AnyObject?
    private var blocker = KeyboardBlocker()
    private var cleaningWork: DispatchWorkItem?
    private var lastKeyChange = Date.distantPast
    /// The last level Ultima set for each control. Hardware reads back a slightly different number, and the
    /// display fades to a new brightness over a moment, so a fresh key press continues from this instead.
    private var lastSet: [IslandModel.HUD.Kind: (value: Double, at: Date)] = [:]
    private var speedProcess: Process?
    private var observers: [NSObjectProtocol] = []

    public init() {
        replaceSystemHUD = defaults.object(forKey: "controlsReplaceHUD") as? Bool ?? true
        bluetoothOffWhileAsleep = defaults.object(forKey: "controlsBluetoothSleep") as? Bool ?? true
        cleaningMinutes = defaults.object(forKey: "controlsCleaningMinutes") as? Double ?? 2
        deviceAlerts = defaults.object(forKey: "controlsDeviceAlerts") as? Bool ?? true
    }

    public func start() {
        refresh()
        soundWatcher = SoundControl.observe { [weak self] in self?.soundChanged() }
        watchSleep()
    }

    /// Re-reads everything (cheap; called when the island opens).
    public func refresh() {
        let v = SoundControl.volume()
        volumeAvailable = v != nil
        if let v, abs(v - volume) > 0.001 { volume = v }
        let m = SoundControl.isMuted()
        if m != muted { muted = m }
        let b = DisplayBrightness.get()
        if b != brightness { brightness = b }
        let k = KeyboardBacklight.get()
        if k != keyboard { keyboard = k }
        let mic = SoundControl.isMicMuted()
        if mic != micMuted { micMuted = mic }
        let dark = Self.isDarkMode()
        if dark != darkMode { darkMode = dark }
        if SystemToggles.isKeepingAwake != keepAwake { keepAwake = SystemToggles.isKeepingAwake }
    }

    /// Reading Bluetooth's state needs Bluetooth permission, so it's read only when the Controls page shows.
    public func refreshBluetooth() {
        guard allowPrompts else { return }
        let bt = SystemToggles.isBluetoothOn()
        if bt != bluetoothOn { bluetoothOn = bt }
    }

    public func setKeyTapActive(_ active: Bool) {
        if keyTapActive != active { keyTapActive = active }
    }

    private func soundChanged() {
        let before = volume, wasMuted = muted
        volumeAvailable = SoundControl.volume() != nil
        volume = SoundControl.volume() ?? volume
        muted = SoundControl.isMuted()
        // When Ultima isn't catching the keys itself, still animate changes made elsewhere (keys, Control Center).
        let changed = abs(volume - before) > 0.001 || muted != wasMuted
        let ours = Date().timeIntervalSince(lastKeyChange) < 0.4
        if changed && !ours && !keyTapActive && replaceSystemHUD, let model, !model.expanded {
            model.showHUD(.volume, value: muted ? 0 : volume, muted: muted)
        }
    }

    // MARK: Volume

    public func setVolume(_ value: Double, hud: Bool = false) {
        lastKeyChange = Date()
        let v = min(1, max(0, value))
        guard SoundControl.setVolume(v) else { volumeAvailable = false; return }
        lastSet[.volume] = (v, Date())
        volume = v
        muted = v == 0
        if hud { model?.showHUD(.volume, value: v, muted: muted) }
    }

    /// Returns false when the current output has no volume control (macOS then handles the key).
    @discardableResult
    public func stepVolume(up: Bool, fine: Bool) -> Bool {
        guard SoundControl.canSetVolume else { return false }
        let step = fine ? 1.0 / 64 : 1.0 / 16
        let current = muted ? 0 : remembered(.volume, SoundControl.volume() ?? volume)
        setVolume(LevelStep.next(from: current, up: up, step: step), hud: true)
        return true
    }

    public func toggleMute(hud: Bool = false) {
        lastKeyChange = Date()
        let m = !SoundControl.isMuted()
        SoundControl.setMuted(m)
        if !m && (SoundControl.volume() ?? 0) == 0 { _ = SoundControl.setVolume(1.0 / 16) }
        muted = m
        volume = SoundControl.volume() ?? volume
        if hud { model?.showHUD(.volume, value: m ? 0 : volume, muted: m) }
    }

    // MARK: Brightness

    public func setBrightness(_ value: Double, hud: Bool = false) {
        let v = min(1, max(0, value))
        guard DisplayBrightness.set(v) else { return }
        lastSet[.brightness] = (v, Date())
        brightness = v
        if hud { model?.showHUD(.brightness, value: v) }
    }

    @discardableResult
    public func stepBrightness(up: Bool, fine: Bool) -> Bool {
        guard DisplayBrightness.builtInIsActive, let read = DisplayBrightness.get() else { return false }
        let step = fine ? 1.0 / 64 : 1.0 / 16
        setBrightness(LevelStep.next(from: remembered(.brightness, read), up: up, step: step), hud: true)
        return true
    }

    public func setKeyboard(_ value: Double, hud: Bool = false) {
        let v = min(1, max(0, value))
        guard KeyboardBacklight.set(v) else { return }
        lastSet[.keyboard] = (v, Date())
        keyboard = v
        if hud { model?.showHUD(.keyboard, value: v) }
    }

    @discardableResult
    public func stepKeyboard(up: Bool?, fine: Bool) -> Bool {
        guard let read = KeyboardBacklight.get() else { return false }
        let current = remembered(.keyboard, read)
        let step = fine ? 1.0 / 64 : 1.0 / 16
        let target: Double
        switch up {
        case let up?: target = LevelStep.next(from: current, up: up, step: step)
        case nil: target = current > 0 ? 0 : 0.5
        }
        setKeyboard(target, hud: true)
        return true
    }

    /// What a key press should continue from: Ultima's own last level if it was set recently and the
    /// hardware still agrees roughly (nobody else changed it since), otherwise what the hardware reports.
    private func remembered(_ kind: IslandModel.HUD.Kind, _ read: Double) -> Double {
        guard let last = lastSet[kind], Date().timeIntervalSince(last.at) < 4, abs(last.value - read) < 0.1 else { return read }
        return last.value
    }

    // MARK: Switches

    public func toggleMic() {
        SoundControl.setMicMuted(!micMuted)
        micMuted = SoundControl.isMicMuted()
        model?.showHUD(.mic, value: micMuted ? 0 : 1, muted: micMuted)
    }

    public func toggleBluetooth() {
        guard allowPrompts else { return }
        let target = !(SystemToggles.isBluetoothOn() ?? true)
        SystemToggles.setBluetooth(target)
        bluetoothOn = target
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.bluetoothOn = SystemToggles.isBluetoothOn() }
    }

    public func toggleDarkMode() {
        darkMode.toggle()
        SystemActions.toggleDarkMode()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.darkMode = Self.isDarkMode() }
    }

    public func toggleKeepAwake() {
        SystemToggles.toggleKeepAwake()
        keepAwake = SystemToggles.isKeepingAwake
    }

    static func isDarkMode() -> Bool {
        (CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String) == "Dark"
    }

    // MARK: Speed test (Apple's built-in networkQuality tool; nothing to install)

    public func runSpeedTest() {
        guard speed != .running else { return }
        speed = .running
        let activity = model?.beginActivity("Testing your internet speed", symbol: "speedometer")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
            p.arguments = ["-c"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            var result: SpeedTest = .failed("Couldn't run the speed test.")
            do {
                try p.run()
                DispatchQueue.main.async { self?.speedProcess = p }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let down = (json["dl_throughput"] as? NSNumber)?.doubleValue,
                   let up = (json["ul_throughput"] as? NSNumber)?.doubleValue {
                    let rtt = (json["base_rtt"] as? NSNumber)?.doubleValue
                    result = .done(down: down / 1_000_000, up: up / 1_000_000, latency: rtt)
                } else if p.terminationStatus != 0 {
                    result = .failed("No internet connection?")
                }
            } catch {}
            DispatchQueue.main.async {
                guard let self else { return }
                self.speedProcess = nil
                self.speed = result
                if let activity { self.model?.endActivity(activity) }
                switch result {
                case .done(let down, let up, _):
                    self.model?.showToast(symbol: "speedometer", tint: .green, title: "\(Self.mbps(down)) down · \(Self.mbps(up)) up",
                                          subtitle: "Internet speed", duration: 6)
                case .failed(let message):
                    self.model?.showToast(symbol: "wifi.exclamationmark", tint: .orange, title: "Speed test failed", subtitle: message)
                default: break
                }
            }
        }
    }

    public static func mbps(_ value: Double) -> String {
        value >= 100 ? "\(Int(value.rounded())) Mbps" : String(format: "%.1f Mbps", value)
    }

    // MARK: Cleaning mode

    public var isCleaning: Bool { model?.cleaning != nil }

    public func startCleaning() {
        guard !isCleaning else { return }
        guard blocker.start() else { requestAccessibility(); return }
        let duration = max(30, cleaningMinutes * 60)
        model?.close()
        withAnimation(Motion.island) { model?.cleaning = IslandModel.Cleaning(ends: Date().addingTimeInterval(duration)) }
        model?.startClock()
        Haptics.confirm()
        let work = DispatchWorkItem { [weak self] in self?.stopCleaning() }
        cleaningWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    public func addCleaningTime(_ seconds: TimeInterval = 60) {
        guard let c = model?.cleaning else { return }
        let ends = c.ends.addingTimeInterval(seconds)
        withAnimation(Motion.snappy) { model?.cleaning = IslandModel.Cleaning(ends: ends) }
        cleaningWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stopCleaning() }
        cleaningWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + ends.timeIntervalSinceNow, execute: work)
    }

    public func stopCleaning() {
        cleaningWork?.cancel()
        cleaningWork = nil
        blocker.stop()
        guard model?.cleaning != nil else { return }
        withAnimation(Motion.island) { model?.cleaning = nil }
        model?.showToast(symbol: "keyboard", tint: .green, title: "Keyboard is back on", duration: 2.5)
    }

    // MARK: Bluetooth off while asleep

    private func watchSleep() {
        // If Ultima quit or crashed while the Mac slept, put Bluetooth back now.
        if allowPrompts && defaults.bool(forKey: "bluetoothOffForSleep") {
            SystemToggles.setBluetooth(true)
            defaults.set(false, forKey: "bluetoothOffForSleep")
        }
        let wnc = NSWorkspace.shared.notificationCenter
        observers.append(wnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.allowPrompts, self.bluetoothOffWhileAsleep, SystemToggles.isBluetoothOn() == true else { return }
            self.defaults.set(true, forKey: "bluetoothOffForSleep")
            self.defaults.synchronize()
            SystemToggles.setBluetooth(false)
        })
        observers.append(wnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.defaults.bool(forKey: "bluetoothOffForSleep") else { return }
            SystemToggles.setBluetooth(true)
            self.defaults.set(false, forKey: "bluetoothOffForSleep")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.bluetoothOn = SystemToggles.isBluetoothOn() }
        })
    }

    /// Called when Ultima quits: never leave the keyboard blocked or Bluetooth off.
    public func shutDown() {
        blocker.stop()
        speedProcess?.terminate()
        if defaults.bool(forKey: "bluetoothOffForSleep") {
            SystemToggles.setBluetooth(true)
            defaults.set(false, forKey: "bluetoothOffForSleep")
        }
    }
}
