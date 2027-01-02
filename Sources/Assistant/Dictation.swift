import AppKit
import AVFoundation
import Contacts
import CoreAudio
import IOKit
import Speech
import SystemKit
import UltimaCore

/// Turns sound into text. Fed by the microphone (or by a file in tests).
protocol Dictation: AnyObject {
    /// The whole transcript so far, on the main thread.
    var onText: (String) -> Void { get set }
    /// A second opinion on the same speech, if there is one. Read it after `finish`.
    var second: String { get }
    /// Called on the audio thread.
    func append(_ buffer: AVAudioPCMBuffer)
    /// No more sound is coming: calls back once, on the main thread, when the text is settled.
    func finish(_ done: @escaping () -> Void)
    func cancel()
}

/// The names Jarvis should expect to hear: your apps, and your contacts if Ultima may already see them.
/// Kept in memory only and used on this Mac.
enum Vocabulary {
    private static let queue = DispatchQueue(label: "ultima.vocabulary", qos: .utility)
    private(set) static var words: [String] = ["Jarvis", "Ultron", "Ultima"]
    private(set) static var apps: [String] = []
    private static var loaded: Date?

    /// Reads the names again if that hasn't happened in the last ten minutes. Call on the main thread.
    static func refresh() {
        if let l = loaded, Date().timeIntervalSince(l) < 600 { return }
        loaded = Date()
        let people = Permission.contacts.isGranted
        queue.async {
            let found = Apps.installedNames()
            // Apple's own apps are ordinary words it knows already; a shorter list makes the unusual names count for more.
            let unusual = Apps.installedNames(appleToo: false)
            let names = people ? contactNames() : []
            let all = DictationText.vocabulary([["Jarvis", "Ultron", "Ultima"], unusual, names], limit: 250)
            DispatchQueue.main.async { apps = found; words = all }
        }
    }

    private static func contactNames() -> [String] {
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey] as [CNKeyDescriptor]
        var out: [String] = []
        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, stop in
            out += [c.givenName, c.nickname, c.familyName]
            if out.count > 1500 { stop.pointee = true }
        }
        return out
    }
}

/// Apple's newer dictation engine (macOS 26 and later). Runs on this Mac, keeps what you said before a pause, and
/// takes a list of names to expect. In a comparison on noisy recordings it beat the other Apple engines.
@available(macOS 26.0, *)
final class ModernDictation: Dictation {
    /// What's needed to start at once; worked out ahead of time because finding it (or downloading it) takes a while.
    struct Setup { let locale: Locale; let helper: Locale?; let format: AVAudioFormat }
    private(set) static var ready: Setup?
    private static var preparing: String?

    /// Gets the language ready, downloading it from Apple once if this Mac doesn't have it. Call on the main thread.
    static func prepare(_ wanted: Locale, done: @escaping (Bool) -> Void = { _ in }) {
        let id = wanted.identifier
        preparing = id
        Task {
            var setup: Setup?
            var locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted)
            if locale == nil { locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) }
            if let locale {
                let t = transcriber(locale)
                do {
                    if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await r.downloadAndInstall() }
                    if let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) { setup = Setup(locale: locale, helper: nil, format: f) }
                } catch {}
                // The second listener is a bonus: without it the first works alone.
                if setup != nil, SpeechTranscriber.isAvailable, let l = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
                    let both: [any SpeechModule] = [t, helper(l)]
                    do {
                        if let r = try await AssetInventory.assetInstallationRequest(supporting: both) { try await r.downloadAndInstall() }
                        if let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: both) { setup = Setup(locale: locale, helper: l, format: f) }
                    } catch {}
                }
            }
            let result = setup
            await MainActor.run {
                guard preparing == id else { return }   // the language was changed meanwhile
                ready = result
                done(result != nil)
            }
        }
    }

    /// Apple's US English is clearly better than its other kinds of English, also for other accents: on 24 noisy
    /// recordings (American, British, Australian and Indian voices) it got 2% of words wrong, Singapore English 7%.
    static func best(for mac: Locale) -> Locale { mac.language.languageCode == .english ? Locale(identifier: "en_US") : mac }

    static func languages() async -> [Locale] { await Array(DictationTranscriber.supportedLocales) }

    private static func transcriber(_ l: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: l, contentHints: [], transcriptionOptions: [.punctuation],
                             reportingOptions: [.volatileResults], attributeOptions: [])
    }

    private static func helper(_ l: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    }

    var onText: (String) -> Void = { _ in }
    var second: String { other.text }
    private var other = DictationText()
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private var work: Task<Void, Never>?
    private var text = DictationText()
    private var converter: AVAudioConverter?   // audio thread only
    private var ended = false
    private var done: (() -> Void)?

    init(_ setup: Setup, words: [String]) {
        format = setup.format
        let t = Self.transcriber(setup.locale)
        let h = setup.helper.map(Self.helper)
        let a = SpeechAnalyzer(modules: h.map { [t, $0] } ?? [t])
        analyzer = a
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation   // sound waits here until the engine is running, so the first word isn't lost
        work = Task { [weak self] in
            do {
                let context = AnalysisContext()
                context.contextualStrings[.general] = words
                try await a.setContext(context)
                try await a.start(inputSequence: stream)
                let helping = Task { [weak self] in
                    guard let h else { return }
                    do {
                        for try await r in h.results where r.isFinal {
                            let piece = String(r.text.characters)
                            await MainActor.run { self?.other.add(piece, final: true) }
                        }
                    } catch {}
                }
                for try await r in t.results {
                    let piece = String(r.text.characters), final = r.isFinal
                    await MainActor.run {
                        guard let self, !self.ended else { return }
                        self.text.add(piece, final: final)
                        self.onText(self.text.text)
                    }
                }
                await helping.value
            } catch {}
            await MainActor.run { self?.end() }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter else { return }
        let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    func finish(_ done: @escaping () -> Void) {
        guard !ended else { done(); return }
        self.done = done
        input.finish()
        let a = analyzer
        Task { try? await a.finalizeAndFinishThroughEndOfInput() }
    }

    func cancel() {
        done = nil
        ended = true
        input.finish()
        work?.cancel()
        let a = analyzer
        Task { await a.cancelAndFinishNow() }
    }

    private func end() {
        guard !ended else { return }
        ended = true
        done?()
        done = nil
    }
}

/// The older recogniser, for macOS 14 and 15 and for languages the newer one doesn't have.
final class ClassicDictation: Dictation {
    var onText: (String) -> Void = { _ in }
    let second = ""
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private let recognizer: SFSpeechRecognizer
    private var done: (() -> Void)?
    private var ended = false

    init?(_ locale: Locale, words: [String]) {
        let r = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let r, r.isAvailable else { return nil }
        recognizer = r
        request.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        request.contextualStrings = Array(words.prefix(100))
        task = r.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, !self.ended else { return }
                if let result { self.onText(result.bestTranscription.formattedString) }
                if result?.isFinal == true || error != nil { self.end() }
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }

    func finish(_ done: @escaping () -> Void) {
        guard !ended else { done(); return }
        self.done = done
        request.endAudio()
    }

    func cancel() {
        done = nil
        ended = true
        task?.cancel()
    }

    private func end() {
        ended = true
        done?()
        done = nil
    }
}

/// Picks the microphone. Bluetooth headphones switch to phone-call quality when their microphone is used, and take
/// a second to do it, so the Mac's own microphone hears you better (and your music keeps its quality).
enum Microphone {
    /// The Mac's own microphone, if macOS is set to a Bluetooth one and the lid is open. Otherwise nil: use the usual one.
    static func betterThanBluetooth() -> AudioDeviceID? {
        guard let current = defaultInput(), isBluetooth(transport(current)), !lidClosed else { return nil }
        return devices().first { transport($0) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) }
    }

    private static func isBluetooth(_ t: UInt32) -> Bool { t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE }

    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultInput() -> AudioDeviceID? {
        var a = address(kAudioHardwarePropertyDefaultInputDevice), id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }

    private static func devices() -> [AudioDeviceID] {
        var a = address(kAudioHardwarePropertyDevices), size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr ? ids : []
    }

    private static func transport(_ id: AudioDeviceID) -> UInt32 {
        var a = address(kAudioDevicePropertyTransportType), t = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &t) == noErr ? t : 0
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var a = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput), size = UInt32(0)
        return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr && size > 0
    }

    private static var lidClosed: Bool {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard s != 0 else { return false }
        defer { IOObjectRelease(s) }
        return IORegistryEntryCreateCFProperty(s, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }
}
