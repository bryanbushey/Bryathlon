// The tune on the launcher and the home screen: fades out for a ride or when you switch to another window, then comes back.
import { native, settings, onChange } from './state.js';
import { ride } from './ride.js';

export const MUSIC_MEDIUM = 0.5;
let audio = null, gain = null, opening = false, level = 0, pausing = 0;
async function open() {
  if (opening) return; opening = true;
  try {
    // The tune's own sample rate: converting it would put a tiny click where it loops.
    const a = new AudioContext({ sampleRate: 44100, latencyHint: 'playback' }), tune = await a.decodeAudioData(await fetch('audio/menu.wav').then(r => r.arrayBuffer()));
    gain = a.createGain(); gain.gain.value = 0; gain.connect(a.destination); const s = a.createBufferSource(); s.buffer = tune; s.loop = true; s.connect(gain); s.start(); audio = a; const want = level; level = 0; fade(want); if (!want) a.suspend();
  } catch (e) { native.log('sound', `music: ${e?.stack ?? e}`); }      // no music beats no app
}
function fade(to) {
  if (to === level) return; level = to; if (!audio) { if (to > 0) open(); return; }
  clearTimeout(pausing); if (to > 0) audio.resume(); else pausing = setTimeout(() => audio.suspend(), 1300);
  const t = audio.currentTime, g = gain.gain; g.cancelAndHoldAtTime(t); g.setValueAtTime(g.value, t); g.linearRampToValueAtTime(to, t + (to > 0 ? 0.8 : 1.2));
}
export function refreshMusic() { fade(!ride.inRide && document.hasFocus() && !document.hidden ? settings.musicLevel : 0); }
export function startMusic() {
  onChange(refreshMusic); for (const n of ['focus', 'blur']) addEventListener(n, () => setTimeout(refreshMusic, 300)); document.addEventListener('visibilitychange', () => setTimeout(refreshMusic, 300)); refreshMusic();
}
export const musicState = () => ({ state: audio?.state ?? 'closed', gain, level, audio });
