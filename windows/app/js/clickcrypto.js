// Some Zwift Click firmware only talks after an encrypted hello: P-256 key swap, HKDF-SHA256, AES-256-CCM with a 4-byte tag.
import { RIDE_ON } from './core.js';

const S = new Uint8Array(256);
{ let p = 1, q = 1;                             // the AES S-box, worked out instead of typed in
  do { p = p ^ (p << 1 & 255) ^ (p & 128 ? 0x1B : 0); q ^= q << 1; q ^= q << 2; q ^= q << 4; q &= 255; if (q & 128) q ^= 9;
    const r = n => (q << n | q >> 8 - n) & 255; S[p] = q ^ r(1) ^ r(2) ^ r(3) ^ r(4) ^ 0x63; } while (p !== 1);
  S[0] = 0x63; }
const x2 = b => b << 1 & 255 ^ (b & 128 ? 0x1B : 0);
function expand(key) {
  const n = key.length / 4, w = [...key], total = 16 * (n + 7); let rc = 1;
  for (let i = key.length; i < total; i += 4) {
    let t = w.slice(i - 4, i);
    if (i % key.length === 0) { t = [S[t[1]] ^ rc, S[t[2]], S[t[3]], S[t[0]]]; rc = x2(rc); } else if (n > 6 && i % key.length === 16) t = t.map(b => S[b]);
    for (let k = 0; k < 4; k++) w.push(w[i - key.length + k] ^ t[k]);
  }
  return w;
}
function block(w, input) {
  const rounds = w.length / 16 - 1; let s = input.map((b, i) => b ^ w[i]);
  for (let r = 1; r <= rounds; r++) {
    const t = s.map((_, i) => S[s[(i + 4 * (i % 4)) % 16]]);
    s = r === rounds ? t : t.map((b, i) => { const c = i & ~3, k = i & 3, a = j => t[c + (k + j) % 4]; return x2(a(0)) ^ x2(a(1)) ^ a(1) ^ a(2) ^ a(3); });
    s = s.map((b, i) => b ^ w[16 * r + i]);
  }
  return s;
}
const be = (n, count) => Array.from({ length: count }, (_, i) => Math.floor(n / 2 ** (8 * (count - 1 - i))) & 255);
function ccm(w, nonce, data, plain, tagLength) {        // returns [xored data, tag]; `plain` is the clear text either way
  const l = 15 - nonce.length, ctr = i => block(w, [l - 1, ...nonce, ...be(i, l)]);
  const out = []; for (let i = 0; i < data.length; i += 16) { const s = ctr(i / 16 + 1); data.slice(i, i + 16).forEach((b, k) => out.push(b ^ s[k])); }
  const clear = plain ?? out, m = [(tagLength - 2) / 2 * 8 + l - 1, ...nonce, ...be(clear.length, l), ...clear]; while (m.length % 16) m.push(0);
  let x = new Array(16).fill(0); for (let i = 0; i < m.length; i += 16) x = block(w, x.map((b, k) => b ^ m[i + k]));
  const s0 = ctr(0); return [out, x.slice(0, tagLength).map((b, i) => b ^ s0[i])];
}
export const ccmSeal = (key, nonce, plain, tag = 4) => ccm(expand(key), [...nonce], [...plain], [...plain], tag).flat();
export function ccmOpen(key, nonce, sealed, tag = 4) {
  sealed = [...sealed]; if (sealed.length < tag) return null;
  const [out, t] = ccm(expand(key), [...nonce], sealed.slice(0, -tag), null, tag), want = sealed.slice(-tag);
  return t.every((b, i) => b === want[i]) ? out : null;
}

export class ClickCrypto {
  static async make() {
    const c = new ClickCrypto(); c.pair = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
    c.publicKey = [...new Uint8Array(await crypto.subtle.exportKey('raw', c.pair.publicKey))].slice(1); return c;      // 64 bytes: x then y
  }
  get hello() { return [...RIDE_ON, 1, 2, ...this.publicKey]; }
  /** The controller's answer: RideOn, two bytes, its 64-byte key. False if it holds no key. */
  async accept(reply, theirSide = false) {
    if (!RIDE_ON.every((b, i) => reply[i] === b) || reply.length < 72) return false;
    const raw = [...reply.slice(8, 72)];
    try {
      const theirs = await crypto.subtle.importKey('raw', new Uint8Array([4, ...raw]), { name: 'ECDH', namedCurve: 'P-256' }, false, []);
      const secret = await crypto.subtle.deriveBits({ name: 'ECDH', public: theirs }, this.pair.privateKey, 256), k = await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveBits']);
      const salt = new Uint8Array(theirSide ? [...this.publicKey, ...raw] : [...raw, ...this.publicKey]);
      const b = new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info: new Uint8Array() }, k, 288));
      this.key = [...b.slice(0, 32)]; this.iv = [...b.slice(32)]; return true;
    } catch { return false; }
  }
  open(m) { return !this.key || m.length <= 8 ? null : ccmOpen(this.key, [...this.iv, ...m.slice(0, 4)], m.slice(4)); }
  seal(plain, counter) { const c = [0, 8, 16, 24].map(s => counter >>> s & 255); return [...c, ...ccmSeal(this.key, [...this.iv, ...c], plain)]; }
}
