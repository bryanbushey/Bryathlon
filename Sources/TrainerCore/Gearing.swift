import Foundation

/// 24 virtual gears: the Zwift Cog has no real ones, so the Click shifts these and the trainer's resistance follows.
/// They are the gears of a Canyon Endurace CFR Di2: 52/36 chainrings (canyon.com, December 2026) and Shimano's CS-R9200
/// 11-30 cassette (Shimano's spec sheet), all 24 combinations from easiest to hardest. The two chainrings overlap, so six
/// of the shifts are smaller than 2.5%, as they would be on the real bike.
public struct Gearing: Sendable, Equatable {
    public struct Gear: Sendable, Equatable {
        /// Teeth on the chainring and on the sprocket.
        public let front: Int, rear: Int
        /// Wheel turns per pedal turn.
        public var ratio: Double { Double(front) / Double(rear) }
        public var label: String { "\(front) × \(rear)" }
    }

    public static let chainrings = [36, 52]
    public static let cassette = [11, 12, 13, 14, 15, 16, 17, 19, 21, 24, 27, 30]
    /// 700×25c wheel.
    public static let wheelCircumferenceM = 2.105

    /// Easiest first: 36 × 30 (1.2) up to 52 × 11 (4.7).
    public static let gears: [Gear] = chainrings.flatMap { f in cassette.map { Gear(front: f, rear: $0) } }
        .sorted { $0.ratio < $1.ratio }

    public private(set) var index: Int
    public init(index: Int = 10) { self.index = min(max(index, 0), Self.gears.count - 1) }

    public var gear: Gear { Self.gears[index] }
    /// 1 = easiest, 24 = hardest.
    public var number: Int { index + 1 }
    public var count: Int { Self.gears.count }

    /// Click "+" = harder, "−" = easier. Returns true if the gear changed.
    @discardableResult
    public mutating func shift(harder: Bool) -> Bool {
        let n = min(max(index + (harder ? 1 : -1), 0), Self.gears.count - 1)
        defer { index = n }
        return n != index
    }

    /// Road speed (m/s) this gear gives at `cadence` rpm.
    public func speed(cadence rpm: Double) -> Double {
        max(rpm, 0) / 60 * gear.ratio * Self.wheelCircumferenceM
    }

    /// The gear whose road speed at `cadence` is closest to `speed` (m/s).
    public static func closest(to speed: Double, cadence rpm: Double) -> Gearing {
        let i = gears.indices.min { abs(Gearing(index: $0).speed(cadence: rpm) - speed) < abs(Gearing(index: $1).speed(cadence: rpm) - speed) }
        return Gearing(index: i ?? 10)
    }

    /// Below this the resistance stops falling, so there is always something to push against when you start or
    /// restart pedalling (also covers a missed cadence reading).
    public static let minCadence = 45.0
    /// Most extra power (W per kg of rider) felt while the bike is still getting up to the gear's speed.
    public static let maxSurgeWkg = 0.8

    /// Power (W) it takes to pedal this gear at this cadence: what the road takes at the speed this gear and cadence drive the bike,
    /// plus a push while the bike is still slower than that. Spin faster or shift harder and it gets heavier.
    /// The force must be taken at the gear's speed: at the bike's current speed it is almost nothing when setting off,
    /// and since speed comes from power, the bike then never gets going and you spin freely.
    /// Descents get lighter but keep half of the flat road's resistance, so the pedals never go slack.
    public func targetPower(bike: VirtualBike, roadSpeed: Double, grade: Double, cadence rpm: Double) -> Double {
        let v = speed(cadence: max(rpm, Self.minCadence))
        let force = max(bike.resistingForce(speed: v, grade: grade), bike.resistingForce(speed: v, grade: 0) * 0.5)
        let push = max(v - roadSpeed, 0) / 4 * (bike.riderKg + bike.bikeKg)   // reach the gear's speed in a few seconds
        let surge = min(push * v, Self.maxSurgeWkg * bike.riderKg) * min(max(rpm, 0) / 70, 1)   // no shove on the first strokes
        return min(force * v / (1 - bike.drivetrainLoss) + surge, 1500)
    }
}
