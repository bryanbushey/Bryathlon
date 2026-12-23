// Small drawing kit for the screens: elements, icons, dialogs, zone colours, and the canvas charts.
import { settings, units, clamp } from './state.js';
import { segmentPower, wattsFor, totalDuration, gapText } from './core.js';

// ───── Elements ─────
/** h('div.card', {onclick, style, …}, …children): a description; `patch` makes the page match it. */
export function h(tag, props, ...kids) {
  if (props == null || typeof props !== 'object' || Array.isArray(props) || props.tag) { kids.unshift(props); props = {}; }
  const [name, ...cls] = tag.split('.');
  return { tag: name || 'div', cls: cls.join(' '), props, kids: kids.flat(Infinity).filter(k => k != null && k !== false && k !== true).map(k => typeof k === 'object' ? k : String(k)) };
}
const ATTR = new Set(['title', 'type', 'placeholder', 'src', 'alt', 'role', 'aria-label', 'aria-checked', 'min', 'max', 'step', 'spellcheck', 'draggable', 'tabindex', 'inputmode', 'maxlength']);
export const canvases = new Set();
function make(v) { if (typeof v === 'string') return document.createTextNode(v); const e = document.createElement(v.tag); e._v = { props: {}, kids: [] }; update(e, v); return e; }
function update(e, v) {
  const old = e._v, p = v.props; e._v = v;
  if (e.className !== v.cls) e.className = v.cls;
  for (const k of new Set([...Object.keys(old.props), ...Object.keys(p)])) {
    const a = old.props[k], b = p[k];
    if (k === 'key' || k === 'mounted' || k === 'draw' || k === 'live') continue;
    if (k === 'value') { if (document.activeElement !== e && e.value !== String(b ?? '')) e.value = b ?? ''; }
    else if (a === b) continue;
    else if (k === 'style') e.style.cssText = b ?? '';
    else if (ATTR.has(k)) { if (b == null || b === false) e.removeAttribute(k); else e.setAttribute(k, b); }
    else e[k] = b ?? (typeof a === 'boolean' ? false : null);
  }
  if (v.props.html != null) return void (old.props.html !== p.html && (e.innerHTML = p.html));
  children(e, v.kids);
  if (p.draw) { e._draw = p.draw; e._live = p.live; canvases.add(e); if (e.isConnected) paint(e); }
}
const same = (n, k) => typeof k === 'string' ? n.nodeType === 3 : n._v && n._v.tag === k.tag && n._v.props.key === k.props.key;
function children(e, kids) {
  let n = e.firstChild;
  for (const k of kids) {
    if (n && same(n, k)) { if (typeof k === 'string') { if (n.data !== k) n.data = k; } else update(n, k); n = n.nextSibling; }
    else { const m = make(k); if (n) { e.replaceChild(m, n); n = m.nextSibling; } else { e.appendChild(m); } mounted(m); }
  }
  while (n) { const next = n.nextSibling; n.remove(); n = next; }
}
function mounted(m) { if (m.nodeType !== 1 || !m.isConnected) return; for (const x of [m, ...m.querySelectorAll('*')]) { x._v?.props.mounted?.(x); if (x._draw) paint(x); } }
export const patch = (root, kids) => { root._v ??= {}; children(root, [kids].flat(Infinity).filter(Boolean)); fit(root); };

/** Big numbers marked .fit shrink instead of spilling out. */
function fit(root) { for (const e of root.querySelectorAll('.fit')) { const key = `${e.textContent.length}|${e.clientWidth}`; if (e._fit === key) continue; e._fit = key; e.style.zoom = ''; const w = e.scrollWidth; if (w > e.clientWidth + 1 && e.clientWidth) e.style.zoom = Math.max(e.clientWidth / w * 0.98, 0.4); } }

export function paint(e) {
  if (!e.isConnected) { canvases.delete(e); return; }
  const w = e.clientWidth, H = e.clientHeight; if (!w || !H) return;
  const s = devicePixelRatio * (parseFloat(document.getElementById('ui').style.zoom) || 1), W = Math.round(w * s), Y = Math.round(H * s);
  if (e.width !== W || e.height !== Y) { e.width = W; e.height = Y; }
  const c = e.getContext('2d'); c.setTransform(W / w, 0, 0, Y / H, 0, 0); c.clearRect(0, 0, w, H); c.save(); e._draw(c, w, H); c.restore();
}
export const drawing = (cls, draw, o = {}) => h('canvas.' + cls, { draw, ...o });

// ───── Icons (24 × 24) ─────
const S = d => `<path d="${d}" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/>`, F = d => `<path d="${d}" fill="currentColor"/>`;
const WHEELS = '<circle cx="5.4" cy="17" r="4.1" fill="none" stroke="currentColor" stroke-width="1.9"/><circle cx="18.6" cy="17" r="4.1" fill="none" stroke="currentColor" stroke-width="1.9"/>';
const ICONS = {
  back: S('M9 4L4 9l5 5M4 9h10a6 6 0 010 12H9'),
  play: F('M6 3.6c0-1 1.1-1.6 2-1.1l12.6 8.3c.8.5.8 1.8 0 2.3L8 21.5c-.9.5-2-.1-2-1.1z'), pause: F('M6 3h4v18H6zM14 3h4v18h-4z'), stop: F('M5 5h14v14H5z'), plus: S('M12 4v16M4 12h16'), minus: S('M4 12h16'),
  list: F('M4 2h16a2 2 0 012 2v16a2 2 0 01-2 2H4a2 2 0 01-2-2V4a2 2 0 012-2zm2 4v2h2V6zm4 0v2h8V6zm-4 5v2h2v-2zm4 0v2h8v-2zm-4 5v2h2v-2zm4 0v2h8v-2z').replace('/>', ' fill-rule="evenodd"/>'), map: F('M2 5l6-2.6v16.8L2 21.8zM9.5 2.4l5 2.4v16.8l-5-2.4zM16 4.8l6-2.6v16.8l-6 2.6z'),
  plug: F('M7 2h2.4v5h5.2V2H17v5h2v4a7 7 0 01-5.7 6.9V22h-2.6v-4.1A7 7 0 015 11V7h2z'), gear: '<g fill="currentColor">' + Array.from({ length: 8 }, (_, i) => `<rect x="10" y="1.4" width="4" height="5" rx="1" transform="rotate(${i * 45} 12 12)"/>`).join('') + '</g><circle cx="12" cy="12" r="5.6" fill="none" stroke="currentColor" stroke-width="4"/>',
  up: S('M7 17L17 7M8.5 7H17v8.5'), chevR: S('M9 5l7 7-7 7'), chevL: S('M15 5l-7 7 7 7'), chevD: S('M5 9l7 7 7-7'), chevU: S('M5 15l7-7 7 7'), arrowL: S('M20 12H4M11 5l-7 7 7 7'), check: S('M4.5 12.5l5 5 10-11'),
  seal: '<circle cx="12" cy="12" r="10" fill="currentColor"/><path d="M7 12.4l3.4 3.4L17 9" fill="none" stroke="#1d3b57" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/>', ring: '<circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" stroke-width="2.6"/>',
  heart: F('M12 21S2.5 14.7 2.5 8.4C2.5 5.200 5 3 7.600 3 9.500 3 11.200 4 12 5.700 12.800 4 14.500 3 16.400 3 19 3 21.500 5.200 21.500 8.400 21.500 14.700 12 21 12 21z'), cadence: S('M20 11a8 8 0 00-14-4.500L4 8.500M4 4v4.500h4.500M4 13a8 8 0 0014 4.500l2-2M20 20v-4.500h-4.500'),
  avg: '<circle cx="12" cy="12" r="10" fill="currentColor"/><path d="M8 17l4-10.500L16 17M9.400 13.600h5.200" fill="none" stroke="#1d3b57" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round"/>',
  speed: S('M4 18a9 9 0 1116 0M12 14l4-5'), route: S('M5 19h9a3.500 3.500 0 000-7h-4a3.500 3.500 0 010-7h9'), mountain: F('M1 20L9 5l4 7 2-3.500L23 20z'), timer: S('M12 21a8 8 0 100-16 8 8 0 000 16zM12 9v4M9.500 2h5'), pin: F('M12 2a7 7 0 017 7c0 5-7 13-7 13S5 14 5 9a7 7 0 017-7zm0 4.500a2.500 2.500 0 100 5 2.500 2.500 0 000-5z').replace('/>', ' fill-rule="evenodd"/>'),
  person: F('M12 2.500a4.500 4.500 0 110 9 4.500 4.500 0 010-9zM3.500 21c0-4.500 3.500-7.500 8.500-7.500s8.500 3 8.500 7.500z'), people: F('M12 4a3.700 3.700 0 110 7.400A3.700 3.700 0 0112 4zM5.500 20c0-4 2.600-6.700 6.500-6.700s6.500 2.700 6.500 6.700zM4.700 5.500a2.700 2.700 0 110 5.400 2.700 2.700 0 010-5.400zM19.300 5.500a2.700 2.700 0 110 5.400 2.700 2.700 0 010-5.400zM0 18c0-3 1.700-5 4.500-5 .6 0 1.200.1 1.700.3C4.600 14.500 4 16.200 3.900 18zM24 18c0-3-1.700-5-4.500-5-.6 0-1.200.1-1.700.3 1.600 1.200 2.200 2.900 2.300 4.700z'),
  search: S('M10.500 17a6.500 6.500 0 100-13 6.500 6.500 0 000 13zM15.500 15.500L20.500 20.500'), x: S('M6 6l12 12M18 6L6 18'), bike: WHEELS + '<path d="M5.400 17l4-8h6.700l2.500 8M9.400 9l3 8 3.700-8M8 6.500h3M15 6h2.500" fill="none" stroke="currentColor" stroke-width="1.700" stroke-linecap="round" stroke-linejoin="round"/>',
  dots: '<g fill="currentColor"><circle cx="12" cy="5" r="2.200"/><circle cx="12" cy="12" r="2.200"/><circle cx="12" cy="19" r="2.200"/></g>', bolt: F('M13.500 1L4 14h6.500L9.500 23 20 9.500h-7z'), dial: S('M12 21a9 9 0 100-18 9 9 0 000 18zM12 12l4-5'), pm: S('M4 8h8M8 4v8M13 17h7M6 21L18 3'),
  warning: F('M12 2l11 19.500H1zm-1.300 7v6h2.600V9zm0 7.500v2.600h2.600v-2.600z').replace('/>', ' fill-rule="evenodd"/>'), info: S('M12 21a9 9 0 100-18 9 9 0 000 18zM12 11v5.500M12 7.200v.1'), trash: F('M8.500 2h7l1 2H21v2.500H3V4h4.500zM4.500 8h15l-1.200 14H5.700z'), pencil: S('M4 20l1-5L16 4l4 4L9 19z'),
  upramp: S('M3 3v18h18M7 15l4-4 3 3 6-7'), downramp: S('M3 3v18h18M7 7l4 4 3-3 6 7'), bars: F('M2 13h5.500v8H2zM9.300 8h5.500v13H9.300zM16.500 3H22v18h-5.500z'), copyplus: S('M7 3h14v14H7zM3 7v14h14M14 7v6M11 10h6'),
  cyclist: WHEELS + '<circle cx="16.200" cy="3.300" r="2.200" fill="currentColor"/><path d="M12 17.500v-4.500l-3.500-3 4.500-3.800 2.800 3h3" fill="none" stroke="currentColor" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round"/>',
};
export const ic = (name, size = 16, style = '') => h('i.ic', { html: `<svg viewBox="0 0 24 24" width="${size}" height="${size}" aria-hidden="true">${ICONS[name]}</svg>`, style });

// ───── Controls ─────
export const btn = (label, onclick, o = {}) => h('button.btn' + (o.quiet ? '.quiet' : ''), { onclick, disabled: !!o.disabled, title: o.title }, o.icon && ic(o.icon, 15), label);
export const pills = (label, value, options, pick, o = {}) => h('div.pills' + (o.fill ? '.fill' : ''), { role: 'radiogroup', 'aria-label': label, style: o.disabled ? 'opacity:.45;pointer-events:none' : '' },
  options.map(([v, title, icon]) => h('button' + (v === value ? '.on' : ''), { role: 'radio', 'aria-checked': String(v === value), disabled: !!o.disabled, onclick: () => pick(v) }, icon && ic(icon, 14), title)));
export const toggle = (on, flip, label) => h('button.toggle' + (on ? '.on' : ''), { role: 'switch', 'aria-checked': String(!!on), onclick: () => flip(!on) }, h('span.knob'), label);
export const num = (value, set, o = {}) => h('input', { type: 'text', inputmode: 'decimal', value: String(value), style: `width:${o.width ?? 70}px;text-align:right`, 'aria-label': o.label, onfocus: e => e.target.select(),
  onkeydown: e => { if (e.key === 'Enter') e.target.blur(); }, onchange: e => { const v = parseFloat(e.target.value.replace(',', '.')); if (Number.isFinite(v)) set(clamp(v, o.min ?? 0, o.max ?? 9999)); e.target.value = String(o.read ? o.read() : v); } });
export const spinner = () => h('span.spinner');

let shown = null;
export const dialogOpen = () => !!shown;
/** Asks a question; resolves to the number of the button pressed. The first button is the safe one (Esc, Enter). */
export function ask(title, text, buttons, danger = -1) {
  if (shown) return Promise.resolve(0);
  return new Promise(done => {
    const back = document.activeElement, end = i => { shown.remove(); shown = null; back?.focus?.(); done(i); };
    shown = make(h('div.shade.dialog', { onkeydown: e => { if (e.key === 'Escape') { e.stopPropagation(); end(0); } } },
      h('div.box', { role: 'alertdialog', 'aria-label': title }, h('h3', title), h('p', text), h('div.row', buttons.map((b, i) => h('button.btn' + (i ? '.quiet' : '') + (i === danger ? '.danger' : ''), { onclick: () => end(i) }, b))))));
    document.getElementById('over').append(shown); shown.querySelector('button').focus();
  });
}

// ───── Words and colours ─────
export const clock = s => { s = Math.max(Math.trunc(s), 0); const p = n => String(n).padStart(2, '0'); return s >= 3600 ? `${Math.floor(s / 3600)}:${p(Math.floor(s / 60) % 60)}:${p(s % 60)}` : `${Math.floor(s / 60)}:${p(s % 60)}`; };
export const duration = s => s < 60 ? `${s}sec` : s % 60 === 0 ? `${s / 60}min` : clock(s);
export const ZONES = ['Recovery', 'Endurance', 'Tempo', 'Threshold', 'VO2 Max', 'Anaerobic'];
export const zone = f => f < 0.6 ? 1 : f < 0.76 ? 2 : f < 0.9 ? 3 : f < 1.05 ? 4 : f < 1.19 ? 5 : 6;
const RGB = [[158, 158, 158], [41, 140, 242], [56, 199, 89], [250, 204, 26], [250, 115, 31], [230, 46, 38]];
export const zoneColor = (f, a = 1) => `rgba(${RGB[zone(f) - 1]},${a})`;
export const ink = f => zone(f) === 1 || zone(f) === 4 ? 'rgba(0,0,0,.85)' : '#fff';
export const peakOf = s => s.kind === 'free' ? 0.5 : Math.max(s.from, s.to);
export const watts = f => wattsFor(f, settings.ftp, 0);
/** Zwift's "stress points" are TSS: hours × intensity² × 100 (free ride counted as 50%). */
export const stress = segs => { let sum = 0; for (const s of segs) for (let i = 0; i < Math.max(s.duration, 1); i += 10) { const p = segmentPower(s, i + 5) ?? 0.5; sum += p * p * Math.min(10, Math.max(s.duration, 1) - i); } return Math.round(sum / 36); };
export const signed = (v, n) => { const t = Math.abs(v).toFixed(n); return (v < 0 && +t ? '-' : '+') + t; };

// ───── Charts ─────
const font = (c, size, w = 700) => { c.font = `${w} ${size}px "Segoe UI", system-ui, sans-serif`; };
export const chartPeak = segs => Math.max(1.3, ...segs.map(s => s.kind === 'free' ? 0 : peakOf(s)));
export function profile(c, segs, x, y, w, H, top = chartPeak(segs)) {
  const total = Math.max(segs.reduce((a, s) => a + s.duration, 0), 1), X = t => x + t / total * w, Y = p => y + H - Math.min(p, top) / top * H; let t = 0;
  for (const s of segs) {
    const a = X(t), b = Math.max(X(t + s.duration) - 0.5, a + 0.5); c.beginPath();
    if (s.kind === 'free') { c.fillStyle = 'rgba(255,255,255,.3)'; c.rect(a, y + H * 0.65, b - a, H * 0.35); }
    else if (s.kind === 'ramp') { const g = c.createLinearGradient(a, 0, b, 0); g.addColorStop(0, zoneColor(s.from)); g.addColorStop(1, zoneColor(s.to)); c.fillStyle = g; c.moveTo(a, y + H); c.lineTo(a, Y(s.from)); c.lineTo(b, Y(s.to)); c.lineTo(b, y + H); }
    else { c.fillStyle = zoneColor(s.from); c.roundRect(a, Y(s.from), b - a, y + H - Y(s.from), Math.min(2, (b - a) / 2)); }
    c.fill(); t += s.duration;
  }
}
/** The whole workout under the ride: blocks, a cursor. */
export const strip = (w, elapsed) => (c, W, H) => {
  const total = Math.max(totalDuration(w), 1), top = Math.max(1.2, ...w.segments.map(peakOf)); let t = 0;
  for (const s of w.segments) {
    const a = t / total * W, b = (t + s.duration) / total * W; c.fillStyle = zoneColor(peakOf(s), t + s.duration <= elapsed ? 0.45 : 0.95); c.beginPath();
    if (s.kind === 'ramp') { c.moveTo(a, H); c.lineTo(a, H * (1 - s.from / top)); c.lineTo(b, H * (1 - s.to / top)); c.lineTo(b, H); } else c.rect(a, H * (1 - peakOf(s) / top), Math.max(b - a - 0.5, 0.5), H * peakOf(s) / top);
    c.fill(); t += s.duration;
  }
  const x = Math.min(elapsed / total, 1) * W; c.fillStyle = '#fff'; c.fillRect(x - 1, 0, 2, H); dot(c, x, 3, 4, '#fff');
};
const dot = (c, x, y, r, color) => { c.fillStyle = color; c.beginPath(); c.arc(x, y, r, 0, 7); c.fill(); };
/** The course from above, fitted to the frame. */
export const loopDrawing = layout => (c, W, H) => {
  const { xs, zs } = layout, x0 = Math.min(...xs), x1 = Math.max(...xs), z0 = Math.min(...zs), z1 = Math.max(...zs), s = Math.min((W - 20) / (x1 - x0), (H - 20) / (z1 - z0)), ox = W / 2 - (x0 + x1) / 2 * s, oy = H / 2 - (z0 + z1) / 2 * s;
  c.beginPath(); for (let i = 0; i < layout.count; i++) c.lineTo(xs[i] * s + ox, zs[i] * s + oy); c.closePath(); c.strokeStyle = '#def2ff'; c.lineWidth = 3; c.lineJoin = 'round'; c.stroke();
};
function hill(c, course, W, H) {
  const lo = course.minElevation - 2, hi = Math.max(course.maxElevation + 2, lo + 10), L = Math.max(course.lapLengthM, 1), at = (d, e) => [d / L * W, H - (e - lo) / (hi - lo) * H];
  const line = () => { c.beginPath(); course.dist.forEach((d, i) => c.lineTo(...at(d, course.elev[i]))); }; line(); c.lineTo(W, H); c.lineTo(0, H); c.closePath(); return { at, line };
}
export const cardHill = course => (c, W, H) => {
  const g = c.createLinearGradient(0, 0, 0, H); g.addColorStop(0, 'rgba(222,242,255,.55)'); g.addColorStop(1, 'rgba(67,144,199,.25)');
  const { line } = hill(c, course, W, H); c.fillStyle = g; c.fill(); line(); c.strokeStyle = '#def2ff'; c.lineWidth = 1.5; c.stroke();
  const rise = course.maxElevation - course.minElevation; font(c, 10); c.fillStyle = '#def2ff'; c.textAlign = 'right'; c.textBaseline = 'top'; c.fillText(`↕ ${units.height(rise).join(' ')}`, W - 4, 3);
};
export const mapHill = (course, m) => (c, W, full) => {
  const H = full - 14, g = c.createLinearGradient(0, 0, 0, H); g.addColorStop(0, 'rgba(255,184,102,.8)'); g.addColorStop(1, 'rgba(184,115,77,.35)'); const { at } = hill(c, course, W, H); c.fillStyle = g; c.fill();
  const unit = settings.imperial ? 1609.344 : 2000, each = settings.imperial ? 1 : 2; font(c, 9); c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillStyle = '#def2ff';
  for (let i = 0; i * unit <= course.lapLengthM + 1; i++) { const x = i * unit / course.lapLengthM * W; c.fillRect(x - 0.5, H, 1, 4); if (i % 2 === 0) c.fillText(String(i * each), clamp(x, 6, W - 6), H + 9); }
  const [x, y] = at(course.lapPosition(m), course.elevation(m)); c.fillStyle = 'rgba(255,255,255,.8)'; c.fillRect(x - 1, 0, 2, H); dot(c, x, y, 6, '#fff'); dot(c, x, y, 3.5, '#4390c7');
};
/** Power scrolling right to left, coloured by zone. */
export const trace = (ride, now) => (c, W, H) => {
  const n = 150, w = W / n, ftp = settings.ftp, top = Math.max(ftp * 1.6, Math.max(0, ...ride.trace) * 1.05, 1), shift = ride.isRecording ? clamp((now() - ride.traceAt) % 1, 0, 1) * w : 0, T = ride.trace;
  for (let i = 0; i <= n && i < T.length; i++) { const p = T[T.length - 1 - i], x = W - (i + 1) * w - shift, y = p / top * H; c.fillStyle = zoneColor(p / Math.max(ftp, 1), 0.9); c.fillRect(x, H - y, w + 0.6, y); }
  const y = H - ftp / top * H; c.strokeStyle = 'rgba(255,255,255,.45)'; c.setLineDash([4, 4]); c.beginPath(); c.moveTo(0, y); c.lineTo(W, y); c.stroke(); font(c, 9); c.fillStyle = 'rgba(255,255,255,.7)'; c.textBaseline = 'bottom'; c.fillText(`FTP ${ftp}`, 4, y - 2);
};
/** Data-only screen: blocks with watt lines, FTP, minutes and a cursor. */
export const workoutChart = (w, elapsed, bias) => (c, W, H) => {
  const x = 46, y = 8, cw = W - x - 6, ch = H - 28, top = Math.max(chartPeak(w.segments) * 1.05, 1.2), total = Math.max(totalDuration(w), 1), scale = settings.ftp * (1 + bias / 100), Y = v => y + ch - v / scale / top * ch, X = t => x + Math.min(t / total, 1) * cw;
  font(c, 12); c.textBaseline = 'middle'; c.textAlign = 'right';
  for (let v = 0; v <= top * scale; v += 100) { c.fillStyle = 'rgba(255,255,255,.14)'; c.fillRect(x, Y(v), cw, 1); c.fillStyle = 'rgba(255,255,255,.7)'; c.fillText(String(v), x - 7, Y(v)); }
  profile(c, w.segments, x, y, cw, ch, top); const done = X(elapsed); c.fillStyle = 'rgba(9,15,26,.6)'; c.fillRect(x, y, done - x, ch);
  const f = Y(settings.ftp); c.strokeStyle = 'rgba(255,255,255,.7)'; c.lineWidth = 1.5; c.setLineDash([5, 5]); c.beginPath(); c.moveTo(x, f); c.lineTo(x + cw, f); c.stroke(); c.fillStyle = 'rgba(255,255,255,.7)'; c.textBaseline = 'bottom'; c.fillText(`FTP ${settings.ftp}`, x + cw - 2, f - 3);
  const step = [1, 2, 5, 10, 15, 30, 60].find(s => total / 60 / s <= 12) ?? 60;
  for (let m = 0; m <= total / 60; m += step) { c.textAlign = m === 0 ? 'left' : m * 60 > total * 0.98 ? 'right' : 'center'; c.fillText(m === 0 ? '0 min' : String(m), X(m * 60), H); }
  c.fillStyle = '#fff'; c.fillRect(done - 1.5, 0, 3, y + ch); dot(c, done, 6, 6, '#fff');
};
/** Like a bike computer's map: zoomed in, the way you're facing always up. */
export const PACER_BLUE = '#008fff';
/** "Pacer 120 ft" in a dark pill with a blue rim, kept inside the picture. */
function pacerTag(c, W, H, gap, size) {
  const text = `Pacer  ${gapText(gap, settings.imperial)}`; font(c, size, 800); const tw = c.measureText(text).width, w = tw + 14, h = size + 9;
  return { tw, h, tag(x, y) {
    x = clamp(x, w / 2 + 6, W - w / 2 - 6); y = clamp(y, h / 2 + 6, H - h / 2 - 6);
    c.beginPath(); c.roundRect(x - w / 2, y - h / 2, w, h, h / 2); c.fillStyle = 'rgba(0,0,0,.65)'; c.fill(); c.strokeStyle = PACER_BLUE; c.lineWidth = 1.5; c.stroke();
    font(c, size, 800); c.fillStyle = '#fff'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillText(text, x, y + 0.5);
  } };
}
const blueShape = (c, points, w) => { c.beginPath(); for (const p of points) c.lineTo(...p); c.closePath(); c.fillStyle = PACER_BLUE; c.fill(); c.lineJoin = 'round'; c.strokeStyle = '#fff'; c.lineWidth = w; c.stroke(); };
const blueArrow = (c, x, y, ux, uy, k = 1) => blueShape(c, [[13, 0], [-9, 11], [-4, 0], [-9, -11]].map(([a, b]) => [x + (ux * a - uy * b) * k, y + (uy * a + ux * b) * k]), 2);

/** 300 ft: this close, the ride view marks the pacer itself. */
export const MARKER_M = 91.44;
/** Over the ride view: a pointer above the pacer, or an arrow at the edge of the screen when they're out of view. */
export const pacerMarker = (world, pacer) => (c, W, H) => {
  const w = world(), p = pacer(); if (!w || !p) return; const gap = p.m - w.displayM; if (Math.abs(gap) > MARKER_M) return;
  const at = w.project(p.m, p.lateral, 2), { tw, h, tag } = pacerTag(c, W, H, gap, 16);
  if (!at) { blueArrow(c, W / 2, H - 150, 0, 1, 1.4); tag(W / 2, H - 184);      // just above the power graph
    return; }
  const x = at[0] * W, y = at[1] * H;
  if (x < 20 || x > W - 20) { const s = x < 20 ? -1 : 1, tx = s < 0 ? 34 : W - 34, ty = clamp(y, H * 0.4, H * 0.6); blueArrow(c, tx, ty, s, 0, 1.4); tag(tx - s * (tw / 2 + 33), ty); return; }
  const ty = Math.max(y, 60); blueShape(c, [[x, ty], [x - 9, ty - 13], [x + 9, ty - 13]], 1.5); tag(x, ty - 17 - h / 2);
};

/**
 * The pacer as a blue dot, or, once off the map, an arrow where the road towards them leaves it. Both carry the distance
 * along the road: on a circuit a rider ahead can be behind you as the crow flies, so pointing straight at them would mislead.
 */
function drawPacer(c, W, H, layout, m, pacer, map) {
  const gap = pacer.m - m, { tw, tag } = pacerTag(c, W, H, gap, 13);
  const p = layout.pose(pacer.m, pacer.lateral), [px, py] = map(p.x, p.z);
  if (px > 7 && py > 7 && px < W - 7 && py < H - 7) { dot(c, px, py, 7, PACER_BLUE); c.strokeStyle = '#fff'; c.lineWidth = 2; c.stroke(); tag(px + (px > W * 0.6 ? -1 : 1) * (tw / 2 + 34), Math.max(py, 63)); return; }      // below the grade
  // Follow the road towards the pacer until it leaves the map.
  const way = gap > 0 ? 1 : -1, me = layout.pose(m); let at = map(me.x, me.z), last = at;
  for (let d = 4; d <= Math.max(Math.abs(gap), 4); d += 4) { const q = layout.pose(m + way * d); last = at; at = map(q.x, q.z); if (at[0] < 18 || at[1] < 18 || at[0] > W - 18 || at[1] > H - 18) break; }
  const len = Math.max(Math.hypot(at[0] - last[0], at[1] - last[1]), 0.01), ux = (at[0] - last[0]) / len, uy = (at[1] - last[1]) / len, y = clamp(at[1], 18, H - 18);
  let x = clamp(at[0], 18, W - 18); if (y < 50) x = clamp(x, 58, W - 92);       // clear of the compass and the grade
  blueArrow(c, x, y, ux, uy);
  if (y < 50) tag(x, y + 27); else tag(x + (x < W / 2 ? 1 : -1) * (tw / 2 + 28), y);
}

export const gpsMap = (layout, position, pacer = () => null) => (c, W, H) => {
  const m = position(), me = layout.pose(m), k = 0.75; let sx = 0, sz = 0; for (let d = -10; d <= 10; d += 5) { const a = layout.pose(m + d).heading; sx += Math.sin(a); sz += Math.cos(a); }
  const a = Math.atan2(sx, sz), fx = Math.sin(a), fz = Math.cos(a), ax = W / 2, ay = H * 0.74, n = layout.count, at = (x, z) => { const dx = x - me.x, dz = z - me.z; return [ax + (-dx * fz + dz * fx) * k, ay - (dx * fx + dz * fz) * k]; };
  const reach = Math.hypot(W, H) / k + 4 * layout.spacing, near = i => Math.hypot(layout.xs[i % n] - me.x, layout.zs[i % n] - me.z) < reach, runs = []; let open = false;
  for (let i = 0; i <= n; i++) { if (!near(i)) { open = false; continue; } const p = at(layout.xs[i % n], layout.zs[i % n]); if (open) runs.at(-1).path.lineTo(...p); else { const path = new Path2D(); path.moveTo(...p); runs.push({ start: i, path }); open = true; } }
  const line = (p, color, w) => { c.strokeStyle = color; c.lineWidth = w; c.stroke(p); }; c.lineCap = c.lineJoin = 'round';
  for (const r of runs) line(r.path, 'rgba(0,0,0,.4)', 17); for (const r of runs) line(r.path, '#6b7380', 13);
  const ahead = new Path2D(); ahead.moveTo(ax, ay);
  for (let d = layout.spacing; d <= Math.min(600, layout.course.lapLengthM / 2); d += layout.spacing) { const p = layout.pose(m + d), q = at(p.x, p.z); ahead.lineTo(...q); if (q[0] < -20 || q[1] < -20 || q[0] > W + 20 || q[1] > H + 20) break; }
  line(ahead, '#4390c7', 13); c.lineCap = 'butt'; c.setLineDash([7, 9]); for (const r of runs) { c.lineDashOffset = r.start * layout.spacing * k % 16; line(r.path, 'rgba(255,255,255,.85)', 1.5); } c.setLineDash([]); c.lineCap = 'round';
  if (near(0)) { const p = layout.pose(0, -14), q = layout.pose(0, 14), bar = new Path2D(); bar.moveTo(...at(p.x, p.z)); bar.lineTo(...at(q.x, q.z)); line(bar, '#fff', 7); line(bar, '#f22', 3); }
  dot(c, ax, ay, 20, 'rgba(150,215,255,.35)'); c.beginPath(); for (const [x, y] of [[0, -15], [10, 11], [0, 5], [-10, 11]]) c.lineTo(ax + x, ay + y); c.closePath(); c.fillStyle = '#ff6b33'; c.fill(); c.strokeStyle = '#fff'; c.lineWidth = 2; c.stroke();
  const p = pacer(); if (p) drawPacer(c, W, H, layout, m, p, at);
  dot(c, 24, 24, 15, 'rgba(0,0,0,.45)'); const nx = -fx, ny = fz; c.beginPath(); c.moveTo(24 + nx * 14, 24 + ny * 14); c.lineTo(24 + nx * 7 - ny * 4, 24 + ny * 7 + nx * 4); c.lineTo(24 + nx * 7 + ny * 4, 24 + ny * 7 - nx * 4); c.fillStyle = '#f22'; c.fill();
  font(c, 11, 800); c.fillStyle = '#fff'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillText('N', 24, 24.5);
};
