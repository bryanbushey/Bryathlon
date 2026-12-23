import Foundation

/// A famous guest in the group ride, and you are the prey. He lurks behind you, out of sight, for a random while, comes past
/// at his Zone 2 pace, and once he's well up the road lets you drift back past him to hunt you again.
/// Chase him after he's gone by and he attacks to drop you: a short burst, then back to Zone 2 until he has recovered.
/// Real physics at his own weight throughout.
public struct StarRider: Sendable {
    public enum Phase: Sendable { case lurking, striking, attacking, circling }

    // Tadej Pogačar, from public reporting. He rides at Zone 2, his easy all-day pace.
    // 330 W: he told Peter Attia's podcast (2024) 320 to 340 W on a hilly ride, less on the flat. At 66 kg that is 5 W/kg.
    // His threshold, 415 W, is BikeRadar's estimate (2025) from ride data shared in late 2024; he doesn't publish an official figure.
    // Height: BikeRadar, 2025.
    public static let name = "Tadej Pogačar"
    public static let shortName = "POGAČAR"
    public static let kg = 66.0
    public static let zone2W = 330.0, thresholdW = 415.0
    /// His attack, shaped on the one Cyclingnews analysed on the Peyresourde: 17 s, peaking at 880 W, averaging 643 W.
    public static let attackW = 880.0, attackSeconds = 17.0
    /// Between attacks he has to recover, and after a few he gives up on dropping you until the next hunt.
    static let recoverSeconds = 90.0, attacksPerHunt = 3
    public static let heightCm = 180.0

    /// Where he lurks, metres from you.
    public static let lair = -35.0
    static let clearM = 200.0, lurkSeconds = 45.0...150.0, maxStrikeSeconds = 300.0

    public private(set) var phase = Phase.lurking
    public private(set) var watts = 0.0
    private var bike = VirtualBike(riderKg: kg, heightCm: heightCm, bikeKg: 7)
    private var inPhase = 0.0, patience = Double.random(in: lurkSeconds)

    private var sinceAttack = recoverSeconds, attacks = 0
    private var effort = 0.0, usual = 0.0     // your watts: the last few seconds, and what you ride at when left alone

    public init() {}

    public var wkg: Double { watts / Self.kg }

    public var speedMps: Double { bike.speedMps }

    /// Advance `dt` seconds. `gap` = metres ahead of you (negative = behind). `preyWatts` = your power.
    /// Returns the metres he rode.
    public mutating func step(dt: Double, gap: Double, preySpeed: Double, preyWatts: Double, grade: Double, moving: Bool) -> Double {
        if moving {
            inPhase += dt
            sinceAttack += dt
            effort += (preyWatts - effort) * min(1, dt / 3)
            if phase == .lurking { usual += (preyWatts - usual) * min(1, dt / min(60, max(inPhase, 1))) }
            // Going harder than usual, close behind him: you're trying to catch him. If you just hold your pace he
            // lets himself drift back past you.
            let chased = gap > 3 && gap < 18 && effort > usual * 1.15 + 10
            switch phase {
            case .lurking where inPhase > patience: go(.striking)
            case .striking where chased && canAttack, .circling where chased && canAttack:
                attacks += 1
                go(.attacking)
            case .attacking where inPhase >= Self.attackSeconds:
                sinceAttack = 0
                go(.striking)
            case .striking where gap > Self.clearM || inPhase > Self.maxStrikeSeconds: go(.circling)
            case .circling where gap < Self.lair + 5:
                attacks = 0
                patience = .random(in: Self.lurkSeconds)
                go(.lurking)
            default: break
            }
        }
        bike.draftFactor = phase == .lurking ? 0.7 : phase == .striking && gap < 0 ? 0.8 : 1   // sheltered until he's past you
        switch phase {
        case _ where !moving: watts = 0
        case .striking: watts = Self.zone2W
        case .attacking: watts = Self.attackW + (Self.thresholdW - Self.attackW) * min(inPhase / Self.attackSeconds, 1)   // fades to threshold
        case .circling: watts = power(toHold: preySpeed * 0.65, grade: grade)
        case .lurking: watts = power(toHold: max(0, preySpeed + max(-1.5, min(1.5, (Self.lair - gap) * 0.15))), grade: grade)
        }
        let before = bike.distanceM
        bike.step(watts: watts, dt: dt, grade: grade)
        return bike.distanceM - before
    }

    private var canAttack: Bool { sinceAttack >= Self.recoverSeconds && attacks < Self.attacksPerHunt }

    private mutating func go(_ p: Phase) { phase = p; inPhase = 0 }

    /// Watts to reach and hold a speed, never more than threshold.
    private func power(toHold v: Double, grade: Double) -> Double {
        let force = bike.resistingForce(speed: v, grade: grade) + (v - bike.speedMps) * 60
        return min(max(force * max(bike.speedMps, 1) / (1 - bike.drivetrainLoss), 0), Self.thresholdW)
    }
}
