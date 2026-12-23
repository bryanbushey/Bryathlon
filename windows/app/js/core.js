// Bryathlon's ride logic: a line-by-line port of Sources/TrainerCore (Swift). tests/core-test.js checks it against
// numbers produced by the Swift code, so change both or neither.

const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
const sum = a => a.reduce((x, y) => x + y, 0);
/** Swift's .rounded(): halves away from zero. */
export const round = v => v < 0 ? -Math.round(-v) : Math.round(v);
/** IEEE remainder: result in [-m/2, m/2]. */
export function remainder(a, m) {
  const q = a / m; let n = Math.round(q);
  if (Math.abs(q - Math.trunc(q)) === 0.5 && n % 2 !== 0) n -= 1;
  return a - n * m;
}

// ───── Courses ─────

export class Course {
  constructor(j) {
    Object.assign(this, j);                     // id, name, summary, scenery, credit, origin [lat, lon]
    this.dist = j.points.map(p => p[0]); this.elev = j.points.map(p => p[1]);
    this.lapLengthM = this.dist[this.dist.length - 1] ?? 0;
    this.minElevation = Math.min(...this.elev); this.maxElevation = Math.max(...this.elev);
    this.gainM = sum(this.elev.slice(1).map((e, i) => Math.max(e - this.elev[i], 0)));
  }
  lapPosition(m) { const l = this.lapLengthM; if (l <= 0) return 0; const r = m % l; return r < 0 ? r + l : r; }
  lap(m) { return this.lapLengthM > 0 ? Math.trunc(m / this.lapLengthM) + 1 : 1; }
  _seg(d) {
    let lo = 0, hi = this.dist.length - 1;
    while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (this.dist[mid] <= d) lo = mid; else hi = mid; }
    return lo;
  }
  elevation(m) {
    const d = this.lapPosition(m), i = this._seg(d), a = this.dist[i], b = this.dist[i + 1];
    return this.elev[i] + (this.elev[i + 1] - this.elev[i]) * ((d - a) / Math.max(b - a, 0.001));
  }
  /** Fraction: 0.05 = 5 %. */
  grade(m) {
    const i = this._seg(this.lapPosition(m));
    return (this.elev[i + 1] - this.elev[i]) / Math.max(this.dist[i + 1] - this.dist[i], 0.001);
  }
}

/** The course's shape on the ground, evenly spaced points. x east, z south, metres. */
export class CourseLayout {
  constructor(course, spacing = 5) {
    this.course = course; this.spacing = spacing;
    const length = Math.max(course.lapLengthM, 100), px = [], pz = [], o = course.outline;
    if (o && o.length >= 3) {
      const m = o.length, sub = 24;
      const cr = (a, b, c, d, t) => 0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (-a + 3 * b - 3 * c + d) * t * t * t);
      for (let i = 0; i < m; i++) {
        const p0 = o[(i - 1 + m) % m], p1 = o[i], p2 = o[(i + 1) % m], p3 = o[(i + 2) % m];
        for (let s = 0; s < sub; s++) { const t = s / sub; px.push(cr(p0[0], p1[0], p2[0], p3[0], t)); pz.push(cr(p0[1], p1[1], p2[1], p3[1], t)); }
      }
      px.push(o[0][0]); pz.push(o[0][1]);
    } else {
      for (let i = 0; i <= 4000; i++) {
        const t = i / 4000 * 2 * Math.PI; let r = 1;
        for (const [h, a, ph] of [[2, 0.22, 0.4], [3, 0.12, 1.9], [5, 0.05, 0.7]]) r += a * Math.sin(h * t + ph);
        px.push(r * Math.cos(t)); pz.push(r * Math.sin(t));
      }
    }
    const n = px.length - 1, cum = [0];
    for (let i = 1; i <= n; i++) cum.push(cum[i - 1] + Math.hypot(px[i] - px[i - 1], pz[i] - pz[i - 1]));
    const scale = this.outlineScale = length / cum[n], count = this.count = round(length / spacing);
    this.xs = new Float64Array(count); this.zs = new Float64Array(count);
    let j = 0;
    for (let k = 0; k < count; k++) {
      const target = k * spacing / scale;
      while (j < n - 1 && cum[j + 1] < target) j++;
      const f = (target - cum[j]) / Math.max(cum[j + 1] - cum[j], 1e-12);
      this.xs[k] = (px[j] + (px[j + 1] - px[j]) * f) * scale; this.zs[k] = (pz[j] + (pz[j + 1] - pz[j]) * f) * scale;
    }
    this.minX = Math.min(...this.xs); this.maxX = Math.max(...this.xs); this.minZ = Math.min(...this.zs); this.maxZ = Math.max(...this.zs);
  }
  _h(i) { const n = this.count, a = (i - 2 + n) % n, b = (i + 2) % n; return Math.atan2(this.xs[b] - this.xs[a], this.zs[b] - this.zs[a]); }
  pose(m, lateral = 0) {
    const fi = this.course.lapPosition(m) / this.spacing, i = Math.floor(fi) % this.count, k = (i + 1) % this.count, f = fi - Math.floor(fi);
    const x = this.xs[i] + (this.xs[k] - this.xs[i]) * f, z = this.zs[i] + (this.zs[k] - this.zs[i]) * f;
    const h0 = this._h(i), heading = h0 + remainder(this._h(k) - h0, 2 * Math.PI) * f;
    return { x: x + Math.cos(heading) * lateral, z: z - Math.sin(heading) * lateral, y: this.course.elevation(m), heading };
  }
  lean(m, speed) {
    const reach = 8, limit = 0.40;
    const turn = remainder(this.pose(m + reach).heading - this.pose(m - reach).heading, 2 * Math.PI) / (2 * reach);
    return limit * Math.tanh(1.6 * Math.atan(turn * speed * speed / 9.81) / limit);
  }
  /** [lat, lon] on the real map, or null. */
  coordinate(m) {
    const o = this.course.origin; if (!o) return null;
    const p = this.pose(m), s = this.course.outline ? this.outlineScale : 1;
    return [o[0] - p.z / s / 110540, o[1] + p.x / s / (111320 * Math.cos(o[0] * Math.PI / 180))];
  }
}

// ───── Physics ─────

export class VirtualBike {
  constructor(riderKg, heightCm, bikeKg = 8) {
    Object.assign(this, { riderKg, heightCm, bikeKg, crr: 0.004, airDensity: 1.225, drivetrainLoss: 0.02, draftFactor: 1, speedMps: 0, distanceM: 0 });
  }
  get totalKg() { return this.riderKg + this.bikeKg; }
  get cda() { return 0.0293 * Math.pow(this.heightCm / 100, 0.725) * Math.pow(this.riderKg, 0.425) + 0.0604; }
  step(watts, dt, grade = 0) {
    if (!(dt > 0)) return this.speedMps;
    const n = Math.max(Math.ceil(dt / 0.1), 1), h = dt / n, M = this.totalKg, cda = this.cda, angle = Math.atan(grade);
    const gravity = M * 9.81 * Math.sin(angle), rollingMax = this.crr * M * 9.81 * Math.cos(angle);
    for (let i = 0; i < n; i++) {
      const v = this.speedMps, drive = Math.max(watts, 0) * (1 - this.drivetrainLoss) / Math.max(v, 1);
      const drag = 0.5 * this.airDensity * cda * this.draftFactor * v * v;
      const rolling = v > 0.01 ? rollingMax : Math.min(rollingMax, Math.max(drive - gravity, 0));
      this.speedMps = Math.max(v + (drive - drag - rolling - gravity) / M * h, 0);
      this.distanceM += (v + this.speedMps) / 2 * h;
    }
    return this.speedMps;
  }
  reset() { this.speedMps = 0; this.distanceM = 0; }
  resistingForce(v, grade) {
    const a = Math.atan(grade), M = this.totalKg;
    return 0.5 * this.airDensity * this.cda * this.draftFactor * v * v + this.crr * M * 9.81 * Math.cos(a) + M * 9.81 * Math.sin(a);
  }
  steadySpeed(watts) {
    const p = Math.max(watts, 0) * (1 - this.drivetrainLoss); if (p <= 0) return 0;
    const k = 0.5 * this.airDensity * this.cda * this.draftFactor, r = this.crr * this.totalKg * 9.81;
    let v = 10;
    for (let i = 0; i < 50; i++) v -= (k * v * v * v + r * v - p) / (3 * k * v * v + r);
    return Math.max(v, 0);
  }
}

/** The most drag you can save, and the least that counts as a draft. */
export const MAX_SAVING = 0.5, NOTICEABLE = 0.08;
/** others: [{ahead, lateral}] → share of solo drag felt (1 = none saved). */
export function draftFactor(others) {
  let wheel = 0, bunch = 0;
  for (const o of others) {
    if (o.ahead > 0.3 && o.ahead < 14)
      wheel = Math.max(wheel, Math.min(0.36 * Math.exp(-(o.ahead - 0.8) / 3.2), 0.36) * clamp(1 - (Math.abs(o.lateral) - 0.35) / 1.1, 0, 1));
    if (o.ahead > -2 && o.ahead < 18 && Math.abs(o.lateral) < 3.5) bunch++;
  }
  return 1 - Math.min(wheel + Math.min(bunch * 0.012, 0.14) * (wheel > 0.05 ? 1 : 0.4), MAX_SAVING);
}

export class Gearing {
  static wheel = 2.105; static minCadence = 45; static maxSurgeWkg = 0.8;
  /** A Canyon Endurace CFR Di2's: every chainring and sprocket together, easiest first. */
  static gears = [36, 52].flatMap(front => [11, 12, 13, 14, 15, 16, 17, 19, 21, 24, 27, 30].map(rear => ({ front, rear, ratio: front / rear }))).sort((a, b) => a.ratio - b.ratio);
  constructor(index = 10) { this.index = clamp(index, 0, Gearing.gears.length - 1); }
  get ratio() { return Gearing.gears[this.index].ratio; }
  get number() { return this.index + 1; }
  get count() { return Gearing.gears.length; }
  get label() { const g = Gearing.gears[this.index]; return `${g.front} × ${g.rear}`; }
  shift(harder) { const n = clamp(this.index + (harder ? 1 : -1), 0, this.count - 1), c = n !== this.index; this.index = n; return c; }
  speed(rpm) { return Math.max(rpm, 0) / 60 * this.ratio * Gearing.wheel; }
  static closest(speed, rpm) {
    let best = 0, d = Infinity;
    for (let i = 0; i < Gearing.gears.length; i++) { const e = Math.abs(new Gearing(i).speed(rpm) - speed); if (e < d) { d = e; best = i; } }
    return new Gearing(best);
  }
  targetPower(bike, roadSpeed, grade, rpm) {
    const v = this.speed(Math.max(rpm, Gearing.minCadence));
    const force = Math.max(bike.resistingForce(v, grade), bike.resistingForce(v, 0) * 0.5);
    const push = Math.max(v - roadSpeed, 0) / 4 * (bike.riderKg + bike.bikeKg);
    const surge = Math.min(push * v, Gearing.maxSurgeWkg * bike.riderKg) * Math.min(Math.max(rpm, 0) / 70, 1);
    return Math.min(force * v / (1 - bike.drivetrainLoss) + surge, 1500);
  }
}

/** How far away another rider is: feet up to 300 ft and miles beyond (metres up to 100 m and km beyond). */
export function gapText(metres, imperial) {
  const m = Math.abs(metres), feet = Math.round(m * 3.28084);
  if (imperial) return feet <= 300 ? `${feet} ft` : `${(m / 1609.344).toFixed(2)} mi`;
  return Math.round(m) <= 100 ? `${m.toFixed(0)} m` : `${(m / 1000).toFixed(2)} km`;
}

/**
 * Virtual gears through slope simulation: finds the slope that makes the trainer's force match the gear. The trainer
 * answers late (nothing for 1.5 s, then eases over 3 s), so each change is sent too strong at first and then settles.
 * Right after a gear change the push is stronger still, because that is when the wait is felt.
 */
export class GearSimulation {
  // Fitted to one ride on a Zwift Hub: seconds, times the missing slope, and 0.01 % slope.
  static lagS = 3; static deadS = 1.5; static boost = 1; static shiftBoost = 2.5; static shiftS = 3; static maxBoost = 600;
  constructor() { this.sinceShift = 60; this.easedRpm = 0; this.steadyFor = 0; this.metresPerTurn = 39 / 14 * Gearing.wheel; this.strength = 1; this.sent = 0; this.settled = 0; this.felt = 0; this.history = []; }
  observe(speedMps, rpm, watts, dt) {
    this.follow(dt);
    if (!(rpm > 40 && dt > 0)) { this.steadyFor = 0; this.easedRpm = rpm; return; }
    this.easedRpm += (rpm - this.easedRpm) * Math.min(1, dt / 2);
    this.steadyFor = Math.abs(rpm - this.easedRpm) < 2 ? this.steadyFor + dt : 0;
    if (speedMps != null && speedMps > 1) this.metresPerTurn += (clamp(speedMps / (rpm / 60), 2.5, 11) - this.metresPerTurn) * Math.min(1, dt / 3);
    const v = this.metresPerTurn * rpm / 60, expected = (85 * 9.81 * (Math.trunc(this.felt) / 10000 + 0.004) + 0.5 * 0.51 * v * v) * v;
    if (this.steadyFor > 4 && watts != null && watts > 20 && expected > 40)
      this.strength += (clamp(watts / expected, 0.6, 1.6) - this.strength) * Math.min(1, dt / 20);
  }
  /** Keep up with where the trainer's slope is by now, without (settled) and with (felt) its dead time. */
  follow(dt) {
    if (!(dt > 0)) return; const H = this.history, { lagS, deadS } = GearSimulation, k = Math.min(1, dt / lagS); this.sinceShift += dt;
    this.settled += (this.sent - this.settled) * k;
    for (const h of H) h.age += dt; H.push({ age: 0, slope: this.sent });
    while (H.length > 1 && H[1].age >= deadS) H.shift();
    if (H[0].age >= deadS) this.felt += (H[0].slope - this.felt) * k;
  }
  /** Call when the gear changes. */
  shifted() { this.sinceShift = 0; }
  slope(watts, rpm) {
    const v = this.metresPerTurn * Math.max(rpm, Gearing.minCadence) / 60;
    const force = watts / v / this.strength - 0.5 * 0.51 * v * v, h = (force / (85 * 9.81) - 0.004) * 10000;
    const { boost, shiftBoost, shiftS, maxBoost } = GearSimulation, push = boost + (shiftBoost - boost) * clamp(2 - this.sinceShift / shiftS, 0, 1);      // full strength for 3 s after a shift, back to normal over the next 3
    this.sent = round(clamp(h + clamp((h - this.settled) * push, -maxBoost, maxBoost), -2000, 2000));
    return this.sent;
  }
}

/** Grade for the trainer in 0.01 % steps, scaled by hill feel. */
export const simulationHundredths = (roadGrade, feel) => round(clamp(roadGrade * 100 * clamp(feel, 0, 1), -20, 20) * 100);

// ───── The guest rider ─────

export class StarRider {
  static title = 'Pogi'; static kg = 66; static zone2W = 330; static thresholdW = 415; static attackW = 880; static attackSeconds = 17;
  static lair = -35;
  constructor(random = Math.random) {
    this.random = random; this.phase = 'lurking'; this.watts = 0; this.bike = new VirtualBike(66, 180, 7);
    this.inPhase = 0; this.patience = this._wait(); this.sinceAttack = 90; this.attacks = 0; this.effort = 0; this.usual = 0;
  }
  _wait() { return 45 + this.random() * 105; }
  get wkg() { return this.watts / 66; }
  get speedMps() { return this.bike.speedMps; }
  get canAttack() { return this.sinceAttack >= 90 && this.attacks < 3; }
  go(p) { this.phase = p; this.inPhase = 0; }
  hold(v, grade) {
    const b = this.bike, f = b.resistingForce(v, grade) + (v - b.speedMps) * 60;
    return clamp(f * Math.max(b.speedMps, 1) / (1 - b.drivetrainLoss), 0, 415);
  }
  /** gap = metres ahead of you. Returns metres ridden. */
  step(dt, gap, preySpeed, preyWatts, grade, moving) {
    if (moving) {
      this.inPhase += dt; this.sinceAttack += dt;
      this.effort += (preyWatts - this.effort) * Math.min(1, dt / 3);
      if (this.phase === 'lurking') this.usual += (preyWatts - this.usual) * Math.min(1, dt / Math.min(60, Math.max(this.inPhase, 1)));
      const chased = gap > 3 && gap < 18 && this.effort > this.usual * 1.15 + 10, p = this.phase;
      if (p === 'lurking' && this.inPhase > this.patience) this.go('striking');
      else if ((p === 'striking' || p === 'circling') && chased && this.canAttack) { this.attacks++; this.go('attacking'); }
      else if (p === 'attacking' && this.inPhase >= 17) { this.sinceAttack = 0; this.go('striking'); }
      else if (p === 'striking' && (gap > 200 || this.inPhase > 300)) this.go('circling');
      else if (p === 'circling' && gap < -30) { this.attacks = 0; this.patience = this._wait(); this.go('lurking'); }
    }
    const p = this.phase;
    this.bike.draftFactor = p === 'lurking' ? 0.7 : p === 'striking' && gap < 0 ? 0.8 : 1;
    this.watts = !moving ? 0 : p === 'striking' ? 330 : p === 'attacking' ? 880 + (415 - 880) * Math.min(this.inPhase / 17, 1)
      : p === 'circling' ? this.hold(preySpeed * 0.65, grade)
      : this.hold(Math.max(0, preySpeed + clamp((StarRider.lair - gap) * 0.15, -1.5, 1.5)), grade);
    const before = this.bike.distanceM;
    this.bike.step(this.watts, dt, grade);
    return this.bike.distanceM - before;
  }
}

// ───── The bunch ─────

const LINE = -0.8, EDGE = 3.2, ROW = 2.5, ABREAST = 0.92, BIKE = 1.95, ELBOWS = 0.86, PACER_ROW = 2, PACER_SLOT = 4;
const minBy = (a, f) => { let b, v = Infinity; for (const x of a) { const k = f(x); if (k < v) { v = k; b = x; } } return b; };

export class Peloton {
  static line = LINE;
  static teardrop(n) {
    const rows = n <= 20 ? [1, 2, 3, 4, 4, 3, 2, 1] : n === 21 ? [1, 2, 3, 4, 4, 4, 2, 1] : [1, 2, 3, 4, 4, 4, 3, 1];
    return rows.flatMap((count, r) => Array.from({ length: count }, (_, c) =>
      ({ row: r, along: (PACER_ROW - r) * ROW, lateral: LINE + ((count - 1) / 2 - c) * ABREAST })));
  }
  static rider(along) { return { along, speed: 0, lateral: LINE, drift: 0, target: LINE, slot: null }; }
  constructor(you, star, seed) {
    this.pacer = Peloton.rider(0); this.you = Peloton.rider(you); this.star = Peloton.rider(star);
    this.rng = BigInt.asUintN(64, BigInt(seed)); this.bunch = []; this.sincePlan = 1; this.nextSwap = 12;
    this.slots = Peloton.teardrop(20);
    this.claimSlots();
    this.slots = Peloton.teardrop(20 + this.guests);
    const taken = new Set([PACER_SLOT, this.you.slot, this.star.slot].filter(s => s != null));
    this.slots.forEach((s, i) => {
      if (taken.has(i) || this.bunch.length >= 19) return;
      const r = Peloton.rider(s.along); r.slot = i; r.lateral = r.target = s.lateral; this.bunch.push(r);
    });
    if (this.you.slot != null) this.you.lateral = this.you.target = this.slots[this.you.slot].lateral;
  }
  get guests() { return (this.you.slot == null ? 0 : 1) + (this.star.slot == null ? 0 : 1); }

  step(dt, pacerSpeed, youAlong, youSpeed, starAlong, starSpeed, moving) {
    this.pacer.speed = pacerSpeed;
    this.you.along = youAlong; this.you.speed = youSpeed; this.star.along = starAlong; this.star.speed = starSpeed;
    if (!moving) { for (const b of this.bunch) b.speed = pacerSpeed; return; }
    this.sincePlan += dt;
    if (this.sincePlan >= 0.1) {
      this.nextSwap -= this.sincePlan; this.sincePlan = 0;
      this.claimSlots(); if (this.nextSwap <= 0) this.shuffle(); this.lineUp(); this.plan();
    }
    this.moveAlong(dt);
    for (const r of [...this.bunch, this.you, this.star, this.pacer]) Peloton.slide(r, dt);
  }
  claimSlots() {
    for (const isYou of [true, false]) {
      const g = isYou ? this.you : this.star, taken = isYou ? this.star.slot : this.you.slot;
      const back = this.slots.length ? this.slots[this.slots.length - 1].along : 0, margin = g.slot == null ? 0.8 : 1.6;
      let want = null;
      if (g.along < PACER_ROW * ROW + margin && g.along > back - margin && Math.abs(g.speed - this.pacer.speed) < (g.slot == null ? 1.5 : 2.2)) {
        const free = this.slots.map((_, i) => i).filter(i => i !== PACER_SLOT && i !== taken);
        want = minBy(free, i => Math.abs(this.slots[i].along - g.along) + 0.8 * Math.abs(this.slots[i].lateral - g.lateral) - (i === g.slot ? 1.3 : 0)) ?? null;
      }
      if (want === g.slot) continue;
      const old = g.slot; g.slot = want;
      if (want != null && old != null) { const b = this.bunch.find(b => b.slot === want); if (b) b.slot = old; }
      if ((want == null) !== (old == null)) this.reform();
    }
  }
  reform() {
    this.slots = Peloton.teardrop(20 + this.guests);
    for (const g of [this.you, this.star]) if (g.slot != null && g.slot >= this.slots.length) g.slot = this.slots.length - 1;
    const free = this.slots.map((_, i) => i).filter(i => i !== PACER_SLOT && i !== this.you.slot && i !== this.star.slot);
    for (const b of [...this.bunch].sort((a, b) => b.along - a.along)) {
      if (!free.length) break;
      const row = this.slots[free[0]].row;
      const pick = minBy(free.filter(i => this.slots[i].row === row), i => Math.abs(this.slots[i].lateral - b.lateral));
      b.slot = pick; free.splice(free.indexOf(pick), 1);
    }
  }
  lineUp() {
    const last = this.slots.length ? this.slots[this.slots.length - 1].row : 0;
    for (let row = 0; row <= last; row++) {
      const who = this.bunch.filter(b => b.slot != null && this.slots[b.slot].row === row);
      const places = who.map(b => b.slot).sort((a, b) => this.slots[b].lateral - this.slots[a].lateral);
      [...who].sort((a, b) => b.lateral - a.lateral).forEach((b, i) => { b.slot = places[i]; });
    }
  }
  shuffle() {
    this.nextSwap = 5 + 9 * this.random();
    const n = this.bunch.length; if (!n) return;
    const a = this.bunch[Math.trunc(this.random() * n) % n]; if (a.slot == null) return;
    const sa = this.slots[a.slot];
    const near = this.bunch.filter(b => {
      if (b === a || b.slot == null) return false;
      const s = this.slots[b.slot], aside = Math.abs(s.lateral - sa.lateral);
      return Math.abs(s.row - sa.row) === 1 && aside > 0.4 && aside < 1;
    });
    if (!near.length) return;
    const b = near[Math.trunc(this.random() * near.length) % near.length];
    [a.slot, b.slot] = [b.slot, a.slot];
  }
  random() {                                     // SplitMix64, 0..<1
    const M = 0xFFFFFFFFFFFFFFFFn;
    this.rng = (this.rng + 0x9E3779B97F4A7C15n) & M;
    let z = this.rng;
    z = ((z ^ (z >> 30n)) * 0xBF58476D1CE4E5B9n) & M;
    z = ((z ^ (z >> 27n)) * 0x94D049BB133111EBn) & M;
    return Number((z ^ (z >> 31n)) >> 11n) / 9007199254740992;
  }
  plan() {
    const lat = r => this.slots[r.slot].lateral, all = [...this.bunch, this.pacer, this.you, this.star];
    this.bunch.forEach((b, i) => { b.target = Peloton.pick(all, i, b.slot == null ? LINE : lat(b)); });
    // The two guests decide from the same picture (as in the Swift code, where `all` holds their old targets).
    const n = all.length, y = Peloton.pick(all, n - 2, this.you.slot == null ? Peloton.wheel(all, n - 2) : lat(this.you));
    const s = Peloton.pick(all, n - 1, this.star.slot == null ? Peloton.wheel(all, n - 1) : lat(this.star));
    this.you.target = y; this.star.target = s;
  }
  static wheel(all, me) {
    const r = all[me], w = minBy(all.filter((o, i) => i !== me && o.along - r.along > 0.6 && o.along - r.along < 14), o => o.along);
    return !w || Math.abs(w.target - LINE) > 1.6 ? LINE : w.target;
  }
  static pick(all, me, want) {
    const r = all[me], pacer = all.length - 3, guest = me > pacer, near = [];
    all.forEach((o, j) => {
      if (j === me) return;
      const ahead = o.along - r.along, closing = ahead > 0 ? r.speed - o.speed : o.speed - r.speed;
      const out = guest && Math.abs(o.lateral - r.lateral) > ELBOWS - 0.15;
      const early = ahead > 0 ? (guest ? 5 : 2) : guest && j <= pacer ? 4 : !guest && j > pacer ? 3 : 0.5;
      const room = BIKE + (out ? 0.4 : 0) + Math.min(Math.max(0, closing) * early, 25);
      if (!(Math.abs(ahead) < room && (guest || j !== pacer || Math.abs(ahead) < BIKE))) return;
      if (guest && ahead < -BIKE && !out && j > pacer) return;
      near.push({ lateral: o.lateral, target: o.target, w: j >= pacer ? 20 : guest ? 6 : 12, beside: Math.abs(ahead) < BIKE });
    });
    if (!near.length) return want;
    let best = r.target, bestCost = Infinity;
    for (let k = 0; k <= 64; k++) {
      const x = -EDGE + k * 0.1;
      let cost = Math.abs(x - want) + (guest ? 0.7 : 0.3) * Math.abs(x - r.target) + (x < want ? 0.1 : 0);
      for (const o of near) {
        cost += Math.max(0, ELBOWS - Math.abs(x - o.lateral)) * o.w + Math.max(0, ELBOWS - Math.abs(x - o.target)) * o.w * 0.5;
        if (o.beside && (x - o.lateral) * (r.lateral - o.lateral) < 0) cost += 40;
      }
      if (cost < bestCost) { bestCost = cost; best = x; }
    }
    return Math.abs(best - want) < 0.06 ? want : best;
  }
  static slide(r, dt) {
    const top = Math.min(1.3, r.speed * 0.16), want = clamp((r.target - r.lateral) * 1.3, -top, top);
    r.drift = clamp(r.drift + clamp((want - r.drift) * Math.min(1, dt * 5), -2 * dt, 2 * dt), -top, top);
    r.lateral = clamp(r.lateral + r.drift * dt, -EDGE, EDGE);
  }
  moveAlong(dt) {
    const all = [...this.bunch, this.pacer, this.you, this.star].map(r => ({ along: r.along, lateral: r.lateral }));
    this.bunch.forEach((b, i) => {
      let rel = b.slot == null ? 0 : clamp((this.slots[b.slot].along - b.along) * 0.4, -0.7, 0.7);
      all.forEach((o, j) => {
        if (j === i) return;
        const gap = o.along - b.along, side = 1 - Math.abs(o.lateral - b.lateral) / 0.75;
        if (side > 0 && Math.abs(gap) < BIKE + 0.35) rel -= (gap >= 0 ? 1 : -1) * (BIKE + 0.35 - Math.abs(gap)) * Math.min(1, side * 2) * 3;
      });
      rel = clamp(rel, -1.5, 1.5);
      const now = b.speed - this.pacer.speed, eased = Math.abs(now) > 3 ? rel : now + (rel - now) * Math.min(1, dt * 3);
      b.along += eased * dt; b.speed = Math.max(0, this.pacer.speed + eased);
    });
  }
}

// ───── Workouts ─────
// Segment: {duration, kind: 'steady'|'ramp'|'free', from, to, cadence}. Powers are fractions of FTP.

export const segmentPower = (s, t) => s.kind === 'free' ? null : s.kind === 'steady' || s.duration <= 0 ? s.from : s.from + (s.to - s.from) * clamp(t / s.duration, 0, 1);
export const totalDuration = w => sum(w.segments.map(s => s.duration));
export function positionAt(w, elapsed) {
  let start = 0;
  for (let i = 0; i < w.segments.length; i++) {
    const s = w.segments[i], end = start + s.duration;
    if (elapsed < end) { const into = Math.max(elapsed - start, 0); return { index: i, into, remaining: end - elapsed, fraction: segmentPower(s, into) }; }
    start = end;
  }
  return null;
}
export const wattsFor = (fraction, ftp, bias) => round(fraction * ftp * (1 + bias / 100));

/** Blocks as in the builder: intervals stay one block. */
export function blockSegments(b) {
  switch (b.type) {
    case 'steady': return [{ duration: b.duration, kind: 'steady', from: b.power, to: b.power }];
    case 'ramp': return [{ duration: b.duration, kind: 'ramp', from: b.from, to: b.to }];
    case 'free': return [{ duration: b.duration, kind: 'free' }];
    case 'intervals': return Array.from({ length: Math.max(b.repeats, 1) }, () => [
      { duration: b.on, kind: 'steady', from: b.onPower, to: b.onPower }, { duration: b.off, kind: 'steady', from: b.offPower, to: b.offPower }]).flat();
  }
}
export const blockDuration = b => b.type === 'intervals' ? b.repeats * (b.on + b.off) : b.duration;
export const PRESETS = {
  z1: { type: 'steady', duration: 300, power: 0.50 }, z2: { type: 'steady', duration: 300, power: 0.65 }, z3: { type: 'steady', duration: 300, power: 0.81 },
  z4: { type: 'steady', duration: 300, power: 0.95 }, z5: { type: 'steady', duration: 180, power: 1.10 }, z6: { type: 'steady', duration: 60, power: 1.25 },
  warmup: { type: 'ramp', duration: 600, from: 0.25, to: 0.75 }, cooldown: { type: 'ramp', duration: 600, from: 0.75, to: 0.25 },
  intervals: { type: 'intervals', repeats: 4, on: 120, off: 120, onPower: 1.05, offPower: 0.55 }, free: { type: 'free', duration: 600 },
};

const unesc = s => s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'")
  .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16))).replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(+d)).replace(/&amp;/g, '&');

/** Reads a .zwo file → {name, description, author, blocks, segments}. Throws on anything else. */
export function parseZWO(text, fallbackName = 'Workout') {
  text = text.replace(/<!--[\s\S]*?-->/g, '');
  if (!/<workout_file[\s>]/.test(text)) throw new Error('This isn’t a workout file.');
  const body = /<workout(?:\s[^>]*)?>([\s\S]*?)<\/workout>/.exec(text)?.[1] ?? '', head = text.replace(/<workout(?:\s[^>]*)?>[\s\S]*?<\/workout>/, '');
  const field = n => unesc(new RegExp(`<${n}(?:\\s[^>]*)?>([\\s\\S]*?)</${n}>`).exec(head)?.[1] ?? '').trim();
  const blocks = [];
  for (const m of body.matchAll(/<([A-Za-z_]+)((?:\s+[\w:.-]+\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*\/?>/g)) {
    const a = {};
    for (const q of m[2].matchAll(/([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) a[q[1].toLowerCase()] = q[2] ?? q[3];
    const num = k => { const v = a[k]; if (v == null || v.trim() === '') return null; const n = Number(v); return Number.isFinite(n) ? n : null; };
    const dur = k => round(num(k) ?? 0), cad = num('cadence') == null ? undefined : Math.trunc(num('cadence'));
    switch (m[1].toLowerCase()) {
      case 'steadystate': {
        const lo = num('powerlow'), hi = num('powerhigh'), avg = lo != null && hi != null ? (lo + hi) / 2 : lo ?? hi;
        blocks.push({ type: 'steady', duration: dur('duration'), power: num('power') ?? avg ?? 0.5, cadence: cad }); break;
      }
      case 'warmup': case 'cooldown': case 'ramp': {
        const lo = num('powerlow') ?? num('power') ?? 0.5, hi = num('powerhigh') ?? num('power') ?? lo;
        blocks.push({ type: 'ramp', duration: dur('duration'), from: lo, to: hi, cadence: cad }); break;
      }
      case 'intervalst':
        blocks.push({ type: 'intervals', repeats: Math.max(Math.trunc(num('repeat') ?? 1), 1), on: dur('onduration'), off: dur('offduration'), onPower: num('onpower') ?? 1,
          offPower: num('offpower') ?? 0.5, cadence: cad, cadenceOff: num('cadenceresting') == null ? undefined : Math.trunc(num('cadenceresting')) }); break;
      case 'freeride': case 'maxeffort': blocks.push({ type: 'free', duration: dur('duration'), cadence: cad }); break;
    }
  }
  if (!blocks.length) throw new Error('This workout has no blocks in it.');
  const segments = blocks.flatMap(b => blockSegments(b).map((s, i) => { const c = b.type === 'intervals' && i % 2 ? b.cadenceOff : b.cadence; return c == null ? s : { ...s, cadence: c }; }));
  return { name: field('name') || fallbackName, description: field('description'), author: field('author'), blocks, segments };
}
export function writeZWO({ name, description = '', author = '', blocks }) {
  const e = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'), p = v => v.toFixed(4);
  const line = b => {
    switch (b.type) {
      case 'steady': return `<SteadyState Duration="${b.duration}" Power="${p(b.power)}"/>`;
      case 'ramp': return `<${b.to >= b.from ? 'Warmup' : 'Cooldown'} Duration="${b.duration}" PowerLow="${p(b.from)}" PowerHigh="${p(b.to)}"/>`;
      case 'intervals': return `<IntervalsT Repeat="${b.repeats}" OnDuration="${b.on}" OffDuration="${b.off}" OnPower="${p(b.onPower)}" OffPower="${p(b.offPower)}"/>`;
      case 'free': return `<FreeRide Duration="${b.duration}"/>`;
    }
  };
  return ['<workout_file>', `    <author>${e(author)}</author>`, `    <name>${e(name)}</name>`, `    <description>${e(description)}</description>`,
    '    <sportType>bike</sportType>', '    <tags/>', '    <workout>', ...blocks.map(b => '        ' + line(b)), '    </workout>', '</workout_file>', ''].join('\n');
}
export const zwoFileName = name => ([...name].map(c => /[\p{L}\p{N}]/u.test(c) ? c : '_').join('').split('_').filter(Boolean).join('_') || 'Workout') + '.zwo';

// ───── Bluetooth messages (all little-endian) ─────

class Reader {
  constructor(b) { this.b = b; this.o = 0; }
  get left() { return this.b.length - this.o; }
  u8() { return this.left < 1 ? null : this.b[this.o++]; }
  u16() { if (this.left < 2) return null; const v = this.b[this.o] | this.b[this.o + 1] << 8; this.o += 2; return v; }
  s16() { const v = this.u16(); return v == null ? null : v << 16 >> 16; }
  u24() { if (this.left < 3) return null; const v = this.b[this.o] | this.b[this.o + 1] << 8 | this.b[this.o + 2] << 16; this.o += 3; return v; }
  skip(n) { if (this.left < n) return false; this.o += n; return true; }
}
export function parseIndoorBike(bytes) {
  const r = new Reader(bytes), f = r.u16(), out = {}; if (f == null) return null;
  const has = b => (f & 1 << b) !== 0; let v;
  if (!has(0)) { if ((v = r.u16()) == null) return out; out.speedKmh = v / 100; }
  if (has(1)) { if ((v = r.u16()) == null) return out; out.averageSpeedKmh = v / 100; }
  if (has(2)) { if ((v = r.u16()) == null) return out; out.cadenceRpm = v / 2; }
  if (has(3)) { if ((v = r.u16()) == null) return out; out.averageCadenceRpm = v / 2; }
  if (has(4)) { if ((v = r.u24()) == null) return out; out.totalDistanceM = v; }
  if (has(5)) { if ((v = r.s16()) == null) return out; out.resistanceLevel = v; }
  if (has(6)) { if ((v = r.s16()) == null) return out; out.powerW = v; }
  if (has(7)) { if ((v = r.s16()) == null) return out; out.averagePowerW = v; }
  if (has(8)) { v = r.u16(); if (v == null || !r.skip(3)) return out; if (v !== 0xFFFF) out.totalEnergyKcal = v; }
  if (has(9)) { if ((v = r.u8()) == null) return out; out.heartRateBpm = v; }
  if (has(10)) { if (!r.skip(1)) return out; }
  if (has(11)) { if ((v = r.u16()) == null) return out; out.elapsedTimeS = v; }
  if (has(12)) { if ((v = r.u16()) == null) return out; out.remainingTimeS = v; }
  return out;
}
export function parsePowerRange(b) { const r = new Reader(b), lo = r.s16(), hi = r.s16(), st = r.u16(); return st == null ? null : { min: lo, max: hi, step: st }; }
export function parseFeatures(b) {
  if (b.length < 8) return null;
  const u = i => (b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24) >>> 0, m = u(0), t = u(4);
  return { cadence: !!(m & 2), power: !!(m & 1 << 14), erg: !!(t & 8), sim: !!(t & 1 << 13) };
}
export function parseHeartRate(b) { const r = new Reader(b), f = r.u8(); return f == null ? null : f & 1 ? r.u16() : r.u8(); }
export function parseCyclingPower(b) {
  const r = new Reader(b), f = r.u16(), p = r.s16(); if (p == null) return null;
  const out = { powerW: p }, has = i => (f & 1 << i) !== 0;
  if (has(0) && !r.skip(1)) return out; if (has(2) && !r.skip(2)) return out; if (has(4) && !r.skip(6)) return out;
  if (has(5)) { const n = r.u16(), t = r.u16(); if (t != null) { out.revs = n; out.time = t; } }
  return out;
}
export class CrankCadence {
  constructor() { this.last = null; this.changed = 0; this.rpm = 0; }
  update(revs, time, now) {
    if (!this.last) this.changed = now;
    else {
      const dr = (revs - this.last[0]) & 0xFFFF, dt = (time - this.last[1]) & 0xFFFF;
      if (dr > 0 && dt > 0) { this.rpm = dr / (dt / 1024) * 60; this.changed = now; } else if (now - this.changed > 2.5) this.rpm = 0;
    }
    this.last = [revs, time]; return this.rpm;
  }
}
const s16 = v => { const w = clamp(Math.trunc(v), -32768, 32767) & 0xFFFF; return [w & 255, w >> 8]; };
export const Command = {
  request: () => ({ op: 0x00, bytes: [0x00] }), reset: () => ({ op: 0x01, bytes: [0x01] }),
  power: w => ({ op: 0x05, watts: w, bytes: [0x05, ...s16(w)] }), start: () => ({ op: 0x07, bytes: [0x07] }),
  stop: () => ({ op: 0x08, bytes: [0x08, 0x01] }), pause: () => ({ op: 0x08, bytes: [0x08, 0x02] }),
  simulate: g => ({ op: 0x11, grade: g, bytes: [0x11, 0, 0, ...s16(g), 40, 51] }),
};
export const parseResponse = b => b.length >= 3 && b[0] === 0x80 ? { op: b[1], result: b[2] } : null;
export class ControlQueue {
  constructor() { this.reset(); }
  reset() { this.inFlight = null; this.pending = []; }
  enqueue(c) {
    const i = c.op === 0x05 || c.op === 0x11 ? this.pending.findIndex(p => p.op === c.op) : -1;
    if (i >= 0) this.pending[i] = c; else this.pending.push(c);
    return this._next();
  }
  complete() { this.inFlight = null; return this._next(); }
  _next() { return this.inFlight || !this.pending.length ? null : (this.inFlight = this.pending.shift()); }
}
export function describeStatus(b) {
  switch (b[0]) {
    case undefined: return 'empty'; case 0x01: return 'Reset'; case 0x02: return b[1] === 2 ? 'Paused' : 'Stopped'; case 0x03: return 'Stopped by safety key';
    case 0x04: return 'Started'; case 0x07: return 'Target resistance changed'; case 0x08: return b.length < 3 ? 'Target power changed' : `Target power ${(b[1] | b[2] << 8) << 16 >> 16} W`;
    case 0x12: return 'Simulation parameters changed'; case 0xFF: return 'Control lost'; default: return 'Status 0x' + b[0].toString(16).toUpperCase().padStart(2, '0');
  }
}
export class RollingAverage {
  constructor(window) { this.window = window; this.s = []; }
  add(v, t) { this.s.push([t, v]); this.s = this.s.filter(x => t - x[0] < this.window); return sum(this.s.map(x => x[1])) / this.s.length; }
  reset() { this.s = []; }
}
export const hex = b => [...b].map(x => x.toString(16).toUpperCase().padStart(2, '0')).join(' ');

// ───── Zwift Click ─────

export const CLICK = { service: '00000001-19ca-4651-86e5-fa29dcdd09d1', notify: '00000002-19ca-4651-86e5-fa29dcdd09d1', write: '00000003-19ca-4651-86e5-fa29dcdd09d1', indicate: '00000004-19ca-4651-86e5-fa29dcdd09d1' };
export const RIDE_ON = [0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E];
export function varints(b) {
  let i = 0; const out = {};
  const v = () => { let x = 0, m = 1; while (i < b.length && m < 2 ** 63) { const c = b[i++]; x += (c & 127) * m; if (!(c & 128)) return x; m *= 128; } return null; };
  while (i < b.length) {
    const k = v(); if (k == null) break;
    const t = k % 8, f = Math.floor(k / 8);
    if (t === 0) { const x = v(); if (x == null) return out; out[f] = x; } else if (t === 1) i += 8; else if (t === 2) { const n = v(); if (n == null) return out; i += n; } else if (t === 5) i += 4; else return out;
  }
  return out;
}
export function parseClick(b) {
  if (!b.length) return null;
  if (RIDE_ON.every((x, i) => b[i] === x)) return { type: 'rideOn', extra: b.slice(6) };
  const f = () => varints(b.slice(1));
  switch (b[0]) {
    case 0x37: { const v = f(); return { type: 'buttons', plus: v[1] === 0, minus: v[2] === 0 }; }
    case 0x19: { const v = f()[1]; return v == null ? { type: 'unknown', id: b[0] } : { type: 'battery', percent: v }; }
    case 0x15: return { type: 'keepAlive' };
    default: return { type: 'unknown', id: b[0] };
  }
}

// ───── .FIT files ─────

const FIT = { enum: [1, 0x00, 0xFF], u8: [1, 0x02, 0xFF], s16: [2, 0x83, 0x7FFF], u16: [2, 0x84, 0xFFFF], s32: [4, 0x85, 0x7FFFFFFF], u32: [4, 0x86, 0xFFFFFFFF], u32z: [4, 0x8C, 0] };
export function fitCRC(b) {
  const T = [0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401, 0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400];
  let c = 0;
  for (const x of b) { c = c >> 4 & 0xFFF ^ T[c & 15] ^ T[x & 15]; c = c >> 4 & 0xFFF ^ T[c & 15] ^ T[x >> 4 & 15]; }
  return c;
}
/** samples: [{t (unix s), power, cadence, hr, speed m/s, distance m, altitude, pos [lat, lon]}] → Uint8Array */
export function encodeFIT(samples, movingSeconds, tzOffsetSeconds = -new Date().getTimezoneOffset() * 60) {
  if (!samples.length) return new Uint8Array();
  const out = [], time = t => Math.max(Math.trunc(t - 631065600), 0);
  const define = (local, global, fields) => { out.push(0x40 | local, 0, 0, global & 255, global >> 8, fields.length); for (const [n, t] of fields) out.push(n, FIT[t][0], FIT[t][1]); };
  const data = (local, fields, vals) => {
    out.push(local);
    fields.forEach(([, t], i) => {
      const [size, , invalid] = FIT[t]; let x = vals[i] ?? invalid;
      if (vals[i] != null && x > invalid && t !== 'u32z' && t !== 's32') x = invalid;
      for (let k = 0; k < size; k++) out.push(Math.floor(x / 2 ** (8 * k)) & 255);
    });
  };
  const first = samples[0], last = samples[samples.length - 1], start = time(first.t), end = time(last.t);
  const elapsed = Math.trunc(Math.max(last.t - first.t, 0) * 1000), timer = movingSeconds != null ? movingSeconds * 1000 : elapsed, cm = round(last.distance * 100);
  const get = k => samples.map(s => s[k]).filter(v => v != null), powers = get('power'), hrs = get('hr'), cads = get('cadence').filter(c => c > 0);
  const avg = a => a.length ? round(sum(a) / a.length) : null, max = a => a.length ? Math.max(a.reduce((x, y) => Math.max(x, y), -Infinity), 0) : null;
  const cal = Math.max(round(sum(powers) / 1000), 0), avgSpeed = elapsed > 0 && timer > 0 ? Math.trunc(last.distance / (timer / 1000) * 1000) : null, maxSpeed = round((max(get('speed')) ?? 0) * 1000);
  const id = [[0, 'enum'], [1, 'u16'], [2, 'u16'], [3, 'u32z'], [4, 'u32']]; define(0, 0, id); data(0, id, [4, 255, 1, 1, start]);
  const ev = [[253, 'u32'], [0, 'enum'], [1, 'enum']]; define(1, 21, ev); data(1, ev, [start, 0, 0]);
  const map = samples.some(s => s.pos), rec = [[253, 'u32'], [7, 'u16'], [4, 'u8'], [3, 'u8'], [6, 'u16'], [5, 'u32'], [2, 'u16'], ...(map ? [[0, 's32'], [1, 's32']] : [])];
  const semi = d => round(d * 2147483648 / 180) >>> 0, pos = v => v == null ? null : Math.max(v, 0);
  define(2, 20, rec);
  for (const s of samples) data(2, rec, [time(s.t), pos(s.power), pos(s.cadence), pos(s.hr), round(s.speed * 1000), round(s.distance * 100),
    s.altitude == null ? null : round(Math.max((s.altitude + 500) * 5, 0)), ...(map ? s.pos ? [semi(s.pos[0]), semi(s.pos[1])] : [null, null] : [])]);
  data(1, ev, [end, 0, 4]);
  const lap = [[253, 'u32'], [2, 'u32'], [7, 'u32'], [8, 'u32'], [9, 'u32'], [0, 'enum'], [1, 'enum'], [25, 'enum'], [39, 'enum'], [11, 'u16'], [13, 'u16'], [14, 'u16'], [15, 'u8'], [16, 'u8'], [17, 'u8'], [19, 'u16'], [20, 'u16']];
  const ses = [[253, 'u32'], [2, 'u32'], [7, 'u32'], [8, 'u32'], [9, 'u32'], [0, 'enum'], [1, 'enum'], [5, 'enum'], [6, 'enum'], [11, 'u16'], [14, 'u16'], [15, 'u16'], [16, 'u8'], [17, 'u8'], [18, 'u8'], [20, 'u16'], [21, 'u16'], [25, 'u16'], [26, 'u16']];
  const mid = [2, 58, cal, avgSpeed, maxSpeed, avg(hrs), max(hrs), avg(cads), avg(powers), max(powers)];
  define(3, 19, lap); data(3, lap, [end, start, elapsed, timer, cm, 9, 1, ...mid]);
  define(4, 18, ses); data(4, ses, [end, start, elapsed, timer, cm, 8, 1, ...mid, 0, 1]);
  const act = [[253, 'u32'], [0, 'u32'], [1, 'u16'], [2, 'enum'], [3, 'enum'], [4, 'enum'], [5, 'u32']];
  define(5, 34, act); data(5, act, [end, timer, 1, 0, 26, 1, Math.max(end + tzOffsetSeconds, 0)]);
  const n = out.length, head = [14, 0x20, 0x08, 0x08, n & 255, n >> 8 & 255, n >> 16 & 255, n >>> 24, 0x2E, 0x46, 0x49, 0x54], hc = fitCRC(head);
  head.push(hc & 255, hc >> 8);
  const file = new Uint8Array(head.length + n + 2); file.set(head); file.set(out, head.length);
  const fc = fitCRC(file.subarray(0, head.length + n)); file[head.length + n] = fc & 255; file[head.length + n + 1] = fc >> 8;
  return file;
}
