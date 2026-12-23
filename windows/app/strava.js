// Strava: sign-in through the browser, keys and tokens locked with your Windows account, and .FIT uploads.
// Everyone uses their own free API app (strava.com/settings/api); no keys come with Bryathlon.
const http = require('node:http'), fs = require('node:fs'), path = require('node:path'), crypto = require('node:crypto');
const API = 'https://www.strava.com', SCOPE = 'read,activity:write';
const EXPIRED = 'Your Strava sign-in no longer works. Connect again, then upload the ride.', KEYS = 'Strava didn’t accept the Client ID or Client Secret. Check them, then connect again.';
const wait = ms => new Promise(r => setTimeout(r, ms));
class Unauthorized extends Error {}
class SignedOut extends Error {}

/** Strava's error body: the message alone says little, so the details go with it. */
function problem(j) {
  const list = Array.isArray(j?.errors) ? j.errors : [];
  if (list.some(e => e.resource === 'RefreshToken' || e.field === 'refresh_token')) return new SignedOut(EXPIRED);
  const more = list.map(e => [e.resource, e.field, e.code].filter(Boolean).join(' ')).filter(Boolean).join('; ');
  return new Error(`Strava said: ${j?.message ?? 'Unexpected response'}${more ? ` (${more})` : ''}`);
}

class Strava {
  constructor(o) {
    Object.assign(this, o); this.pause = o.pause ?? 2000;
    let d = {}; try { d = JSON.parse(fs.readFileSync(this.file, 'utf8')); } catch {}
    this.saved = { clientID: d.clientID ?? '', auto: d.auto ?? true, secret: d.secret ?? null, tokens: d.tokens ?? null, name: d.name ?? null };
    this.link = this.saved.tokens ? 'connected' : 'off'; this.message = null; this.up = { state: 'idle' }; this.file_ = null;
  }
  get state() { const s = this.saved; return { clientID: s.clientID, auto: s.auto, hasSecret: !!s.secret, name: s.name, link: this.link, message: this.message, upload: this.up, file: this.file_ }; }
  tell() { this.changed(this.state); }
  save(v) { Object.assign(this.saved, v); this.write(this.file, JSON.stringify(this.saved)); this.tell(); }
  get tokens() { if (!this.saved.tokens) return null; this.open_ ??= JSON.parse(this.unlock(this.saved.tokens)); return this.open_; }
  keep(t) { this.open_ = t; this.save({ tokens: this.lock(JSON.stringify(t)) }); }

  setAuto(on) { this.save({ auto: !!on }); }
  setKeys(id, secret) {
    try { const v = { clientID: String(id ?? '').trim() }; if (secret?.trim()) v.secret = this.lock(secret.trim()); this.message = null; this.save(v); } catch (e) { this.message = e.message; this.tell(); }
  }
  openSettings() { this.openExternal(`${API}/settings/api`); }
  openActivity() { if (this.up.state === 'done') this.openExternal(`${API}/activities/${this.up.id}`); }

  // ───── Sign in ─────
  connect() {
    if (!this.saved.clientID || !this.saved.secret) { this.message = 'Enter the Client ID and Client Secret first.'; this.tell(); return; }
    this.cancel(); this.message = null; this.expected = crypto.randomUUID();
    const server = this.server = http.createServer((q, r) => {
      const u = new URL(q.url, 'http://127.0.0.1'); if (u.pathname !== '/exchange' || q.method !== 'GET') { r.writeHead(404); r.end(); return; }
      const p = Object.fromEntries(u.searchParams), ok = !!p.code && p.state === this.expected;
      r.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', Connection: 'close' });
      r.end(`<!doctype html><meta charset="utf-8"><title>Bryathlon</title><body style="background:#4390C7;color:#fff;font:600 20px 'Segoe UI',sans-serif;display:flex;align-items:center;justify-content:center;height:90vh;text-align:center"><div><div style="font:48px Impact,sans-serif;letter-spacing:.15em">BRYATHLON</div><p>${ok ? 'Bryathlon is connected to Strava. You can close this tab and go back to the app.' : 'Strava sign-in did not finish. Go back to Bryathlon and try again.'}</p></div>`);
      this.finished = this.answer(p);
    });
    server.on('error', () => { this.link = 'off'; this.message = 'Could not start the sign-in listener on this PC.'; this.tell(); });
    server.listen(0, '127.0.0.1', () => {       // nothing outside this PC can reach it
      this.redirect = `http://127.0.0.1:${server.address().port}/exchange`;
      this.openExternal(`${API}/oauth/authorize?${new URLSearchParams({ client_id: this.saved.clientID, redirect_uri: this.redirect, response_type: 'code', approval_prompt: 'auto', scope: SCOPE, state: this.expected })}`);
    });
    this.link = 'waiting'; this.tell();
  }
  cancel() { this.server?.close(); this.server = null; if (this.link === 'waiting') { this.link = this.saved.tokens ? 'connected' : 'off'; this.tell(); } }
  async answer(p) {
    this.server?.close(); this.server = null;
    const fail = m => { this.link = 'off'; this.message = m; this.tell(); };
    if (p.state !== this.expected) return fail('Sign-in was not from this app; try again.');
    if (p.error) return fail(p.error === 'access_denied' ? 'You cancelled on Strava.' : `Strava said: ${p.error}`);
    if (!p.code) return fail('Strava did not send a sign-in code.');
    if (p.scope && !p.scope.includes('activity:write')) return fail('Tick “Upload your activities” on the Strava page so rides can be uploaded.');
    try {
      const j = await this.token({ grant_type: 'authorization_code', code: p.code }), n = [j.athlete?.firstname, j.athlete?.lastname].filter(Boolean).join(' ');
      this.link = 'connected'; this.message = null; this.saved.name = n || null; this.keep(this.parts(j)); this.focus();
    } catch (e) { fail(`Sign-in failed: ${e instanceof Unauthorized ? KEYS : e.message}`); }
  }
  parts(j) { if (!j.access_token || !j.refresh_token || !j.expires_at) throw j.message ? problem(j) : new Error('Strava sent an unexpected response.'); return { access: j.access_token, refresh: j.refresh_token, expires: j.expires_at }; }
  token(form) { return this.send('/oauth/token', { method: 'POST', body: new URLSearchParams({ client_id: this.saved.clientID, client_secret: this.unlock(this.saved.secret), ...form }).toString(), headers: { 'Content-Type': 'application/x-www-form-urlencoded' } }); }
  disconnect() {
    let t = null; try { t = this.tokens; } catch {}
    if (t) this.fetch(`${API}/oauth/deauthorize`, { method: 'POST', body: `access_token=${encodeURIComponent(t.access)}`, headers: { 'Content-Type': 'application/x-www-form-urlencoded' } }).catch(() => {});
    this.open_ = null; this.link = 'off'; this.up = { state: 'idle' }; this.file_ = null; this.save({ tokens: null, name: null });
  }
  forgetApp() { this.disconnect(); this.save({ secret: null, clientID: '' }); }
  signedOut(why) { this.open_ = null; this.link = 'off'; this.message = why; this.save({ tokens: null }); }

  // ───── Upload ─────
  async send(where, o = {}) {
    const r = await this.fetch(API + where, o);
    if (r.status === 401) { const j = await r.json().catch(() => null), e = j && problem(j); throw e instanceof SignedOut ? e : new Unauthorized('Strava refused the sign-in.'); }
    if (r.status === 429) throw new Error('Strava rate limit hit; try again in 15 minutes.');
    let j; try { j = await r.json(); } catch { throw new Error('Strava sent an unexpected response.'); }
    if (j.message && Array.isArray(j.errors)) throw problem(j); return j;
  }
  async refresh() {
    const t = this.tokens; if (!t) throw new SignedOut('Not connected to Strava.');
    try { this.keep(this.parts(await this.token({ grant_type: 'refresh_token', refresh_token: t.refresh }))); }
    catch (e) { const why = e instanceof Unauthorized ? KEYS : e instanceof SignedOut ? e.message : null; if (why) { this.signedOut(why); throw new SignedOut(why); } throw e; }
  }
  /** With a working token: refreshed when it's about to run out, and once more if Strava says no. */
  async allowed(f) {
    if (!this.tokens || this.tokens.expires - Date.now() / 1000 < 300) await this.refresh();
    try { return await f(this.tokens.access); } catch (e) { if (!(e instanceof Unauthorized)) throw e; await this.refresh(); return f(this.tokens.access); }
  }
  async upload(file, name) {
    if (this.link !== 'connected' || this.up.state === 'busy') return;
    const say = up => { this.up = up; this.tell(); }; this.file_ = file; say({ state: 'busy', text: 'Uploading to Strava…' });
    const status = j => { if (!j.id) throw problem(j); return j; };
    try {
      const bytes = fs.readFileSync(file), fileName = path.basename(file);
      let s = await this.allowed(async token => {
        // No "trainer" field on purpose: Strava hides the map of a ride tagged as indoor.
        const f = new FormData(), fields = { data_type: 'fit', name: String(name), description: 'Recorded with Bryathlon', sport_type: 'VirtualRide', external_id: fileName };
        for (const [k, v] of Object.entries(fields)) f.append(k, v); f.append('file', new Blob([bytes], { type: 'application/octet-stream' }), fileName);
        const whole = new Response(f);           // turned into plain bytes, which every kind of fetch can send
        return status(await this.send('/api/v3/uploads', { method: 'POST', body: Buffer.from(await whole.arrayBuffer()), headers: { Authorization: `Bearer ${token}`, 'Content-Type': whole.headers.get('content-type') } }));
      });
      say({ state: 'busy', text: 'Strava is processing the ride…' });
      for (let i = 0; i < 45 && !s.activity_id && !s.error; i++) { await wait(this.pause); s = await this.allowed(async t => status(await this.send(`/api/v3/uploads/${s.id}`, { headers: { Authorization: `Bearer ${t}` } }))); }
      if (s.activity_id) say({ state: 'done', id: Number(s.activity_id) });
      else say({ state: 'failed', text: s.error ? String(s.error).replace(/<[^>]+>/g, '') : 'Strava is still processing; check your feed in a minute.' });
    } catch (e) { if (this.link !== 'connected') { this.file_ = null; say({ state: 'idle' }); } else say({ state: 'failed', text: e.message }); }
  }
}
module.exports = { Strava };
