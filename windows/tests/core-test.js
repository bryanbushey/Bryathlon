// Checks js/core.js against the Mac app's own numbers. Run: windows/tests/run.sh
import * as C from '../app/js/core.js';
import { BikeSynth, heard, quiet } from '../app/js/bikesynth.js';
import { ccmOpen, ccmSeal } from '../app/js/clickcrypto.js';
const read = p => JSON.parse(readFile(p));
const G = read('tests/golden.json'), courses = Object.fromEntries(read('app/data/courses.json').map(c => [c.id, new C.Course(c)]));
let n = 0, bad = 0;
function near(a, b, tol, what) { n++; if (!(Math.abs(a - b) <= tol)) { if (bad++ < 20) print('FAIL', what, a, 'should be', b); } }
function same(a, b, what) { n++; a = JSON.stringify(a); b = JSON.stringify(b); if (a !== b) { if (bad++ < 20) print('FAIL', what, a.slice(0, 200), 'should be', b.slice(0, 200)); } }
const all = (a, b, tol, what) => a.forEach((v, i) => near(v, b[i], tol, what + '[' + i + ']'));

for (const g of G.course) {
  const c = courses[g.id], l = new C.CourseLayout(c);
  near(c.gainM, g.gain, 1e-6, g.id + ' gain'); near(l.outlineScale, g.scale, 1e-9 * g.scale, 'scale'); near(l.count, g.count, 0, 'count');
  for (const r of g.at) { const p = l.pose(r[0], 1.3), k = l.coordinate(r[0]); all([r[0], p.x, p.y, p.z, p.heading, c.grade(r[0]), l.lean(r[0], 11), k[0], k[1], c.lap(r[0])], r, 1e-6, g.id + '@' + r[0]); }
}
const b = new C.VirtualBike(75, 175), gs = new C.GearSimulation(), gear = new C.Gearing(8);
G.bike.forEach((r, i) => {
  b.draftFactor = i % 50 < 25 ? 1 : 0.7; b.step(r[0], 0.25, r[1]); if (i % 37 === 0 && gear.shift(i % 74 === 0)) gs.shifted();
  const t = gear.targetPower(b, b.speedMps, r[1], r[2]); gs.observe(b.speedMps, r[2], r[0], 0.25);
  all([b.speedMps, b.distanceM, gear.index, t, gs.slope(t, r[2]), gs.strength, gs.metresPerTurn], r.slice(3), 1e-6, 'bike ' + i);
});
for (const [w, v, i] of G.steady) { near(b.steadySpeed(w), v, 1e-9, 'steady'); near(C.Gearing.closest(v, 85).index, i, 0, 'closest'); }
for (const [a, l, f] of G.draft) near(C.draftFactor([{ ahead: a, lateral: l }, { ahead: a + 3, lateral: 0.2 }, { ahead: -1, lateral: 1 }]), f, 1e-12, 'draft');
same(C.Gearing.gears.map(g => [g.front, g.rear]), G.gears.map(g => g.slice(0, 2)), 'gears'); [0, 3, 12.4, 88, 91.3, 91.6, 100.4, 101, 1234.5].forEach((m, i) => same([C.gapText(m, true), C.gapText(-m, false)], G.gaps[i], 'gap ' + m));
const synth = new BikeSynth(48000, 22), left = new Float32Array(800), right = new Float32Array(800); let loud = 0;
for (let k = 0; k < 540; k++) {
  const t = k / 60, v = Math.min(t * 3, 10.5), bikes = [{ ...quiet, cadence: t >= 3 && t < 6 ? 0 : Math.min(60 + t * 10, 90), speed: v, gain: 1 }];
  if (t >= 6) for (let i = 0; i < 19; i++) bikes.push(heard(80 + i % 7 * 2.5, v, (Math.trunc(i / 4) - 2) * 2.5 + (8 - t) * 6, (i % 4 - 1.5) * 0.92));
  synth.set(bikes, 0.6); synth.render(left, right); for (const x of left) loud = Math.max(loud, Math.abs(x));
  if (k % 6 === 5) all(Array.from({ length: 16 }, (_, i) => [left[i * 53], right[i * 53]]).flat(), G.sound[(k - 5) / 6], 2e-5, 'sound ' + k);
}
near(loud, 0.5, 0.45, 'sound is there and never clips');
const pel = new C.Peloton(-9, -44, 5); let you = -9, star = -44, row = 0;
for (let i = 0; i < 12000; i++) {
  const ys = 9.5 + 0.9 * Math.sin(i / 700), ss = 9.5 + 1.4 * Math.sin(i / 1500 + 0.5), dt = 1 / 60; you += (ys - 9.5) * dt; star += (ss - 9.5) * dt;
  pel.step(dt, 9.5, you, ys, star, ss, true);
  if (i % 400 === 399) all([pel.you.lateral, pel.star.lateral, pel.pacer.lateral, ...pel.bunch.flatMap(r => [r.along, r.lateral])], G.peloton[row++], 1e-6, 'peloton ' + i);
}
const w = C.parseZWO(G.zwo.text);
same([w.name, w.description, C.totalDuration(w), w.segments.map(s => s.cadence ?? -1)], [G.zwo.name, G.zwo.description, G.zwo.total, G.zwo.cad], 'zwo');
for (const r of G.zwo.at) { const p = C.positionAt(w, r[0]); all([r[0], p?.index ?? -1, p?.remaining ?? -1, p?.fraction ?? -1, C.wattsFor(p?.fraction ?? 0, 211, 3)], r, 1e-9, 'zwo@' + r[0]); }
same(C.writeZWO({ name: 'A & "B"', description: 'd', author: 'me', blocks: Object.values(C.PRESETS) }), G.zwoOut, 'zwo out'); same(C.zwoFileName('My  Workout! é3'), G.zwoName, 'zwo name');
const back = C.parseZWO(G.zwoOut); same(back.blocks.length, 10, 'round trip'); same(back.name, 'A & "B"', 'round trip name');
const f = C.encodeFIT(G.fitSamples.map(s => ({ t: s[0], power: s[1], cadence: s[2], hr: s[3], speed: s[4], distance: s[5], altitude: s[6], pos: s[7] })), 140, G.fitTZ);
same([...f], G.fit, 'FIT bytes');
same([C.Command.request(), C.Command.reset(), C.Command.power(213), C.Command.power(-5), C.Command.start(), C.Command.stop(), C.Command.pause(), C.Command.simulate(-731)].map(c => c.bytes), G.commands, 'commands');
const d = C.parseIndoorBike(G.bikeData.b); same([d.speedKmh ?? -1, d.cadenceRpm ?? -1, d.totalDistanceM ?? -1, d.resistanceLevel ?? -99, d.powerW ?? -1, d.averagePowerW ?? -1, d.totalEnergyKcal ?? -1, d.heartRateBpm ?? -1, d.elapsedTimeS ?? -1], G.bikeData.v, 'bike data');
for (const [g, k, h] of G.sim) near(C.simulationHundredths(g, k), h, 0, 'sim grade');
const q = new C.ControlQueue(); q.enqueue(C.Command.request()); q.enqueue(C.Command.power(100)); q.enqueue(C.Command.power(120)); same(q.complete().watts, 120, 'queue keeps newest'); same(q.complete(), null, 'queue empties');
same(C.parseClick([0x37, 8, 0, 16, 1]), { type: 'buttons', plus: true, minus: false }, 'click'); same(C.parseHeartRate([0, 141]), 141, 'hr'); same(C.parseHeartRate([1, 141, 0]), 141, 'hr16');
// The guest rider has random waits: check the hunt runs its course instead.
const s = new C.StarRider(() => 0.5), seen = new Set(); let gap = -35, sp = new C.VirtualBike(75, 175);
for (let i = 0; i < 20000; i++) { const m = sp.distanceM; sp.step(200 + (gap > 3 && gap < 18 ? 150 : 0), 0.1, 0); gap += s.step(0.1, gap, sp.speedMps, 200 + (gap > 3 && gap < 18 ? 150 : 0), 0, true) - (sp.distanceM - m); seen.add(s.phase); }
same([...seen].sort(), ['attacking', 'circling', 'lurking', 'striking'], 'hunt phases');
same(ccmSeal(G.ccm.key, G.ccm.nonce, G.ccm.plain), G.ccm.sealed, 'click encryption'); same(ccmOpen(G.ccm.key, G.ccm.nonce, G.ccm.sealed), G.ccm.plain, 'click decryption');
same(ccmOpen(G.ccm.key, G.ccm.nonce, G.ccm.sealed.map((b, i) => i ? b : b ^ 1)), null, 'click tampering');
print(bad ? `${bad} of ${n} checks FAILED` : `all ${n} checks passed`);
if (bad) throw new Error('failed');
