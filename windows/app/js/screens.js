// The home screen and its sheets: workouts, workout builder, maps, equipment, settings and Strava.
import { MEDIUM } from './sounds.js';
import { MUSIC_MEDIUM } from './music.js';
import { native, settings, units, changed, clamp, now } from './state.js';
import { PRESETS, VirtualBike, blockDuration, blockSegments, totalDuration, writeZWO, zwoFileName } from './core.js';
import { trainer, hr, click, powerMeter, scanner } from './devices.js';
import { ride, player, group, course, courses, courseList, layoutOf } from './ride.js';
import { h, ic, btn, pills, toggle, num, spinner, ask, drawing, profile, loopDrawing, cardHill, clock, stress, watts, zoneColor } from './ui.js';

export const ui = { sheet: null, search: '', menu: null, map: null, secret: '', latest: null, latestTitle: '', diag: false, kits: [], bikes: [], draft: null, strava: native.boot.strava, loading: null, first: false };
native.onStrava(s => { ui.strava = s; changed(); });
export function show(sheet) {
  ui.sheet = sheet; ui.menu = null; scanner.pairing = sheet === 'pairing';
  if (sheet === 'map') ui.map = settings.courseID; if (sheet === 'workouts') { ui.search = ''; player.reload(); }
  if (sheet === 'strava') native.latestRide().then(f => { ui.latest = f?.path ?? null; ui.latestTitle = f?.title ?? ''; changed(); }); else if (ui.strava.link === 'waiting') native.strava('cancel');
  changed();
}
const close = () => show(null), base = f => f.split(/[\\/]/).pop(), len = c => units.distance(c.lapLengthM).join(' '), gain = c => units.height(c.gainM).join(' ');
const header = (title, icon) => h('div.row.head', ic(icon, 26), h('h2.grow', title), btn('Done', close));
const sheet = (width, ...kids) => h('div.shade', { onclick: e => { if (e.target === e.currentTarget && ui.sheet !== 'builder') close(); } }, h('div.sheet', { key: ui.sheet, style: `width:${width}px`, role: 'dialog' }, kids));
const field = (value, set, o = {}) => h('input', { type: o.type ?? 'text', value, placeholder: o.placeholder, 'aria-label': o.label, spellcheck: 'false', maxlength: 200, style: o.style, oninput: e => set(e.target.value), onkeydown: e => { if (e.key === 'Enter') e.target.blur(); } });

// ───── Home ─────
const tile = (title, icon, action, go, ...kids) => h('button.tile', { onclick: go }, h('div.row', ic(icon, 22, 'color:#96d7ff'), h('span.label', title)), kids, h('span.grow'), h('div.row.go', action, ic('chevR', 14)));
const loop = (c, H, a) => h('div', { style: `border-radius:12px;background:rgba(${c.scenery === 'parkland' ? '92,148,77' : '219,194,148'},${a})` }, drawing('loop', loopDrawing(layoutOf(c.id)), { style: `height:${H}px`, key: c.id }));
const deviceRow = (name, d) => { const s = d.connected ? 'on' : d.state === 'connecting' || d.searching ? 'busy' : ''; return h('div.row.device', h('span.dot.' + (s || 'none')), h('b.grow', name), h('span', { style: s === 'on' ? '' : 'opacity:.72' }, d.connected ? 'Connected' : d.state === 'connecting' ? 'Connecting…' : d.searching ? 'Searching…' : 'Not connected')); };

export function home(start) {
  const c = course(), w = player.workout, s = ui.strava, busy = !!ui.loading;
  return h('div.home', h('img.photo', { src: 'img/home.jpg', alt: '' }), h('div.tint'), h('span.credit', 'Mirror Lake, Lake Placid · photo by Fergo22, CC BY-SA 4.0'),
    h('div.row', h('img.logo', { src: 'img/wordmark.svg', alt: 'Bryathlon', style: 'height:42px;width:402px;flex:none' }), h('span.grow'),
      h('button.round', { onclick: () => show('strava'), title: s.link === 'connected' ? 'Strava: connected' : 'Connect Strava' }, ic('up', 22), h('span.pip', { style: `background:${s.link === 'connected' ? '#34c759' : '#ff9f0a'}` })), h('button.round', { onclick: () => show('settings'), title: 'Settings' }, ic('gear', 22))),
    h('span.grow'),
    h('div.tiles',
      tile('WORKOUT', 'list', 'Choose workout', () => show('workouts'),
        settings.groupRide ? [h('div.t.big', 'Group pacer ride'), h('div.sub', `Pacer ${settings.pacerWkg.toFixed(1)} W/kg (≈ ${group.pacerWatts} W) · 20 riders + Pogi · +/− shifts gears`), h('div.pack', Array.from({ length: 20 }, (_, i) => ic('cyclist', 15, i ? 'opacity:.5' : 'color:#008fff')))]
          : w ? [h('div.t.big.two', w.name), h('div.sub', `${Math.round(totalDuration(w) / 60)} min · ${w.segments.length} blocks · ${settings.dataOnly ? 'Data only' : '3D world'}`), drawing('prof', (c, W, H) => profile(c, w.segments, 0, 0, W, H))]
            : [h('div.t.big', 'Free ride'), h('div.sub', `No workout. Ride the map; the trainer feels the hills (${Math.round(settings.hillFeel * 100)}%).`)]),
      tile('MAP', 'map', 'Choose map', () => show('map'), h('div.t.big.cut', c.name), h('div.sub', `${len(c)} loop · ${gain(c)} climbing`), loop(c, 126, .3)),
      tile('EQUIPMENT', 'plug', 'Pair devices', () => show('pairing'), deviceRow('Trainer', trainer), deviceRow('Heart rate', hr), deviceRow('Zwift Click', click), (settings.powerSource === 'powerMeter' || settings.cadenceSource === 'powerMeter') && deviceRow('Power pedals', powerMeter),
        scanner.off ? h('div.hint', scanner.off) : !trainer.connected && h('div.hint', 'Quit Zwift and pedal to wake the trainer.'))),
    h('span.grow'),
    h('button.start', { onclick: start, disabled: busy, title: 'Start riding (Ctrl+Enter)' }, busy ? [h('span', `LOADING ${ui.loading.name.toUpperCase()}…`), h('div.under', { style: `width:${ui.loading.p * 100}%` })] : [ic('play', 38), 'START']),
    ride.message && h('div.card.row', { style: 'padding:10px 14px' }, ic(ride.lastSaved ? 'seal' : ride.saveFailed ? 'warning' : 'info', 18, ride.lastSaved ? 'color:#34c759' : ride.saveFailed ? 'color:#ffd60a' : ''), h('span.grow', ride.message), ride.lastSaved && [stravaStatus(ride.lastSaved), btn('Show in Explorer', () => native.reveal(ride.lastSaved), { quiet: true })]));
}
const warn = t => h('span.warn', ic('warning', 16), h('span', t));
function stravaStatus(file) {
  const s = ui.strava, up = s.upload, go = (t = 'Upload to Strava') => btn(t, () => native.strava('upload', file, ride.lastTitle));
  if (s.link !== 'connected') return [s.message && warn(s.message), btn('Connect Strava…', () => show('strava'))];
  if (s.file !== file || up.state === 'idle') return go();
  return up.state === 'busy' ? [spinner(), h('span', up.text)] : up.state === 'done' ? [ic('seal', 18, 'color:#34c759'), 'On Strava', btn('View activity', () => native.strava('openActivity'))] : [warn(up.text), go('Retry')];
}

// ───── Workouts ─────
export function workouts() {
  const q = ui.search.trim().toLowerCase(), list = player.library.filter(f => f.workout.name.toLowerCase().includes(q)), solo = !settings.groupRide, step = (icon, faster) => h('button.btn.quiet.sq', { onclick: () => { group.changePace(faster); changed(); }, 'aria-label': faster ? 'Faster' : 'Slower' }, ic(icon, 20));
  const row = (on, pick, ...kids) => h('div.wrow' + (on ? '.on' : ''), h('button.pick', { onclick: pick }, kids, on && ic('seal', 20)));
  return sheet(760, header('Select workout', 'list'),
    h('div.row', pills('Ride type', !solo, [[false, 'Solo', 'person'], [true, 'Group pacer ride', 'people']], v => { settings.groupRide = v; }), h('span.grow'), solo && [h('span.label', 'SCREEN'), pills('Screen', settings.dataOnly && !!player.workout, [[false, '3D world', 'mountain'], [true, 'Data only', 'bars']], v => { settings.dataOnly = v; }, { disabled: !player.workout })]),
    solo ? [h('div.searchbox', ic('search', 18, 'opacity:.7'), field(ui.search, v => { ui.search = v; changed(); }, { placeholder: 'Search workouts', label: 'Search workouts' }), ui.search && h('button.plain', { onclick: () => { ui.search = ''; changed(); }, 'aria-label': 'Clear' }, ic('x', 16))),
      h('div.list', !q && row(!player.selected, () => player.select(null), ic('bike', 26), h('div.grow', h('b', 'Free ride'), h('div.small', 'No workout. The trainer feels the hills.'))),
        list.map(f => { const w = f.workout, on = player.selected?.path === f.path; const r = row(on, () => player.select(f), h('div', { style: 'width:290px;flex:none' }, h('b.cut', w.name), h('div.small', `${clock(totalDuration(w))} · ${stress(w.segments)} stress pts · ${w.segments.length} blocks`)), drawing('mini', (c, W, H) => profile(c, w.segments, 0, 0, W, H)));
          r.props.key = f.path; r.kids.push(h('div', { style: 'position:relative' }, h('button.plain', { onclick: () => { ui.menu = ui.menu === f.path ? null : f.path; changed(); }, 'aria-label': 'More' }, ic('dots', 20)), ui.menu === f.path && h('div.menu', h('button', { onclick: () => edit(f) }, 'Edit…'), h('button', { onclick: () => { ui.menu = null; native.reveal(f.path).catch(() => { player.message = 'That file is outside your workout folders.'; }).finally(changed); } }, 'Show in Explorer'), h('button', { onclick: () => remove(f) }, 'Delete…')))); return r; }),
        q && !list.length && h('p.small', `No workouts match “${ui.search}”.`)),
      h('div.row', btn('Create workout', () => { ui.draft = newDraft(); show('builder'); }, { icon: 'copyplus' }), btn('Open .zwo file…', () => player.openFile(), { quiet: true }), btn('Reload', () => player.reload(), { quiet: true }), h('span.grow'), h('span.small', `${player.library.length} workouts`))]
      : h('div.card', h('div.row', { style: 'gap:14px' }, h('span.label', 'PACER'), step('minus', false), h('span.n', { style: 'font-size:44px;min-width:80px;text-align:center' }, settings.pacerWkg.toFixed(1)), h('b', { style: 'opacity:.72;font-size:19px' }, 'W/kg'), step('plus', true), h('span.grow'), h('b', { style: 'color:#96d7ff' }, `≈ ${group.pacerWatts} W at your weight`)),
        h('p.sub', 'Ride with 19 riders behind a bright blue pacer holding this W/kg. Sit in for the draft. Pogi is out there too, and he’s hunting you. No workout or ERG target: +/− (keys or Click) shifts the 24 gears of a Canyon Endurace.')),
    player.message && h('div.hint', player.message));
}
async function remove(f) { ui.menu = null; changed(); if (await ask(`Delete “${f.workout.name}”?`, `The file ${base(f.path)} moves to the Recycle Bin. You can put it back from there.`, ['Cancel', 'Move to Recycle Bin'], 1) === 1) player.remove(f); }

// ───── Builder ─────
let nextID = 1; const block = b => ({ ...structuredClone(b), id: nextID++ });
const newDraft = () => ({ name: 'New Workout', description: '', author: settings.author, blocks: [], pick: null, source: null, error: null, watts: true });
function edit(f) {
  const w = f.workout, s = w.segments, d = { ...newDraft(), name: w.name, description: w.description, author: w.author, source: f.path }, eq = (a, b) => a && b && a.kind === b.kind && a.duration === b.duration && a.from === b.from && a.to === b.to;
  for (let i = 0; i < s.length;) {        // repeating on/off pairs become one Intervals block again
    let n = 1; if (s[i].kind === 'steady' && s[i + 1]?.kind === 'steady') while (eq(s[i + 2 * n], s[i]) && eq(s[i + 2 * n + 1], s[i + 1])) n++;
    if (n >= 2) { d.blocks.push(block({ type: 'intervals', repeats: n, on: s[i].duration, off: s[i + 1].duration, onPower: s[i].from, offPower: s[i + 1].from })); i += 2 * n; continue; }
    d.blocks.push(block(s[i].kind === 'steady' ? { type: 'steady', duration: s[i].duration, power: s[i].from } : s[i].kind === 'ramp' ? { type: 'ramp', duration: s[i].duration, from: s[i].from, to: s[i].to } : { type: 'free', duration: s[i].duration })); i++;
  }
  ui.draft = d; show('builder');
}
async function save() {
  const d = ui.draft, name = d.name.trim(); d.error = !d.blocks.length ? 'Add at least one block.' : !name ? 'Give the workout a name.' : null; changed(); if (d.error) return;
  const file = zwoFileName(name), text = writeZWO({ name, description: d.description, author: d.author, blocks: d.blocks });
  try {
    let r = await native.saveWorkout(file, text, false);
    if (r.exists) { if (r.path !== d.source && await ask(`Replace “${file}”?`, 'A workout file with this name already exists.', ['Cancel', 'Replace'], 1) !== 1) return; r = await native.saveWorkout(file, text, true); }
    settings.groupRide = false; await player.reloadAndSelect(r.path); close();
  } catch (e) { d.error = `Could not save: ${e.message.replace(/^Error invoking remote method '[^']*': /, '')}`; changed(); }
}
export function builder() {
  const d = ui.draft, B = d.blocks, total = B.reduce((a, b) => a + blockDuration(b), 0), span = Math.max(total, 1800), PEAK = 1.6, PLOT = 906, wide = b => Math.max(blockDuration(b) / span * PLOT - 2, 10), power = p => d.watts ? `${watts(p)}W` : `${Math.round(p * 100)}%`;
  const move = (id, to) => { const i = B.findIndex(b => b.id === id); if (i < 0) return; const [b] = B.splice(i, 1); B.splice(clamp(to > i ? to - 1 : to, 0, B.length), 0, b); changed(); }, add = (key, at = B.length) => { const b = block(PRESETS[key]); B.splice(at, 0, b); d.pick = b.id; changed(); }, remove = id => { d.blocks = B.filter(b => b.id !== id); if (d.pick === id) d.pick = null; changed(); };
  const label = b => [b.type === 'steady' ? power(b.power) : b.type === 'ramp' ? `${power(b.from)}→${power(b.to)}` : b.type === 'intervals' ? `${b.repeats}× ${power(b.onPower)}/${power(b.offPower)}` : 'Free', h('br'), clock(blockDuration(b))];
  const drag = text => ({ draggable: 'true', ondragstart: e => { e.dataTransfer.setData('text/plain', text); e.dataTransfer.effectAllowed = 'move'; } }), over = e => { e.preventDefault(); e.dataTransfer.dropEffect = 'move'; };
  const drop = e => { e.preventDefault(); const [kind, id] = e.dataTransfer.getData('text/plain').split(':'), r = e.currentTarget.getBoundingClientRect(); let x = (e.clientX - r.left) / r.width * PLOT, at = 0; for (const b of B) { const w = wide(b) + 2; if (x < w / 2) break; x -= w; at++; } if (kind === 'preset' && PRESETS[id]) add(id, at); else if (kind === 'block') move(+id, at); };
  const item = (key, cls, style, ...kids) => h('button.' + cls, { ...drag(`preset:${key}`), onclick: () => add(key), style, title: 'Drag onto the graph, or click to add at the end' }, kids), i = B.findIndex(b => b.id === d.pick), b = B[i];
  const set = (k, v) => { b[k] = v; changed(); }, box = (l, ...kids) => h('div.fieldbox', h('div.small', l), h('div.row', { style: 'gap:4px' }, kids));
  const time = (l, k) => box(l, num(Math.floor(b[k] / 60), v => set(k, Math.max(Math.round(v) * 60 + b[k] % 60, 5)), { width: 44, label: `${l}, minutes`, read: () => Math.floor(b[k] / 60) }), 'min', num(b[k] % 60, v => set(k, Math.max(Math.floor(b[k] / 60) * 60 + clamp(Math.round(v), 0, 59), 5)), { width: 38, label: `${l}, seconds`, read: () => b[k] % 60 }), 's');
  const pow = (l, k) => box([h('span.dot', { style: `background:${zoneColor(b[k])};margin-right:6px;display:inline-block;width:9px;height:9px` }), l], num(watts(b[k]), v => set(k, clamp(v, 0, 2000) / settings.ftp), { width: 56, label: `${l}, watts`, read: () => watts(b[k]) }), 'W', num(Math.round(b[k] * 100), v => set(k, clamp(v, 0, 400) / 100), { width: 46, label: `${l}, percent of FTP`, read: () => Math.round(b[k] * 100) }), '%');
  return h('div.shade', h('div.sheet.builder', { key: 'builder' },
    h('div.row.bar', h('button.btn', { onclick: close, 'aria-label': 'Back' }, ic('arrowL', 20)), h('span.grow'), h('input.name', { type: 'text', value: d.name, 'aria-label': 'Workout name', maxlength: 100, spellcheck: 'false', oninput: e => { d.name = e.target.value; } }), ic('pencil', 18, 'color:#96d7ff'), h('span.grow'), h('button.btn', { onclick: save, title: 'Save (Ctrl+S)', style: 'font:22px var(--title);padding:6px 26px' }, 'Save')),
    h('div.cols', h('div.left',
      h('div.card.row', { style: 'padding:12px;align-items:flex-start;gap:14px' }, h('div.grow', h('span.label.glow', 'DESCRIPTION'), h('textarea', { value: d.description, 'aria-label': 'Description', maxlength: 2000, oninput: e => { d.description = e.target.value; } })), h('div', { style: 'width:260px' }, h('span.label.glow', 'AUTHOR'), field(d.author, v => { d.author = v; }, { label: 'Author', style: 'width:100%;margin-top:6px' }), d.error && h('div.hint', { style: 'margin-top:6px' }, d.error))),
      h('div.card', { style: 'padding:12px' }, h('div.graph', [['Z1', .3], ['Z2', .68], ['Z3', .83], ['Z4', .97], ['Z5', 1.12], ['Z6', 1.38]].map(([z, p]) => h('div.zline', { style: `bottom:${p / PEAK * 100}%` }, h('b', z))),
        h('div.plot', { style: `width:${PLOT}px`, ondragover: over, ondrop: drop }, B.map(b => h('div.blk' + (b.id === d.pick ? '.on' : ''), { key: b.id, ...drag(`block:${b.id}`), style: `width:${wide(b)}px`, onclick: () => { d.pick = b.id; changed(); } }, drawing('fill', (c, W, H) => profile(c, blockSegments(b), 0, 0, W, H, PEAK)), wide(b) > 46 && h('span', label(b)))), !B.length && h('div.empty', 'Drag blocks from the right onto the graph (or click them) to build your workout'))),
        h('div.axis', [0, 1, 2, 3, 4].map(i => h('span', clock(span * i / 4))))),
      h('div.row', { style: 'gap:24px' }, pills('Show power as', d.watts, [[true, 'Watts'], [false, '% FTP']], v => { d.watts = v; changed(); }), h('b', `Stress Points: ${stress(B.flatMap(blockSegments))}`), h('span.grow'), h('span.t', { style: 'font-size:20px' }, `WORKOUT DURATION ${clock(total)}`), h('div.bin', { ondragover: over, ondrop: e => { e.preventDefault(); const [k, id] = e.dataTransfer.getData('text/plain').split(':'); if (k === 'block') remove(+id); }, title: 'Drag a block here to delete it' }, ic('trash', 22))),
      h('div.card', { style: 'padding:12px;min-height:96px' }, !b ? h('span.small', 'Click a block to change its watts and time.') : [h('div.row', h('span.label.glow.grow', `BLOCK ${i + 1} · ${{ steady: 'STEADY', ramp: b.to >= b.from ? 'WARM UP / RAMP' : 'COOL DOWN', intervals: 'INTERVALS', free: 'FREE RIDE' }[b.type]}`), btn('◀ Move left', () => move(b.id, i - 1), { quiet: true, disabled: i === 0 }), btn('Move right ▶', () => move(b.id, i + 2), { quiet: true, disabled: i === B.length - 1 }), btn('Duplicate', () => { const c = block(b); B.splice(i + 1, 0, c); d.pick = c.id; changed(); }, { quiet: true }), btn('Delete', () => remove(b.id), { quiet: true })),
        h('div.row', { key: b.id, style: 'gap:22px;margin-top:10px' }, b.type === 'steady' ? [time('Time', 'duration'), pow('Power', 'power')] : b.type === 'ramp' ? [time('Time', 'duration'), pow('Start', 'from'), pow('End', 'to')] : b.type === 'intervals' ? [box('Repeats', num(b.repeats, v => set('repeats', clamp(Math.round(v), 1, 50)), { width: 44, label: 'Repeats', read: () => b.repeats }), '×'), time('On time', 'on'), pow('On power', 'onPower'), time('Off time', 'off'), pow('Off power', 'offPower')] : [time('Time', 'duration'), h('span.small', 'ERG is off during free ride.')])])),
    h('div.palette', [['z1', .5], ['z2', .65], ['z3', .81], ['z4', .95], ['z5', 1.1], ['z6', 1.25]].map(([k, p]) => item(k, 'zb', `height:${16 + p * 34}px;background:${zoneColor(p)}`, k.toUpperCase())), item('warmup', 'pt', '', ic('upramp', 24), 'Warm up'), item('cooldown', 'pt', '', ic('downramp', 24), 'Cool down'), item('intervals', 'pt', '', ic('bars', 24), 'Intervals'), item('free', 'pt', '', ic('bike', 26), 'Free Ride')))));
}
export const saveDraft = save;

// ───── Maps ─────
export const maps = () => sheet(980, header('Select map', 'map'), h('div.small', settings.groupRide ? 'Workout: Group pacer ride' : player.workout ? `Workout: ${player.workout.name}` : 'Free ride (no workout selected)'),
  h('div.maps', courseList.filter(c => c.id !== 'flat').map(c => h('button.mapcard' + (ui.map === c.id ? '.on' : ''), { onclick: () => { ui.map = c.id; changed(); } }, loop(c, 130, .35), h('div.t.cut', { style: 'font-size:23px' }, c.name), h('div.small', `${len(c)} loop · ${gain(c)} climbing`), drawing('cardhill', cardHill(c)), c.credit && h('div.tiny', c.credit)))),
  h('div.row', { style: 'justify-content:center' }, h('button.ridemap', { onclick: () => { settings.courseID = ui.map; close(); } }, ic('check', 24), 'RIDE THIS MAP')));

// ───── Equipment ─────
export function pairing() {
  const src = settings, pm = k => src[k] === 'powerMeter', live = (v, u) => v == null ? null : `${Math.round(v)} ${u}`, note = t => h('div.small', t);
  const picker = k => pills('Source', src[k], [['trainer', 'Trainer'], ['powerMeter', 'Power meter']], v => { settings[k] = v; }, { fill: true });
  const box = (title, icon, value, ...kids) => h('div.card.sensor', h('div.row', ic(icon, 20, 'color:#def2ff'), h('span.t.grow', { style: 'font-size:20px' }, title), value && h('span.n', { style: 'font-size:14px;color:#96d7ff' }, value)), kids);
  const device = (d, hint) => [h('div.row', { style: 'gap:6px' }, h('span.dot.' + (d.connected ? 'on' : d.state === 'connecting' || d.searching ? 'busy' : 'none')), h('span', d.label)), d.error && !d.connected && h('div.hint', d.error), d.searching && !d.found.length && h('div.row.small', spinner(), hint),
    d.searching && d.found.map(x => h('button.btn', { key: x.id, onclick: () => scanner.connect(d.kind, x.id, x.name), style: 'width:100%;justify-content:center' }, h('span.cut', x.name))),
    h('div.row', { style: 'gap:6px' }, d.connected || d.state === 'connecting' ? btn('Disconnect', () => d.disconnect(), { quiet: true }) : btn(scanner.kind === d.kind ? 'Searching' : 'Search', () => { d.wants = !!d.saved; d.error = null; scanner.search(d.kind); }, { disabled: !!scanner.off || scanner.kind === d.kind }), d.saved && btn('Forget', () => d.forget(), { quiet: true }))];
  const hub = note(trainer.connected ? 'Using the trainer (paired under Resistance).' : 'Pair the trainer under Resistance.'), erg = trainer.erg;
  return sheet(880, header('Pair devices', 'plug'), h('div.small', 'Quit Zwift and Zwift Companion first: only one app can hold each device. Don’t pair them in Windows’ own Bluetooth settings.'),
    h('div.boxes', box('Power', 'bolt', live(pm('powerSource') ? powerMeter.power : trainer.powerW, 'W'), picker('powerSource'), pm('powerSource') ? device(powerMeter, 'Pedal to wake the pedals.') : hub),
      box('Resistance', 'dial', trainer.connected ? erg ? `ERG ${trainer.target} W` : 'ERG off' : null, note('Controllable trainer (ERG)'), device(trainer, 'Pedal to wake the trainer.')),
      box('Cadence', 'cadence', live(pm('cadenceSource') ? powerMeter.cadence : trainer.cadenceRpm, 'rpm'), picker('cadenceSource'), pm('cadenceSource') ? note(powerMeter.connected ? `From ${powerMeter.name}` : 'Pair the power meter in the Power box (choose Power meter there).') : hub)),
    h('div.boxes.two', box('Heart Rate', 'heart', live(hr.current ?? trainer.heartRate, 'bpm'), device(hr, 'Put the strap on (wet the contacts).'), hr.connected && hr.battery != null && note(`Strap battery ${hr.battery}%`)),
      box('Control', 'pm', click.connected ? click.helloDone ? 'Ready' : 'Saying hello…' : null, note('Zwift Click: +/− buttons'), device(click, 'Press a button to wake the Click.'), click.connected && click.battery != null && note(`Click battery ${click.battery}%`), click.lastPress && note(`Last press: ${click.lastPress.button === 'plus' ? '+' : '−'}, ${Math.round(now() - click.lastPress.at)} s ago`))),
    h('div.card', h('button.plain.row', { onclick: () => { ui.diag = !ui.diag; changed(); } }, ic(ui.diag ? 'chevD' : 'chevR', 14), 'Diagnostics'), ui.diag && h('div.diag', [['Trainer features', trainer.features], ['Power range', trainer.rangeText], ['Machine status', trainer.machine], ['Last trainer packet', trainer.rawHex || '—'], ['Trainer services', trainer.servicesText.join(', ') || '—']].map(([k, v]) => h('div.row', h('span', k), h('span.grow.right', v))), h('div.row', h('b', `Click log (${click.lines.length})`), btn('Copy log', () => native.copy(click.lines.join('\n')), { quiet: true }), btn('Clear', () => { click.lines = []; changed(); }, { quiet: true })), h('pre', [...click.lines].reverse().join('\n')))),
    h('div.card.row', { style: 'gap:18px' }, toggle(erg, v => trainer.setERG(v), h('span.t', { style: 'font-size:26px' }, 'ERG')), h('div.vbar'), h('button.btn.quiet.sq', { onclick: () => player.nudge(false), 'aria-label': 'Lower' }, ic('minus', 24)), h('div', { style: 'text-align:center;min-width:120px' }, h('div.label', 'TARGET'), h('div.n', { style: `font-size:42px;line-height:1.1;${erg ? '' : 'opacity:.72'}` }, String(trainer.target), h('small', 'W'))), h('button.btn.quiet.sq', { onclick: () => player.nudge(true), 'aria-label': 'Raise' }, ic('plus', 24)),
      h('div.grow', h('div.sub', trainer.status), h('div.tiny', '↑/↓ or +/− keys, Click buttons · E toggles ERG')), h('div', { style: 'text-align:center' }, h('div.label', { style: 'margin-bottom:5px' }, 'STEP (W)'), pills('Step in watts', settings.stepW, [1, 5, 10, 25].map(v => [v, String(v)]), v => { settings.stepW = v; }))));
}

// ───── Settings ─────
export function settingsSheet() {
  const row = (l, ...kids) => h('div.row.setting', h('span.lab', l), kids), sect = (t, ...kids) => h('div.card.sect', h('span.label.glow', t), kids), inches = Math.round(settings.heightCm / 2.54), setIn = v => { settings.heightCm = clamp(Math.round(v * 2.54), 100, 230); };
  const speed = units.speed(new VirtualBike(settings.weightKg, settings.heightCm, settings.bikeKg).steadySpeed(settings.ftp * 0.65)).join(' ');
  return sheet(640, header(ui.first ? 'Welcome to Bryathlon' : 'Settings', 'gear'), ui.first && h('div.sub', 'Set your FTP and weight first: workouts, zones and speed all use them. If you don’t know your FTP, leave 200 W and change it later. Then pick Equipment on the main screen to connect your trainer.'),
    sect('RIDER', row('FTP', num(settings.ftp, v => { settings.ftp = Math.round(v); }, { min: 50, max: 600, label: 'FTP', read: () => settings.ftp }), h('span.small', 'W')), row('Weight', num(units.mass(settings.weightKg), v => { settings.weightKg = clamp(units.toKg(v), 30, 200); }, { label: 'Weight', read: () => units.mass(settings.weightKg) }), h('span.small', units.weight)),
      settings.imperial ? row('Height', num(Math.floor(inches / 12), v => setIn(Math.round(v) * 12 + inches % 12), { width: 50, label: 'Height, feet', read: () => Math.floor(Math.round(settings.heightCm / 2.54) / 12) }), h('span.small', 'ft'), num(inches % 12, v => setIn(Math.floor(inches / 12) * 12 + v), { width: 50, max: 11, label: 'Height, inches', read: () => Math.round(settings.heightCm / 2.54) % 12 }), h('span.small', 'in')) : row('Height', num(settings.heightCm, v => { settings.heightCm = Math.round(v); }, { min: 100, max: 230, label: 'Height' }), h('span.small', 'cm')),
      row('Bike weight', num(units.mass(settings.bikeKg), v => { settings.bikeKg = clamp(units.toKg(v), 4, 30); }, { label: 'Bike weight', read: () => units.mass(settings.bikeKg) }), h('span.small', units.weight)), row('Rider kit', pills('Rider kit', settings.kitID, ui.kits, v => { settings.kitID = v; })),
      row('Bike paint', h('div.paints', ui.bikes.map(([id, name, ...c]) => h('button' + (id === settings.bikeID ? '.on' : ''), { title: name, 'aria-label': name, onclick: () => { settings.bikeID = id; }, style: `background:rgb(${c.map(v => Math.round(v * 255))})` }))), h('span.small', ui.bikes.find(b => b[0] === settings.bikeID)?.[1] ?? '')),
      row('Hill feel', pills('Hill feel', settings.hillFeel, [0, .25, .5, .75, 1].map(v => [v, v ? `${v * 100}%` : 'Off (flat)']), v => { settings.hillFeel = v; })), row('', h('span.small', 'Free rides: the trainer feels the map’s climbs')),
      row('Bike sounds', pills('Bike sounds', settings.soundLevel, [[0, 'Off'], [.3, 'Quiet'], [MEDIUM, 'Medium'], [1, 'Loud']], v => { settings.soundLevel = v; }), h('span.small', 'M key while riding')),
      row('Menu music', pills('Menu music', settings.musicLevel, [[0, 'Off'], [.22, 'Quiet'], [MUSIC_MEDIUM, 'Medium'], [1, 'Loud']], v => { settings.musicLevel = v; })), row('Name on workouts', field(settings.author, v => { settings.author = v; }, { label: 'Name on workouts', style: 'width:200px' }))),
    sect('UNITS', h('div', pills('Units', settings.imperial, [[true, 'Imperial (mi, lb, mph)'], [false, 'Metric (km, kg, km/h)']], v => { settings.imperial = v; }))),
    sect('3D DETAIL', h('div', pills('3D detail', settings.detail, [['auto', 'Automatic'], ['high', 'High'], ['medium', 'Medium'], ['low', 'Low']], v => { settings.detail = v; settings.autoLevel = null; })), h('span.small', 'Automatic starts high and turns itself down if the ride isn’t smooth on this PC.')),
    sect('HOW SPEED AND DISTANCE WORK', h('div.sub', `Like Zwift, speed is worked out from your power on a flat virtual road, using your weight, height and bike weight (air drag and rolling resistance). At 65% FTP (${Math.trunc(settings.ftp * 0.65)} W) you’d hold about ${speed}.`)),
    h('div.tiny', `Changes save straight away. Rides and workouts are kept in Documents\\Bryathlon. Bryathlon for Windows ${native.boot.version}. Credits for the maps, photo and software are in CREDITS.txt next to the app.`));
}

// ───── Strava ─────
export function strava() {
  const s = ui.strava, act = (n, ...a) => native.strava(n, ...a), ready = s.clientID && (s.hasSecret || ui.secret.trim()), keys = () => { const v = ui.secret; ui.secret = ''; return act('setKeys', s.clientID, v); }, step = (k, v) => h('div', h('span', { style: 'opacity:.72' }, `${k}: `), h('code', v));
  const same = s.file === ui.latest, up = same ? s.upload : { state: 'idle' };
  return sheet(580, header('Strava', 'up'), s.link === 'connected' ? h('div.card.sect', h('div.row', { style: 'gap:12px' }, ic('seal', 36, 'color:#34c759'), h('div', h('div.t', { style: 'font-size:26px' }, 'Connected'), h('div.sub', s.name ? `Signed in as ${s.name}` : 'Signed in to Strava'))),
    toggle(s.auto, v => act('setAuto', v), 'Upload rides to Strava automatically when I save them'), h('div.small', 'Rides upload as Virtual Rides with power, heart rate, cadence, speed and distance. The .FIT file is still kept in Documents\\Bryathlon\\Rides.'),
    ui.latest && h('div.row', h('div.grow', h('div.label.glow', 'LATEST RIDE'), h('b.cut', ui.latestTitle), h('div.small', base(ui.latest))), up.state === 'busy' ? [spinner(), up.text] : up.state === 'done' ? btn('View activity', () => act('openActivity')) : [up.state === 'failed' && warn(up.text), btn('Upload to Strava', () => act('upload', ui.latest, ui.latestTitle))]),
    h('div.row', btn('Disconnect', () => act('disconnect'), { quiet: true }), btn('Forget API app', () => act('forgetApp'), { quiet: true, title: 'Also remove the Client ID and Secret from this PC' })))
    : [h('div.card.sect', h('span.label.glow', '1 · ONE-TIME SETUP ON STRAVA'), h('div', 'Strava needs your own (free) API application for Bryathlon. Create it, then copy its Client ID and Client Secret below.'), h('div.codes', step('Application Name', 'Bryathlon'), step('Category', 'Training'), step('Website', 'http://localhost'), step('Authorization Callback Domain', 'localhost')), h('div', btn('Open Strava API settings', () => act('openSettings'), { quiet: true }))),
      h('div.card.sect', h('span.label.glow', '2 · YOUR APP’S KEYS'), h('div.row', h('span', { style: 'width:100px' }, 'Client ID'), h('input.grow', { type: 'text', value: s.clientID, placeholder: 'e.g. 123456', 'aria-label': 'Client ID', oninput: e => { s.clientID = e.target.value.trim(); changed(); }, onchange: () => act('setKeys', s.clientID, '') })), h('div.row', h('span', { style: 'width:100px' }, 'Client Secret'), h('input.grow', { type: 'password', value: ui.secret, placeholder: s.hasSecret ? 'Saved (paste to replace)' : 'Paste the secret', 'aria-label': 'Client Secret', oninput: e => { ui.secret = e.target.value; changed(); } })), h('div.small', 'The secret and your sign-in are saved on this PC only, locked with your Windows account.')),
      h('div.card.sect', h('span.label.glow', '3 · SIGN IN'), s.link === 'waiting' ? [h('div.row', spinner(), h('span', 'Finish signing in on the Strava page in your browser (tick “Upload your activities”).')), h('div', btn('Cancel', () => act('cancel'), { quiet: true }))] : h('div', h('button.orange', { disabled: !ready, onclick: async () => { await keys(); act('connect'); } }, 'CONNECT WITH STRAVA')))],
    s.message && warn(s.message));
}
