import Foundation

/// Virtual gears without ERG. The trainer runs in slope simulation (FTMS 0x11): it applies a force from the slope it
/// is told and its own wheel speed, and your legs decide the watts. (In ERG it holds a wattage whatever you do.)
/// The bike on the trainer stays in one physical gear, so a virtual gear is felt by sending the slope that makes the
/// trainer's force match that gear's.
///
/// Two things about the trainer are unknown and learned while riding: how far its wheel rolls per pedal turn, and how
/// strong its slopes really are (it assumes a rider weight we can't read).
public struct GearSimulation: Sendable {
    /// The trainer's assumed rider + bike. A guess; `strength` corrects it.
    static let trainerKg = 85.0
    static let crr = 0.004, windKgPerM = 0.51   // what ControlPointCommand.setSimulation sends
    static let maxHundredths = 2000

    private var easedRpm = 0.0, steadyFor = 0.0

    /// Metres the trainer's wheel rolls per pedal turn (starts at a 39×14).
    public private(set) var metresPerTurn = 39.0 / 14 * Gearing.wheelCircumferenceM
    /// Real force ÷ expected force.
    public private(set) var strength = 1.0
    /// The slope last asked for, 0.01 % units.
    public private(set) var sent = 0

    public init() {}

    private func expectedForce(hundredths: Int, speed v: Double) -> Double {
        Self.trainerKg * 9.81 * (Double(hundredths) / 10_000 + Self.crr) + 0.5 * Self.windKgPerM * v * v
    }

    /// Learn from the trainer's own readings. Slow on purpose: it must track the trainer, not your effort.
    /// Strength is only learned at a steady cadence: while the flywheel speeds up or slows down, the watts say more about
    /// it than about the slope, and a sprint used to leave the same gear feeling far lighter afterwards.
    public mutating func observe(speedMps: Double?, cadence rpm: Double, watts: Double?, dt: Double) {
        guard rpm > 40, dt > 0 else { steadyFor = 0; easedRpm = rpm; return }
        easedRpm += (rpm - easedRpm) * min(1, dt / 2)
        steadyFor = abs(rpm - easedRpm) < 2 ? steadyFor + dt : 0
        if let v = speedMps, v > 1 {
            let m = min(max(v / (rpm / 60), 2.5), 11)
            metresPerTurn += (m - metresPerTurn) * min(1, dt / 3)
        }
        let v = metresPerTurn * rpm / 60
        let expected = expectedForce(hundredths: sent, speed: v) * v
        if steadyFor > 4, let watts, watts > 20, expected > 40 {
            let s = min(max(watts / expected, 0.6), 1.6)
            strength += (s - strength) * min(1, dt / 20)
        }
    }

    /// The slope that makes `watts` the power needed at this cadence.
    public mutating func slope(forWatts watts: Double, cadence rpm: Double) -> Int {
        let v = metresPerTurn * max(rpm, Gearing.minCadence) / 60
        let force = watts / v / strength - 0.5 * Self.windKgPerM * v * v
        let h = (force / (Self.trainerKg * 9.81) - Self.crr) * 10_000
        sent = Int(min(max(h, -Double(Self.maxHundredths)), Double(Self.maxHundredths)).rounded())
        return sent
    }
}
