// Reads the scenery and riders exported from the Mac app (tools/export) into three.js.
import * as THREE from '../lib/three.module.js';

export const tick = () => new Promise(r => setTimeout(r));

/** The big files are kept zipped. */
const unpack = async u => new Response((await fetch(u)).body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();

// ───── Shaders: the Mac app's surface details, and SceneKit's fog curve ─────

THREE.ShaderChunk.fog_pars_fragment = `#ifdef USE_FOG
uniform vec3 fogColor; varying float vFogDepth; uniform float fogNear; uniform float fogFar;
#endif`;
THREE.ShaderChunk.fog_fragment = `#ifdef USE_FOG
gl_FragColor.rgb = mix(gl_FragColor.rgb, fogColor, pow(clamp((vFogDepth - fogNear) / (fogFar - fogNear), 0.0, 1.0), 1.27));
#endif`;
// Colours are stored as square roots, up to 2 (brighter than white).
THREE.ShaderChunk.color_vertex = THREE.ShaderChunk.color_vertex.replace('vColor *= color;', 'vColor.rgb *= color.rgb * color.rgb * 2.0;');

// SceneKit's matte surfaces hardly shine, and it lights both sides of a leaf the same way.
THREE.ShaderChunk.lights_fragment_end += `
#ifdef STANDARD
{ float matte = mix(1.0, 0.3, smoothstep(0.55, 0.85, roughnessFactor)); reflectedLight.directSpecular *= matte; reflectedLight.indirectSpecular *= matte; }
#endif`;
THREE.ShaderChunk.normal_fragment_begin = THREE.ShaderChunk.normal_fragment_begin.replace('gl_FrontFacing ? 1.0 : - 1.0', '1.0');

const MOD = {
  triplanar: ['uniform sampler2D tA; uniform float sA;', `
    vec3 wp = vWp * sA, wn = vWn * vWn; wn /= max(wn.x + wn.y + wn.z, 0.001);
    diffuseColor.rgb *= texture2D(tA, wp.zy).rgb * wn.x + texture2D(tA, wp.xz).rgb * wn.y + texture2D(tA, wp.xy).rgb * wn.z;`],
  tiling: ['uniform sampler2D tA; uniform float sA; uniform float sB; uniform vec3 dryC;', `
    vec2 tc = vMapUv * sA; vec4 ma = texture2D(tA, tc), mb = texture2D(tA, tc * 0.17 + vec2(0.37, 0.61));
    float mk = (ma.g - 0.5) * 0.5 + (mb.r - 0.5) * 0.9, dry = smoothstep(0.52, 0.72, ma.b * 0.5 + mb.g * 0.5);
    diffuseColor.rgb *= (1.0 + mk * sB) * mix(vec3(1.0), dryC, dry * 0.45 * sB);`],
  photo: ['uniform sampler2D tA; uniform sampler2D tB;', `
    vec3 c = diffuseColor.rgb; float hi = max(c.r, max(c.g, c.b)), lo = min(c.r, min(c.g, c.b));
    float green = smoothstep(0.22, 0.42, (hi - lo) / max(hi, 0.01)), lum = dot(c, vec3(0.3, 0.6, 0.1));
    float even = 0.15 * pow(max(lum, 0.004) / 0.15, 0.55);
    c = mix(c, mix(c * (even / max(lum, 0.004)), even * vec3(0.88, 1.2, 0.42), 0.6), green);
    float mean = textureLod(tA, vWp.xz, 9.0).g; vec3 g1 = texture2D(tA, vWp.xz / 2.3).rgb / mean;
    float g2 = texture2D(tA, vec2(vWp.z, -vWp.x) / 13.0).g / mean;
    vec3 s1 = texture2D(tB, vWp.xz / 3.0).rgb / textureLod(tB, vWp.xz, 9.0).rgb;
    diffuseColor.rgb = c * mix(s1, g1 * mix(1.0, g2, 0.45), green);`],
};
/** Riders between you and the camera dissolve instead of filling the screen. */
export const FADE = ['uniform float fade;', `
    if (fade < 0.999) { vec2 fp = mod(floor(gl_FragCoord.xy), 4.0); float fb = mod(fp.x * 5.0 + fp.y * 7.0 + floor(fp.y * 0.5) * 2.0, 16.0);
      if ((fb + 0.5) / 16.0 > fade) discard; }`];

export class Loader {
  constructor(base, renderer) { this.base = base; this.aniso = Math.min(renderer.capabilities.getMaxAnisotropy(), 8); this.tex = new Map(); }

  async open(name, onProgress = () => {}) {
    const [j, res] = await Promise.all([fetch(`${this.base}/${name}.json`).then(r => r.json()), unpack(`${this.base}/${name}.bin.gz`)]);
    onProgress(0.05);
    this.bin = res; if (this.keepBin) this.bin2 = res; this.u8 = new Uint8Array(this.bin);
    onProgress(0.25);
    this.json = j; this.geoms = [];
    let t = performance.now();
    for (let i = 0; i < j.geos.length; i++) {
      this.geoms.push(this.geometry(j.geos[i]));
      if (performance.now() - t > 30) { onProgress(0.25 + 0.4 * i / j.geos.length); await tick(); t = performance.now(); }
    }
    // Pictures: decode them all side by side.
    const names = new Map();
    for (const m of j.mats) for (const k of ['map', 'normal', 'macro', 'detail', 'grass', 'stone']) if (m[k]) names.set(this.key(m, k), [m, k]);
    let done = 0;
    await Promise.all([...names.values()].map(async ([m, k]) => { await this.texture(m, k); onProgress(0.65 + 0.3 * ++done / names.size); }));
    this.mats = j.mats.map(m => this.material(m));
    this.bin = this.u8 = null;
    onProgress(1);
    return j;
  }

  planes16(off, count, n) {
    const u = this.u8, out = [];
    for (let p = 0; p < count; p++, off += 2 * n) {
      const a = new Uint16Array(n); let s = 0;
      for (let i = 0; i < n; i++) { const z = u[off + i] | u[off + n + i] << 8; s = s + ((z >> 1) ^ -(z & 1)) & 0xFFFF; a[i] = s; }
      out.push(a);
    }
    return out;
  }
  /** Three byte planes → four interleaved bytes (graphics cards want multiples of four). */
  bytes4(off, n, w) {
    const u = this.u8, out = new Uint8Array(4 * n);
    for (let p = 0; p < 3; p++, off += n) { let s = 0; for (let i = 0; i < n; i++) { s = s + u[off + i] & 255; out[4 * i + p] = s; } }
    if (w) for (let i = 0; i < n; i++) out[4 * i + 3] = w;
    return out;
  }
  geometry(g) {
    const n = g.n, geo = new THREE.BufferGeometry(), free = function () { this.array = null; };
    const add = (name, arr, size, norm = false) => { const a = new THREE.BufferAttribute(arr, size, norm); a.onUpload(free); geo.setAttribute(name, a); };
    if (g.q != null) {
      const [x, y, z] = this.planes16(g.q, 3, n), k = g.size / 65535, p = new Float32Array(3 * n), lo = g.lo;
      for (let i = 0; i < n; i++) { p[3 * i] = lo[0] + x[i] * k; p[3 * i + 1] = lo[1] + y[i] * k; p[3 * i + 2] = lo[2] + z[i] * k; }
      add('position', p, 3);
    } else add('position', new Float32Array(this.bin.slice(g.p, g.p + 12 * n)), 3);
    if (g.nrm != null) add('normal', new Int8Array(this.bytes4(g.nrm, n, 0).buffer), 4, true);
    if (g.col != null) { add('color', this.bytes4(g.col, n, 255), 4, true); geo.userData.color = true; }
    if (g.uv != null) add('uv', new Float32Array(this.bin.slice(g.uv, g.uv + 8 * n)), 2);
    if (g.w != null) { add('skinWeight', new Float32Array(this.bin.slice(g.w, g.w + 16 * n)), 4); add('skinIndex', new Uint16Array(this.bin.slice(g.b, g.b + 8 * n)), 4); }
    let idx;
    if (g.i2 != null) [idx] = this.planes16(g.i2, 1, g.ni);
    else { const [a, b] = this.planes16(g.i4, 2, g.ni); idx = new Uint32Array(g.ni); for (let i = 0; i < g.ni; i++) idx[i] = a[i] | b[i] << 16; }
    const ia = new THREE.BufferAttribute(idx, 1); geo.setIndex(ia);
    for (const [s, c, m] of g.groups ?? []) geo.addGroup(s, c, m);
    const c = g.lo.map((l, i) => (l + g.hi[i]) / 2);
    geo.boundingSphere = new THREE.Sphere(new THREE.Vector3(...c), Math.hypot(...g.hi.map((h, i) => (h - g.lo[i]) / 2)));
    geo.boundingBox = new THREE.Box3(new THREE.Vector3(...g.lo), new THREE.Vector3(...g.hi));
    return geo;
  }

  key(m, k) { return [m[k], k === 'map' ? m.clamp : 0, k === 'map' && m.uv, m.nearest, k === 'normal'].join(); }
  async texture(m, k) {
    const key = this.key(m, k);
    if (this.tex.has(key)) return this.tex.get(key);
    const blob = await fetch(`${this.base}/tex/${m[k]}`).then(r => r.blob());
    const t = new THREE.Texture(await createImageBitmap(blob, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' }));
    t.flipY = false; t.anisotropy = this.aniso; t.needsUpdate = true;
    t.colorSpace = k === 'normal' ? THREE.NoColorSpace : THREE.SRGBColorSpace;
    const c = k === 'map' ? m.clamp : 0;
    t.wrapS = c === 1 || c === 2 ? THREE.ClampToEdgeWrapping : THREE.RepeatWrapping;
    t.wrapT = c === 2 || c === 3 ? THREE.ClampToEdgeWrapping : THREE.RepeatWrapping;
    if (k === 'map' && m.uv) t.repeat.set(...m.uv);
    if (m.nearest) t.magFilter = THREE.NearestFilter;
    this.tex.set(key, t);
    return t;
  }

  material(m) {
    const get = k => m[k] ? this.tex.get(this.key(m, k)) : null;
    const base = { map: get('map'), side: m.back ? THREE.BackSide : m.double ? THREE.DoubleSide : THREE.FrontSide };
    if (m.color) base.color = new THREE.Color().setRGB(m.color[0], m.color[1], m.color[2], THREE.SRGBColorSpace);
    if (m.tint) base.color = new THREE.Color().setRGB(m.tint[0], m.tint[1], m.tint[2], THREE.SRGBColorSpace);
    if (m.blend || (m.color && m.color[3] < 1)) { base.transparent = true; base.depthWrite = false; if (m.color) base.opacity = m.color[3]; }
    if (m.cutout) base.alphaTest = m.cutout;
    if (m.noDepth) base.depthWrite = false;
    let mat;
    if (m.flat) mat = new THREE.MeshBasicMaterial(base);
    else {
      const e = m.emissive;
      Object.assign(base, { normalMap: get('normal'), roughness: m.rough ?? 0.6, metalness: m.metal ?? 0 });
      if (e) base.emissive = new THREE.Color().setRGB(e[0], e[1], e[2], THREE.SRGBColorSpace);
      mat = m.coat ? new THREE.MeshPhysicalMaterial({ ...base, clearcoat: m.coat, clearcoatRoughness: m.coatRough ?? 0.1 }) : new THREE.MeshStandardMaterial(base);
      if (base.normalMap) mat.normalScale.set(1, -1);
    }
    mat.userData = { mod: m.mod, a: get(m.mod === 'tiling' ? 'macro' : m.mod === 'triplanar' ? 'detail' : 'grass'), b: get('stone'),
      sA: m.macroScale ?? m.detailScale ?? 1, sB: m.macroStrength ?? 1, dry: new THREE.Vector3(...(m.macroDry ?? [1, 1, 1])) };
    this.patch(mat);
    return mat;
  }
  patch(mat, fade = null) {
    const d = mat.userData, mod = MOD[d.mod], outline = d.mod === 'outline';
    if (!mod && !outline && !fade) return;
    mat.onBeforeCompile = s => {
      if (outline) s.vertexShader = s.vertexShader.replace('#include <begin_vertex>', '#include <begin_vertex>\ntransformed += normal.xyz * 0.022;');
      let pars = '', code = '';
      if (mod) {
        Object.assign(s.uniforms, { tA: { value: d.a }, tB: { value: d.b }, sA: { value: d.sA }, sB: { value: d.sB }, dryC: { value: d.dry } });
        s.vertexShader = 'varying vec3 vWp; varying vec3 vWn;\n' + s.vertexShader.replace('#include <project_vertex>',
          '#include <project_vertex>\nvWp = (modelMatrix * vec4(transformed, 1.0)).xyz; vWn = normalize(mat3(modelMatrix) * normal.xyz);');
        pars += 'varying vec3 vWp; varying vec3 vWn;\n' + mod[0]; code += mod[1];
      }
      if (fade) { s.uniforms.fade = fade; pars += FADE[0]; code = FADE[1] + code; }
      s.fragmentShader = pars + '\n' + s.fragmentShader.replace('#include <map_fragment>', `#include <map_fragment>\n{${code}}`);
    };
    mat.customProgramCacheKey = () => `${d.mod}|${!!fade}`;
  }

  /** Materials for a mesh: SceneKit picks one per part of the shape; some need vertex colours switched on. */
  pick(geo, ids, variant = m => m) {
    const one = i => {
      const m = this.mats[i]; if (!geo.userData.color) return variant(m);
      if (!m.userData.coloured) { m.userData.coloured = m.clone(); m.userData.coloured.vertexColors = true; m.userData.coloured.userData = { ...m.userData, coloured: null }; this.patch(m.userData.coloured); }
      return variant(m.userData.coloured);
    };
    const list = (ids ?? [0]).map(one);
    if (!geo.groups.length) return list[0];
    const top = Math.max(...geo.groups.map(g => g.materialIndex));
    return Array.from({ length: top + 1 }, (_, i) => list[i % list.length]);
  }
}

export const matrix = a => new THREE.Matrix4().fromArray(a);
export const local = n => { const m = n.m ? matrix(n.m) : new THREE.Matrix4(); return n.pivot ? m.multiply(matrix(n.pivot)) : m; };
