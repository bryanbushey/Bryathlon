import Foundation

/// Zwift-style virtual speed: a rider and bike on a flat road, pushed by your power.
/// Uses momentum, so speed builds up and you coast down when you stop pedalling.
public struct VirtualBike: Sendable {
    public var riderKg: Double
    public var heightCm: Double
    public var bikeKg: Double
    public var crr = 0.004          // rolling resistance, smooth road
    public var airDensity = 1.225   // kg/m³ at sea level
    public var drivetrainLoss = 0.02
    /// Share of solo air drag you feel: 1 alone, lower in a draft (see Drafting).
    public var draftFactor = 1.0

    public private(set) var speedMps: Double = 0
    public private(set) var distanceM: Double = 0

    public init(riderKg: Double, heightCm: Double, bikeKg: Double = 8) {
        self.riderKg = riderKg; self.heightCm = heightCm; self.bikeKg = bikeKg
    }

    var totalKg: Double { riderKg + bikeKg }

    /// Frontal drag area from height and weight (Bassett et al. formula, common in sims).
    public var cda: Double {
        0.0293 * pow(heightCm / 100, 0.725) * pow(riderKg, 0.425) + 0.0604
    }

    /// Advance by `dt` seconds at `watts` on a road of `grade` (0.03 = 3% uphill). Returns the new speed in m/s.
    @discardableResult
    public mutating func step(watts: Double, dt: Double, grade: Double = 0) -> Double {
        guard dt > 0 else { return speedMps }
        // Small sub-steps keep the integration stable for any dt.
        let n = max(Int((dt / 0.1).rounded(.up)), 1)
        let h = dt / Double(n)
        for _ in 0..<n {
            let v = speedMps
            let drive = max(watts, 0) * (1 - drivetrainLoss) / max(v, 1.0)
            let drag = 0.5 * airDensity * cda * draftFactor * v * v
            let angle = atan(grade)
            let gravity = totalKg * 9.81 * sin(angle)            // + uphill, − pushes you downhill
            let rollingMax = crr * totalKg * 9.81 * cos(angle)
            // Rolling resistance only opposes motion; at a standstill it just holds the bike still.
            let rolling = v > 0.01 ? rollingMax : min(rollingMax, max(drive - gravity, 0))
            let a = (drive - drag - rolling - gravity) / totalKg
            speedMps = max(v + a * h, 0)
            distanceM += (v + speedMps) / 2 * h
        }
        return speedMps
    }

    public mutating func reset() { speedMps = 0; distanceM = 0 }

    /// Force (N) the road takes to hold `speed` on `grade`: air (with draft) + rolling + climbing. Negative downhill.
    public func resistingForce(speed v: Double, grade: Double) -> Double {
        let angle = atan(grade)
        return 0.5 * airDensity * cda * draftFactor * v * v + crr * totalKg * 9.81 * cos(angle) + totalKg * 9.81 * sin(angle)
    }

    /// Steady speed for a constant power (no momentum), in m/s.
    public func steadySpeed(watts: Double) -> Double {
        let p = max(watts, 0) * (1 - drivetrainLoss)
        guard p > 0 else { return 0 }
        var v = 10.0
        for _ in 0..<50 { // Newton's method on P = (½ρCdA v² + Crr m g) v
            let f = 0.5 * airDensity * cda * draftFactor * v * v * v + crr * totalKg * 9.81 * v - p
            let df = 1.5 * airDensity * cda * draftFactor * v * v + crr * totalKg * 9.81
            v -= f / df
        }
        return max(v, 0)
    }
}

/// Cycling Power Measurement (0x2A63), e.g. Garmin Rally pedals.
public struct CyclingPowerMeasurement: Equatable, Sendable {
    public var powerW: Int
    public var crankRevolutions: UInt16?
    public var lastCrankEventTime: UInt16? // 1/1024 s

    public static let service = "1818"
    public static let characteristic = "2A63"

    public static func parse(_ data: Data) -> CyclingPowerMeasurement? {
        var r = ByteReader(data)
        guard let flags = r.u16(), let power = r.s16() else { return nil }
        var out = CyclingPowerMeasurement(powerW: Int(power))
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        if has(0) { guard r.skip(1) else { return out } } // pedal power balance
        if has(2) { guard r.skip(2) else { return out } } // accumulated torque
        if has(4) { guard r.skip(6) else { return out } } // wheel revolutions + time
        if has(5), let revs = r.u16(), let time = r.u16() {
            out.crankRevolutions = revs
            out.lastCrankEventTime = time
        }
        return out
    }
}

/// Cadence from cumulative crank revolutions (handles the 16-bit wrap-around).
public struct CrankCadence: Sendable {
    private var lastRevs: UInt16?
    private var lastTime: UInt16?
    private var lastChange: TimeInterval = 0
    public private(set) var rpm: Double = 0
    public init() {}

    public mutating func update(revs: UInt16, eventTime: UInt16, now: TimeInterval) -> Double {
        defer { lastRevs = revs; lastTime = eventTime }
        guard let pr = lastRevs, let pt = lastTime else { lastChange = now; return rpm }
        let dRevs = revs &- pr
        let dTicks = eventTime &- pt
        if dRevs > 0, dTicks > 0 {
            rpm = Double(dRevs) / (Double(dTicks) / 1024) * 60
            lastChange = now
        } else if now - lastChange > 2.5 {
            rpm = 0 // no new crank events: stopped
        }
        return rpm
    }
}
