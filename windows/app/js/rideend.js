// The pop-up STOP opens over the paused ride: name it, then a big SAVE, or the small Discard / Keep riding.
import { units, changed } from './state.js';
import { ride } from './ride.js';
import { h, ic, clock, dialogOpen } from './ui.js';
import { ui } from './screens.js';

let asking = false;           // the pop-up is asking about Discard
const small = (text, onclick, cls = '') => h('button.endsmall' + cls, { onclick }, text);
const big = (text, icon, onclick, focus) => h('button.endbig', { onclick, key: text, mounted: focus && (e => e.focus()) }, ic(icon, 28), text);
const stats = () => h('div.endstats', [[clock(ride.elapsed), 'TIME'], [units.distance(ride.distanceM).join(' '), 'DISTANCE'], [ride.avgPower == null ? '–' : `${ride.avgPower} W`, 'AVG POWER'], [units.height(ride.climbedM).join(' '), 'CLIMBED']]
  .map(([v, l]) => h('div', h('span.n.fit', v), h('b', l))));
/** A pasted title keeps its words apart: line breaks become spaces (a text box would just drop them). */
function paste(e) { const t = e.clipboardData.getData('text'); if (!/[\r\n]/.test(t)) return; e.preventDefault(); document.execCommand('insertText', false, t.replace(/\s*[\r\n]+\s*/g, ' ')); }
function note() { const s = ui.strava; return s.link !== 'connected' ? 'Saved on this PC. Connect Strava to upload it.' : s.auto ? 'This is also its name on Strava.' : 'Saved on this PC. Upload it afterwards under this name.'; }

export function rideEnd(finish) {
  const main = () => h('div.endbox', { key: 'main', role: 'dialog', 'aria-label': 'Ride done' }, h('div.endtitle', 'RIDE DONE'), stats(),
    h('div', h('label.label.glow', { htmlFor: 'ridename' }, 'RIDE NAME'), h('div.endname', h('input', { id: 'ridename', type: 'text', value: ride.title, placeholder: ride.defaultTitle, maxlength: 200, spellcheck: 'false', autocomplete: 'off', oninput: e => ride.setTitle(e.target.value), onpaste: paste, mounted: e => { e.focus(); e.select(); } }), ic('pencil', 18, 'color:var(--glow)')), h('div.sub', note())),
    ride.saveError && h('div.warn', { role: 'alert' }, ic('warning', 18), h('span', ride.saveError)),
    big('SAVE', 'check', () => finish(true)), h('div.row', small('Keep riding', keepRiding), h('span.grow'), small('Discard', () => { asking = true; changed(); })));
  // Discard asks once more. Its button sits on the other side, so a double press on Discard can't reach it.
  const question = () => h('div.endbox', { key: 'ask', role: 'alertdialog', 'aria-label': 'Discard this ride?' }, h('div.endtitle.less', 'DISCARD THIS RIDE?'), stats(), h('div.sub.mid', 'It won’t be kept in Bryathlon or sent to Strava. The ride file goes to the Recycle Bin.'),
    big('GO BACK', 'back', back, true), h('div.row', small('Yes, discard it', () => { asking = false; finish(false); }, '.red'), h('span.grow')));
  return h('div.shade.end', { key: 'end' }, asking ? question() : main());
}
const back = () => { asking = false; changed(); };
const keepRiding = () => { asking = false; ride.keepRiding(); };
/** Return saves, Escape goes back. True while the pop-up is open: the ride's own keys rest. */
export function endKeys(e, finish) {
  if (!ride.ending) { asking = false; return false; }
  if (e.isComposing || dialogOpen()) return true;
  if (e.key === 'Escape') { e.preventDefault(); asking ? back() : keepRiding(); }
  else if (e.key === 'Enter' && !e.repeat && document.activeElement?.tagName !== 'BUTTON') { e.preventDefault(); asking ? back() : finish(true); }
  return true;
}
