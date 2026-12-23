import Foundation

/// Bluetooth SIG UUID strings for the Fitness Machine Service and friends.
public enum BLEUUID {
    public static let ftmsService = "1826"
    public static let ftmsFeature = "2ACC"
    public static let indoorBikeData = "2AD2"
    public static let supportedPowerRange = "2AD8"
    public static let controlPoint = "2AD9"
    public static let machineStatus = "2ADA"

    public static let heartRateService = "180D"
    public static let heartRateMeasurement = "2A37"
}

/// Little-endian reader over a byte buffer. Returns nil when the data runs out.
struct ByteReader {
    private let bytes: [UInt8]
    private(set) var offset = 0
    init(_ data: Data) { bytes = [UInt8](data) }

    var remaining: Int { bytes.count - offset }

    mutating func u8() -> UInt8? {
        guard remaining >= 1 else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }
    mutating func u16() -> UInt16? {
        guard remaining >= 2 else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }
    mutating func s16() -> Int16? { u16().map { Int16(bitPattern: $0) } }
    mutating func u24() -> UInt32? {
        guard remaining >= 3 else { return nil }
        defer { offset += 3 }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16
    }
    mutating func skip(_ n: Int) -> Bool {
        guard remaining >= n else { return false }
        offset += n
        return true
    }
}

/// One FTMS Indoor Bike Data (0x2AD2) notification. Fields are nil when the trainer left them out.
public struct IndoorBikeData: Equatable, Sendable {
    public var speedKmh: Double?
    public var averageSpeedKmh: Double?
    public var cadenceRpm: Double?
    public var averageCadenceRpm: Double?
    public var totalDistanceM: Int?
    public var resistanceLevel: Int?
    public var powerW: Int?
    public var averagePowerW: Int?
    public var totalEnergyKcal: Int?
    public var heartRateBpm: Int?
    public var elapsedTimeS: Int?
    public var remainingTimeS: Int?

    public init() {}

    /// Parses the packet. Returns nil only if the 2-byte flags are missing; a truncated
    /// packet keeps whatever fields came before the cut.
    public static func parse(_ data: Data) -> IndoorBikeData? {
        var r = ByteReader(data)
        guard let flags = r.u16() else { return nil }
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        var out = IndoorBikeData()

        // Bit 0 is "More Data": speed is present when the bit is 0.
        if !has(0) { guard let v = r.u16() else { return out }; out.speedKmh = Double(v) / 100 }
        if has(1) { guard let v = r.u16() else { return out }; out.averageSpeedKmh = Double(v) / 100 }
        if has(2) { guard let v = r.u16() else { return out }; out.cadenceRpm = Double(v) / 2 }
        if has(3) { guard let v = r.u16() else { return out }; out.averageCadenceRpm = Double(v) / 2 }
        if has(4) { guard let v = r.u24() else { return out }; out.totalDistanceM = Int(v) }
        if has(5) { guard let v = r.s16() else { return out }; out.resistanceLevel = Int(v) }
        if has(6) { guard let v = r.s16() else { return out }; out.powerW = Int(v) }
        if has(7) { guard let v = r.s16() else { return out }; out.averagePowerW = Int(v) }
        if has(8) {
            // total (uint16), per hour (uint16), per minute (uint8)
            guard let total = r.u16(), r.skip(3) else { return out }
            if total != 0xFFFF { out.totalEnergyKcal = Int(total) }
        }
        if has(9) { guard let v = r.u8() else { return out }; out.heartRateBpm = Int(v) }
        if has(10) { guard r.skip(1) else { return out } } // metabolic equivalent
        if has(11) { guard let v = r.u16() else { return out }; out.elapsedTimeS = Int(v) }
        if has(12) { guard let v = r.u16() else { return out }; out.remainingTimeS = Int(v) }
        return out
    }
}

/// FTMS Supported Power Range (0x2AD8).
public struct PowerRange: Equatable, Sendable {
    public var minW: Int, maxW: Int, stepW: Int
    public init(minW: Int, maxW: Int, stepW: Int) { self.minW = minW; self.maxW = maxW; self.stepW = stepW }
    public static func parse(_ data: Data) -> PowerRange? {
        var r = ByteReader(data)
        guard let lo = r.s16(), let hi = r.s16(), let step = r.u16() else { return nil }
        return PowerRange(minW: Int(lo), maxW: Int(hi), stepW: Int(step))
    }
}

/// Commands written to the FTMS Control Point (0x2AD9).
/// Subscribe to indications on 0x2AD9 before writing any of these.
public enum ControlPointCommand: Equatable, Sendable {
    case requestControl
    case reset
    case setTargetPower(watts: Int)
    case startOrResume
    case stop
    case pause
    /// Indoor Bike Simulation (0x11): the trainer sets resistance from this grade (0.01 % units) and the
    /// rider's speed, like riding outside. Wind 0, rolling resistance 0.004, wind resistance 0.51 kg/m.
    case setSimulation(gradeHundredths: Int)

    public var opcode: UInt8 {
        switch self {
        case .requestControl: return 0x00
        case .reset: return 0x01
        case .setTargetPower: return 0x05
        case .startOrResume: return 0x07
        case .stop, .pause: return 0x08
        case .setSimulation: return 0x11
        }
    }

    public var bytes: Data {
        switch self {
        case .setTargetPower(let watts):
            let w = UInt16(bitPattern: Int16(clamping: watts))
            return Data([opcode, UInt8(w & 0xFF), UInt8(w >> 8)])
        case .setSimulation(let g):
            let grade = UInt16(bitPattern: Int16(clamping: g))
            return Data([opcode, 0x00, 0x00, UInt8(grade & 0xFF), UInt8(grade >> 8), 40, 51])
        case .stop: return Data([opcode, 0x01])
        case .pause: return Data([opcode, 0x02])
        default: return Data([opcode])
        }
    }
}

/// The trainer's indication in reply to a control point write: `80 <opcode> <result>`.
public struct ControlPointResponse: Equatable, Sendable {
    public enum Result: UInt8, Sendable {
        case success = 0x01, notSupported = 0x02, invalidParameter = 0x03
        case failed = 0x04, controlNotPermitted = 0x05
    }
    public var requestOpcode: UInt8
    public var result: Result?
    public var rawResult: UInt8

    public static func parse(_ data: Data) -> ControlPointResponse? {
        let b = [UInt8](data)
        guard b.count >= 3, b[0] == 0x80 else { return nil }
        return ControlPointResponse(requestOpcode: b[1], result: Result(rawValue: b[2]), rawResult: b[2])
    }
}

/// Fitness Machine Feature (0x2ACC): two 32-bit bitfields. Only the bits we care about.
public struct MachineFeatures: Equatable, Sendable {
    public var machine: UInt32
    public var targetSetting: UInt32

    public static func parse(_ data: Data) -> MachineFeatures? {
        let b = [UInt8](data)
        guard b.count >= 8 else { return nil }
        func u32(_ i: Int) -> UInt32 {
            UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
        }
        return MachineFeatures(machine: u32(0), targetSetting: u32(4))
    }

    public var cadenceSupported: Bool { machine & (1 << 1) != 0 }
    public var powerMeasurementSupported: Bool { machine & (1 << 14) != 0 }
    public var powerTargetSupported: Bool { targetSetting & (1 << 3) != 0 }
    public var simulationSupported: Bool { targetSetting & (1 << 13) != 0 }

    public var summary: String {
        var parts: [String] = []
        if powerMeasurementSupported { parts.append("power") }
        if cadenceSupported { parts.append("cadence") }
        if powerTargetSupported { parts.append("ERG") }
        if simulationSupported { parts.append("sim") }
        return parts.isEmpty ? "none reported" : parts.joined(separator: ", ")
    }
}

/// Heart Rate Measurement (0x2A37). Used from Phase 3.
public enum HeartRateMeasurement {
    public static func parse(_ data: Data) -> Int? {
        var r = ByteReader(data)
        guard let flags = r.u8() else { return nil }
        if flags & 0x01 == 0 { return r.u8().map(Int.init) }
        return r.u16().map(Int.init)
    }
}

/// Rolling average over a time window (3 s power, like Zwift shows).
public struct RollingAverage: Sendable {
    public let window: TimeInterval
    private var samples: [(t: TimeInterval, v: Double)] = []
    public init(window: TimeInterval) { self.window = window }

    public mutating func add(_ value: Double, at t: TimeInterval) -> Double {
        samples.append((t, value))
        samples.removeAll { t - $0.t >= window }
        return samples.reduce(0) { $0 + $1.v } / Double(samples.count)
    }
    public mutating func reset() { samples.removeAll() }
}

public extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}

/// FTMS allows one control point write at a time: write, wait for the `80 …` indication, then
/// send the next. This queue enforces that and keeps only the newest pending target power,
/// so quick +/- presses don't pile up.
public struct ControlQueue: Sendable {
    public private(set) var inFlight: ControlPointCommand?
    public private(set) var pending: [ControlPointCommand] = []
    public init() {}

    /// Adds a command. Returns the command to write now, or nil if one is already in flight.
    public mutating func enqueue(_ command: ControlPointCommand) -> ControlPointCommand? {
        if case .setTargetPower = command,
           let i = pending.firstIndex(where: { if case .setTargetPower = $0 { return true } else { return false } }) {
            pending[i] = command
        } else if case .setSimulation = command,
                  let i = pending.firstIndex(where: { if case .setSimulation = $0 { return true } else { return false } }) {
            pending[i] = command
        } else {
            pending.append(command)
        }
        return next()
    }

    /// Call when the in-flight command got its response (or timed out). Returns the next one to write.
    public mutating func complete() -> ControlPointCommand? {
        inFlight = nil
        return next()
    }

    public mutating func reset() {
        inFlight = nil
        pending.removeAll()
    }

    private mutating func next() -> ControlPointCommand? {
        guard inFlight == nil, !pending.isEmpty else { return nil }
        inFlight = pending.removeFirst()
        return inFlight
    }
}

/// The grade sent to the trainer in simulation mode: the road's grade scaled by "hill feel" (like Zwift's
/// trainer difficulty), limited to what trainers accept. Descents are scaled the same way.
public enum SimulationGrade {
    public static func hundredths(roadGrade: Double, feel: Double) -> Int {
        let percent = roadGrade * 100 * min(max(feel, 0), 1)
        return Int((min(max(percent, -20), 20) * 100).rounded())
    }
}

/// Fitness Machine Status (0x2ADA) notifications, as readable text.
public enum MachineStatus {
    public static func describe(_ data: Data) -> String {
        let b = [UInt8](data)
        guard let op = b.first else { return "empty" }
        switch op {
        case 0x01: return "Reset"
        case 0x02: return b.count > 1 && b[1] == 0x02 ? "Paused" : "Stopped"
        case 0x03: return "Stopped by safety key"
        case 0x04: return "Started"
        case 0x07: return "Target resistance changed"
        case 0x08:
            guard b.count >= 3 else { return "Target power changed" }
            return "Target power \(Int(Int16(bitPattern: UInt16(b[1]) | UInt16(b[2]) << 8))) W"
        case 0x12: return "Simulation parameters changed"
        case 0xFF: return "Control lost"
        default: return String(format: "Status 0x%02X", op)
        }
    }
}
