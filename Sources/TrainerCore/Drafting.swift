import Foundation

/// How much air drag a rider saves behind others. Directly on a wheel (~1 m back, same line) about a third;
/// it fades over a few metres and with sideways offset. Being inside a bunch adds a little more (up to half).
public enum Drafting {
    /// The most drag you can save, deep in a bunch.
    public static let maxSaving = 0.5
    /// Less than this is only the air stirred by riders around you, not a draft.
    public static let noticeable = 0.08

    public struct Neighbour: Sendable {
        /// Metres the other rider is ahead of you (positive = in front).
        public var ahead: Double
        /// Sideways offset from your line, metres.
        public var lateral: Double
        public init(ahead: Double, lateral: Double) { self.ahead = ahead; self.lateral = lateral }
    }

    /// Fraction of solo drag you feel (1 = no shelter, 0.5 = best possible).
    public static func factor(_ others: [Neighbour]) -> Double {
        var wheel = 0.0, bunch = 0
        for o in others {
            if o.ahead > 0.3, o.ahead < 14 {
                let along = 0.36 * exp(-(o.ahead - 0.8) / 3.2)
                let side = min(max(1 - (abs(o.lateral) - 0.35) / 1.1, 0), 1)
                wheel = max(wheel, min(along, 0.36) * side)
            }
            if o.ahead > -2, o.ahead < 18, abs(o.lateral) < 3.5 { bunch += 1 }
        }
        let shelter = wheel + min(Double(bunch) * 0.012, 0.14) * (wheel > 0.05 ? 1 : 0.4)
        return 1 - min(shelter, maxSaving)
    }
}
