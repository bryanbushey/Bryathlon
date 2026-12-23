// Settings (kept in settings.json by the main process) and the "something changed, redraw" signal.
export const native = window.native;
const boot = native.boot;                      // read once by the preload: saved settings, folders, flags

const DEFAULTS = {
  ftp: 200, weightKg: 75, heightCm: 175, bikeKg: 8, imperial: /^en-(US|LR)|^my/i.test(navigator.language), author: '',
  powerSource: 'trainer', cadenceSource: 'trainer', courseID: 'sandline', kitID: 'road', bikeID: 'stealth',
  hillFeel: 0.5, dataOnly: false, detail: 'auto', soundLevel: 0.6, musicLevel: 0.5, groupRide: false, pacerWkg: 2, targetW: 150, stepW: 5, lastWorkout: null, devices: {}, seenWelcome: false,
};
const listeners = new Set();
let queued = false;
/** Redraw the screens soon. Many changes in a row cost one redraw. */
export function changed() { if (queued) return; queued = true; setTimeout(() => { queued = false; for (const f of listeners) f(); }, 0); }
export const onChange = f => { listeners.add(f); };

const values = { ...DEFAULTS, ...boot.settings };
export const settings = new Proxy(values, {
  set(t, k, v) { if (t[k] === v) return true; t[k] = v; native.saveSettings(JSON.parse(JSON.stringify(t))); changed(); return true; },
});
export const flags = boot.flags;
export const now = () => performance.now() / 1000;
export const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);

const LB = 2.20462;
export const units = {
  get weight() { return settings.imperial ? 'lb' : 'kg'; },
  mass: kg => settings.imperial ? Math.round(kg * LB * 10) / 10 : Math.round(kg * 10) / 10,
  toKg: v => settings.imperial ? v / LB : v,
  speed: mps => settings.imperial ? [(mps * 2.23694).toFixed(1), 'mph'] : [(mps * 3.6).toFixed(1), 'km/h'],
  distance: m => settings.imperial ? [(m / 1609.344).toFixed(2), 'mi'] : [(m / 1000).toFixed(2), 'km'],
  height: m => settings.imperial ? [Math.round(m * 3.281) + '', 'ft'] : [Math.round(m) + '', 'm'],
};
