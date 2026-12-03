import Foundation
import IOKit

/// Talks to the Mac's System Management Controller (the chip that runs fans and thermal sensors).
///
/// Reading works for any app. Writing (fan control) only works as root, which is why fan control
/// lives in a separate, optional helper. The request/response is a fixed 80-byte C structure; it's
/// handled here as raw bytes at explicit offsets so Swift's struct layout can never get it wrong.
public final class SMC {
    public enum SMCError: Error, CustomStringConvertible {
        case notFound, openFailed(kern_return_t), callFailed(kern_return_t), smcResult(UInt8), badKey(String)
        public var description: String {
            switch self {
            case .notFound: return "AppleSMC not found"
            case .openFailed(let r): return "Couldn't open AppleSMC (\(r))"
            case .callFailed(let r): return "SMC call failed (\(String(format: "0x%x", r)))"
            case .smcResult(let r): return "SMC refused the request (\(r))"
            case .badKey(let k): return "Bad key \(k)"
            }
        }
    }

    public struct KeyInfo: Equatable, Sendable {
        public let size: UInt32
        public let type: String
    }

    // Byte offsets in the C SMCKeyData_t structure.
    private enum Off {
        static let key = 0, dataSize = 28, dataType = 32, result = 40, data8 = 42, data32 = 44, bytes = 48
        static let total = 80
    }
    private enum Cmd: UInt8 { case read = 5, write = 6, keyAtIndex = 8, keyInfo = 9 }

    private var connection: io_connect_t = 0
    private var infoCache: [UInt32: KeyInfo] = [:]
    private let lock = NSLock()

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.notFound }
        defer { IOObjectRelease(service) }
        let r = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard r == kIOReturnSuccess else { throw SMCError.openFailed(r) }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    // MARK: Keys

    public static func code(_ key: String) throws -> UInt32 {
        let chars = Array(key.utf8)
        guard chars.count == 4 else { throw SMCError.badKey(key) }
        return chars.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    public static func name(_ code: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "????"
    }

    // MARK: Low level

    private func call(_ input: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: Off.total)
        var outSize = Off.total
        let r = input.withUnsafeBytes { inPtr in
            output.withUnsafeMutableBytes { outPtr in
                IOConnectCallStructMethod(connection, 2, inPtr.baseAddress, Off.total, outPtr.baseAddress, &outSize)
            }
        }
        guard r == kIOReturnSuccess else { throw SMCError.callFailed(r) }
        guard output[Off.result] == 0 else { throw SMCError.smcResult(output[Off.result]) }
        return output
    }

    private static func put32(_ v: UInt32, into b: inout [UInt8], at o: Int) {
        withUnsafeBytes(of: v) { for i in 0..<4 { b[o + i] = $0[i] } }   // native (little-endian) order
    }

    private static func get32(_ b: [UInt8], at o: Int) -> UInt32 {
        b[o..<o + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    public func info(_ key: String) throws -> KeyInfo {
        try info(code: Self.code(key))
    }

    func info(code: UInt32) throws -> KeyInfo {
        lock.lock(); defer { lock.unlock() }
        if let cached = infoCache[code] { return cached }
        var input = [UInt8](repeating: 0, count: Off.total)
        Self.put32(code, into: &input, at: Off.key)
        input[Off.data8] = Cmd.keyInfo.rawValue
        let out = try call(input)
        let info = KeyInfo(size: Self.get32(out, at: Off.dataSize), type: Self.name(Self.get32(out, at: Off.dataType)))
        infoCache[code] = info
        return info
    }

    /// Raw bytes for a key.
    public func readBytes(_ key: String) throws -> (KeyInfo, [UInt8]) {
        let code = try Self.code(key)
        let info = try info(code: code)
        var input = [UInt8](repeating: 0, count: Off.total)
        Self.put32(code, into: &input, at: Off.key)
        Self.put32(info.size, into: &input, at: Off.dataSize)
        input[Off.data8] = Cmd.read.rawValue
        lock.lock(); defer { lock.unlock() }
        let out = try call(input)
        let n = Int(min(info.size, 32))
        return (info, Array(out[Off.bytes..<Off.bytes + n]))
    }

    /// Reads a numeric key, decoding the common SMC number formats.
    public func read(_ key: String) throws -> Double {
        let (info, b) = try readBytes(key)
        guard let v = Self.decode(type: info.type, bytes: b) else { throw SMCError.badKey(key) }
        return v
    }

    public func readOptional(_ key: String) -> Double? {
        try? read(key)
    }

    public static func decode(type: String, bytes b: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard b.count >= 4 else { return nil }
            let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            return Double(Float(bitPattern: bits))
        case "ui8 ", "flag":
            return b.first.map(Double.init)
        case "ui16":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "ui32":
            guard b.count >= 4 else { return nil }
            return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        case "sp78":
            guard b.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        case "fpe2":
            guard b.count >= 2 else { return nil }
            return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        default:
            return nil
        }
    }

    public static func encode(_ value: Double, type: String) -> [UInt8]? {
        switch type {
        case "flt ":
            let bits = Float(value).bitPattern
            return [UInt8(bits & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 24 & 0xFF)]
        case "ui8 ", "flag":
            return [UInt8(max(0, min(255, value)))]
        case "ui16":
            let v = UInt16(max(0, min(65535, value)))
            return [UInt8(v >> 8), UInt8(v & 0xFF)]
        case "fpe2":
            let v = UInt16(max(0, min(16383, value)) * 4)
            return [UInt8(v >> 8), UInt8(v & 0xFF)]
        default:
            return nil
        }
    }

    /// Writes a numeric key. Requires root.
    public func write(_ key: String, _ value: Double) throws {
        let code = try Self.code(key)
        let info = try info(code: code)
        guard let bytes = Self.encode(value, type: info.type), bytes.count == Int(info.size) else { throw SMCError.badKey(key) }
        var input = [UInt8](repeating: 0, count: Off.total)
        Self.put32(code, into: &input, at: Off.key)
        Self.put32(info.size, into: &input, at: Off.dataSize)
        input[Off.data8] = Cmd.write.rawValue
        for (i, byte) in bytes.enumerated() { input[Off.bytes + i] = byte }
        lock.lock(); defer { lock.unlock() }
        _ = try call(input)
    }

    /// Every key the SMC knows (a couple of thousand on Apple Silicon).
    public func allKeys() -> [String] {
        guard let count = try? read("#KEY"), count > 0 else { return [] }
        var keys: [String] = []
        for i in 0..<UInt32(count) {
            var input = [UInt8](repeating: 0, count: Off.total)
            input[Off.data8] = Cmd.keyAtIndex.rawValue
            Self.put32(i, into: &input, at: Off.data32)
            lock.lock()
            let out = try? call(input)
            lock.unlock()
            if let out { keys.append(Self.name(Self.get32(out, at: Off.key))) }
        }
        return keys
    }
}

// MARK: - Fans and temperatures

public struct FanReading: Equatable, Sendable, Identifiable {
    public let id: Int
    public let rpm: Double
    public let min: Double
    public let max: Double
    public let target: Double?
    public let isManual: Bool
}

public struct ThermalReading: Equatable, Sendable {
    public var cpu: Double?
    public var gpu: Double?
    public var hottest: Double?

    public init(cpu: Double? = nil, gpu: Double? = nil, hottest: Double? = nil) {
        self.cpu = cpu
        self.gpu = gpu
        self.hottest = hottest
    }
}

/// Read-only view of fans and temperatures.
public final class HardwareSensors {
    public let smc: SMC
    private var cpuKeys: [String] = []
    private var gpuKeys: [String] = []

    public init() throws {
        smc = try SMC()
        discoverTemperatureKeys()
    }

    public var fanCount: Int {
        Int(smc.readOptional("FNum") ?? 0)
    }

    public func fans() -> [FanReading] {
        (0..<fanCount).compactMap { i in
            guard let rpm = smc.readOptional("F\(i)Ac") else { return nil }
            return FanReading(id: i, rpm: rpm,
                              min: smc.readOptional("F\(i)Mn") ?? 0,
                              max: smc.readOptional("F\(i)Mx") ?? 0,
                              target: smc.readOptional("F\(i)Tg"),
                              isManual: modeKey(fan: i).flatMap { smc.readOptional($0) } == 1)
        }
    }

    /// The fan's manual/automatic switch: "F0Md" on older chips, "F0md" on M4/M5.
    public func modeKey(fan i: Int) -> String? {
        ["F\(i)Md", "F\(i)md"].first { (try? smc.info($0)) != nil }
    }

    /// Temperature keys differ between chips, so they're discovered rather than hard-coded:
    /// "Tp…"/"Te…" are CPU cores (performance/efficiency), "Tg…" GPU. Only plausible values are kept.
    private func discoverTemperatureKeys() {
        for key in smc.allKeys() where key.hasPrefix("T") {
            guard let info = try? smc.info(key), info.type == "flt " || info.type == "sp78",
                  let v = smc.readOptional(key), v > 5, v < 130 else { continue }
            if key.hasPrefix("Tp") || key.hasPrefix("Te") { cpuKeys.append(key) }
            else if key.hasPrefix("Tg") { gpuKeys.append(key) }
        }
    }

    public var hasTemperatures: Bool { !cpuKeys.isEmpty }

    public func thermals() -> ThermalReading {
        func hottest(_ keys: [String]) -> Double? {
            keys.compactMap { k -> Double? in
                guard let v = smc.readOptional(k), v > 5, v < 130 else { return nil }
                return v
            }.max()
        }
        let cpu = hottest(cpuKeys)
        let gpu = hottest(gpuKeys)
        return ThermalReading(cpu: cpu, gpu: gpu, hottest: [cpu, gpu].compactMap { $0 }.max())
    }
}
