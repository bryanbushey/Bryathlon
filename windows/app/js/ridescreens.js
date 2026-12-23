// What you see while riding: the HUD over the 3D world, the group panel, and the data-only screen.
import { settings, units, now, changed } from './state.js';
import { wattsFor, totalDuration, gapText, MAX_SAVING, NOTICEABLE } from './core.js';
import { trainer } from './devices.js';
import { ride, player, group, course, layoutOf } from './ride.js';
import { h, ic, drawing, clock, duration, zone, zoneColor, ink, ZONES, peakOf, signed, strip, trace, mapHill, gpsMap, pacerMarker, MARKER_M, workoutChart } from './ui.js';

const kg = () => Math.max(settings.weightKg, 1), ftp = () => Math.max(settings.ftp, 1), w = (f, bias = 0) => wattsFor(f, settings.ftp, bias), dash = v => v ?? '--';
const segment = () => { const p = player.position; return p && player.workout.segments[p.index]; };

const controls = actions => h('div.row', { style: 'gap:10px' },
  ride.isRecording && h('button.ridebtn' + (ride.manuallyPaused ? '.lit' : ''), { onclick: actions.pause, title: ride.manuallyPaused ? 'Resume the ride (Space)' : 'Pause the ride (Space)' }, ic(ride.manuallyPaused ? 'play' : 'pause', 18), ride.manuallyPaused ? 'RESUME' : 'PAUSE'),
  h('button.ridebtn.stop', { onclick: actions.stop, title: 'Stop the ride (asks first)' }, ic('stop', 18), ride.state === 'waiting' ? 'EXIT' : 'STOP'));

export const badge = () => {
  const show = (big, small) => h('div.badge', h('div.big', big), h('div', small));
  if (ride.state === 'waiting') return show('START PEDALLING', player.workout ? 'The clock and workout start when you set off.' : 'The clock starts when you set off.');
  if (ride.isPaused) return ride.manuallyPaused ? show('PAUSED', 'Press RESUME (or Space) to carry on.') : show('AUTO-PAUSED', 'Start pedalling to carry on.');
};

// ───── Top left ─────
const nudger = text => h('div.row', { style: 'gap:8px', title: group.active ? 'Shift gears (also the Click and +/− keys)' : 'Workout intensity (also the Click and +/− keys)' },
  h('button.nudge', { onclick: () => player.nudge(false), 'aria-label': 'Less' }, ic('minus', 15)), h('span.n', { style: 'font-size:18px;min-width:54px;text-align:center' }, text), h('button.nudge', { onclick: () => player.nudge(true), 'aria-label': 'More' }, ic('plus', 15)));
const label = (s, bias = 0) => s.kind === 'free' ? `${duration(s.duration)} free ride` : s.kind === 'ramp' ? `${duration(s.duration)} ${w(s.from, bias)}→${w(s.to, bias)}w` : `${duration(s.duration)} @ ${w(s.from, bias)}w`;
function ladder() {
  const p = ride.power3s ?? 0, f = p / ftp(), wo = player.workout, total = wo ? totalDuration(wo) : 1, cur = wo ? player.position?.index ?? (player.state === 'finished' ? wo.segments.length : -1) : 0;
  const shownCur = wo && player.state === 'idle' ? -1 : cur, n = wo?.segments.length ?? 0, rows = Math.max(4, Math.min(13, Math.floor((innerHeight / (hudZoom()) - 420) / 27))), from = Math.max(0, Math.min(shownCur - Math.max(rows - 4, 1), n - rows));
  return h('div.ladder',
    h('div.zonecard', { style: `background:${zoneColor(f, .9)};color:${ink(f)}` },
      h('div.row', h('span.t.cut.grow', { style: 'font-size:21px' }, wo?.name ?? (group.active ? 'Group ride' : 'Free ride')), h('span.n', { style: 'font-size:22px' }, (p / kg()).toFixed(2)), h('b', { style: 'font-size:10px' }, 'W/kg')),
      h('div.progress', h('div', { style: `width:${wo ? Math.max(Math.min(player.elapsed / total, 1) * 100, 2) : 0}%` })),
      h('div.row', h('b.grow', { style: 'font-size:12px' }, `Z${zone(f)} ${ZONES[zone(f) - 1]}`), wo ? [h('b', { style: 'font-size:13px' }, 'Finish in'), h('span.n', { style: 'font-size:26px;line-height:1' }, clock(total - Math.trunc(player.elapsed)))] : h('span.n', { style: 'font-size:20px' }, `Lap ${course().lap(ride.courseM)}`))),
    wo && wo.segments.slice(from, from + rows).map((s, k) => {
      const i = from + k, sf = peakOf(s), done = i < shownCur;
      if (i === shownCur) return h('div.rung.now', { style: `background:${zoneColor(sf)};color:${ink(sf)};box-shadow:0 0 10px ${zoneColor(sf, .7)}` }, ic('play', 14), h('span.n.grow.fit', { style: 'font-size:22px;text-align:right' }, label(s, player.bias)), ic('chevL', 18));
      return h('div.rung', { style: `background:linear-gradient(90deg,rgba(0,0,0,.55),${zoneColor(sf, done ? .45 : .75)});${done ? 'color:rgba(255,255,255,.65)' : ''}` }, done ? ic('seal', 14, 'color:#def2ff') : ic('ring', 14, 'opacity:.55'), h('span.grow', { style: 'text-align:right' }, label(s)));
    }),
    h('div.foot', wo ? [nudger(`${100 + player.bias}%`), h('span.grow'), ic('seal', 16, 'color:#def2ff'), h('span.n', { style: 'font-size:18px' }, `${Math.min(Math.max(shownCur, 0), n)}/${n}`)]
      : [nudger(group.active ? `Gear ${group.gearText}` : trainer.erg ? `${trainer.target} W` : trainer.sim ? `Hills ${Math.round(settings.hillFeel * 100)}%` : 'ERG off'), h('span.grow'), h('span.n', { style: 'font-size:18px' }, `${signed(ride.grade * 100, 1)}%`), h('b.small', 'grade')]),
    group.active && pacePanel());
}

// ───── Top centre ─────
const banner = () => {
  const c = course(), item = (v, unit, icon, color) => h('div.item', h('span.n', v), h('span.unit', { style: `color:${color}` }, ic(icon, 14), unit)), s = units.speed(ride.speedMps), d = units.distance(ride.distanceM), e = units.height(ride.elevationM);
  return h('div.banner', h('div.items', item(String(Math.round(s[0])), s[1].toUpperCase(), 'speed', '#8cd9ff'), item((+d[0]).toFixed(1), d[1].toUpperCase(), 'route', '#8cf28c'), item(e[0], e[1].toUpperCase(), 'mountain', '#ffb866'), item(clock(ride.elapsed), 'TIME', 'timer', '#ffeb73')),
    h('div.lap', h('div', { style: `width:${c.lapPosition(ride.courseM) / c.lapLengthM * 100}%` })));
};
function cluster() {
  const target = player.targetWatts != null && player.state !== 'finished' ? player.targetWatts : trainer.erg && !group.active ? trainer.target : null, f = target != null ? target / ftp() : 0.5, s = player.state === 'finished' ? null : segment(), pos = player.position;
  let top, bottom; const foot = `Z${zone(f)} ${ZONES[zone(f) - 1]}`, value = dash(target);
  if (s) { top = 'ride at'; bottom = s.kind === 'ramp' ? `ramping to ${w(s.to, player.bias)}` : `for ${duration(s.duration).replace('min', ' min').replace('sec', ' sec')}`; }
  else if (trainer.erg) { top = 'ERG'; bottom = player.state === 'finished' ? 'Z2 cool-down' : 'free ride'; }
  else { top = 'free ride'; bottom = `Z${zone((ride.power3s ?? 0) / ftp())}`; }
  const stat = (v, icon, color) => h('div.stat', h('span.n', dash(v)), ic(icon, 18, `color:${color}`));
  const alone = group.active && !s;      // a group ride has no target and no blocks: only your own numbers
  return h('div.cluster' + (alone ? '.alone' : ''),
    !alone && h('div.target', { style: `background:${zoneColor(f)};color:${ink(f)}` }, h('div.t', { style: 'font-size:21px' }, top), h('div.n.value', String(value), h('small', 'W')), h('div.t.fit', { style: 'font-size:19px' }, bottom), h('b.foot10', foot)),
    h('div.live', !alone && h('div.block', h('div', { style: `background:${zoneColor(f, .85)};width:${s ? Math.min((pos?.into ?? 0) / Math.max(s.duration, 1), 1) * 100 : 0}%` }), h('b.grow', { style: 'font-size:10px;opacity:.7' }, s ? 'block' : ''), h('span.n', { style: 'font-size:22px' }, s && pos ? clock(Math.ceil(pos.remaining)) : '--:--')),
      h('div.row.nums', h('div.n.power', String(dash(ride.power3s)), h('small', 'W')), h('span.grow'), h('div', stat(ride.heartRate, 'heart', '#ff7380'), stat(ride.cadence, 'cadence', '#96d7ff'), stat(ride.avgPower, 'avg', '#def2ff')))));
}

// ───── Top right, bottom ─────
const minimap = world => {
  const c = course(), l = layoutOf(c.id), len = units.distance(c.lapLengthM);
  return h('div.minimap', { key: c.id }, h('div', { style: `position:relative;height:190px;background:linear-gradient(135deg,${c.scenery === 'parkland' ? '#6b9952,#3d6b38' : '#c79e6b,#9e754d'})` }, drawing('fill', gpsMap(l, () => world()?.displayM ?? ride.liveCourseM, () => group.active ? group.riders[0] : null), { live: 33 }), h('span.gradebox.n', `${signed(ride.grade * 100, 0)}%`)),
    drawing('hill', mapHill(c, ride.courseM)), h('div.row', { style: 'padding:7px 10px' }, h('span.t.cut.grow', { style: 'font-size:19px' }, c.name), ic('pin', 16, 'color:#96d7ff'), h('span.n', { style: 'font-size:19px' }, (+len[0]).toFixed(1)), h('b', { style: 'font-size:11px' }, len[1].toUpperCase())));
};
/** How much shelter you're getting: empty = none, full = the most there is. Green once you're properly in a draft. */
function draftBar() {
  const saved = group.draftPercent / 100;
  return h('div.draft', { role: 'img', 'aria-label': `Draft: ${group.draftPercent}% less drag`, title: `How much of the wind the riders ahead take for you. A full bar is a ${MAX_SAVING * 100}% cut in drag.` },
    h('div', { style: `width:${Math.min(saved / MAX_SAVING, 1) * 100}%;background:${saved >= NOTICEABLE ? '#40e066' : 'rgba(255,255,255,.6)'}` }));
}
/** The group's pace and its buttons. Blue and worded, so it can't be mistaken for the gear +/−, which the Click also works. */
function pacePanel() {
  const pace = (title, icon, faster) => h('button.pace', { onclick: () => { group.changePace(faster); changed(); }, disabled: settings.pacerWkg === (faster ? 5 : 0.5), title: `Group rides 0.1 W/kg ${faster ? 'harder' : 'easier'}` }, ic(icon, 14), title);
  return [h('div.group', pace('SLOWER', 'chevD', false), h('div.gstat', h('span.n', `${settings.pacerWkg.toFixed(1)} W/kg`), h('b', `group pace · ${group.pacerWatts} W`)), pace('FASTER', 'chevU', true)),
    trainer.simRefused && h('b.refused', `Trainer refused gear resistance: ${trainer.simRefused}`)];
}
const message = () => player.message && (player.isActive || player.state === 'finished') ? h('div.toast', player.message) : null;
export const hudZoom = () => parseFloat(document.getElementById('ui').style.zoom) || 1;

export const rideScreen = (actions, world, note) => h('div.hud',
  group.active && Math.abs(group.pacerGapM) < MARKER_M + 10 && drawing('marker', pacerMarker(world, () => group.riders[0]), { live: 15 }),
  h('div.top', ladder(), h('div.middle', banner(), cluster(), group.active && draftBar()), minimap(world)), h('div.grow'), badge(), note && h('div.toast', { style: 'margin-top:12px' }, note), h('div.grow'),
  h('div.row', { style: 'align-items:flex-end' }, controls(actions), h('span.grow'), message(), h('span.grow')),
  h('div.bottom', drawing('trace', trace(ride, now), { live: 33 }), player.workout && drawing('strip', strip(player.workout, player.elapsed))));

// ───── Data only ─────
export function dataScreen(actions) {
  const wo = player.workout, finished = player.state === 'finished', pos = finished ? null : player.position, goal = finished ? trainer.erg ? trainer.target : null : player.targetWatts, f = goal != null ? goal / ftp() : 0.5, total = totalDuration(wo), seg = pos && wo.segments[pos.index], n = wo.segments.length, cur = pos?.index ?? n, p = ride.power3s;
  const detail = !pos ? 'Workout done, riding on at Z2' : seg.kind === 'ramp' ? `ramping to ${w(seg.to, player.bias)} W` : goal == null ? 'free ride, no target' : `${Math.round(f * 100)}% FTP · Z${zone(f)} ${ZONES[zone(f) - 1]}`;
  const big = (title, value, unit, text, style) => h('div.huge', { style }, h('div.wide', title), h('div.n.value.fit', value, h('small', unit)), h('div.under', text)), time = (l, s) => h('div.row', { style: 'gap:7px' }, h('span.label', l), h('span.n', { style: 'font-size:32px' }, clock(s)));
  const stat = (l, v, unit = '') => h('div.panel.dstat', h('span.label', l), h('div.n', v, h('small', unit))), diff = goal != null && p != null ? p - goal : null, x = diff == null ? 0 : Math.max(-1, Math.min(1, diff / (Math.max(goal, 1) * 0.5)));
  const rows = Math.max(3, Math.floor((innerHeight / hudZoom() - 520) / 44)), from = Math.max(0, Math.min(cur - 1, n - rows)), power = s => s.kind === 'free' ? 'Free ride' : s.kind === 'ramp' ? `${w(s.from, player.bias)} to ${w(s.to, player.bias)} W` : `${w(s.from, player.bias)} W`;
  return h('div.data', h('div.row', { style: 'gap:24px' }, h('span.t.cut.grow', { style: 'font-size:32px' }, wo.name), time('DONE', finished ? total : player.elapsed), time('LEFT', finished ? 0 : total - Math.trunc(player.elapsed))),
    h('div.mid', h('div.left',
      h('div.pair', big('GOAL', goal == null ? 'FREE' : String(goal), goal == null ? '' : 'W', detail, goal == null ? 'background:#737373' : `background:${zoneColor(f)};color:${ink(f)}`), big('YOU', String(dash(p)), 'W', `${((p ?? 0) / kg()).toFixed(1)} W/kg · 3 s average`, 'background:rgba(255,255,255,.07)')),
      h('div.gauge', h('div.track'), goal != null && h('div.on', { style: `background:${zoneColor(f, .75)}` }), diff != null && h('div.mark', { style: `left:${50 + x * 49}%` }), h('div.cap', diff == null ? ' ' : Math.abs(diff) <= goal * 0.05 ? 'on target' : diff > 0 ? `${diff} W over` : `${-diff} W under`)),
      h('div.stats', stat('BLOCK LEFT', pos ? clock(Math.ceil(pos.remaining)) : '--:--'), stat(seg?.cadence ? `CADENCE · goal ${seg.cadence}` : 'CADENCE', String(dash(ride.cadence)), 'rpm'), stat('HEART RATE', String(dash(ride.heartRate)), 'bpm'), stat('AVG POWER', String(dash(ride.avgPower)), 'W'))),
      h('div.panel.blocks', h('div.row', h('span.label.grow', 'BLOCKS'), h('b', cur < n ? `${cur + 1} of ${n}` : `all ${n} done`)), wo.segments.slice(from, from + rows).map((s, k) => h('div.brow' + (from + k === cur ? '.now' : from + k < cur ? '.done' : ''), h('i', { style: `background:${zoneColor(peakOf(s))}` }), h('b.grow', duration(s.duration)), h('span.n', { style: 'font-size:18px' }, power(s)))))),
    h('div.panel', { style: 'padding:12px' }, drawing('chart', workoutChart(wo, player.elapsed, player.bias))),
    h('div.row', { style: 'gap:10px;height:42px' }, controls(actions), h('span.grow'), h('b', player.message ?? ''), h('span.grow'), h('span.label', finished ? 'TARGET' : 'INTENSITY'), nudger(finished ? `${trainer.target} W` : `${100 + player.bias}%`)), badge());
}
