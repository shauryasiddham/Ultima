import AVFoundation
import Speech
import ObjCSafety

/// Turns your voice into text while you hold the talk key. Uses Apple's on-device recognition when the
/// Mac supports it, so audio never leaves the Mac. Reports a live transcript and the microphone level.
final class SpeechListener {
    var onTranscript: (String) -> Void = { _ in }
    var onLevel: (Double) -> Void = { _ in }

    /// Made fresh for every session: an engine kept from before remembers the old microphone's format, and after
    /// AirPods or another mic connect or disconnect, macOS rejects it with an exception that used to crash Ultima.
    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var latest = ""
    private var finished: ((String) -> Void)?
    private var finishWork: DispatchWorkItem?
    private(set) var isListening = false

    enum Access { case granted, denied(String), undetermined }

    /// Asks for the microphone and speech recognition once, then calls back on the main thread.
    static func requestAccess(_ done: @escaping (Access) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { mic in
            guard mic else {
                DispatchQueue.main.async { done(.denied("Jarvis needs the microphone. Allow it in System Settings › Privacy & Security › Microphone.")) }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    status == .authorized ? done(.granted)
                        : done(.denied("Jarvis needs Speech Recognition. Allow it in System Settings › Privacy & Security › Speech Recognition."))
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
        let r = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let r, r.isAvailable else { throw ListenError.unavailable }
        recognizer = r
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = true
        request = req

        engine = AVAudioEngine()
        var node: AVAudioInputNode?
        var hardware: AVAudioFormat?
        _ = ObjCSafety.catching {
            node = engine.inputNode
            hardware = node?.outputFormat(forBus: 0)
        }
        guard let input = node, let format = hardware, format.sampleRate > 0, format.channelCount > 0 else {
            throw ListenError.noMicrophone
        }
        var startError: Error?
        let problem = ObjCSafety.catching {
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                self?.request?.append(buffer)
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

        task = r.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let result {
                    self.latest = result.bestTranscription.formattedString
                    self.onTranscript(self.latest)
                    if result.isFinal { self.deliver() }
                } else if error != nil {
                    self.deliver()
                }
            }
        }
    }

    /// Stops listening and hands back the final text (waits briefly for the last words).
    func finish(_ done: @escaping (String) -> Void) {
        guard isListening else { done(latest); return }
        finished = done
        stopAudio()
        request?.endAudio()
        let w = DispatchWorkItem { [weak self] in self?.deliver() }
        finishWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    func cancel() {
        finished = nil
        stopEverything()
    }

    private func deliver() {
        finishWork?.cancel()
        guard let f = finished else { return }
        finished = nil
        let text = latest
        stopEverything()
        f(text)
    }

    private func stopAudio() {
        _ = ObjCSafety.catching {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        isListening = false
    }

    private func stopEverything() {
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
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
