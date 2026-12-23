// The live ride, the workout player and the group ride. Ports of RideRecorder, WorkoutPlayer and GroupRide.
import { native, settings, flags, changed, now, clamp } from './state.js';
import { Gearing, GearSimulation, Peloton, RollingAverage, StarRider, VirtualBike, CourseLayout, draftFactor, encodeFIT, parseZWO, positionAt, round, simulationHundredths, totalDuration, wattsFor } from './core.js';
import { trainer, hr, powerMeter, scanner } from './devices.js';

export const courses = {}, courseList = [];
const layouts = {};
export const addCourse = c => { courses[c.id] = c; courseList.push(c); };
export const layoutOf = id => layouts[id] ??= new CourseLayout(courses[id]);
export const course = () => courses[settings.courseID] ?? courseList[0];
const newBike = () => new VirtualBike(settings.weightKg, settings.heightCm, settings.bikeKg);
const fit = b => { b.riderKg = settings.weightKg; b.heightCm = settings.heightCm; b.bikeKg = settings.bikeKg; return b; };

const couldNotSave = e => `Could not save the ride: ${String(e?.message ?? e).replace(/^Error invoking remote method '[^']*': (Error: )?/, '')}`;

export const ride = {
  state: 'idle',            // idle, waiting (loaded, the clock starts when you pedal), recording
  power3s: null, powerNow: null, cadence: null, heartRate: null, speedMps: 0, distanceM: 0, courseM: 0, elevationM: 0, grade: 0, climbedM: 0,
  elapsed: 0, manuallyPaused: false, autoPaused: false, avgPower: null, lastSaved: null, message: null, saveFailed: false, trace: [], traceAt: 0,
  ending: false, title: '', lastTitle: '', saveError: null, draft: null, resumeAfter: false, closing: false,
  bike: newBike(), avg3s: new RollingAverage(3), samples: [], moving: 0, startDate: null, lastTick: now(), lastElevation: null, powerSum: 0, powerCount: 0,

  get inRide() { return this.state !== 'idle'; }, get isRecording() { return this.state === 'recording'; }, get isPaused() { return this.manuallyPaused || this.autoPaused; },
  /** courseM carried forward to this instant: the recorder ticks once a second, the 3D world draws 60 times. */
  get liveCourseM() { return this.manuallyPaused ? this.courseM : this.courseM + this.speedMps * clamp(now() - this.lastTick, 0, 1.5); },

  readPower() { if (flags.simulate) return 175 + Math.trunc(40 * Math.sin(Date.now() / 9000)); if (settings.powerSource === 'powerMeter' && powerMeter.power != null) return powerMeter.power; return trainer.fresh ? trainer.powerW : null; },
  readCadence() { if (flags.simulate) return 88; if (settings.cadenceSource === 'powerMeter' && powerMeter.cadence != null) return Math.round(powerMeter.cadence); return trainer.fresh && trainer.cadenceRpm != null ? Math.round(trainer.cadenceRpm) : null; },
  readHeart() { return flags.simulate ? 142 : hr.current ?? (trainer.fresh ? trainer.heartRate : null); },

  start() {
    if (this.state !== 'idle') return;
    Object.assign(this, { samples: [], moving: 0, distanceM: 0, climbedM: 0, lastElevation: null, elapsed: 0, avgPower: null, powerSum: 0, powerCount: 0, startDate: null, trace: [], lastSaved: null, message: null, title: '', draft: null, ending: false, saveError: null, manuallyPaused: false, autoPaused: false, state: 'waiting' });
    native.riding(true); scanner.riding = true;
    if (settings.groupRide && !group.active) group.begin(this.courseM);
    changed();
  },
  togglePause() {
    if (this.state !== 'recording') return;
    this.manuallyPaused = !this.manuallyPaused;
    if (this.manuallyPaused) {        // keep the ground covered since the last tick, so you stop where you're drawn
      const t = now(), part = this.speedMps * clamp(t - this.lastTick, 0, 1.5); this.lastTick = t; this.courseM += part; this.distanceM += part; this.bike.reset(); this.speedMps = 0;
    } else this.autoPaused = false;
    changed();
  },
  // ───── Ending ─────
  get defaultTitle() { return player.workout ? `Bryathlon: ${player.workout.name}` : 'Bryathlon Ride'; },
  /** The typed name on one line, or the usual one if the box was left empty. */
  get savedTitle() { return this.title.replace(/[\r\n]+/g, ' ').trim() || this.defaultTitle; },
  /** Fewer than 10 seconds isn't worth a file. */
  get longEnough() { return this.samples.length >= 10; },
  /** STOP was pressed: pause and open the pop-up. The ride is written to disk right away, so nothing is lost if the app closes before you choose. */
  beginEnding() {
    if (this.state !== 'recording' || this.ending) return;
    this.title ||= this.defaultTitle; this.resumeAfter = !this.manuallyPaused; if (this.resumeAfter) this.togglePause();
    this.ending = true; this.saveError = null; changed();
    this.queue(() => this.write(true).catch(e => { this.saveError = couldNotSave(e); changed(); }));
  },
  setTitle(t) { this.title = t; if (this.ending) this.queue(() => this.ending && this.draft && native.nameRide(this.draft, this.savedTitle)); changed(); },
  /** File work happens one step at a time, in the order it was asked for. */
  queue(f) { return this.work = (this.work ?? Promise.resolve()).then(f).catch(e => { native.log('app', `ride file: ${e?.message ?? e}`); }); },
  async write(unfinished) {
    const p = n => String(n).padStart(2, '0'), d = this.startDate, name = `Bryathlon_${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}${p(d.getMinutes())}.fit`;
    return this.draft = await native.saveRide(name, encodeFIT(this.samples, this.moving), this.savedTitle, unfinished, this.draft);
  },
  /** Back to the ride from the pop-up, as it was before STOP. */
  keepRiding() {
    if (!this.ending || this.closing) return; this.ending = false; this.saveError = null;
    this.queue(async () => { const d = this.draft; this.draft = null; await native.dropRide(d, false); });      // written again at the next STOP
    if (this.resumeAfter && this.manuallyPaused) this.togglePause(); changed();
  },
  /** Ends the ride. `save` writes the .FIT under the typed name; if that fails the ride stays open and the pop-up says why. Otherwise what was written goes to the Recycle Bin. */
  async stop(save) {
    if (this.state === 'idle' || this.closing) return; this.closing = true; this.saveFailed = false;
    try {
      if (this.state === 'recording') {
        await this.work;
        if (!save) { let binned = false; if (this.draft) try { binned = await native.dropRide(this.draft, true); } catch (e) { native.log('app', `discard: ${e.message}`); } this.message = binned ? 'Ride discarded. The file is in the Recycle Bin.' : 'Ride discarded.'; }
        else if (!this.longEnough) this.message = 'Ride too short to save.';
        else try { this.lastSaved = await this.write(false); this.lastTitle = this.savedTitle; this.message = `Saved “${this.lastTitle}”`; }
        catch (e) { this.saveFailed = true; this.beginEnding(); await this.work; this.saveError = couldNotSave(e); return; }
      }
      Object.assign(this, { manuallyPaused: false, autoPaused: false, ending: false, saveError: null, draft: null, title: '', state: 'idle' });
      trainer.stopSimulation(); if (group.active) group.end(); native.riding(false); scanner.riding = false;
    } finally { this.closing = false; changed(); }
  },
  /** After loading: a ride whose pop-up was still open when the app closed. */
  async showUnfinished() {
    const u = await native.takeUnfinished(); if (!u || this.state !== 'idle' || this.lastSaved) return;
    this.lastSaved = u.path; this.lastTitle = u.title; this.message = `Bryathlon closed before you chose, so it saved “${u.title}”`; changed();
  },

  tick() {
    const t = now(), dt = Math.min(t - this.lastTick, 5); this.lastTick = t; fit(this.bike);
    const p = this.powerNow = this.readPower();
    if (p == null) { this.power3s = null; this.avg3s.reset(); } else this.power3s = round(this.avg3s.add(p, t));
    this.cadence = this.readCadence(); this.heartRate = this.readHeart();
    const c = course(); this.grade = c.grade(this.courseM);
    if (group.active) { /* the virtual gears set the trainer's slope */ }
    else if (this.inRide && !flags.simulate && !trainer.erg) trainer.simulate(simulationHundredths(this.grade, settings.hillFeel));
    else if (!this.inRide && trainer.sim) trainer.stopSimulation();
    const pedalling = (p ?? 0) > 0 || (this.cadence ?? 0) > 0, before = this.bike.distanceM;
    if (!this.manuallyPaused) { this.bike.draftFactor = group.active ? group.draft : 1; this.speedMps = this.bike.step(p ?? 0, dt, this.grade); this.courseM += this.bike.distanceM - before; }
    this.elevationM = c.elevation(this.courseM);
    this.record(t, dt, p, pedalling, this.bike.distanceM - before, c); changed();
  },
  record(t, dt, p, pedalling, metres, c) {
    if (this.state === 'waiting') { if (!pedalling) return; this.state = 'recording'; this.startDate = new Date(); if (player.workout) player.start(); }
    if (this.state !== 'recording' || this.manuallyPaused) return;
    if (this.autoPaused) { if (pedalling) this.autoPaused = false; else return; } else if (!pedalling && this.speedMps < 0.5) { this.autoPaused = true; return; }
    this.trace.push(p ?? 0); this.traceAt = t; if (this.trace.length > 180) this.trace.shift();
    this.distanceM += metres;
    if (this.lastElevation != null && this.elevationM > this.lastElevation) this.climbedM += this.elevationM - this.lastElevation; this.lastElevation = this.elevationM;
    this.elapsed += dt; if ((p ?? 0) > 0 || this.speedMps > 0.5) this.moving++;
    this.samples.push({ t: Date.now() / 1000, power: p, cadence: this.cadence, hr: this.heartRate, speed: this.speedMps, distance: this.distanceM, altitude: this.elevationM, pos: layoutOf(c.id).coordinate(this.courseM) });
    if (p != null) { this.powerSum += p; this.powerCount++; this.avgPower = Math.trunc(this.powerSum / this.powerCount); }
  },
};

export const player = {
  library: [], selected: null, state: 'idle', elapsed: 0, bias: 0, waiting: false, message: null, lastSent: null, inFree: false, timer: null, lastTick: 0,
  get workout() { return this.selected?.workout ?? null; }, get isActive() { return this.state === 'running'; },
  get position() { return this.workout ? positionAt(this.workout, this.elapsed) : null; },
  get targetWatts() { const f = this.position?.fraction; return f == null ? null : wattsFor(f, settings.ftp, this.bias); },

  async reload() {
    const seen = new Set(), out = [];
    for (const f of await native.listWorkouts()) {
      try { const w = parseZWO(f.text, f.name), key = `${w.name}|${totalDuration(w)}|${w.segments.length}`; if (seen.has(key)) continue; seen.add(key); out.push({ path: f.path, workout: w }); } catch {}
    }
    this.library = out.sort((a, b) => a.workout.name.localeCompare(b.workout.name, undefined, { numeric: true, sensitivity: 'base' }));
    if (this.selected) this.selected = out.find(f => f.path === this.selected.path) ?? this.selected;
    changed();
  },
  async loadLibrary() { await this.reload(); if (settings.lastWorkout && !settings.groupRide) this.selected = this.library.find(f => f.path === settings.lastWorkout) ?? null; changed(); },
  /** null = free ride. */
  select(f) { if (this.state === 'running') return; this.selected = f; this.state = 'idle'; this.elapsed = 0; settings.lastWorkout = f?.path ?? null; changed(); },
  async reloadAndSelect(path) { await this.reload(); const f = this.library.find(f => f.path === path); if (f) this.select(f); },
  async remove(f) {
    if (this.state === 'running' && this.selected?.path === f.path) return;
    try { await native.trashWorkout(f.path); if (this.selected?.path === f.path) this.select(null); this.message = null; await this.reload(); }
    catch { this.message = `Could not delete ${f.path.split(/[\\/]/).pop()}.`; changed(); }
  },
  async openFile() {
    const f = await native.openWorkout(); if (!f) return false;
    try { this.select({ path: f.path, workout: parseZWO(f.text, f.name) }); this.message = null; changed(); return true; } catch { this.message = `Could not read ${f.name}: not a Zwift workout file.`; changed(); return false; }
  },

  start() {
    if (!this.workout) return; clearInterval(this.timer);
    Object.assign(this, { elapsed: 0, bias: 0, lastSent: null, inFree: false, state: 'running', message: null, waiting: false, lastTick: now() });
    if (!trainer.erg) trainer.setERG(true); this.timer = setInterval(() => this.tick(), 500); this.apply(); changed();
  },
  skip() { const p = this.position; if (this.state !== 'running' || !p) return; this.elapsed += p.remaining; this.apply(); changed(); },
  end(hold = false) { clearInterval(this.timer); this.state = 'idle'; this.elapsed = 0; this.bias = 0; if (hold) this.holdZ2('Workout ended'); changed(); },
  holdZ2(why) { if (!trainer.erg) trainer.setERG(true); const w = wattsFor(0.65, settings.ftp, 0); trainer.setTarget(w); this.message = `${why}. Riding on at Z2 (${w} W) until you press STOP. +/− still adjust it.`; },
  /** One press of +/−: keyboard, on screen or the Click. */
  nudge(up) {
    if (group.active) group.shift(up);
    else if (this.state === 'running') { this.bias = clamp(this.bias + (up ? 1 : -1), -50, 50); this.apply(); }
    else if (trainer.sim) settings.hillFeel = clamp(settings.hillFeel + (up ? 0.25 : -0.25), 0, 1);
    else trainer.setTarget(settings.targetW + (up ? settings.stepW : -settings.stepW));
    changed();
  },
  tick() {
    const t = now(), dt = t - this.lastTick; this.lastTick = t;
    this.waiting = !(flags.simulate || (trainer.fresh && ((trainer.cadenceRpm ?? 0) >= 20 || (trainer.powerW ?? 0) >= 30)));
    if (!ride.manuallyPaused && !this.waiting) this.elapsed += dt; this.apply(); changed();
  },
  apply() {
    if (this.state !== 'running' || !this.workout) return; const p = this.position;
    if (!p) { clearInterval(this.timer); this.state = 'finished'; this.holdZ2('Workout complete'); return; }
    if (p.fraction != null) {
      if (this.inFree) { this.inFree = false; trainer.setERG(true); }
      const w = wattsFor(p.fraction, settings.ftp, this.bias); if (w !== this.lastSent) { trainer.setTarget(w); this.lastSent = w; }
    } else if (!this.inFree) { this.inFree = true; this.lastSent = null; trainer.setERG(false); }
  },
};

/** A pacer, 19 riders around it, drafting, a guest rider, and virtual gears (never ERG: slope simulation). */
export const group = {
  active: false, riders: [], gearing: new Gearing(10), draft: 1, draftPercent: 0, pacerGapM: 0, inGroup: 0, lateral: Peloton.line, savedERG: false, gearSim: new GearSimulation(),
  get gearText() { return this.active ? `${this.gearing.number}/${this.gearing.count}` : null; },
  get pacerWatts() { return Math.round(settings.pacerWkg * settings.weightKg); },
  changePace(faster) { settings.pacerWkg = clamp((Math.round(settings.pacerWkg * 10) + (faster ? 1 : -1)) / 10, 0.5, 5); },

  begin(m) {
    if (player.workout) player.select(null);
    this.pacerBike = newBike(); this.pacerBike.draftFactor = 0.82; this.userBike = newBike();
    this.star = new StarRider(); this.peloton = new Peloton(-9, StarRider.lair - 9, Math.floor(Math.random() * 2 ** 48));
    const at = (m, r) => ({ m, lateral: r.lateral, speed: 0, cadence: 0 });
    this.riders = [at(m + 9, this.peloton.pacer), ...this.peloton.bunch.map(r => at(m + 9 + r.along, r)), at(m + StarRider.lair, this.peloton.star)];
    this.lateral = this.peloton.you.lateral; this.clock = 0; this.lastSend = this.lastPublish = -1; this.lastResend = 0; this.lastLog = 0; this.lastShift = -99;
    this.gearing = Gearing.closest(this.pacerBike.steadySpeed(settings.pacerWkg * settings.weightKg), 85);
    this.felt = (ride.grade ?? 0) * settings.hillFeel; this.draft = 1; this.draftPercent = 0; this.active = true;
    this.savedERG = trainer.erg; if (this.savedERG) trainer.setERG(false);
    trainer.simulate(this.gearSim.slope(this.gearWatts(0, 0), 0), true); changed();
  },
  end() { this.active = false; this.riders = []; this.draft = 1; this.draftPercent = 0; trainer.stopSimulation(); if (this.savedERG) trainer.setERG(true); this.savedERG = false; changed(); },
  shift(harder) { if (this.gearing.shift(harder)) { this.gearSim.shifted(); this.lastShift = this.clock; native.log('gears', `shift to gear ${this.gearing.number} (${this.gearing.label})`); } this.lastSend = -1; changed(); },
  gearWatts(roadSpeed, cadence) { const b = fit(this.userBike); b.draftFactor = this.draft; return this.gearing.targetPower(b, roadSpeed, this.felt, cadence); },

  /** Called for every drawn frame. */
  update(dt, userM, c) {
    if (!this.active || !(dt > 0)) return; this.clock += dt;
    const R = this.riders, moving = ride.state === 'recording' && !ride.isPaused, s = R.length - 1, pb = fit(this.pacerBike), P = this.peloton, star = this.star;   // paused: the whole group waits for you
    const before = pb.distanceM, v = pb.step(moving ? settings.pacerWkg * settings.weightKg * (1 + 0.03 * Math.sin(this.clock / 7)) : 0, dt, c.grade(R[0].m));
    R[0].m += pb.distanceM - before; R[0].speed = v; R[0].cadence = v > 0.5 ? 88 : 0;
    R[s].m += star.step(dt, R[s].m - userM, ride.speedMps, ride.powerNow ?? 0, c.grade(R[s].m), moving);
    R[s].speed = star.speedMps; R[s].wkg = star.wkg; R[s].cadence = star.watts < 5 || star.speedMps < 0.5 ? 0 : star.phase === 'attacking' ? 114 : star.phase === 'striking' ? 104 : 86;
    P.step(dt, v, userM - R[0].m, ride.speedMps, R[s].m - R[0].m, star.speedMps, moving);
    R[0].lateral = P.pacer.lateral;
    P.bunch.forEach((p, k) => { const r = R[k + 1]; r.m = R[0].m + p.along; r.lateral = p.lateral; r.speed = p.speed; r.cadence = p.speed > 0.5 ? 80 + (k + 1) % 7 * 2.5 + (p.speed - v) * 6 : 0; });
    R[s].lateral = P.star.lateral; this.lateral = P.you.lateral;
    this.draft += (draftFactor(R.map(r => ({ ahead: r.m - userM, lateral: r.lateral - this.lateral }))) - this.draft) * Math.min(1, dt * 1.5);
    this.felt += (ride.grade * settings.hillFeel - this.felt) * Math.min(1, dt * 0.6);
    const rpm = ride.readCadence() ?? 0; this.gearSim.observe(trainer.speedKmh == null ? null : trainer.speedKmh / 3.6, rpm, trainer.powerW, dt);
    if (trainer.erg) trainer.setERG(false);
    if (this.clock - this.lastSend > 0.25) {
      const want = this.gearWatts(ride.speedMps, rpm), slope = this.gearSim.slope(want, rpm), again = this.clock - this.lastResend > 5 || this.lastSend < 0;
      trainer.simulate(slope, again); this.lastSend = this.clock; if (again) this.lastResend = this.clock;
      if (this.clock - this.lastLog > (this.clock - this.lastShift < 8 ? 0.4 : 2)) { this.lastLog = this.clock; native.log('gears', `gear ${this.gearing.number}, ${rpm} rpm, ${trainer.powerW ?? 0} W, wants ${Math.round(want)} W, slope ${(slope / 100).toFixed(2)}%, strength ${this.gearSim.strength.toFixed(2)}, road ${ride.speedMps.toFixed(1)} m/s, trainer ${(trainer.speedKmh ?? 0).toFixed(1)} km/h, reply ${trainer.replyS.toFixed(2)} s`); }
    }
    if (this.clock - this.lastPublish > 0.25) {
      this.lastPublish = this.clock; this.draftPercent = Math.round((1 - this.draft) * 100); this.pacerGapM = R[0].m - userM; this.inGroup = R.slice(0, -1).filter(r => Math.abs(r.m - userM) < 15).length; changed();
    }
  },
};
