import Foundation

/// Bike sounds made from scratch, sample by sample: no recordings. Each bike is one voice built from filtered noise:
/// - chain: a smooth whirr with a faint pulse as each chainring tooth meets the chain, a little louder on each downstroke;
/// - pedal stroke: a soft low swish, twice per turn of the cranks;
/// - tires: a low rush that grows with speed;
/// - freewheel: the hub, a quiet purr rather than sharp clicks, only when rolling without pedalling.
///
/// Plain arithmetic with no Apple audio code in it, so it can be rendered to a file (scripts/render-sounds.sh) or ported.
/// `set` may be called from any thread; `render` runs on the audio thread and never allocates or waits.
final class BikeSynth: @unchecked Sendable {
    /// What one bike should sound like right now. The synth eases towards it.
    struct Bike {
        var cadence = 0.0       // rpm; 0 = coasting
        var speed = 0.0         // m/s
        var gain = 0.0          // 1 = your own bike, 0 = silent
        var pan = 0.0           // -1 left ... +1 right
        var cutoff = 8_000.0   // Hz: distance takes the highs away
    }

    /// How a rider sounds from the saddle of your bike. `ahead` and `left` are metres from you.
    static func heard(cadence: Double, speed: Double, ahead: Double, left: Double) -> Bike {
        let d = (ahead * ahead + left * left).squareRoot()
        guard d < range else { return Bike(cadence: cadence, speed: speed) }
        let edge = min(1, (range - d) / 8)      // nobody pops in at the limit
        return Bike(cadence: cadence, speed: speed, gain: 0.55 * edge / (1 + (d / 3) * (d / 3)),
                    pan: -0.85 * left / max(d, 0.9), cutoff: 10_000 / (1 + d / 7) * (ahead < -0.5 ? 0.6 : 1))
    }
    static let range = 30.0

    private struct Voice {
        var now = Bike(), gainL = 0.0, gainR = 0.0
        var drive = 0.0, coast = 0.0                    // how much is chain, how much is freewheel
        var crank = 0.0, tooth = 0.0, pawl = 0.0        // phases, 0..<1
        var teeth = 50.0, pawls = 26.0, tone = 1.0      // no two bikes alike
        var rng: UInt32 = 1
        var chain = Resonator(), rattle = Resonator(), swish = Resonator(), hubLow = Resonator(), hubHigh = Resonator()
        var tireLow = 0.0, tireBase = 0.0, tireK = 0.0
        var dull = 0.0, dullK = 1.0
        var tick = 0.0                                  // one-sample push into the hub's resonators

        mutating func noise() -> Double {               // xorshift, -1...1
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
            return Double(rng) / Double(UInt32.max) * 2 - 1
        }
    }

    /// Two-pole band-pass (RBJ cookbook, unity peak).
    private struct Resonator {
        var b = 0.0, a1 = 0.0, a2 = 0.0, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        mutating func tune(_ hz: Double, q: Double, rate: Double) {
            let w = 2 * .pi * min(hz, rate * 0.45) / rate, alpha = sin(w) / (2 * q)
            b = alpha / (1 + alpha); a1 = -2 * cos(w) / (1 + alpha); a2 = (1 - alpha) / (1 + alpha)
        }
        mutating func run(_ x: Double) -> Double {
            let y = b * (x - x2) - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    private let rate: Double, count: Int
    private let voices: UnsafeMutablePointer<Voice>
    private let wanted: UnsafeMutablePointer<Bike>      // written by `set`, under the lock
    private let target: UnsafeMutablePointer<Bike>      // the audio thread's own copy
    private var wantedVolume = 0.0, targetVolume = 0.0, volume = 0.0
    private let lock: UnsafeMutablePointer<os_unfair_lock>

    /// Voice 0 is your own bike.
    init(sampleRate: Double, bikes: Int) {
        rate = sampleRate; count = bikes
        voices = .allocate(capacity: bikes); voices.initialize(repeating: Voice(), count: bikes)
        wanted = .allocate(capacity: bikes); wanted.initialize(repeating: Bike(), count: bikes)
        target = .allocate(capacity: bikes); target.initialize(repeating: Bike(), count: bikes)
        lock = .allocate(capacity: 1); lock.initialize(to: os_unfair_lock())
        for i in 0..<bikes {
            let v = voices + i
            v.pointee.rng = UInt32(truncatingIfNeeded: 0x9E37_79B9 &* (i + 1)) | 1
            let a = i == 0 ? 0 : v.pointee.noise(), b = i == 0 ? 0 : v.pointee.noise()
            v.pointee.tone = 1 + 0.16 * a
            v.pointee.teeth = i == 0 ? 52 : 50 + (b * 3).rounded()
            v.pointee.pawls = i == 0 ? 26 : 28 + (a * 8).rounded()
            v.pointee.crank = abs(b)
            let t = v.pointee.tone
            v.pointee.chain.tune(2_300 * t, q: 1.1, rate: rate)
            v.pointee.rattle.tune(4_700 * t, q: 2.2, rate: rate)
            v.pointee.swish.tune(620 * t, q: 0.9, rate: rate)
            v.pointee.hubLow.tune(2_100 * t, q: 2.5, rate: rate)
            v.pointee.hubHigh.tune(3_900 * t, q: 2.5, rate: rate)
        }
    }

    deinit { voices.deallocate(); wanted.deallocate(); target.deallocate(); lock.deallocate() }

    /// Bikes missing from the list go quiet. `volume` 0...1.
    func set(_ bikes: [Bike], volume: Double) {
        os_unfair_lock_lock(lock)
        for i in 0..<count { if i < bikes.count { wanted[i] = bikes[i] } else { wanted[i].gain = 0 } }
        wantedVolume = volume
        os_unfair_lock_unlock(lock)
    }

    func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        if os_unfair_lock_trylock(lock) {               // busy? keep the last values for these few milliseconds
            target.update(from: wanted, count: count)
            targetVolume = wantedVolume
            os_unfair_lock_unlock(lock)
        }
        for n in 0..<frames { left[n] = 0; right[n] = 0 }
        var start = 0
        while start < frames {                          // pitch and level settings move every 64 samples
            let n = min(64, frames - start)
            for i in 0..<count { play(voices + i, target[i], left + start, right + start, n) }
            start += n
        }
        let ease = 1 - exp(-1 / (0.12 * rate))
        for n in 0..<frames {
            volume += (targetVolume - volume) * ease
            left[n] = Float(tanh(Double(left[n]) * volume))
            right[n] = Float(tanh(Double(right[n]) * volume))
        }
    }

    private func play(_ v: UnsafeMutablePointer<Voice>, _ to: Bike, _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int) {
        if to.gain <= 0, v.pointee.gainL + v.pointee.gainR < 1e-5 {   // silent: skip the work, and start fresh when next heard
            v.pointee.now = to
            v.pointee.gainL = 0; v.pointee.gainR = 0
            return
        }
        let dt = Double(n) / rate
        // The trainer reports in steps, so ease between readings.
        v.pointee.now.cadence += (to.cadence - v.pointee.now.cadence) * min(1, dt / 0.25)
        v.pointee.now.speed += (to.speed - v.pointee.now.speed) * min(1, dt / 0.4)
        v.pointee.now.cutoff += (to.cutoff - v.pointee.now.cutoff) * min(1, dt / 0.15)
        let cadence = v.pointee.now.cadence, speed = v.pointee.now.speed
        let turning = to.cadence > 15
        v.pointee.drive += ((turning ? 1 : 0) - v.pointee.drive) * min(1, dt / 0.12)
        // The hub starts clicking a moment after the legs stop, so one missed cadence reading doesn't set it off.
        let clicking = !turning && cadence < 12 && speed > 0.8
        v.pointee.coast += ((clicking ? 1 : 0) - v.pointee.coast) * min(1, dt / (clicking ? 0.08 : 0.03))

        let crankStep = cadence / 60 / rate, toothStep = crankStep * v.pointee.teeth
        let pawlStep = speed / 2.1 * v.pointee.pawls / rate
        let pace = min(speed / 11, 1.8)
        let tire = 1.1 * pow(pace, 1.3), spin = v.pointee.drive * min(cadence / 90, 1.4)
        let chainLevel = 1.0 * spin, swishLevel = 0.75 * spin
        let hubLevel = v.pointee.coast * (0.12 + 0.12 * min(pace, 1))
        v.pointee.tireK = 1 - exp(-2 * .pi * (260 + 45 * speed) / rate)
        let baseK = 1 - exp(-2 * .pi * 110 / rate)
        v.pointee.dullK = 1 - exp(-2 * .pi * min(v.pointee.now.cutoff, rate * 0.45) / rate)
        let turn = (to.pan + 1) * .pi / 4
        let toL = to.gain * cos(turn), toR = to.gain * sin(turn), gainK = 1 - exp(-1 / (0.08 * rate))

        for k in 0..<n {
            let white = v.pointee.noise()
            v.pointee.crank += crankStep; if v.pointee.crank >= 1 { v.pointee.crank -= 1 }
            v.pointee.tooth += toothStep; if v.pointee.tooth >= 1 { v.pointee.tooth -= 1 }
            v.pointee.tick = 0
            v.pointee.pawl += pawlStep
            if v.pointee.pawl >= 1 { v.pointee.pawl -= 1; v.pointee.tick = 9 + 2 * white }

            let s = sin(2 * .pi * v.pointee.crank), press = s * s                  // two downstrokes a turn
            let mesh = 1 - v.pointee.tooth, bite = mesh * mesh * mesh
            let link = white * (0.48 + 0.2 * bite) * (0.55 + 0.45 * press)
            var y = chainLevel * (v.pointee.chain.run(link) * 0.55 + v.pointee.rattle.run(link) * 0.35)
            y += swishLevel * v.pointee.swish.run(white) * press * press * 0.5
            v.pointee.tireLow += (white - v.pointee.tireLow) * v.pointee.tireK
            v.pointee.tireBase += (v.pointee.tireLow - v.pointee.tireBase) * baseK
            y += tire * (v.pointee.tireLow - v.pointee.tireBase) * 0.42
            y += hubLevel * (v.pointee.hubLow.run(v.pointee.tick) * 0.5 + v.pointee.hubHigh.run(v.pointee.tick) * 0.4)
            v.pointee.dull += (y - v.pointee.dull) * v.pointee.dullK
            v.pointee.gainL += (toL - v.pointee.gainL) * gainK
            v.pointee.gainR += (toR - v.pointee.gainR) * gainK
            outL[k] += Float(v.pointee.dull * v.pointee.gainL)
            outR[k] += Float(v.pointee.dull * v.pointee.gainR)
        }
    }
}
