import AVFoundation
import CryptoKit
import Foundation
import SystemKit

/// The natural voice: Kokoro (Apache 2.0), which runs entirely on this Mac. It isn't part of Ultima because it's large;
/// Settings › Jarvis › Voice downloads it once. `VoiceProcess` does the talking.
public final class NaturalVoice: ObservableObject {
    public static let shared = NaturalVoice()

    public struct Choice: Identifiable { public let id: String, name: String; let speaker: Int }
    /// The American men among its voices. The first is the one "Automatic" uses.
    public static let choices = [
        Choice(id: "natural.michael", name: "Michael (natural, calm)", speaker: 16),
        Choice(id: "natural.fenrir", name: "Fenrir (natural, sharper)", speaker: 14),
        Choice(id: "natural.adam", name: "Adam (natural, plain)", speaker: 11),
        Choice(id: "natural.puck", name: "Puck (natural, lively)", speaker: 18),
        Choice(id: "natural.onyx", name: "Onyx (natural, very deep)", speaker: 17),
    ]

    public enum State: Equatable { case missing, downloading(Double), unpacking, ready, failed(String) }
    @Published public private(set) var state: State

    /// Exactly these files, whatever the websites may serve later.
    private struct Part { let name: String, url: String, sha: String, size: Double, keep: [String] }
    private static let parts = [
        Part(name: "engine",
             url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.8/sherpa-onnx-v1.13.8-osx-arm64-shared-lib.tar.bz2",
             sha: "ae77050cdae565496059d96f5ab33d77b397a0864282a4e4a26e3b3b3effb948", size: 9,
             keep: ["lib/libsherpa-onnx-c-api.dylib", "lib/libonnxruntime.dylib"]),
        Part(name: "kokoro",
             url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_0.tar.bz2",
             sha: "554078e536e7f426be00f3bda601307dbc26b3baa3607af962abe61fe167c25c", size: 349,
             keep: ["model.onnx", "voices.bin", "tokens.txt", "espeak-ng-data", "lexicon-us-en.txt", "LICENSE"]),
    ]

    static let folder = AppPaths.support.appendingPathComponent("Voice", isDirectory: true)
    private static let mark = folder.appendingPathComponent("ready-2")
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: mark.path) }

    private var task: Task<Void, Never>?

    private init() { state = Self.isInstalled ? .ready : .missing }

    public func install() {
        guard task == nil, state != .ready else { return }
        state = .downloading(0)
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let problem = await Self.fetch { s in DispatchQueue.main.async { if self?.task != nil { self?.state = s } } }
            DispatchQueue.main.async {
                guard let self, self.task != nil else { return }
                self.task = nil
                self.state = problem.map { .failed($0) } ?? .ready
            }
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
        state = .missing
    }

    public func remove() {
        cancel()
        VoiceProcess.shared.close()
        try? FileManager.default.removeItem(at: Self.folder)
    }

    /// Returns what went wrong, in words for the user.
    private static func fetch(_ tell: @escaping (State) -> Void) async -> String? {
        let fm = FileManager.default
        let work = AppPaths.support.appendingPathComponent("Voice-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? fm.removeItem(at: work) }
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            if let free = try work.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               free < 1_500_000_000 { return "There isn't enough free space on your Mac. The voice needs about 1.5 GB while it installs." }
            let total = parts.reduce(0) { $0 + $1.size }
            var before = 0.0
            for p in parts {
                let archive = work.appendingPathComponent(p.name + ".tar.bz2")
                let start = before
                try await Download.get(URL(string: p.url)!, to: archive) { tell(.downloading((start + $0 * p.size) / total)) }
                before += p.size
                try Task.checkCancellation()
                guard try hash(archive) == p.sha else { return "The download didn't arrive in one piece. Try again." }
            }
            tell(.unpacking)
            for p in parts {
                let box = work.appendingPathComponent(p.name + "-box"), out = work.appendingPathComponent("done/" + p.name)
                try fm.createDirectory(at: box, withIntermediateDirectories: true)
                try fm.createDirectory(at: out, withIntermediateDirectories: true)
                let tar = Process()
                tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tar.arguments = ["-xjf", work.appendingPathComponent(p.name + ".tar.bz2").path, "-C", box.path, "--strip-components", "1"]
                try tar.run()
                tar.waitUntilExit()
                guard tar.terminationStatus == 0 else { return "The voice couldn't be unpacked. Try again." }
                for k in p.keep { try fm.moveItem(at: box.appendingPathComponent(k), to: out.appendingPathComponent((k as NSString).lastPathComponent)) }
                try fm.removeItem(at: box)
                try Task.checkCancellation()
            }
            try? fm.removeItem(at: folder)
            try fm.moveItem(at: work.appendingPathComponent("done"), to: folder)
            try Data().write(to: mark)
            return nil
        } catch is CancellationError {
            return "Stopped."
        } catch let e as URLError {
            return "The download stopped: \(e.localizedDescription)"
        } catch {
            return "That didn't work: \(error.localizedDescription)"
        }
    }

    private static func hash(_ file: URL) throws -> String {
        let f = try FileHandle(forReadingFrom: file)
        defer { try? f.close() }
        var h = SHA256()
        while let d = try autoreleasepool(invoking: { try f.read(upToCount: 4 << 20) }), !d.isEmpty { h.update(data: d) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private final class Download: NSObject, URLSessionDownloadDelegate {
        private let to: URL, progress: (Double) -> Void
        private var done: CheckedContinuation<Void, Error>?
        private var problem: Error?
        private init(to: URL, progress: @escaping (Double) -> Void) { self.to = to; self.progress = progress }

        static func get(_ url: URL, to: URL, progress: @escaping (Double) -> Void) async throws {
            let d = Download(to: to, progress: progress)
            let session = URLSession(configuration: .ephemeral, delegate: d, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let task = session.downloadTask(with: url)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { c in d.done = c; task.resume() }
            } onCancel: { task.cancel() }
        }

        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite all: Int64) {
            if all > 0 { progress(Double(n) / Double(all)) }
        }
        func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
            guard (t.response as? HTTPURLResponse)?.statusCode == 200 else { problem = URLError(.badServerResponse); return }
            do { try FileManager.default.moveItem(at: file, to: to) } catch { problem = error }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
            if let e = e ?? problem { done?.resume(throwing: e) } else { done?.resume() }
            done = nil
        }
    }
}

/// The running voice. Started when you begin to talk or type, and closed a little after the last word, because it takes
/// about 800 MB while it's awake.
final class VoiceProcess {
    static let shared = VoiceProcess()
    private static let keep = 45.0

    private final class Request {
        let piece: (AVAudioPCMBuffer) -> Void, end: (Bool) -> Void
        var dropped = false, spoke = false
        init(piece: @escaping (AVAudioPCMBuffer) -> Void, end: @escaping (Bool) -> Void) { self.piece = piece; self.end = end }
    }

    private let queue = DispatchQueue(label: "ultima.voice", qos: .userInitiated)
    private var process: Process?
    private var input: FileHandle?
    private var inbox = Data()
    private var waiting: [Request] = []
    private var lastUse = Date()

    func getReady() { queue.async { self.touch(); _ = self.start() } }

    /// Pieces arrive sentence by sentence, then `end` (false if nothing could be said). Both on the voice's queue.
    func say(_ text: String, speaker: Int, speed: Double, piece: @escaping (AVAudioPCMBuffer) -> Void, end: @escaping (Bool) -> Void) {
        queue.async {
            self.touch()
            self.drop()
            guard self.start() else { return end(false) }
            let r = Request(piece: piece, end: end)
            self.waiting.append(r)
            let line = text.components(separatedBy: .newlines).joined(separator: " ")
            self.send(String(format: "%d %.2f ", speaker, speed) + line + "\n")
            self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                // Nothing at all after 8 s: something is wrong, so let the Apple voice do it.
                guard let self, self.waiting.contains(where: { $0 === r }), !r.dropped, !r.spoke else { return }
                self.shut()
            }
        }
    }

    func stop() { queue.async { if self.waiting.contains(where: { !$0.dropped }) { self.drop(); self.send("\n") } } }
    func close() { queue.async { self.drop(); self.shut() } }

    private func drop() { waiting.forEach { $0.dropped = true } }

    private func touch() {
        lastUse = Date()
        queue.asyncAfter(deadline: .now() + Self.keep + 1) { [weak self] in
            guard let self, Date().timeIntervalSince(self.lastUse) > Self.keep, self.waiting.isEmpty else { return }
            self.shut()
        }
    }

    private func start() -> Bool {
        if process?.isRunning == true { return true }
        guard NaturalVoice.isInstalled else { return false }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/UltimaVoice")
        p.arguments = [NaturalVoice.folder.appendingPathComponent("engine").path, NaturalVoice.folder.appendingPathComponent("kokoro").path]
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        p.qualityOfService = .userInitiated
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // it may have closed: not a reason to crash
        o.fileHandleForReading.readabilityHandler = { [weak self, weak p] f in
            let d = f.availableData
            if d.isEmpty { f.readabilityHandler = nil }
            self?.queue.async {
                guard let self, let p, self.process === p else { return }
                if d.isEmpty { self.shut() } else { self.inbox.append(d); self.read() }
            }
        }
        do { try p.run() } catch { return false }
        inbox = Data()
        process = p
        input = i.fileHandleForWriting
        return true
    }

    private func send(_ s: String) { try? input?.write(contentsOf: Data(s.utf8)) }

    private func shut() {
        let p = process, left = waiting
        process = nil; waiting = []; inbox = Data()
        try? input?.close()
        input = nil
        if let p, p.isRunning { p.terminate() }
        for r in left where !r.dropped { r.end(r.spoke) }
    }

    private func read() {
        while inbox.count >= 8 {
            let head = inbox.prefix(8).withUnsafeBytes { ($0.loadUnaligned(as: Int32.self), $0.loadUnaligned(fromByteOffset: 4, as: Int32.self)) }
            let n = Int(head.0), size = 8 + n * 4
            guard n >= 0, n < 24000 * 120, head.1 > 0 else { return shut() }
            guard inbox.count >= size else { return }
            let r = waiting.first
            if n == 0 {
                if r != nil { waiting.removeFirst() }
                touch()
                if let r, !r.dropped { r.end(r.spoke) }
            } else if let r, !r.dropped, let format = AVAudioFormat(standardFormatWithSampleRate: Double(head.1), channels: 1),
                      let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let out = b.floatChannelData?[0] {
                inbox.withUnsafeBytes { raw in _ = memcpy(out, raw.baseAddress! + 8, n * 4) }
                b.frameLength = AVAudioFrameCount(n)
                r.spoke = true
                r.piece(b)
            }
            inbox = Data(inbox.dropFirst(size))
        }
    }
}
