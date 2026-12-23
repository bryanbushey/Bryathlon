import Foundation

/// One second of a ride.
public struct RideSample: Equatable, Sendable {
    public var time: Date
    public var powerW: Int?
    public var cadenceRpm: Int?
    public var heartRateBpm: Int?
    public var speedMps: Double
    public var distanceM: Double
    public var altitudeM: Double?     // virtual course elevation
    public var position: GeoPoint?    // where the course puts the rider on the real-world map
    public init(time: Date, powerW: Int?, cadenceRpm: Int?, heartRateBpm: Int?, speedMps: Double, distanceM: Double,
                altitudeM: Double? = nil, position: GeoPoint? = nil) {
        self.time = time; self.powerW = powerW; self.cadenceRpm = cadenceRpm
        self.heartRateBpm = heartRateBpm; self.speedMps = speedMps; self.distanceM = distanceM
        self.altitudeM = altitudeM; self.position = position
    }
}

/// Writes a Garmin .FIT activity file that Strava, Garmin Connect and TrainingPeaks accept.
/// Messages: file_id, event start, one record per sample, event stop, lap, session, activity.
public enum FITWriter {
    /// Seconds between the Unix epoch and the FIT epoch (1989-12-31 00:00:00 UTC).
    public static let fitEpochOffset: TimeInterval = 631_065_600

    enum BaseType: UInt8 {
        case enumType = 0x00, uint8 = 0x02, sint16 = 0x83, uint16 = 0x84, sint32 = 0x85, uint32 = 0x86, uint32z = 0x8C
        var size: Int {
            switch self {
            case .enumType, .uint8: return 1
            case .sint16, .uint16: return 2
            case .sint32, .uint32, .uint32z: return 4
            }
        }
        var invalid: UInt64 {
            switch self {
            case .enumType, .uint8: return 0xFF
            case .sint16: return 0x7FFF
            case .uint16: return 0xFFFF
            case .sint32: return 0x7FFF_FFFF
            case .uint32: return 0xFFFF_FFFF
            case .uint32z: return 0
            }
        }
    }

    struct Field { let num: UInt8; let type: BaseType }

    /// Builds the message stream; definitions are written once per local message type.
    struct Body {
        var bytes: [UInt8] = []

        mutating func define(local: UInt8, global: UInt16, fields: [Field]) {
            bytes.append(0x40 | local)           // definition header
            bytes.append(0)                      // reserved
            bytes.append(0)                      // little-endian
            bytes.append(UInt8(global & 0xFF)); bytes.append(UInt8(global >> 8))
            bytes.append(UInt8(fields.count))
            for f in fields { bytes += [f.num, UInt8(f.type.size), f.type.rawValue] }
        }

        mutating func data(local: UInt8, fields: [Field], values: [UInt64?]) {
            bytes.append(local)
            for (f, v) in zip(fields, values) {
                var x = v ?? f.type.invalid
                if v != nil, x > f.type.invalid, f.type != .uint32z, f.type != .sint32 { x = f.type.invalid } // out of range
                for i in 0..<f.type.size { bytes.append(UInt8((x >> (8 * UInt64(i))) & 0xFF)) }
            }
        }
    }

    static func fitTime(_ d: Date) -> UInt64 { UInt64(max(d.timeIntervalSince1970 - fitEpochOffset, 0)) }

    /// Degrees as FIT "semicircles" (2^31 = 180°), a signed 32-bit value in the low bytes.
    static func semicircles(_ degrees: Double) -> UInt64 {
        UInt64(UInt32(bitPattern: Int32((degrees * 2_147_483_648 / 180).rounded())))
    }

    // FIT enums used
    static let sportCycling: UInt64 = 2
    static let subSportVirtualActivity: UInt64 = 58 // Strava shows this as a Virtual Ride

    public static func encode(samples: [RideSample], movingSeconds: Int? = nil) -> Data {
        guard let first = samples.first, let last = samples.last else { return Data() }
        let start = fitTime(first.time), end = fitTime(last.time)
        let elapsedMs = UInt64(max(last.time.timeIntervalSince(first.time), 0) * 1000)
        let timerMs = movingSeconds.map { UInt64($0) * 1000 } ?? elapsedMs
        let distanceCm = UInt64((last.distanceM * 100).rounded())

        let powers = samples.compactMap(\.powerW)
        let hrs = samples.compactMap(\.heartRateBpm)
        let cads = samples.compactMap(\.cadenceRpm).filter { $0 > 0 }
        func avg(_ a: [Int]) -> UInt64? { a.isEmpty ? nil : UInt64((Double(a.reduce(0, +)) / Double(a.count)).rounded()) }
        let workKJ = Double(powers.reduce(0, +)) / 1000 // ~1 s per sample
        let calories = UInt64(workKJ.rounded())         // cycling: kcal ≈ kJ of work
        let avgSpeed = elapsedMs > 0 ? UInt64(last.distanceM / (Double(timerMs) / 1000) * 1000) : nil
        let maxSpeed = UInt64(((samples.map(\.speedMps).max() ?? 0) * 1000).rounded())

        var b = Body()

        // file_id (0)
        let fileID: [Field] = [.init(num: 0, type: .enumType), .init(num: 1, type: .uint16),
                               .init(num: 2, type: .uint16), .init(num: 3, type: .uint32z), .init(num: 4, type: .uint32)]
        b.define(local: 0, global: 0, fields: fileID)
        b.data(local: 0, fields: fileID, values: [4, 255, 1, 1, start]) // activity, manufacturer "development"

        // event (21): timer start / stop
        let event: [Field] = [.init(num: 253, type: .uint32), .init(num: 0, type: .enumType), .init(num: 1, type: .enumType)]
        b.define(local: 1, global: 21, fields: event)
        b.data(local: 1, fields: event, values: [start, 0, 0])

        // record (20)
        // Positions are left out entirely when the ride has none: Strava draws the map from these two fields.
        let hasMap = samples.contains { $0.position != nil }
        var record: [Field] = [.init(num: 253, type: .uint32), .init(num: 7, type: .uint16), .init(num: 4, type: .uint8),
                               .init(num: 3, type: .uint8), .init(num: 6, type: .uint16), .init(num: 5, type: .uint32),
                               .init(num: 2, type: .uint16)] // altitude: (m + 500) × 5
        if hasMap { record += [.init(num: 0, type: .sint32), .init(num: 1, type: .sint32)] } // position_lat, position_long
        b.define(local: 2, global: 20, fields: record)
        for s in samples {
            b.data(local: 2, fields: record, values: [
                fitTime(s.time),
                s.powerW.map { UInt64(max($0, 0)) },
                s.cadenceRpm.map { UInt64(max($0, 0)) },
                s.heartRateBpm.map { UInt64(max($0, 0)) },
                UInt64((s.speedMps * 1000).rounded()),
                UInt64((s.distanceM * 100).rounded()),
                s.altitudeM.map { UInt64(max(($0 + 500) * 5, 0).rounded()) },
            ] + (hasMap ? [s.position.map { semicircles($0.latitude) }, s.position.map { semicircles($0.longitude) }] : []))
        }

        b.data(local: 1, fields: event, values: [end, 0, 4]) // timer stop_all

        // session (18)
        let summary: [Field] = [
            .init(num: 253, type: .uint32), .init(num: 2, type: .uint32), .init(num: 7, type: .uint32), .init(num: 8, type: .uint32),
            .init(num: 9, type: .uint32), .init(num: 0, type: .enumType), .init(num: 1, type: .enumType),
            .init(num: 5, type: .enumType), .init(num: 6, type: .enumType), .init(num: 11, type: .uint16),
            .init(num: 14, type: .uint16), .init(num: 15, type: .uint16), .init(num: 16, type: .uint8),
            .init(num: 17, type: .uint8), .init(num: 18, type: .uint8), .init(num: 20, type: .uint16),
            .init(num: 21, type: .uint16), .init(num: 25, type: .uint16), .init(num: 26, type: .uint16),
        ]
        // lap (19): same idea, but the profile numbers its fields differently
        let lap: [Field] = [
            .init(num: 253, type: .uint32), .init(num: 2, type: .uint32), .init(num: 7, type: .uint32), .init(num: 8, type: .uint32),
            .init(num: 9, type: .uint32), .init(num: 0, type: .enumType), .init(num: 1, type: .enumType),
            .init(num: 25, type: .enumType), .init(num: 39, type: .enumType), .init(num: 11, type: .uint16),
            .init(num: 13, type: .uint16), .init(num: 14, type: .uint16), .init(num: 15, type: .uint8),
            .init(num: 16, type: .uint8), .init(num: 17, type: .uint8), .init(num: 19, type: .uint16), .init(num: 20, type: .uint16),
        ]
        let maxPower = powers.max().map { UInt64(max($0, 0)) }
        b.define(local: 3, global: 19, fields: lap)
        b.data(local: 3, fields: lap, values: [end, start, elapsedMs, timerMs, distanceCm, 9, 1,
                                               sportCycling, subSportVirtualActivity, calories,
                                               avgSpeed, maxSpeed, avg(hrs), hrs.max().map(UInt64.init), avg(cads),
                                               avg(powers), maxPower])
        b.define(local: 4, global: 18, fields: summary)
        b.data(local: 4, fields: summary, values: [end, start, elapsedMs, timerMs, distanceCm, 8, 1,
                                                   sportCycling, subSportVirtualActivity, calories,
                                                   avgSpeed, maxSpeed, avg(hrs), hrs.max().map(UInt64.init), avg(cads),
                                                   avg(powers), maxPower, 0, 1])

        // activity (34)
        let activity: [Field] = [.init(num: 253, type: .uint32), .init(num: 0, type: .uint32), .init(num: 1, type: .uint16),
                                 .init(num: 2, type: .enumType), .init(num: 3, type: .enumType), .init(num: 4, type: .enumType),
                                 .init(num: 5, type: .uint32)]
        let localEnd = UInt64(max(Int64(end) + Int64(TimeZone.current.secondsFromGMT(for: last.time)), 0))
        b.define(local: 5, global: 34, fields: activity)
        b.data(local: 5, fields: activity, values: [end, timerMs, 1, 0, 26, 1, localEnd])

        return assemble(b.bytes)
    }

    /// 14-byte header (with CRC) + records + file CRC.
    static func assemble(_ records: [UInt8]) -> Data {
        var header: [UInt8] = [14, 0x20]                 // header size, protocol 2.0
        header += [0x08, 0x08]                           // profile version 2056 (LE)
        let size = UInt32(records.count)
        header += [UInt8(size & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size >> 16 & 0xFF), UInt8(size >> 24)]
        header += Array(".FIT".utf8)
        let hcrc = crc(header)
        header += [UInt8(hcrc & 0xFF), UInt8(hcrc >> 8)]
        var file = header + records
        let fcrc = crc(file)
        file += [UInt8(fcrc & 0xFF), UInt8(fcrc >> 8)]
        return Data(file)
    }

    /// FIT CRC-16 (from the FIT SDK).
    public static func crc(_ bytes: [UInt8]) -> UInt16 {
        let table: [UInt16] = [0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
                               0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400]
        var crc: UInt16 = 0
        for byte in bytes {
            var tmp = table[Int(crc & 0xF)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ table[Int(byte & 0xF)]
            tmp = table[Int(crc & 0xF)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ table[Int((byte >> 4) & 0xF)]
        }
        return crc
    }
}
