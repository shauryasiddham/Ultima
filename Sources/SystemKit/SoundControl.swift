import AudioToolbox
import CoreAudio
import Foundation

/// Output volume, mute and microphone mute on the current default devices (Core Audio; no permissions).
public enum SoundControl {

    // MARK: Devices

    public static func defaultDevice(input: Bool) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private static func address(_ selector: AudioObjectPropertySelector, input: Bool) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func getFloat(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, input: Bool) -> Float? {
        var a = address(selector, input: input)
        guard AudioObjectHasProperty(device, &a) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func setFloat(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, input: Bool, _ value: Float) -> Bool {
        var a = address(selector, input: input)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(device, &a), AudioObjectIsPropertySettable(device, &a, &settable) == noErr, settable.boolValue else { return false }
        var v = Float32(value)
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    private static func getMute(_ device: AudioObjectID, input: Bool) -> Bool? {
        var a = address(kAudioDevicePropertyMute, input: input)
        guard AudioObjectHasProperty(device, &a) else { return nil }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    @discardableResult
    private static func setMute(_ device: AudioObjectID, input: Bool, _ muted: Bool) -> Bool {
        var a = address(kAudioDevicePropertyMute, input: input)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(device, &a), AudioObjectIsPropertySettable(device, &a, &settable) == noErr, settable.boolValue else { return false }
        var v = UInt32(muted ? 1 : 0)
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }

    // MARK: Output

    /// 0…1, or nil when the current output (e.g. some HDMI displays) has no volume control.
    public static func volume() -> Double? {
        guard let d = defaultDevice(input: false) else { return nil }
        return getFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: false).map(Double.init)
    }

    public static var canSetVolume: Bool {
        guard let d = defaultDevice(input: false) else { return false }
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: false)
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &settable) == noErr && settable.boolValue
    }

    /// Sets the volume; 0 also mutes and anything above 0 unmutes, like the volume keys do.
    @discardableResult
    public static func setVolume(_ value: Double) -> Bool {
        guard let d = defaultDevice(input: false) else { return false }
        let v = Float(min(1, max(0, value)))
        let ok = setFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: false, v)
        setMute(d, input: false, v == 0)
        return ok
    }

    public static func isMuted() -> Bool {
        guard let d = defaultDevice(input: false) else { return false }
        return getMute(d, input: false) ?? false
    }

    public static func setMuted(_ muted: Bool) {
        guard let d = defaultDevice(input: false) else { return }
        setMute(d, input: false, muted)
    }

    // MARK: Microphone

    private static var savedInputVolume: Float?

    public static func isMicMuted() -> Bool {
        guard let d = defaultDevice(input: true) else { return false }
        if getMute(d, input: true) == true { return true }
        if let v = getFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: true) { return v <= 0.001 }
        return false
    }

    /// Mutes the default microphone (its mute switch if it has one, otherwise its input level).
    public static func setMicMuted(_ muted: Bool) {
        guard let d = defaultDevice(input: true) else { return }
        if setMute(d, input: true, muted) {
            // Some devices keep listening at a low level with mute set; level 0 makes sure.
            if !muted, let v = getFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: true), v <= 0.001 {
                _ = setFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: true, savedInputVolume ?? 0.75)
            }
            return
        }
        if muted {
            savedInputVolume = getFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: true)
            _ = setFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: true, 0)
        } else {
            _ = setFloat(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: true, savedInputVolume ?? 0.75)
        }
    }

    // MARK: Change notifications

    /// Calls `changed` on the main queue whenever the output volume, mute or default device changes
    /// (from the keys, Control Center or another app). Keep the returned object alive.
    public static func observe(_ changed: @escaping () -> Void) -> AnyObject {
        Watcher(changed)
    }

    private final class Watcher {
        private let changed: () -> Void
        private var device: AudioObjectID?
        private let block: AudioObjectPropertyListenerBlock
        private let deviceBlock: AudioObjectPropertyListenerBlock

        init(_ changed: @escaping () -> Void) {
            self.changed = changed
            block = { _, _ in changed() }
            var deviceChanged: (() -> Void)?
            deviceBlock = { _, _ in deviceChanged?(); changed() }
            deviceChanged = { [weak self] in self?.attach() }
            var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                               mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main, deviceBlock)
            attach()
        }

        private func attach() {
            if let old = device {
                for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                    var a = SoundControl.address(sel, input: false)
                    AudioObjectRemovePropertyListenerBlock(old, &a, .main, block)
                }
            }
            device = SoundControl.defaultDevice(input: false)
            guard let d = device else { return }
            for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                var a = SoundControl.address(sel, input: false)
                if AudioObjectHasProperty(d, &a) { AudioObjectAddPropertyListenerBlock(d, &a, .main, block) }
            }
        }
    }
}
