import AVFoundation
import Speech
import ObjCSafety
import UltimaCore

/// Listens while you hold the talk key and hands the sound to Apple's dictation (see Dictation.swift), which runs
/// on this Mac when it can. Reports a live transcript and the microphone level.
final class SpeechListener {
    var onTranscript: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }

    /// Made fresh for every session: an engine kept from before remembers the old microphone's format, and after
    /// AirPods or another mic connect or disconnect, macOS rejects it with an exception that used to crash Ultima.
    private var engine = AVAudioEngine()
    private var dictation: Dictation?
    /// The language you speak; nil follows the Mac's.
    var locale: Locale = .current
    /// Use the Mac's own microphone instead of a Bluetooth one.
    var avoidBluetoothMic = true
    /// People let go while still finishing the last word.
    static let tail: TimeInterval = 0.35
    private var latest = ""
    private var finished: ((DictationText.Heard) -> Void)?
    private var finishWork: DispatchWorkItem?
    private var tapped = false
    private(set) var isListening = false

    enum Access { case granted, denied(String), undetermined }

    /// Asks for the microphone and speech recognition once, then calls back on the main thread.
    static func requestAccess(_ done: @escaping (Access) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { mic in
            guard mic else {
                DispatchQueue.main.async { done(.denied("\(Persona.current.name) needs the microphone. Allow it in System Settings › Privacy & Security › Microphone.")) }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    status == .authorized ? done(.granted)
                        : done(.denied("\(Persona.current.name) needs Speech Recognition. Allow it in System Settings › Privacy & Security › Speech Recognition."))
                }
            }
        }
    }

    static var hasAccess: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    func start() throws {
        stopEverything()
        latest = ""
        engine = AVAudioEngine()
        var node: AVAudioInputNode?
        var hardware: AVAudioFormat?
        _ = ObjCSafety.catching {
            node = engine.inputNode
            if avoidBluetoothMic, var mic = Microphone.betterThanBluetooth(), let unit = node?.audioUnit {
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &mic, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
            hardware = node?.outputFormat(forBus: 0)
        }
        guard let input = node, let format = hardware, format.sampleRate > 0, format.channelCount > 0 else {
            throw ListenError.noMicrophone
        }
        guard let dictation = Self.makeDictation(locale) else { throw ListenError.unavailable }
        self.dictation = dictation
        dictation.onText = { [weak self] text in
            guard let self else { return }
            self.latest = text
            self.onTranscript(text)
        }
        var startError: Error?
        let problem = ObjCSafety.catching {
            tapped = true
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                dictation.append(buffer)
                let level = Self.level(buffer)
                DispatchQueue.main.async { self?.onLevel(level) }
            }
            engine.prepare()
            do { try engine.start() } catch { startError = error }
        }
        if problem != nil || startError != nil {
            stopEverything()
            throw ListenError.microphoneBusy
        }
        isListening = true
    }

    static func makeDictation(_ locale: Locale) -> Dictation? {
        if #available(macOS 26.0, *), let setup = ModernDictation.ready { return ModernDictation(setup, words: Vocabulary.words) }
        return ClassicDictation(locale, words: Vocabulary.words)
    }

    /// Stops listening a moment after the key is released and hands back the final text.
    func finish(_ done: @escaping (DictationText.Heard) -> Void) {
        guard isListening else { done(.init(text: latest)); return }
        isListening = false
        finished = done
        let w = DispatchWorkItem { [weak self] in
            guard let self, let d = self.dictation else { return }
            self.stopAudio()
            d.finish { [weak self] in self?.deliver() }
            // Never keep you waiting if it doesn't settle: what it has so far is usually right.
            let limit = DispatchWorkItem { [weak self] in self?.deliver() }
            self.finishWork = limit
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: limit)
        }
        finishWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tail, execute: w)
    }

    func cancel() {
        finished = nil
        stopEverything()
    }

    private func deliver() {
        finishWork?.cancel()
        guard let f = finished else { return }
        finished = nil
        let heard = DictationText.choose(latest, dictation?.second ?? "")
        stopEverything()
        f(heard)
    }

    private func stopAudio() {
        _ = ObjCSafety.catching {
            // Asking for the input node of an engine that never listened would open the microphone.
            guard tapped else { return }
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
            tapped = false
        }
        isListening = false
    }

    private func stopEverything() {
        stopAudio()
        finishWork?.cancel()
        dictation?.cancel()
        dictation = nil
    }

    /// Loudness 0…1 from a buffer (RMS in decibels, -50 dB = silent).
    private static func level(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 1e-7))
        return Double(min(1, max(0, (db + 50) / 45)))
    }

    enum ListenError: LocalizedError {
        case unavailable, noMicrophone, microphoneBusy
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Speech recognition isn't available right now."
            case .noMicrophone: return "No microphone found."
            case .microphoneBusy: return "The microphone just changed or is busy. Try again in a moment."
            }
        }
    }
}
