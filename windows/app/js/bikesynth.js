// Bike sounds made from scratch, sample by sample: no recordings. Each bike is one voice of filtered noise: a chain whirr
// that pulses with the chainring's teeth, a soft swish on each pedal stroke, tyres that rush louder with speed, and a
// freewheel that clicks when rolling without pedalling. Runs on the audio thread (soundworklet.js) and in the tests.
export const RANGE = 30;
export const quiet = { cadence: 0, speed: 0, gain: 0, pan: 0, cutoff: 8000 };

/** How a rider sounds from the saddle of your bike. `ahead` and `left` are metres from you. */
export function heard(cadence, speed, ahead, left) {
  const d = Math.sqrt(ahead * ahead + left * left);
  if (!(d < RANGE)) return { ...quiet, cadence, speed };
  const edge = Math.min(1, (RANGE - d) / 8);       // nobody pops in at the limit
  return { cadence, speed, gain: 0.55 * edge / (1 + (d / 3) * (d / 3)), pan: -0.85 * left / Math.max(d, 0.9), cutoff: 10000 / (1 + d / 7) * (ahead < -0.5 ? 0.6 : 1) };
}

/** Two-pole band-pass (RBJ cookbook, unity peak). */
class Resonator {
  constructor(hz, q, rate) {
    const w = 2 * Math.PI * Math.min(hz, rate * 0.45) / rate, alpha = Math.sin(w) / (2 * q);
    this.b = alpha / (1 + alpha); this.a1 = -2 * Math.cos(w) / (1 + alpha); this.a2 = (1 - alpha) / (1 + alpha); this.x1 = this.x2 = this.y1 = this.y2 = 0;
  }
  run(x) { const y = this.b * (x - this.x2) - this.a1 * this.y1 - this.a2 * this.y2; this.x2 = this.x1; this.x1 = x; this.y2 = this.y1; this.y1 = y; return y; }
}
const away = v => { const r = Math.floor(Math.abs(v) + 0.5); return v < 0 ? -r : r; };      // rounds halves away from zero

class Voice {
  constructor(i, rate) {
    this.rng = (Math.imul(0x9E3779B9, i + 1) | 1) >>> 0; const a = i ? this.noise() : 0, b = i ? this.noise() : 0, t = 1 + 0.16 * a;
    this.now = { ...quiet }; this.gainL = this.gainR = this.drive = this.coast = 0; this.crank = Math.abs(b); this.tooth = this.pawl = 0;
    this.teeth = i ? 50 + away(b * 3) : 52; this.pawls = i ? 28 + away(a * 8) : 26;      // no two bikes alike
    this.chain = new Resonator(2300 * t, 1.1, rate); this.rattle = new Resonator(4700 * t, 2.2, rate); this.swish = new Resonator(620 * t, 0.9, rate);
    this.hubLow = new Resonator(2100 * t, 2.5, rate); this.hubHigh = new Resonator(3900 * t, 2.5, rate);
    this.tireLow = this.tireBase = this.dull = 0;
  }
  noise() { let r = this.rng; r ^= r << 13; r ^= r >>> 17; r ^= r << 5; this.rng = r >>> 0; return this.rng / 4294967295 * 2 - 1; }
}

export class BikeSynth {
  /** Voice 0 is your own bike. */
  constructor(rate, bikes) { this.rate = rate; this.voices = Array.from({ length: bikes }, (_, i) => new Voice(i, rate)); this.target = this.voices.map(() => ({ ...quiet })); this.goal = 0; this.volume = 0; }
  /** Bikes missing from the list go quiet. `volume` 0...1. */
  set(bikes, volume) { this.target.forEach((t, i) => { if (bikes[i]) this.target[i] = bikes[i]; else t.gain = 0; }); this.goal = volume; }
  render(left, right) {
    const frames = left.length; left.fill(0); right.fill(0);
    for (let start = 0; start < frames; start += 64) for (let i = 0; i < this.voices.length; i++) this.play(this.voices[i], this.target[i], left, right, start, Math.min(64, frames - start));
    const ease = 1 - Math.exp(-1 / (0.12 * this.rate));
    for (let n = 0; n < frames; n++) { this.volume += (this.goal - this.volume) * ease; left[n] = Math.tanh(left[n] * this.volume); right[n] = Math.tanh(right[n] * this.volume); }
  }
  play(v, to, outL, outR, start, n) {
    if (to.gain <= 0 && v.gainL + v.gainR < 1e-5) { v.now = { ...to }; v.gainL = v.gainR = 0; return; }      // silent: skip the work
    const rate = this.rate, dt = n / rate, now = v.now;      // the trainer reports in steps, so ease between readings
    now.cadence += (to.cadence - now.cadence) * Math.min(1, dt / 0.25); now.speed += (to.speed - now.speed) * Math.min(1, dt / 0.4); now.cutoff += (to.cutoff - now.cutoff) * Math.min(1, dt / 0.15);
    const { cadence, speed } = now, turning = to.cadence > 15; v.drive += ((turning ? 1 : 0) - v.drive) * Math.min(1, dt / 0.12);
    // The hub starts clicking a moment after the legs stop, so one missed cadence reading doesn't set it off.
    const clicking = !turning && cadence < 12 && speed > 0.8; v.coast += ((clicking ? 1 : 0) - v.coast) * Math.min(1, dt / (clicking ? 0.08 : 0.03));
    const crankStep = cadence / 60 / rate, toothStep = crankStep * v.teeth, pawlStep = speed / 2.1 * v.pawls / rate, pace = Math.min(speed / 11, 1.8), low = hz => 1 - Math.exp(-2 * Math.PI * hz / rate);
    const tire = 1.1 * Math.pow(pace, 1.3), spin = v.drive * Math.min(cadence / 90, 1.4), swish = 0.75 * spin, hub = v.coast * (0.12 + 0.12 * Math.min(pace, 1));
    const tireK = low(260 + 45 * speed), baseK = low(110), dullK = low(Math.min(now.cutoff, rate * 0.45)), turn = (to.pan + 1) * Math.PI / 4, toL = to.gain * Math.cos(turn), toR = to.gain * Math.sin(turn), gainK = 1 - Math.exp(-1 / (0.08 * rate));
    for (let k = start; k < start + n; k++) {
      const white = v.noise(); let tick = 0;
      v.crank += crankStep; if (v.crank >= 1) v.crank -= 1; v.tooth += toothStep; if (v.tooth >= 1) v.tooth -= 1; v.pawl += pawlStep; if (v.pawl >= 1) { v.pawl -= 1; tick = 9 + 2 * white; }
      const s = Math.sin(2 * Math.PI * v.crank), press = s * s, mesh = 1 - v.tooth, link = white * (0.48 + 0.2 * mesh * mesh * mesh) * (0.55 + 0.45 * press);      // two downstrokes a turn
      let y = spin * (v.chain.run(link) * 0.55 + v.rattle.run(link) * 0.35); y += swish * v.swish.run(white) * press * press * 0.5;
      v.tireLow += (white - v.tireLow) * tireK; v.tireBase += (v.tireLow - v.tireBase) * baseK; y += tire * (v.tireLow - v.tireBase) * 0.42;
      y += hub * (v.hubLow.run(tick) * 0.5 + v.hubHigh.run(tick) * 0.4);
      v.dull += (y - v.dull) * dullK; v.gainL += (toL - v.gainL) * gainK; v.gainR += (toR - v.gainR) * gainK; outL[k] += v.dull * v.gainL; outR[k] += v.dull * v.gainR;
    }
  }
}
