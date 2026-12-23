// The audio thread's end of the bike sounds.
import { BikeSynth } from './bikesynth.js';
registerProcessor('bikes', class extends AudioWorkletProcessor {
  constructor(o) { super(); this.synth = new BikeSynth(sampleRate, o.processorOptions.bikes); this.port.onmessage = e => this.synth.set(e.data.bikes, e.data.volume); }
  process(_, outputs) { const [l, r] = outputs[0]; if (l && r) this.synth.render(l, r); return true; }
});
