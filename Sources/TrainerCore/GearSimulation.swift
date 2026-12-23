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

    /// The Zwift Hub answers a new slope late: nothing for about 1.5 s, then it eases there over about 3 s (fitted to
    /// a logged ride, where the force ended up right but shifts felt mushy). So each change is sent too
    /// strong at first and settles as the trainer catches up, which about halves the easing. Right after a gear shift the push is stronger still, because that is
    /// when the wait is felt. The 1.5 s is the trainer's own and can't be hurried.
    static let lagS = 3.0, deadS = 1.5, boost = 1.0, shiftBoost = 2.5, shiftS = 3.0
    private var sinceShift = 60.0
    static let maxBoost = 600.0   // 0.01 % units, so a hard shift is a push and not a wall
    /// The slope the trainer should have reached by now, without and with its dead time.
    private var settled = 0.0, felt = 0.0
    private var history: [(age: Double, slope: Int)] = []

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
        follow(dt)
        guard rpm > 40, dt > 0 else { steadyFor = 0; easedRpm = rpm; return }
        easedRpm += (rpm - easedRpm) * min(1, dt / 2)
        steadyFor = abs(rpm - easedRpm) < 2 ? steadyFor + dt : 0
        if let v = speedMps, v > 1 {
            let m = min(max(v / (rpm / 60), 2.5), 11)
            metresPerTurn += (m - metresPerTurn) * min(1, dt / 3)
        }
        let v = metresPerTurn * rpm / 60
        let expected = expectedForce(hundredths: Int(felt), speed: v) * v
        if steadyFor > 4, let watts, watts > 20, expected > 40 {
            let s = min(max(watts / expected, 0.6), 1.6)
            strength += (s - strength) * min(1, dt / 20)
        }
    }

    /// Keep up with where the trainer's slope is by now.
    private mutating func follow(_ dt: Double) {
        guard dt > 0 else { return }
        sinceShift += dt
        settled += (Double(sent) - settled) * min(1, dt / Self.lagS)
        for i in history.indices { history[i].age += dt }
        history.append((0, sent))
        while history.count > 1, history[1].age >= Self.deadS { history.removeFirst() }
        if history[0].age >= Self.deadS { felt += (Double(history[0].slope) - felt) * min(1, dt / Self.lagS) }
    }

    /// Call when the gear changes.
    public mutating func shifted() { sinceShift = 0 }

    /// The slope to send so that `watts` is the power needed at this cadence, with the extra that hurries a slow trainer.
    public mutating func slope(forWatts watts: Double, cadence rpm: Double) -> Int {
        let v = metresPerTurn * max(rpm, Gearing.minCadence) / 60
        let force = watts / v / strength - 0.5 * Self.windKgPerM * v * v
        let h = (force / (Self.trainerKg * 9.81) - Self.crr) * 10_000
        // Full strength for 3 s after a shift, then back to normal over the next 3.
        let fade = min(max(2 - sinceShift / Self.shiftS, 0), 1)
        let push = Self.boost + (Self.shiftBoost - Self.boost) * fade
        let extra = min(max((h - settled) * push, -Self.maxBoost), Self.maxBoost)
        sent = Int(min(max(h + extra, -Double(Self.maxHundredths)), Double(Self.maxHundredths)).rounded())
        return sent
    }
}
