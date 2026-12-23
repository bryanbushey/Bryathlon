// Launcher, loading, the main loop, keys, and what STOP and closing the window ask.
import { native, settings, flags, onChange, changed, now, clamp } from './state.js';
import { Course } from './core.js';
import { ALL, trainer, click, scanner } from './devices.js';
import { ride, player, group, course, courses, addCourse, layoutOf } from './ride.js';
import { h, ic, patch, ask, dialogOpen, canvases, paint, MARKER_M } from './ui.js';
import { ui, show, home, workouts, builder, maps, pairing, settingsSheet, strava, saveDraft } from './screens.js';
import { updateSounds, toggleSound, soundState } from './sounds.js';
import { startMusic, musicState } from './music.js';
import { rideEnd, endKeys } from './rideend.js';
import { rideScreen, dataScreen } from './ridescreens.js';

const root = document.getElementById('ui'), stage = document.getElementById('stage'), over = document.getElementById('over');
let phase = 'launcher', world = null, WorldClass = null, note = null, busyCourse = null;

// ───── Launcher ─────
const LINES = [
  'Legs not included!', 'Now with 100% more hills!', 'It never rains indoors!', 'Shut up, legs!', 'Watts up!', 'Zone 2, allegedly!', 'Drafting is not cheating!', 'One more lap!', 'Also try going outside!',
  'The fan is your friend!', 'Sweat-resistant pixels!', 'No potholes!', 'Beware of the Karussell!', 'Chain lube sold separately!', 'Your FTP called!', '100% headwind free!', 'Coffee first!', 'Powered by snacks!',
  'The trees are lidar accurate!', 'Saddle up!', 'No red lights!', 'Cadence is just a number!', 'Attack on the climb!', 'Hydrate!', 'Even the pacer gets tired!', 'Aero is everything!', 'Socks: exactly the right height!',
  '20.8 km of regret!', 'Technically a bike ride!', 'Touch grass', 'This isn’t the pool...', 'Don’t try to catch Pogi', 'I bet you can’t catch Pogi', 'Enjoy your Z2 vacation', 'No days off!', 'I hope you don’t have to pee',
];
const pool = LINES.filter(l => l !== settings.lastSplash), splash = pool[Math.floor(Math.random() * pool.length)]; settings.lastSplash = splash;
const bar = { p: 0, step: '' };
const launcher = () => h('div.launcher', { key: 'launcher' }, h('img.photo', { src: 'img/home.jpg', alt: '' }), h('div.tint'), h('span.credit', 'Mirror Lake, Lake Placid · photo by Fergo22, CC BY-SA 4.0'),
  h('div.name', h('img', { src: 'img/wordmark.svg', alt: 'Bryathlon' }), h('div.splash', h('span' + (phase === 'launcher' ? '.beat' : ''), { style: `font-size:${19 * Math.min(1, 22 / splash.length)}px` }, splash))),
  phase === 'launcher' ? h('button.go', { onclick: load, mounted: e => e.focus() }, ic('play', 24), 'Start Riding')
    : h('div.loading', { role: 'progressbar', 'aria-label': `Loading. ${bar.step}` }, h('div.rail', h('div.fillbar', { style: `width:${bar.p * 100}%` }), h('div.rider', { style: `left:${bar.p * 100}%` }, ic('cyclist', 30))), h('b', bar.step)));

const progress = (from, to, step) => { bar.step = step; bar.p = from; changed(); return p => { bar.p = Math.max(bar.p, from + (to - from) * p); changed(); }; };
const breathe = () => new Promise(r => setTimeout(r, 30));
async function load() {
  if (phase !== 'launcher') return; phase = 'loading'; progress(0, 0.05, 'Getting the rider dressed'); await breathe();
  if (!flags.simulate) scanner.start().catch(e => native.log('bluetooth', String(e))); else { scanner.off = null; }    // the trainer and strap start connecting while the rest loads
  try {
    for (const c of await fetch('data/courses.json').then(r => r.json())) addCourse(new Course(c));
    if (!courses[settings.courseID]) settings.courseID = 'sandline';
    const riders = await fetch('data/world/riders.json').then(r => r.json()); ui.kits = riders.kits; ui.bikes = riders.bikes.map(([id, name, ...c]) => [id, name, ...c.map(Number)]);
    await player.loadLibrary();
    await makeWorld((p, step) => { bar.step = step; bar.p = Math.max(bar.p, p); changed(); });
  } catch (e) { console.error(e); native.log('app', `loading: ${e.stack ?? e}`); if (!courses[settings.courseID]) { phase = 'launcher'; await ask('Bryathlon couldn’t load', 'Some of its files are missing. Unzip the whole folder again, then start Bryathlon.exe from there.', ['OK']); changed(); return; } }
  bar.p = 1; bar.step = 'Ready to ride'; changed(); await new Promise(r => setTimeout(r, 350));
  await native.openMain(); phase = 'main'; if (!settings.seenWelcome) { settings.seenWelcome = true; ui.first = true; ui.sheet = 'settings'; }
  ride.lastTick = now(); setInterval(tick, 1000); layout(); changed(); ride.showUnfinished().catch(e => native.log('app', `unfinished ride: ${e.message}`));
}

// ───── The 3D world ─────
async function makeWorld(step = () => {}) {
  const canvas = document.createElement('canvas'); stage.replaceChildren(canvas);
  try {
    WorldClass ??= (await import('./world.js')).World; const w = new WorldClass(canvas, courses, layoutOf);
    canvas.addEventListener('webglcontextlost', e => { e.preventDefault(); if (world !== w) return; world = null; note = 'The graphics card reset. Bringing the 3D world back…'; native.log('app', 'graphics context lost'); changed(); setTimeout(() => makeWorld().then(() => { note = null; changed(); }), 1500); });
    w.pacerTagBeyondM = MARKER_M; w.setDetail(level()); await w.loadRiders(p => step(0.3 * p, 'Getting the rider dressed')); w.setRider(settings.kitID, settings.bikeID);
    await w.setCourse(settings.courseID, p => step(0.3 + 0.55 * p, `Building ${course().name}`));
    w.feed = () => ({ m: ride.liveCourseM, speed: ride.speedMps, cadence: ride.cadence ?? 0 }); w.riders = () => group.active ? group.riders : [];
    w.onFrame = (_, m, dt) => { lastDrawn = now(); group.update(dt, m, course()); w.lateral = group.active ? group.lateral : -1.4; };
    step(0.88, 'Warming up the graphics'); await breathe(); await w.prepare(); world = w; note = null;
  } catch (e) { world = null; stage.replaceChildren(); note = 'The 3D world couldn’t start on this PC (it needs graphics with WebGL 2). Rides and workouts still work.'; native.log('app', `3D: ${e.stack ?? e}`); console.error(e); }
}
const level = () => settings.detail === 'auto' ? settings.autoLevel ?? 'high' : settings.detail;
let lastDrawn = 0, slow = { t: 0, n: 0 };
/** Automatic detail: a step down when three seconds in a row average under about 36 pictures a second. */
function judge(dt) {
  if (settings.detail !== 'auto' || dt > 0.25) { slow = { t: 0, n: 0 }; return; }
  slow.t += dt; slow.n++; if (slow.t < 3) return; const mean = slow.t / slow.n; slow = { t: 0, n: 0 };
  const next = { high: 'medium', medium: 'low' }[level()]; if (mean > 0.028 && next && ++judge.bad >= 2) { judge.bad = 0; settings.autoLevel = next; native.log('app', `detail down to ${next}: ${(mean * 1000).toFixed(0)} ms`); } else if (mean <= 0.028) judge.bad = 0;
}
judge.bad = 0;
/** Keep the world in step with the settings: map, kit, bike and detail. */
async function follow() {
  if (!world || busyCourse) return; const w = world;
  if (w.detailId !== level()) w.setDetail(level());
  w.setRider(settings.kitID, settings.bikeID);
  if (w.courseId === settings.courseID) return;
  busyCourse = settings.courseID; ui.loading = { name: course().name, p: 0 }; ride.courseM = 0; changed();
  try { await w.setCourse(busyCourse, p => { ui.loading.p = p; changed(); }); await w.prepare(); } catch (e) { native.log('app', `map: ${e.stack ?? e}`); note = 'That map couldn’t be loaded.'; world = null; stage.replaceChildren(); }
  busyCourse = null; ui.loading = null; changed();
}

// ───── Screens ─────
const SHEETS = { workouts, builder, map: maps, pairing, settings: settingsSheet, strava };
const in3D = () => ride.inRide && !(settings.dataOnly && player.workout && !group.active);
const actions = { pause: () => ride.togglePause(), stop };
function render() {
  document.body.className = phase === 'main' ? (ride.inRide ? in3D() && world ? 'world' : 'dark' : 'home') : 'launch';
  if (phase !== 'main') { patch(root, launcher()); return; }
  patch(root, [h('main', { key: ride.inRide ? in3D() ? 'ride' : 'data' : 'home', inert: ride.ending }, ride.inRide ? in3D() ? rideScreen(actions, () => world, note) : dataScreen(actions) : home(start)), !ride.inRide && SHEETS[ui.sheet]?.(), ride.ending && rideEnd(finish)]);
}
onChange(() => { try { render(); } catch (e) { console.error(e); native.log('app', `screen: ${e.stack}`); } if (phase === 'main') follow(); });
/** Small windows shrink the screens instead of cutting them off. */
function layout() {
  if (phase !== 'main') { root.style.zoom = ''; return; }
  const z = clamp(Math.min(innerWidth / 1240, innerHeight / 800), 0.55, innerWidth > 2200 ? 1.5 : 1); root.style.zoom = over.style.zoom = z === 1 ? '' : z; changed();
}
addEventListener('resize', layout);

let last = now(); const liveAt = new Map();
function loop() {
  requestAnimationFrame(loop); const t = now(), dt = t - last; last = t;
  if (phase !== 'main') return;
  if (world && in3D()) { judge(dt); world.frame(dt); }
  updateSounds(world && in3D() ? world.displayM : ride.liveCourseM);
  for (const e of canvases) if (e._live && t - (liveAt.get(e) ?? 0) > e._live / 1000 - 0.004) { liveAt.set(e, t); paint(e); if (!e.isConnected) liveAt.delete(e); }
}
requestAnimationFrame(loop);
function tick() {
  ride.tick(); updateSounds(world && in3D() ? world.displayM : ride.liveCourseM);
  if (group.active && now() - lastDrawn > 0.9) for (let i = 0; i < 10; i++) group.update(0.1, ride.courseM, course());     // no pictures being drawn: keep the group and the gears going
}

// ───── Start, stop, quit ─────
function start() { if (ui.loading || ui.sheet) return; ride.start(); }
/** Save or Discard in the end-of-ride pop-up. */
async function finish(save) {
  await ride.stop(save); if (ride.inRide) return;      // the file couldn't be written: the pop-up stays and says why
  player.end(); const s = ui.strava; if (save && ride.lastSaved && s.link === 'connected' && s.auto) native.strava('upload', ride.lastSaved, ride.lastTitle);
}
function stop() {
  if (ride.state === 'waiting') finish(false);         // never set off: just leave
  else if (!ride.longEnough) finish(true);             // nothing worth asking about
  else ride.beginEnding();
}
let asking = false;
native.onAskQuit(async () => {
  if (!ride.isRecording) { trainer.stopSimulation(); native.quit(); return; }
  if (asking) return; asking = true;
  try {
    const a = await ask(ride.ending ? 'Quit before saving?' : 'Quit during a ride?', 'This ends the ride. Save keeps it under its name; you can send it to Strava next time you open Bryathlon.', [ride.ending ? 'Go back' : 'Keep riding', 'Save and quit', 'Quit without saving'], 2); if (a === 0) return;
    await ride.stop(a === 1); if (!ride.inRide) { player.end(); native.quit(); }       // if the file couldn't be written, stay open: the pop-up says why
  } finally { asking = false; }
});

// ───── Keys ─────
addEventListener('keydown', e => {
  if (e.key === 'F11') { native.fullScreen(); e.preventDefault(); return; }
  if (phase !== 'main' || dialogOpen() || endKeys(e, finish)) return;
  if (ui.sheet) {
    if (e.key === 'Escape') { if (ui.menu) { ui.menu = null; changed(); } else show(null); } else if (ui.sheet === 'builder' && e.ctrlKey && e.key.toLowerCase() === 's') { e.preventDefault(); document.activeElement?.blur?.(); saveDraft(); }
    else if (ui.sheet === 'map' && e.key === 'Enter' && document.activeElement === document.body) { settings.courseID = ui.map; show(null); } return;
  }
  if (e.ctrlKey && e.key === 'Enter' && !ride.inRide) { start(); return; }
  if (e.ctrlKey || e.altKey || e.metaKey || /^(INPUT|TEXTAREA)$/.test(document.activeElement?.tagName)) return;
  const times = e.shiftKey && e.key !== '+' ? 5 : 1, up = ['ArrowUp', '+', '='].includes(e.key), down = ['ArrowDown', '-', '_'].includes(e.key);
  if (up || down) for (let i = 0; i < times; i++) player.nudge(up); else if (e.key.toLowerCase() === 'e') { if (!group.active) trainer.setERG(!trainer.erg); } else if (e.key.toLowerCase() === 'm') { if (!e.repeat) { toggleSound(); changed(); } } else if (e.key === ' ' && ride.isRecording) ride.togglePause(); else return;
  e.preventDefault();
});
addEventListener('click', e => { if (phase !== 'main') return; if (e.detail && ride.inRide && !ride.ending && !dialogOpen()) document.activeElement?.blur?.(); if (ui.menu && !e.target.closest('.menu, .plain')) { ui.menu = null; changed(); } });      // so Space means pause, not "press that button again"
for (const n of ['dragover', 'drop']) addEventListener(n, e => { if (!e.defaultPrevented) e.preventDefault(); });      // a file dropped on the window does nothing
click.onPress = b => { if (!ride.ending) player.nudge(b === 'plus'); };
if (flags.debug) window.bryathlon = { ride, player, group, trainer, settings, ui, show, load, start, stop, finish, soundState, musicState, ALL, scanner, world: () => world, phase: () => phase, changed };
render();
startMusic();
