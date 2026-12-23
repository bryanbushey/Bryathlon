// Original menu music for Bryathlon, made entirely in code (no samples).
// swiftc -O scripts/menu-music.swift -o /tmp/menu-music && /tmp/menu-music <out folder> [tune name]
// For each tune it writes NAME-loop.wav (one exact loop) and NAME-preview.wav
// (the loop played twice, then a fade, so the join can be heard).
import Foundation

let sr = 44100.0
struct RNG { var s: UInt64
    mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17
        return Double(s % 2_000_003) / 1_000_001.0 - 1 } }
func hz(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }

struct Filter { // state-variable, low/band/high outputs
    var a = 0.0, b = 0.0
    mutating func run(_ x: Double, _ fc: Double, _ q: Double) -> (l: Double, b: Double, h: Double) {
        let g = tan(.pi * min(fc, 18000) / sr), k = 1 / q, a1 = 1 / (1 + g * (g + k))
        let v3 = x - b, v1 = a1 * (a + g * v3), v2 = b + g * v1
        a = 2 * v1 - a; b = 2 * v2 - b
        return (v2, v1, x - k * v1 - v2)
    } }
struct Saw { var p: Double
    mutating func run(_ f: Double) -> Double {
        let d = f / sr; p += d; if p >= 1 { p -= 1 }
        var v = 2 * p - 1
        if p < d { let t = p / d; v -= t + t - t * t - 1 }
        else if p > 1 - d { let t = (p - 1) / d; v -= t * t + t + t + 1 }
        return v } }

typealias Mono = [Double]
var tight = false // the "b" versions: no reverb or echo, no held notes, no claps
func env(_ i: Int, _ hold: Double, _ att: Double, _ rel: Double) -> Double {
    let hold = tight ? min(hold, 0.16) : hold, rel = tight ? min(rel, 0.06) : rel
    let t = Double(i) / sr
    let a = t < att ? 0.5 - 0.5 * cos(.pi * t / att) : 1
    if t < hold { return a }
    let r = (t - hold) / rel
    return r >= 1 ? 0 : a * (1 - r) * (1 - r)
}
func make(_ sec: Double, _ f: (Int) -> Double) -> Mono { (0..<Int(sec * sr)).map(f) }

// Plucked string (Karplus-Strong)
func string(_ m: Double, _ len: Double, bright: Double) -> Mono {
    let f = hz(m), period = sr / f - 0.5
    var rng = RNG(s: UInt64(m * 977) + 12345), lp = 0.0
    let n = Int(period) + 2
    var line = Mono(repeating: 0, count: n)
    for i in 0..<n { lp += bright * (rng.next() - lp); line[i] = lp }
    let mean = line.reduce(0, +) / Double(n); for i in 0..<n { line[i] -= mean }
    var w = 0, last = 0.0, dc = Filter(), soft = Filter()
    let level = (line.reduce(0) { $0 + $1 * $1 } / Double(n)).squareRoot()
    for i in 0..<n { line[i] *= 0.2 / level }
    let loss = pow(0.001, 1 / (f * 3.2))
    return make(len + 0.25) { i in
        let r = Double(w) - period + Double(n) * 2, k = Int(r), fr = r - Double(k)
        let x = line[k % n] * (1 - fr) + line[(k + 1) % n] * fr
        let y = loss * 0.5 * (x + last); last = x
        line[w] = y; w = (w + 1) % n
        // a soft fingertip rather than a pick: no click at the start of the note
        return dc.run(soft.run(x, 900 + f * 2.2, 0.7).l, 60, 0.7).h * env(i, len, 0.007, 0.25) * 2.2
    } }
func epiano(_ m: Double, _ len: Double) -> Mono {
    let w = 2 * .pi * hz(m) / sr
    return make(len + 0.6) { i in let t = Double(i) / sr, x = Double(i)
        let mod = sin(w * x) * 1.3 * exp(-t * 3) + sin(w * 7 * x) * 0.12 * exp(-t * 14)
        return sin(w * x + mod) * exp(-t * 1.1) * env(i, len, 0.006, 0.6) * 0.6 } }
func bell(_ m: Double, _ len: Double) -> Mono {
    let w = 2 * .pi * hz(m) / sr
    return make(max(len, 1.2) + 0.5) { i in let t = Double(i) / sr, x = Double(i)
        return (sin(w * x) * exp(-t * 2.2) + 0.22 * sin(w * 4.0 * x) * exp(-t * 9) + 0.18 * sin(w * 2 * x) * exp(-t * 4))
            * env(i, max(len, 1.2), 0.005, 0.5) * 0.55 } }
func saws(_ m: Double, _ len: Double, _ det: [Double], att: Double, rel: Double, q: Double, vib: Double = 0, cut: @escaping (Double) -> Double) -> Mono {
    var o = det.enumerated().map { Saw(p: Double($0.offset) * 0.37.truncatingRemainder(dividingBy: 1)) }
    var f = Filter(), g = Filter()
    return make(len + rel) { i in let t = Double(i) / sr
        let v = vib * min(1, max(0, (t - 0.18) / 0.2)) * sin(2 * .pi * 5.2 * t)
        var x = 0.0
        for j in o.indices { x += o[j].run(hz(m + det[j] + v)) }
        x /= Double(det.count).squareRoot()
        let c = cut(t)
        return g.run(f.run(x, c, q).l, c * 1.6, 0.6).l * env(i, len, att, rel) * 0.5 } }
func pad(_ m: Double, _ len: Double, _ c: Double) -> Mono {
    tight ? [] : saws(m, len, [-0.09, 0.0, 0.08], att: 0.35, rel: 0.9, q: 0.6) { _ in c } }
func bass(_ m: Double, _ len: Double, _ c: Double) -> Mono {
    let w = 2 * .pi * hz(m) / sr
    let s = saws(m, len, [0, 0.05], att: 0.006, rel: 0.08, q: 0.9) { t in c * (0.45 + exp(-t * 9)) }
    return s.enumerated().map { $1 * 0.6 + 0.5 * sin(w * Double($0)) * env($0, len, 0.006, 0.08) } }
func lead(_ m: Double, _ len: Double) -> Mono {
    saws(m, len, [-0.07, 0.07], att: 0.012, rel: 0.16, q: 1.0, vib: 0.12) { t in 1300 + 2200 * exp(-t * 5) } }
func stab(_ m: Double, _ len: Double) -> Mono {
    saws(m, len, [-0.1, 0, 0.11], att: 0.005, rel: 0.12, q: 1.1) { t in 500 + 2600 * exp(-t * 14) } }
func kick(_ soft: Double) -> Mono { var p = 0.0
    return make(0.38) { i in let t = Double(i) / sr
        p += 2 * .pi * (46 + (soft > 0.5 ? 50 : 110) * exp(-t * 32)) / sr
        let edge = t < 0.003 ? 0.5 - 0.5 * cos(.pi * t / 0.003) : (t < 0.3 ? 1 : pow(max(0, 1 - (t - 0.3) / 0.08), 2))
        return sin(p) * exp(-t * 9) * edge } }
func noise(_ sec: Double, _ fc: Double, _ q: Double, high: Bool, seed: UInt64, _ e: @escaping (Double) -> Double) -> Mono {
    var r = RNG(s: seed), f = Filter()
    return make(sec) { i in let o = f.run(r.next(), fc, q); return (high ? o.h : o.b) * e(Double(i) / sr) } }
var clap = noise(0.3, 1500, 1.1, high: false, seed: 77) { t in
    let a = min(1, t / 0.002)
    return a * ((t < 0.024 ? 0.7 * exp(-(t.truncatingRemainder(dividingBy: 0.012)) * 160) : 0) + (t > 0.024 ? exp(-(t - 0.024) * 20) : 0)) }
let hat = noise(0.09, 7000, 0.7, high: true, seed: 99) { t in min(1, t / 0.003) * exp(-t * 55) }
let shaker = noise(0.14, 5200, 0.8, high: false, seed: 55) { t in t < 0.04 ? t / 0.04 : exp(-(t - 0.04) * 45) }

// Song: every hit is placed in each of three passes, so pass two is the steady-state loop.
let passes = 3
final class Song {
    let step: Double, loopN: Int, total: Int
    var l: [Mono], r: [Mono], rev: Mono, echo: Mono  // buses 0: steady, 1: ducked by the kick
    var kicks: [Int] = []
    init(bpm: Double, bars: Int) {
        step = 60 / bpm / 4; loopN = Int((Double(bars) * 16 * step * sr).rounded()); total = loopN * passes
        let z = Mono(repeating: 0, count: total); l = [z, z]; r = [z, z]; rev = z; echo = z }
    func put(_ s: Mono, bar: Int, _ at: Double, _ gain: Double, pan: Double = 0, rv: Double = 0, ec: Double = 0, bus: Int = 0) {
        let a = (pan + 1) * .pi / 4, gl = gain * cos(a) * 1.414, gr = gain * sin(a) * 1.414
        let start = Int((Double(bar) * 16 + at) * step * sr)
        for p in 0..<passes { let o = p * loopN + start
            for i in 0..<min(s.count, total - o) { let x = s[i]
                l[bus][o + i] += x * gl; r[bus][o + i] += x * gr
                rev[o + i] += x * gain * rv; echo[o + i] += x * gain * ec } } }
    func kick(_ s: Mono, bar: Int, _ at: Double, _ g: Double) {
        put(s, bar: bar, at, g)
        for p in 0..<passes { kicks.append(p * loopN + Int((Double(bar) * 16 + at) * step * sr)) } }
    func mix(duck: Double, room: Double, wet: Double, echoSteps: Double) -> (Mono, Mono) {
        if tight { echo = Mono(repeating: 0, count: total) }
        let wet = tight ? 0 : wet
        var g = Mono(repeating: 1, count: total)
        for k in kicks { for i in 0..<Int(0.3 * sr) where k + i < total {
            let t = Double(i) / sr
            g[k + i] = min(g[k + i], 1 - duck * min(1, t / 0.008) * pow(1 - t / 0.3, 1.5)) } }
        var L = l[0], R = r[0]
        for i in 0..<total { L[i] += l[1][i] * g[i]; R[i] += r[1][i] * g[i] }
        // ping-pong echo
        let d = Int(echoSteps * step * sr); var eL = Mono(repeating: 0, count: total), eR = eL, lp = 0.0
        for i in d..<total { lp += 0.35 * (eR[i - d] - lp); eL[i] = echo[i - d] + lp * 0.42; eR[i] = eL[i - d] * 0.6
            L[i] += eL[i] * 0.5; R[i] += eR[i] * 0.7; rev[i] += (eL[i] + eR[i]) * 0.12 }
        // comb + allpass reverb
        for (ch, off) in [(0, 0), (1, 23)] {
            var out = Mono(repeating: 0, count: total)
            for c in [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617] {
                var b = Mono(repeating: 0, count: c + off), k = 0, s = 0.0
                for i in 0..<total { let y = b[k]; out[i] += y; s = y * 0.7 + s * 0.3
                    b[k] = rev[i] * 0.03 + s * room; k += 1; if k == b.count { k = 0 } } }
            for c in [556, 441, 341, 225] {
                var b = Mono(repeating: 0, count: c + off), k = 0
                for i in 0..<total { let y = b[k], x = out[i]; out[i] = y - x; b[k] = x + y * 0.5; k += 1; if k == b.count { k = 0 } } }
            var hp = Filter()
            for i in 0..<total { let y = hp.run(out[i], 180, 0.7).h * wet; if ch == 0 { L[i] += y } else { R[i] += y } }
        }
        return (L, R)
    }
}

typealias Note = (Double, Double, Double) // step, length in steps, MIDI note
func write(_ url: URL, _ L: ArraySlice<Double>, _ R: ArraySlice<Double>) {
    var d = Data(); func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    let n = L.count * 4
    d.append("RIFF".data(using: .ascii)!); u32(36 + n); d.append("WAVEfmt ".data(using: .ascii)!)
    u32(16); u16(1); u16(2); u32(44100); u32(176400); u16(4); u16(16); d.append("data".data(using: .ascii)!); u32(n)
    var pcm = [Int16](); pcm.reserveCapacity(L.count * 2)
    for (a, b) in zip(L, R) { pcm.append(Int16(max(-1, min(1, a)) * 32767)); pcm.append(Int16(max(-1, min(1, b)) * 32767)) }
    pcm.withUnsafeBytes { d.append(contentsOf: $0) }; try! d.write(to: url)
}
func finish(_ name: String, _ s: Song, _ m: (Mono, Mono), dir: URL) {
    var (L, R) = m; let n = s.loopN
    // same loudness for every tune, then a gentle limit
    var e = 0.0; for i in n..<2 * n { e += L[i] * L[i] + R[i] * R[i] }
    let g = 0.13 / (e / Double(2 * n)).squareRoot()
    for i in 0..<s.total { L[i] = 0.88 * tanh(L[i] * g / 0.88); R[i] = 0.88 * tanh(R[i] * g / 0.88) }
    write(dir.appendingPathComponent("\(name)-loop.wav"), L[n..<2 * n], R[n..<2 * n])
    var pk = 0.0, rms = 0.0, maxStep = 0.0
    for i in n..<2 * n { pk = max(pk, abs(L[i]), abs(R[i])); rms += L[i] * L[i] + R[i] * R[i]; maxStep = max(maxStep, abs(L[i] - L[i - 1])) }
    var drift = 0.0; for i in 0..<2000 { drift = max(drift, abs(L[2 * n + i] - L[n + i])) }
    print(String(format: "%@: %.2f s, peak %.3f, rms %.1f dB, join step %.4f (largest normal step %.4f), pass difference %.5f",
        name, Double(n) / sr, pk, 10 * log10(rms / Double(2 * n)), abs(L[n] - L[2 * n - 1]), maxStep, drift))
    let fade = Int(3 * sr), end = 2 * n + fade
    for i in 0..<fade { let k = pow(1 - Double(i) / Double(fade), 2); L[2 * n + i] *= k; R[2 * n + i] *= k }
    write(dir.appendingPathComponent("\(name)-preview.wav"), L[0..<end], R[0..<end])
}

// 1. ROLLOUT: warm, sunny, plucked strings and claps. D major, 112 bpm.
func rollout() -> (Song, (Mono, Mono)) {
    let s = Song(bpm: 112, bars: 16), k = kick(0)
    let ch: [(Double, [Double])] = [(43, [55, 62, 66, 71]), (45, [57, 61, 64, 69]), (47, [59, 62, 66, 69]), (42, [57, 62, 66, 69]),
        (43, [55, 62, 66, 71]), (45, [57, 61, 64, 71]), (38, [57, 62, 66, 69]), (45, [57, 62, 64, 69])]
    let tune: [[Note]] = [[(0, 2, 69), (2, 2, 71), (4, 6, 74), (12, 4, 76)], [(0, 6, 76), (8, 4, 73), (12, 4, 69)],
        [(0, 2, 69), (2, 2, 71), (4, 6, 78), (12, 4, 76)], [(0, 12, 74)],
        [(0, 2, 69), (2, 2, 71), (4, 6, 74), (10, 2, 78), (12, 4, 79)], [(0, 4, 78), (4, 6, 76), (10, 6, 73)],
        [(0, 4, 74), (4, 4, 78), (8, 8, 81)], [(0, 10, 76)]]
    for b in 0..<16 { let (root, c) = ch[b % 8], big = b >= 8, st = s.step
        for (i, n) in [0, 2, 1, 3, 2, 1, 3, 2].enumerated() {
            s.put(string(c[n], st * 3.5, bright: 0.45), bar: b, Double(i) * 2, i % 2 == 0 ? 0.30 : 0.22, pan: -0.45, rv: 0.25, bus: 1) }
        if big { for (at, g) in [(0.0, 0.17), (3, 0.11), (6, 0.15), (8, 0.15), (11, 0.11), (14, 0.14)] {
            for (j, n) in c.enumerated() { s.put(string(n + 12, st * 2, bright: 0.6), bar: b, at + Double(j) * 0.09, g, pan: 0.5, rv: 0.2, bus: 1) } } }
        for n in c.prefix(3) { s.put(pad(n, st * 15, big ? 1300 : 800), bar: b, 0, big ? 0.075 : 0.05, rv: 0.4, bus: 1) }
        for (at, ln, up) in [(0.0, 5.0, 0.0), (6, 2, 0), (8, 4, 0), (12, 2, 0), (14, 2, 12)] where big || at < 7 {
            s.put(bass(root - (root > 44 ? 0 : 0) , st * ln * 0.9, 600), bar: b, at, up > 0 ? 0.24 : 0.34, bus: 1) }
        for (at, ln, n) in tune[b % 8] {
            s.put(string(n, st * ln + 0.3, bright: 0.4), bar: b, at, 0.55, pan: 0.1, rv: 0.35, ec: 0.22)
            s.put(bell(n, st * ln), bar: b, at, big ? 0.30 : 0.18, pan: 0.15, rv: 0.4, ec: 0.15)
            if big { s.put(bell(n + 12, st * ln), bar: b, at, 0.09, pan: -0.2, rv: 0.6) } }
        s.kick(k, bar: b, 0, 0.6); s.kick(k, bar: b, 8, 0.55); if big { s.kick(k, bar: b, 6, 0.35) }
        for at in [4.0, 12] where b >= 4 { s.put(clap, bar: b, at, big ? 0.5 : 0.32, pan: 0.05, rv: 0.35) }
        for i in 0..<8 { s.put(shaker, bar: b, Double(i) * 2 - (i == 0 ? 0 : 0.3), i % 2 == 1 ? 0.22 : 0.12, pan: 0.35) }
        if b == 15 { for (i, at) in [10.0, 13, 14].enumerated() { s.put(clap, bar: b, at, 0.2 + 0.08 * Double(i), rv: 0.35) } }
    }
    return (s, s.mix(duck: 0.25, room: 0.80, wet: 0.9, echoSteps: 3))
}
// 2. FIRST LIGHT: calm early-morning feel, electric piano and bells. F major, 80 bpm.
func firstLight() -> (Song, (Mono, Mono)) {
    let s = Song(bpm: 80, bars: 12), k = kick(1)
    let ch: [(Double, [Double])] = [(41, [57, 60, 64, 67]), (45, [55, 60, 64, 67]), (46, [57, 60, 62, 65]), (46, [57, 60, 62, 65]),
        (38, [57, 60, 64, 65]), (36, [55, 60, 62, 64]), (46, [57, 60, 62, 65]), (36, [55, 58, 60, 65]),
        (43, [57, 58, 62, 65]), (45, [55, 60, 64, 67]), (46, [57, 60, 62, 65]), (36, [55, 60, 62, 65])]
    let tune: [[Note]] = [[(0, 6, 79), (6, 2, 81), (8, 8, 84)], [(0, 8, 79), (8, 8, 76)], [(0, 6, 77), (6, 2, 74), (8, 8, 72)], [],
        [(0, 6, 77), (6, 2, 79), (8, 8, 81)], [(0, 8, 79), (8, 8, 74)], [(0, 12, 77)], [(8, 4, 72), (12, 4, 74)],
        [(0, 8, 81), (8, 4, 77), (12, 4, 74)], [(0, 8, 76), (8, 8, 79)], [(0, 8, 77), (8, 8, 74)], [(0, 12, 79)]]
    for b in 0..<12 { let (root, c) = ch[b], st = s.step
        for (j, n) in c.enumerated() {
            s.put(pad(n, st * 15.5, b >= 4 ? 900 : 650), bar: b, 0, 0.10, pan: [-0.5, 0.4, -0.2, 0.55][j], rv: 0.7, bus: 1)
            s.put(epiano(n, st * 7), bar: b, Double(j) * 0.18, 0.20, pan: -0.2, rv: 0.35) }
        for (i, n) in [1, 2, 3, 2].enumerated() { s.put(epiano(c[n] + (i == 2 ? 12 : 0), st * 3), bar: b, 8 + Double(i) * 2, 0.13, pan: 0.3, rv: 0.45, ec: 0.35) }
        s.put(bass(root, st * 9, 260), bar: b, 0, 0.34); s.put(bass(root, st * 5, 260), bar: b, 10, 0.24)
        for (at, ln, n) in tune[b] { s.put(bell(n, st * ln), bar: b, at, 0.40, pan: 0.08, rv: 0.7, ec: 0.35) }
        if b >= 4 { s.kick(k, bar: b, 0, 0.42); s.kick(k, bar: b, 10, 0.28)
            for i in 0..<8 { s.put(shaker, bar: b, Double(i) * 2, i % 4 == 2 ? 0.13 : 0.06, pan: -0.3, rv: 0.2) } }
    }
    return (s, s.mix(duck: 0.2, room: 0.87, wet: 1.1, echoSteps: 6))
}
// 3. BREAKAWAY: driving race-day electronics. E minor, 126 bpm.
func breakaway() -> (Song, (Mono, Mono)) {
    let s = Song(bpm: 126, bars: 16), k = kick(0)
    let ch: [(Double, [Double])] = [(40, [59, 64, 67]), (40, [59, 64, 67]), (36, [60, 64, 67]), (38, [57, 62, 66]),
        (40, [59, 64, 67]), (43, [59, 62, 67]), (36, [60, 64, 67]), (35, [59, 62, 66])]
    let tune: [[Note]] = [[(0, 3, 71), (3, 3, 71), (6, 2, 74), (8, 6, 76), (14, 2, 74)], [(0, 6, 71), (6, 2, 69), (8, 8, 67)],
        [(0, 3, 67), (3, 3, 69), (6, 2, 71), (8, 8, 76)], [(0, 6, 74), (6, 2, 69), (8, 8, 66)],
        [(0, 3, 71), (3, 3, 71), (6, 2, 74), (8, 6, 76), (14, 2, 74)], [(0, 6, 79), (6, 2, 78), (8, 8, 74)],
        [(0, 3, 76), (3, 3, 74), (6, 2, 71), (8, 4, 67), (12, 4, 69)], [(0, 12, 71)]]
    for b in 0..<16 { let (root, c) = ch[b % 8], big = b >= 8, st = s.step
        for i in 0..<16 where i % 4 != 0 { s.put(bass(root + (i % 8 == 7 ? 12 : 0), st * 0.75, big ? 900 : 550), bar: b, Double(i), 0.30, bus: 1) }
        s.put(bass(root, st * 0.8, 600), bar: b, 0, 0.26, bus: 1)
        for n in c { s.put(pad(n, st * 15.5, big ? 1500 : 800), bar: b, 0, 0.07, rv: 0.5, bus: 1)
            for at in [0.0, 3, 6, 10, 13] { s.put(stab(n, st * 1.1), bar: b, at, big ? 0.15 : 0.09, pan: at.truncatingRemainder(dividingBy: 2) == 0 ? -0.4 : 0.4, rv: 0.3, ec: 0.15, bus: 1) } }
        let arp = [c[0], c[1], c[2], c[1] + 12]
        if big { for i in 0..<16 { s.put(bell(arp[i % 4] + 12, 0.1), bar: b, Double(i), 0.06, pan: i % 2 == 0 ? 0.6 : -0.6, rv: 0.3) } }
        for (at, ln, n) in tune[b % 8] {
            s.put(lead(n, st * ln * 0.92), bar: b, at, big ? 0.34 : 0.27, rv: 0.35, ec: 0.25)
            if big { s.put(lead(n - 12, st * ln * 0.92), bar: b, at, 0.14, pan: -0.25, rv: 0.3) } }
        for i in 0..<4 where !(b == 15 && i == 3) { s.kick(k, bar: b, Double(i) * 4, 0.72) }
        if b >= 4 { for at in [4.0, 12] { s.put(clap, bar: b, at, 0.5, rv: 0.3) } }
        for i in 0..<4 { s.put(hat, bar: b, Double(i) * 4 + 2, big ? 0.20 : 0.13, pan: 0.2) }
        if big { for i in 0..<16 { s.put(shaker, bar: b, Double(i), i % 4 == 2 ? 0.14 : 0.07, pan: -0.35) } }
        if b == 7 || b == 15 { for i in 0..<6 { s.put(clap, bar: b, 10 + Double(i), 0.12 + 0.05 * Double(i), rv: 0.4) } }
    }
    return (s, s.mix(duck: 0.55, room: 0.80, wet: 0.8, echoSteps: 3))
}

// --- More in the driving style of Breakaway ---
let snare: Mono = { let n = noise(0.32, 1900, 0.6, high: false, seed: 31) { t in min(1, t / 0.003) * exp(-t * 17) }
    return n.enumerated().map { let t = Double($0) / sr; return $1 * 0.8 + 0.5 * sin(2 * .pi * (185 * t + 1.6 * (1 - exp(-t * 40)))) * exp(-t * 22) * min(1, t / 0.003) } }()
func brass(_ m: Double, _ len: Double) -> Mono { // slow-opening synth brass
    saws(m, len, [-0.08, 0.0, 0.09], att: 0.03, rel: 0.25, q: 0.8, vib: 0.1) { t in 700 + 2300 * (1 - exp(-t * 14)) * exp(-t * 1.2) } }
func reese(_ m: Double, _ len: Double, _ c: Double) -> Mono { // growling detuned bass over a clean low note
    let w = 2 * .pi * hz(m) / sr
    return saws(m + 12, len, [-0.22, 0.0, 0.2], att: 0.012, rel: 0.1, q: 1.2) { t in c * (1 + 0.45 * sin(2 * .pi * 2.9 * t)) }
        .enumerated().map { $1 * 0.5 + 0.6 * sin(w * Double($0)) * env($0, len, 0.012, 0.1) } }
func superSaw(_ m: Double, _ len: Double, _ c: Double, _ fall: Double) -> Mono {
    saws(m, len, [-0.17, -0.08, 0, 0.09, 0.16], att: 0.006, rel: 0.18, q: 0.8) { t in 600 + c * exp(-t * fall) } }

// 4. NIGHT STAGE: big retro synths, bouncing octave bass, long soaring tune. A minor, 110 bpm.
func nightStage() -> (Song, (Mono, Mono)) {
    let s = Song(bpm: 110, bars: 16), k = kick(0)
    let ch: [(Double, [Double])] = [(45, [57, 60, 64]), (41, [57, 60, 65]), (38, [57, 62, 65]), (40, [55, 59, 64]),
        (45, [57, 60, 64]), (36, [55, 60, 64]), (41, [57, 60, 65]), (43, [55, 59, 62])]
    let tune: [[Note]] = [[(0, 6, 76), (6, 2, 74), (8, 8, 72)], [(0, 12, 69), (12, 4, 72)], [(0, 6, 74), (6, 2, 76), (8, 8, 77)], [(0, 8, 76), (8, 8, 71)],
        [(0, 6, 76), (6, 2, 79), (8, 8, 81)], [(0, 6, 79), (6, 2, 76), (8, 8, 72)], [(0, 4, 77), (4, 4, 76), (8, 4, 72), (12, 4, 69)], [(0, 6, 71), (6, 10, 74)]]
    for b in 0..<16 { let (root, c) = ch[b % 8], big = b >= 8, st = s.step
        for i in 0..<8 { s.put(bass(root + (i % 2 == 1 ? 12 : 0), st * 1.5, big ? 900 : 600), bar: b, Double(i) * 2, i % 2 == 1 ? 0.24 : 0.34, bus: 1) }
        for (j, n) in c.enumerated() { s.put(pad(n, st * 15.5, big ? 1900 : 1100), bar: b, 0, 0.12, pan: [-0.5, 0, 0.5][j], rv: 0.5, bus: 1) }
        let arp = [c[0], c[1], c[2], c[0] + 12, c[2], c[1], c[2], c[1]]
        for i in 0..<16 where i % 2 == 0 || big { s.put(stab(arp[i % 8] + 12, st * 0.7), bar: b, Double(i), 0.09, pan: i % 4 < 2 ? 0.5 : -0.5, rv: 0.25, ec: 0.2, bus: 1) }
        for (at, ln, n) in tune[b % 8] { s.put(brass(n, st * ln * 0.95), bar: b, at, big ? 0.34 : 0.28, rv: 0.5, ec: 0.3)
            if big { s.put(brass(n - 12, st * ln * 0.95), bar: b, at, 0.15, pan: 0.25, rv: 0.4) } }
        s.kick(k, bar: b, 0, 0.7); s.kick(k, bar: b, 8, 0.7); if big { s.kick(k, bar: b, 6, 0.45) }
        for at in [4.0, 12] { s.put(snare, bar: b, at, b >= 4 ? 0.55 : 0.32, rv: 0.8) }
        for i in 0..<8 { s.put(hat, bar: b, Double(i) * 2, i % 2 == 1 ? 0.15 : 0.08, pan: 0.25) }
        if b == 15 { for (i, at) in [10.0, 13, 14, 15].enumerated() { s.put(snare, bar: b, at, 0.22 + 0.06 * Double(i), pan: Double(i) * 0.2 - 0.3, rv: 0.6) } }
    }
    return (s, s.mix(duck: 0.4, room: 0.84, wet: 1.0, echoSteps: 3))
}
// 5. FULL GAS: fast broken drums, growling bass, bright keys. D minor, 172 bpm.
func fullGas() -> (Song, (Mono, Mono)) {
    let s = Song(bpm: 172, bars: 24), k = kick(0)
    let ch: [(Double, [Double])] = [(38, [62, 65, 69]), (38, [62, 65, 69]), (34, [62, 65, 70]), (34, [62, 65, 70]),
        (43, [62, 67, 70]), (43, [62, 67, 70]), (36, [60, 64, 67]), (33, [61, 64, 69])]
    let tune: [[Note]] = [[(0, 3, 74), (3, 3, 77), (6, 4, 81), (10, 6, 79)], [(0, 6, 77), (6, 2, 76), (8, 6, 74)],
        [(0, 3, 74), (3, 3, 77), (6, 4, 82), (10, 6, 81)], [(0, 12, 77)], [(0, 3, 79), (3, 3, 77), (6, 4, 74), (10, 6, 70)], [(0, 12, 74)],
        [(0, 3, 76), (3, 3, 79), (6, 4, 84), (10, 6, 79)], [(0, 8, 81), (8, 4, 76), (12, 4, 73)]]
    for b in 0..<24 { let (root, c) = ch[b % 8], part = b / 8, st = s.step
        s.put(reese(root, st * 9, part == 0 ? 260 : 480), bar: b, 0, 0.36, bus: 1)
        s.put(reese(root, st * 4.5, part == 0 ? 260 : 620), bar: b, 10, 0.32, bus: 1)
        for (j, n) in c.enumerated() { s.put(pad(n, st * 15.5, part == 2 ? 1800 : 900), bar: b, 0, 0.09, pan: [-0.6, 0, 0.6][j], rv: 0.6, bus: 1)
            for at in [0.0, 6, 11] { s.put(epiano(n, st * 2), bar: b, at, part == 0 ? 0.10 : 0.15, pan: -0.3, rv: 0.35, ec: 0.15, bus: 1) } }
        for (at, ln, n) in tune[b % 8] { s.put(epiano(n, st * ln), bar: b, at, 0.36, pan: 0.1, rv: 0.4, ec: 0.3)
            s.put(bell(n, st * ln), bar: b, at, 0.24, rv: 0.4, ec: 0.2)
            if part == 2 { s.put(lead(n, st * ln * 0.9), bar: b, at, 0.22, pan: -0.1, rv: 0.4, ec: 0.2) } }
        s.kick(k, bar: b, 0, 0.75); s.kick(k, bar: b, 10, 0.65); if part > 0 && b % 2 == 1 { s.kick(k, bar: b, 7, 0.4) }
        for at in [4.0, 12] { s.put(snare, bar: b, at, part == 0 ? 0.42 : 0.6, rv: 0.3) }
        if part > 0 { for at in [7.0, 9, 15] { s.put(snare, bar: b, at, 0.12, pan: 0.2, rv: 0.3) } }
        for i in 0..<8 { s.put(hat, bar: b, Double(i) * 2, i % 2 == 1 ? 0.17 : 0.10, pan: 0.3) }
        if part > 0 { for i in 0..<16 { s.put(shaker, bar: b, Double(i), i % 4 == 2 ? 0.11 : 0.05, pan: -0.4) } }
        if b % 8 == 7 { for i in 0..<4 { s.put(snare, bar: b, 12 + Double(i), 0.16 + 0.07 * Double(i), rv: 0.4) } }
    }
    return (s, s.mix(duck: 0.4, room: 0.80, wet: 0.8, echoSteps: 6))
}
// 6. FINAL KILOMETRE: racing pattern of short notes that opens into wide chords. G minor, 134 bpm.
func finalKilometre() -> (Song, (Mono, Mono)) {
    let s = Song(bpm: 134, bars: 16), k = kick(0)
    let ch: [(Double, [Double])] = [(43, [58, 62, 67]), (39, [58, 63, 67]), (36, [60, 63, 67]), (41, [57, 60, 65]),
        (43, [58, 62, 67]), (34, [58, 62, 65]), (39, [58, 63, 67]), (38, [57, 62, 66])]
    let hook: [[Double]] = [[67, 74, 70, 74, 79, 77], [75, 70, 67, 70, 75, 74], [72, 67, 75, 72, 79, 77], [77, 72, 69, 72, 77, 81],
        [82, 79, 74, 79, 82, 81], [77, 74, 70, 74, 77, 82], [79, 75, 70, 75, 79, 75], [78, 74, 69, 74, 78, 81]]
    for b in 0..<16 { let (root, c) = ch[b % 8], big = b >= 8, st = s.step
        for i in 0..<4 { s.put(bass(root, st * 1.7, big ? 1000 : 700), bar: b, Double(i) * 4 + 2, 0.42, bus: 1) }
        let open = 700 + 260 * Double(b % 8)
        for (at, n) in zip([0.0, 3, 6, 9, 12, 14], hook[b % 8]) {
            s.put(superSaw(n, st * 1.6, big ? 4200 : 1200 + open, 9), bar: b, at, 0.30, pan: 0.05, rv: 0.35, ec: 0.3)
            if big { s.put(bell(n + 12, 0.1), bar: b, at, 0.10, pan: -0.3, rv: 0.5, ec: 0.2) } }
        for (j, n) in c.enumerated() { let p = [-0.6, 0.1, 0.6][j]
            if big { s.put(superSaw(n, st * 15.2, 1900, 0.5), bar: b, 0, 0.15, pan: p, rv: 0.5, bus: 1)
                s.put(superSaw(n + 12, st * 15.2, 1500, 0.5), bar: b, 0, 0.07, pan: -p, rv: 0.5, bus: 1) }
            else { s.put(pad(n, st * 15.5, open), bar: b, 0, 0.11, pan: p, rv: 0.5, bus: 1) } }
        for i in 0..<4 { s.kick(k, bar: b, Double(i) * 4, 0.75) }
        if b >= 4 { for at in [4.0, 12] { s.put(clap, bar: b, at, 0.42, rv: 0.35) } }
        for i in 0..<4 { s.put(hat, bar: b, Double(i) * 4 + 2, big ? 0.24 : 0.12, pan: -0.15) }
        if big { for i in 0..<16 where i % 4 != 2 { s.put(shaker, bar: b, Double(i), 0.07, pan: 0.4) } }
        if b == 7 || b == 15 { for i in 0..<8 { s.put(snare, bar: b, 8 + Double(i), 0.07 + 0.035 * Double(i), rv: 0.4) } }
    }
    return (s, s.mix(duck: 0.65, room: 0.84, wet: 0.9, echoSteps: 3))
}

// Tuning check: how far a plucked string sits from its note, in cents.
for m in [57.0, 69, 81] {
    let x = string(m, 1, bright: 0.6), p = sr / hz(m)
    func ac(_ lag: Double) -> Double { let k = Int(lag), f = lag - Double(k)
        return (8000..<20000).reduce(0) { $0 + x[$1] * (x[$1 + k] * (1 - f) + x[$1 + k + 1] * f) } }
    let best = stride(from: -30.0, through: 30, by: 1).max { ac(20 * p * pow(2, $0 / 1200)) < ac(20 * p * pow(2, $1 / 1200)) }!
    print("string \(Int(m)): \(-best) cents")
}
let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
for (n, f) in [("1-rollout", rollout), ("2-first-light", firstLight), ("3-breakaway", breakaway),
    ("4-night-stage", nightStage), ("5-full-gas", fullGas), ("6-final-kilometre", finalKilometre),
    ("3b-breakaway-tight", breakaway)] where CommandLine.arguments.count < 3 || CommandLine.arguments[2] == n {
    tight = n.hasSuffix("-tight"); let claps = clap; if tight { clap = [] }
    let (s, m) = f(); clap = claps; finish(n, s, m, dir: dir) }
