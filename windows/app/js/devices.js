// Bluetooth: finds, remembers and reconnects the trainer, heart rate strap, power meter and Zwift Click.
// Ports of TrainerConnection, HeartRateMonitor, PowerMeterConnection and ClickConnection.
import { native, settings, changed, now, clamp } from './state.js';
import { CLICK, RIDE_ON, Command, ControlQueue, CrankCadence, RollingAverage, describeStatus, hex, parseClick, parseCyclingPower, parseFeatures, parseHeartRate, parseIndoorBike, parsePowerRange, parseResponse } from './core.js';
import { ClickCrypto } from './clickcrypto.js';

const id16 = n => `0000${n.toString(16).padStart(4, '0')}-0000-1000-8000-00805f9b34fb`;
const FTMS = id16(0x1826), HR = id16(0x180D), CPS = id16(0x1818), BATTERY = id16(0x180F), LEVEL = id16(0x2A19);
const FILTERS = {
  // The Zwift Hub doesn't always put its service in the list, so look for its name too.
  trainer: [{ services: [FTMS] }, { namePrefix: 'Zwift Hub' }], hr: [{ services: [HR] }], power: [{ services: [CPS] }],
  click: [{ services: [CLICK.service] }, { namePrefix: 'Zwift Click' }, { manufacturerData: [{ companyIdentifier: 0x094A }] }],
};
const SERVICES = [FTMS, HR, CPS, BATTERY, CLICK.service];
const sleep = ms => new Promise(r => setTimeout(r, ms));
const within = (p, ms) => Promise.race([p, sleep(ms).then(() => { throw new Error('no answer'); })]);
const bytes = v => new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
const reason = e => String(e?.message ?? e).replace(/^.*?Error:\s*/, '');

/** One device you can pair: its link, what a search found, and the reconnecting. */
class Device {
  constructor(kind, fallback) { this.kind = kind; this.fallback = fallback; this.state = 'idle'; this.name = ''; this.found = []; this.device = null; this.wants = !!this.saved; this.fails = 0; this.round = 0; this.queue = Promise.resolve(); this.battery = null; }
  get saved() { return settings.devices[this.kind] ?? null; }
  save(v) { const d = { ...settings.devices }; if (v) d[this.kind] = v; else delete d[this.kind]; settings.devices = d; }
  get connected() { return this.state === 'connected'; }
  get label() {
    if (scanner.off) return scanner.off;
    return this.connected ? `Connected: ${this.name}` : this.state === 'connecting' ? `Connecting to ${this.name || this.saved?.name || this.fallback}…` : this.searching ? 'Searching…' : 'Not connected';
  }
  get searching() { return !this.connected && this.state !== 'connecting' && (scanner.kind === this.kind || (scanner.kind === 'known' && this.wants)); }
  /** Bluetooth handles one request at a time per device. */
  op(f) { const p = this.queue.then(() => within(f(), 8000)); this.queue = p.catch(() => {}); return p; }

  take(device) {
    this.device?.removeEventListener('gattserverdisconnected', this.onDrop);
    this.device = device; this.name = device.name || this.saved?.name || this.fallback; this.wants = true; this.fails = 0;
    this.onDrop = () => { if (this.connected) { this.round++; this.dropped(); this.state = 'connecting'; changed(); if (this.wants) this.open(); else this.state = 'idle'; } };
    device.addEventListener('gattserverdisconnected', this.onDrop);
    return this.open();
  }
  async open() {
    const round = ++this.round, d = this.device;
    while (this.wants && round === this.round && d) {
      this.state = 'connecting'; changed();
      try {
        const server = await within(d.gatt.connect(), 20000); if (round !== this.round) return;
        this.queue = Promise.resolve(); await this.setup(server); if (round !== this.round) return;
        if (!server.connected) throw new Error('it dropped the connection');
        this.state = 'connected'; this.fails = 0; this.error = null; this.save({ id: this.address ?? this.saved?.id, name: this.name }); changed(); this.ready?.(); return;
      } catch (e) {
        if (round !== this.round) return;
        this.error = reason(e); native.log('bluetooth', `${this.kind}: ${this.error}`); this.dropped(); try { d.gatt.disconnect(); } catch {}
        if (++this.fails >= 3) { this.device = null; this.state = 'idle'; changed(); return; }       // asleep: the scanner waits for it to come back
        await sleep(1500 * this.fails);
      }
    }
  }
  disconnect() { this.wants = false; this.round++; if (scanner.want?.kind === this.kind) scanner.want = null; try { this.device?.gatt.disconnect(); } catch {} this.dropped(); this.state = 'idle'; changed(); }
  forget() { this.disconnect(); this.device = null; this.address = null; this.save(null); changed(); }
  async listen(service, uuid, f) {
    const c = await this.op(() => service.getCharacteristic(uuid));
    c.addEventListener('characteristicvaluechanged', e => { try { f(bytes(e.target.value)); } catch (x) { console.error(x); } });
    await this.op(() => c.startNotifications()); return c;
  }
  async readBattery(server) {
    try { const s = await this.op(() => server.getPrimaryService(BATTERY)), c = await this.op(() => s.getCharacteristic(LEVEL)); this.battery = bytes(await this.op(() => c.readValue()))[0]; changed(); } catch {}
  }
  dropped() {}
}

const COMMAND = c => ({ 0x00: 'Request Control', 0x01: 'Reset', 0x05: `target ${c.watts} W`, 0x07: 'Start', 0x08: 'Stop', 0x11: `grade ${(c.grade / 100).toFixed(1)}%` })[c.op];

class Trainer extends Device {
  constructor() {
    super('trainer', 'trainer'); this.average = new RollingAverage(3); this.commands = new ControlQueue(); this.token = 0; this.retries = 0; this.erg = false; this.sim = false; this.grade = 0;
    this.status = 'ERG off'; this.features = '—'; this.rangeText = '—'; this.servicesText = []; this.machine = '—'; this.rawHex = ''; this.simRefused = null; this.lastPacket = -99; this.writtenAt = this.replyS = 0; this.blank();
  }
  blank() { this.powerW = this.power3s = this.cadenceRpm = this.speedKmh = this.heartRate = null; }
  get target() { return settings.targetW; }
  get fresh() { return now() - this.lastPacket < 3; }

  async setup(server) {
    const s = await this.op(() => server.getPrimaryService(FTMS));
    this.servicesText = [];
    try { for (const x of await this.op(() => server.getPrimaryServices())) this.servicesText.push(x.uuid.replace(/^0000|-0000-1000.*$/g, '').toUpperCase()); } catch {}
    await this.listen(s, id16(0x2AD2), b => this.bikeData(b));
    try { this.features = this.describe(parseFeatures(bytes(await this.op(async () => (await s.getCharacteristic(id16(0x2ACC))).readValue())))); } catch {}
    try { this.range = parsePowerRange(bytes(await this.op(async () => (await s.getCharacteristic(id16(0x2AD8))).readValue()))); if (this.range) this.rangeText = `${this.range.min}–${this.range.max} W, step ${this.range.step}`; } catch {}
    try { await this.listen(s, id16(0x2ADA), b => { this.machine = describeStatus(b); if (b[0] === 0xFF && (this.erg || this.sim)) this.status = 'Another app took control. Turn ERG off and on to take it back.'; changed(); }); } catch {}
    try { this.point = await this.listen(s, id16(0x2AD9), b => this.answer(b)); } catch (e) { this.point = null; this.status = `Could not open the trainer’s control point: ${reason(e)}`; }
  }
  ready() { if (this.point && (this.erg || this.sim)) this.takeControl(); }
  describe(f) { return f ? [f.power && 'power', f.cadence && 'cadence', f.erg && 'ERG', f.sim && 'simulation'].filter(Boolean).join(', ') || 'none listed' : '—'; }
  dropped() {
    this.blank(); this.average.reset(); this.point = null; this.commands.reset(); this.token++;
    if (this.erg || this.sim) this.status = `${this.sim ? 'Hills' : 'ERG'} on, waiting for the trainer…`;
  }
  bikeData(b) {
    this.rawHex = hex(b); this.lastPacket = now(); const d = parseIndoorBike(b); if (!d) return;
    if (d.powerW != null) { this.powerW = d.powerW; this.power3s = Math.round(this.average.add(d.powerW, now())); }
    if (d.cadenceRpm != null) this.cadenceRpm = d.cadenceRpm; if (d.speedKmh != null) this.speedKmh = d.speedKmh;
    this.heartRate = d.heartRateBpm > 0 ? d.heartRateBpm : null;
  }

  setERG(on) { this.erg = on; this.retries = 0; if (on) { this.sim = false; this.takeControl(); } else { this.status = 'ERG off'; this.send(Command.stop()); } changed(); }
  /** Make the trainer feel this grade (0.01 % steps). Changes under 0.1 % aren't sent unless `resend`. */
  simulate(g, resend = false) {
    if (this.erg) return;
    if (!this.sim) { this.sim = true; this.grade = g; this.retries = 0; this.takeControl(); return; }
    if (!resend && Math.abs(g - this.grade) < 10) return;
    this.grade = g; this.send(Command.simulate(g));
  }
  stopSimulation() { if (!this.sim) return; this.sim = false; this.grade = 0; this.send(Command.simulate(0)); this.send(Command.stop()); this.status = 'ERG off'; changed(); }
  setTarget(w) { settings.targetW = clamp(Math.round(w), Math.max(this.range?.min ?? 0, 0), this.range?.max ?? 1500); if (this.erg) this.send(Command.power(settings.targetW)); }
  /** Request Control, Start, then the target; each waits for the trainer's reply. */
  takeControl() {
    if (!this.point) { this.status = `${this.sim ? 'Hills' : 'ERG'} on, waiting for the trainer…`; return; }
    this.status = 'Taking control of the trainer…'; this.send(Command.request()); this.send(Command.start()); this.send(this.sim ? Command.simulate(this.grade) : Command.power(this.target));
  }
  send(c) { if (!this.point) return; const n = this.commands.enqueue(c); if (n) this.write(n); }
  next() { const n = this.commands.complete(); if (n) this.write(n); }
  write(c) {
    const token = ++this.token, p = this.point; if (!p) { this.commands.reset(); return; } this.writtenAt = now();
    this.op(() => p.writeValueWithResponse(new Uint8Array(c.bytes))).catch(e => { if (this.token !== token) return; this.status = `Write failed: ${reason(e)}`; this.token++; this.next(); changed(); });
    // If the trainer never answers, don't let the queue stall.
    setTimeout(() => { if (this.token !== token || !this.commands.inFlight) return; this.status = `Trainer did not answer ${COMMAND(c)}`; this.next(); changed(); }, 2000);
  }
  answer(b) {
    const r = parseResponse(b); if (!r) return; const sent = this.commands.inFlight; this.replyS = now() - this.writtenAt;
    if (r.result === 1) {
      this.retries = 0;
      if (sent?.op === 0x05) this.status = `ERG holding ${sent.watts} W`;
      else if (sent?.op === 0x11) { this.simRefused = null; if (this.sim) this.status = `Hills on: ${(sent.grade / 100).toFixed(1)}% grade`; }
      else if (sent?.op === 0x08 && !this.sim) this.status = 'ERG off';
    } else if (r.result === 5 && r.op !== 0 && this.retries < 3 && (this.erg || this.sim)) {
      this.retries++; this.commands.reset(); this.token++; this.takeControl(); return;      // it forgot we had control: ask again and resend
    } else {
      const why = { 2: 'not supported', 3: 'invalid value', 4: 'failed', 5: 'control not permitted' }[r.result] ?? 'code 0x' + hex([r.result]);
      if (sent?.op === 0x11) this.simRefused = why; this.status = `Trainer refused ${sent ? COMMAND(sent) : 'command'}: ${why}`;
    }
    this.next(); changed();
  }
}

class HeartRate extends Device {
  constructor() { super('hr', 'heart rate strap'); this.bpm = null; this.last = -99; }
  /** Nothing once the strap has been quiet for 5 s (taken off, out of range). */
  get current() { return now() - this.last < 5 ? this.bpm : null; }
  async setup(server) {
    const s = await this.op(() => server.getPrimaryService(HR));
    await this.listen(s, id16(0x2A37), b => { const v = parseHeartRate(b); if (v > 0) { this.bpm = v; this.last = now(); } });
    await this.readBattery(server);
  }
  dropped() { this.bpm = null; }
}

class PowerMeter extends Device {
  constructor() { super('power', 'power meter'); this.last = -99; this.crank = new CrankCadence(); this.powerW = this.cadenceRpm = null; }
  get power() { return now() - this.last < 3 ? this.powerW : null; }
  get cadence() { return now() - this.last < 3 ? this.cadenceRpm : null; }
  async setup(server) {
    const s = await this.op(() => server.getPrimaryService(CPS));
    await this.listen(s, id16(0x2A63), b => { const d = parseCyclingPower(b); if (!d) return; this.powerW = d.powerW; this.last = now(); if (d.revs != null) this.cadenceRpm = this.crank.update(d.revs, d.time, now()); });
    await this.readBattery(server);
  }
  dropped() { this.powerW = this.cadenceRpm = null; this.crank = new CrankCadence(); }
}

class Click extends Device {
  constructor() { super('click', 'Click'); this.lines = []; this.onPress = null; this.lastPress = null; this.reset(); }
  reset() { this.helloDone = false; this.tries = 0; this.down = { plus: false, minus: false }; this.writer = null; }
  record(line) { this.lines.push(`${new Date().toLocaleTimeString()}  ${line}`); if (this.lines.length > 200) this.lines.shift(); native.log('click', line); changed(); }
  async setup(server) {
    this.reset(); this.crypto = await ClickCrypto.make(); this.record('Connected');
    const s = await this.op(() => server.getPrimaryService(CLICK.service));
    this.writer = await this.op(() => s.getCharacteristic(CLICK.write));
    await this.listen(s, CLICK.notify, b => this.handle(b, '0002')); await this.listen(s, CLICK.indicate, b => this.handle(b, '0004'));
    await this.readBattery(server);
  }
  ready() { this.hello(); }
  dropped() { if (this.writer) this.record('Disconnected'); this.reset(); }
  /** Plain hello twice, encrypted twice, then once more round; then it rests until the next connection. */
  hello() {
    const w = this.writer; if (!w || this.helloDone) return;
    const n = ++this.tries, locked = (n - 1) % 4 >= 2, quick = n % 2 === 1 && w.properties.writeWithoutResponse, data = new Uint8Array(locked ? this.crypto.hello : RIDE_ON);
    this.record(`→ 0003: RideOn, try ${n}${locked ? ', encrypted' : ''}${quick ? '' : ', confirmed write'}`);
    this.op(() => quick ? w.writeValueWithoutResponse(data) : w.writeValueWithResponse(data)).catch(e => this.record(`Write failed: ${reason(e)}`));
    setTimeout(() => { if (this.helloDone || this.tries !== n || this.writer !== w) return; if (n < 8) this.hello(); else this.record('No reply to RideOn after 8 tries'); }, 2000);
  }
  handle(raw, from) {
    const data = this.crypto.open([...raw]) ?? [...raw], m = parseClick(data); if (!m) return;
    if (m.type === 'rideOn') { this.helloDone = true; this.crypto.accept([...raw]).then(k => this.record(`← ${from}: RideOn ${hex(m.extra)}  (handshake OK${k ? ', got its key' : ''})`)); }
    else if (m.type === 'buttons') {
      this.helloDone = true;                      // it is talking, whatever it said to the hello
      this.record(`← ${from}: ${hex(data)}  plus ${m.plus ? 'down' : 'up'}, minus ${m.minus ? 'down' : 'up'}`);
      for (const b of ['plus', 'minus']) { if (m[b] && !this.down[b]) { this.lastPress = { button: b, at: now() }; this.onPress?.(b); } this.down[b] = m[b]; }
    } else if (m.type === 'battery') { this.battery = m.percent; this.record(`← ${from}: ${hex(data)}  battery ${m.percent}%`); }
    else if (m.type === 'unknown') this.record(`← ${from}: ${hex(data)}  (unknown type 0x${hex([m.id])})`);
    changed();
  }
}

/**
 * Windows shows one search at a time, so this takes turns: whatever you clicked Connect on, then (while the equipment
 * window is open) each kind that isn't connected, and otherwise just the devices it remembers.
 */
export const scanner = {
  off: 'Waiting for Bluetooth…', kind: null, want: null, pairing: false, riding: false, only: null, token: 0, until: 0, rest: 0, turn: 0, started: 0,

  async start() {
    if (this.running) return; this.running = true;
    const b = navigator.bluetooth, look = async () => { const ok = await b?.getAvailability?.().catch(() => false); const was = this.off; this.off = ok ? null : 'Bluetooth is off, or this PC has no Bluetooth LE.'; if (was !== this.off) changed(); };
    if (b) b.addEventListener?.('availabilitychanged', look);
    await look(); setInterval(look, 10000);
    native.onDevices(list => this.seen(list));
    window.btRequest = async ({ kind, token }) => {
      const filters = kind === 'known' ? Object.values(FILTERS).flat() : FILTERS[kind];
      try { const d = await b.requestDevice({ filters, optionalServices: SERVICES }); if (token === this.token) this.chosen(d); else d.gatt?.disconnect(); }
      catch (e) { if (token === this.token) { this.kind = null; if (e.name !== 'NotFoundError') { native.log('bluetooth', `search: ${reason(e)}`); this.rest = now() + 5; } changed(); } }
    };
    setInterval(() => this.tick(), 500); this.tick();
  },
  missing() { return ALL.filter(d => d.state === 'idle' && !d.device); },
  tick() {
    if (this.off) return;
    const t = now();
    if (this.want && t > this.want.until) { const d = BY[this.want.kind]; if (d.state === 'connecting' && !d.device) { d.state = 'idle'; d.error = 'It didn’t answer. Wake it up and try again.'; } this.want = null; changed(); }
    if (this.want) { if (this.kind !== this.want.kind) this.begin(this.want.kind, 40); return; }
    if (this.kind && t < this.until) return;
    if (this.kind) this.cancel();
    if (t < this.rest) return;
    if (this.pairing) {
      const list = this.missing(); if (!list.length) return;
      const next = list.find(d => d.kind === this.only) ?? list[this.turn++ % list.length]; this.begin(next.kind, this.only ? 15 : 6); this.only = null;
    } else if (this.missing().some(d => d.saved && d.wants)) { this.begin('known', 20); this.rest = t + (this.riding ? 40 : 23); }
  },
  begin(kind, seconds) { this.kind = kind; this.until = now() + seconds; this.started = now(); this.picked = null; native.requestDevice({ kind, token: ++this.token }); changed(); },
  cancel() { this.token++; this.kind = null; native.chooseDevice(''); changed(); },
  search(kind) { BY[kind].found = []; this.only = kind; this.rest = 0; if (this.kind) this.cancel(); this.tick(); },
  connect(kind, id, name) { const d = BY[kind]; d.round++; d.device = null; d.name = name; d.state = 'connecting'; d.wants = true; d.error = null; this.want = { kind, id, name, until: now() + 30 }; if (this.kind && this.kind !== kind) this.cancel(); else if (this.last) this.seen(this.last); this.tick(); changed(); },
  /** The search's list so far: [{id, name}]. */
  seen(list) {
    this.last = list; if (!this.kind || this.picked) return;
    const usable = this.kind === 'click' ? list.filter(x => !x.name || /click/i.test(x.name)) : list;
    if (this.kind !== 'known') { BY[this.kind].found = usable.map(x => ({ id: x.id, name: x.name || 'Unnamed device' })); changed(); }
    const pick = (d, x) => { this.picked = { d, id: x.id }; d.address = x.id; d.state = 'connecting'; d.name = x.name || d.name; native.chooseDevice(x.id); changed(); };
    if (this.want) { const x = list.find(x => x.id === this.want.id); if (x) pick(BY[this.want.kind], x); return; }
    for (const d of this.kind === 'known' ? ALL : [BY[this.kind]]) {
      if (!d.saved || !d.wants || d.state !== 'idle' || d.device) continue;
      // By address; or by its exact name if the address has changed.
      const x = list.find(x => x.id === d.saved.id) ?? (now() - this.started > 4 && d.saved.name ? list.filter(x => x.name === d.saved.name).at(0) : null);
      if (x) { pick(d, x); return; }
    }
  },
  chosen(device) { const p = this.picked; this.token++; this.kind = null; this.picked = null; this.want = null; this.last = null; if (p) p.d.take(device); changed(); },
};

export const trainer = new Trainer(), hr = new HeartRate(), powerMeter = new PowerMeter(), click = new Click();
export const ALL = [trainer, hr, click, powerMeter], BY = { trainer, hr, click, power: powerMeter };
