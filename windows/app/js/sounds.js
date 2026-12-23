// Plays the bikes you'd hear during a ride (see bikesynth.js): yours, and in a group ride the riders around you.
import { native, settings, now, clamp } from './state.js';
import { ride, group } from './ride.js';
import { heard, quiet } from './bikesynth.js';

export const MEDIUM = 0.6;
let before = MEDIUM, on = false, audio = null, node = null, opening = false, closing = 0, sent = 0;
export function toggleSound() { if (settings.soundLevel > 0) { before = settings.soundLevel; settings.soundLevel = 0; } else settings.soundLevel = before; }

async function open() {
  if (audio || opening) return; opening = true;
  try {
    const a = new AudioContext({ latencyHint: 'balanced' }); await a.audioWorklet.addModule('js/soundworklet.js');
    node = new AudioWorkletNode(a, 'bikes', { numberOfInputs: 0, outputChannelCount: [2], processorOptions: { bikes: 22 } }); node.connect(a.destination); audio = a; if (!on) shut();
  } catch (e) { native.log('sound', String(e?.stack ?? e)); }      // a ride without sound beats no ride
  opening = false;
}
function shut() { clearTimeout(closing); closing = setTimeout(() => { if (!on && audio) { audio.close(); audio = node = null; } }, 800); }
const send = (bikes, volume) => node?.port.postMessage({ bikes, volume });

/** Called for every drawn frame, and once a second anyway. */
export function updateSounds(userM) {
  const level = settings.soundLevel, wanted = ride.inRide && level > 0;
  if (wanted !== on) { on = wanted; if (on) { clearTimeout(closing); open(); } else { send([], 0); shut(); } }
  const t = now(); if (!on || !node || t - sent < 0.03) return; sent = t;
  if (ride.isPaused) { send([], level); return; }
  // Some set-ups send power but no cadence: then assume a normal one, or the freewheel would click all ride.
  const bikes = [{ ...quiet, cadence: ride.readCadence() ?? ((ride.powerNow ?? 0) > 0 ? 85 : 0), speed: ride.speedMps, gain: 1 }];
  if (group.active) group.riders.forEach((r, i) => {
    const ahead = r.m - userM, b = heard(r.cadence, r.speed, ahead, r.lateral - group.lateral);
    if (i === group.riders.length - 1) b.gain *= clamp((ahead + 2.5) / 1.5, 0, 1);      // the guest hunts you: silent until his wheel is by yours
    bikes.push(b);
  });
  send(bikes, level);
}
export const soundState = () => ({ on, state: audio?.state ?? 'closed', node });
