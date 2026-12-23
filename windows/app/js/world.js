// The 3D world: scenery, you, the group, and the chase camera. A port of World.swift and GroupRideWorld.swift.
import * as THREE from '../lib/three.module.js';
import { Loader, matrix, local, tick } from './loader.js';

const FOG = { parkland: [250, 6500, [0.74, 0.82, 0.9]], desert: [500, 7000, [0.88, 0.85, 0.8]] };
const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
const angle = d => Math.atan2(Math.sin(d), Math.cos(d));
const X = new THREE.Vector3(1, 0, 0), Y = new THREE.Vector3(0, 1, 0), Z = new THREE.Vector3(0, 0, 1);
export const DETAIL = {                       // scenery distance, shadows, resolution limit, smooth edges
  high: { lod: 1, shadow: 2048, pixels: 2, trees: true }, medium: { lod: 0.7, shadow: 1024, pixels: 1.25, trees: true }, low: { lod: 0.45, shadow: 0, pixels: 1, trees: false },
};

/** One rider and bike with turning legs, cranks and wheels. */
class Rider {
  constructor(loader, data, fade) {
    this.d = data; this.root = new THREE.Group(); this.root.matrixAutoUpdate = false; this.lods = []; this.wheels = []; this.pedals = []; this.shoes = [];
    const n = data.bones.length, flat = new Float32Array(16 * n), m = new THREE.Matrix4();
    this.inverse = data.inverse.map(matrix);
    data.bones.forEach((b, i) => m.multiplyMatrices(matrix(b), this.inverse[i]).toArray(flat, 16 * i));
    const bones = data.bones.map(() => new THREE.Bone());
    this.skeleton = new THREE.Skeleton(bones, this.inverse);
    this.skeleton.boneMatrices.set(flat); this.skeleton.update = function () { if (this.boneTexture) this.boneTexture.needsUpdate = this.dirty !== false; this.dirty = false; };
    const variant = fade ? mat => {
      const u = mat.userData; if (u.faded) return u.faded.get(fade) ?? this.clone(loader, mat, fade);
      u.faded = new Map(); return this.clone(loader, mat, fade);
    } : undefined;
    const build = (node, parent) => {
      const o = new THREE.Group(); o.name = node.name ?? ''; o.matrixAutoUpdate = false; o.matrix.copy(local(node)); parent.add(o);
      if (node.g != null) {
        const mesh = (g, mat) => {
          const geo = loader.geoms[g], ms = loader.pick(geo, mat, variant), k = node.skin ? new THREE.SkinnedMesh(geo, ms) : new THREE.Mesh(geo, ms);
          if (node.skin) { k.bindMode = 'detached'; k.bind(this.skeleton, new THREE.Matrix4()); k.boundingSphere = new THREE.Sphere(new THREE.Vector3(0, 1, 0), 2); }
          k.frustumCulled = false; k.matrixAutoUpdate = false; k.castShadow = !node.noShadow && node.name !== 'pacer-outline' && (!fade || !!node.skin || (geo.boundingSphere.radius > 0.12 && geo.index.count < 60000)); k.receiveShadow = true; o.add(k); return k;
        };
        const levels = [{ d: 0, mesh: mesh(node.g, node.mat) }, ...(node.lod ?? []).map(l => ({ d: l.d, mesh: l.g == null ? null : mesh(l.g, l.mat ?? node.mat) }))];
        // In the bunch, bolts and lettering too small to see are left out from a few metres away.
        const r = loader.geoms[node.g].boundingSphere.radius; if (fade && levels.length === 1 && r < 0.12 && !node.skin) levels.push({ d: 4 + r * 200, mesh: null });
        if (levels.length > 1) { levels.slice(1).forEach(l => { if (l.mesh) l.mesh.visible = false; }); this.lods.push(levels); }
      }
      if (node.name === 'wheel') this.wheels.push([o, node]);
      if (node.name === 'crank') this.crank = [o, node];
      if (node.name === 'pedal') this.pedals.push([o, node]);
      if (node.name === 'shoe0') this.shoes[0] = o; if (node.name === 'shoe1') this.shoes[1] = o;
      for (const c of node.c ?? []) build(c, o);
    };
    build(data.node, this.root);
    const per = (data.moving.length + 2) * 16;
    this.poses = data.poseArray ??= new Float32Array(loader.bin2.slice(data.poses, data.poses + 4 * per * data.steps)); this.per = per;
    this.tmp = new THREE.Matrix4(); this.turn(0, 0);
  }
  clone(loader, mat, fade) { const c = mat.clone(); c.userData = { ...mat.userData, faded: null }; loader.patch(c, fade); mat.userData.faded.set(fade, c); return c; }
  spin([o, node], a) { o.matrix.copy(node.m ? matrix(node.m) : new THREE.Matrix4()).multiply(this.tmp.makeRotationX(a)); if (node.pivot) o.matrix.multiply(matrix(node.pivot)); }
  turn(crank, wheel) {
    for (const w of this.wheels) this.spin(w, wheel);
    this.spin(this.crank, crank); for (const p of this.pedals) this.spin(p, -crank);
    const { steps, moving } = this.d, f = ((crank / (2 * Math.PI)) % 1 + 1) % 1 * steps, i = Math.floor(f) % steps, k = f - Math.floor(f), a = i * this.per, b = (i + 1) % steps * this.per, P = this.poses, e = this.tmp.elements, m = new THREE.Matrix4();
    for (let q = 0; q < moving.length + 2; q++) {
      for (let j = 0; j < 16; j++) { const v = P[a + 16 * q + j]; e[j] = v + (P[b + 16 * q + j] - v) * k; }
      if (q < moving.length) m.multiplyMatrices(this.tmp, this.inverse[moving[q]]).toArray(this.skeleton.boneMatrices, 16 * moving[q]);
      else this.shoes[q - moving.length].matrix.copy(this.tmp);
    }
    this.skeleton.dirty = true;
  }
  detail(distance) { for (const l of this.lods) { let s = 0; l.forEach((x, i) => { if (distance >= x.d) s = i; }); l.forEach((x, i) => { if (x.mesh) x.mesh.visible = i === s; }); } }
  place(pose, pitch, lean) {
    const q = new THREE.Quaternion().setFromAxisAngle(Y, pose.heading).multiply(new THREE.Quaternion().setFromAxisAngle(X, -pitch)).multiply(new THREE.Quaternion().setFromAxisAngle(Z, -lean));
    this.root.matrix.compose(new THREE.Vector3(pose.x, pose.y + 0.05, pose.z), q, new THREE.Vector3(1, 1, 1)); this.root.matrixWorldNeedsUpdate = true;
  }
}

function label(height) {
  const canvas = document.createElement('canvas'); canvas.width = 1024; canvas.height = 128;
  const map = new THREE.CanvasTexture(canvas); map.colorSpace = THREE.SRGBColorSpace;
  const s = new THREE.Sprite(new THREE.SpriteMaterial({ map, transparent: true, fog: false, depthWrite: false }));
  s.scale.set(height * 8, height, 1);
  s.write = (text, color) => { if (s.text === text) return; s.text = text; const c = canvas.getContext('2d'); c.clearRect(0, 0, 1024, 128); c.font = '104px Impact, sans-serif'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillStyle = color; c.fillText(text, 512, 68); map.needsUpdate = true; };
  return s;
}
/** The name over a rider's head: exported with the rider, moved out here so it can always face the camera. */
function tag(rider, y) {
  const body = rider.root.children[0], g = body.children.at(-1); body.remove(g); g.matrixAutoUpdate = true;
  g.traverse(o => { if (o.isMesh) { o.castShadow = o.receiveShadow = false; } });
  const arrow = g.children[1]; arrow.matrixAutoUpdate = true;
  return { group: g, arrow, y };
}

export class World {
  constructor(canvas, courses, layouts) {
    this.canvas = canvas; this.layouts = layouts; this.courses = courses;
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' });
    this.renderer.shadowMap.enabled = true; this.renderer.shadowMap.type = THREE.PCFShadowMap;
    this.scene = new THREE.Scene(); this.scene.fog = new THREE.Fog(0xffffff, 250, 6500);
    this.camera = new THREE.PerspectiveCamera(58, 16 / 9, 0.25, 12000);
    const sun = this.sun = new THREE.DirectionalLight(new THREE.Color().setRGB(1, 0.96, 0.88, THREE.SRGBColorSpace), 1.1 * Math.PI);
    this.sunDir = new THREE.Vector3(0, 0, 1).applyEuler(new THREE.Euler(-0.78, 0.6, 0, 'YXZ')); sun.castShadow = true;
    const s = sun.shadow; Object.assign(s.camera, { near: 1, far: 420 }); s.bias = -0.0004; s.normalBias = 0.05; s.intensity = 0.55; s.radius = 2;
    this.scene.add(sun, sun.target, new THREE.AmbientLight(new THREE.Color().setRGB(0.75, 0.85, 1, THREE.SRGBColorSpace), 0.48 * Math.PI));
    this.scene.environmentIntensity = 0.35;
    this.displayM = 0; this.pacerTagBeyondM = Infinity; this.crank = 0; this.wheel = 0; this.showSpeed = 0; this.showCadence = 0; this.showPitch = null; this.lean = 0; this.lateral = -1.4; this.cam = null; this.lods = [];
    this.setDetail('high'); this.fps = 60;
  }

  setDetail(id) {
    const d = this.detail = DETAIL[id] ?? DETAIL.high; this.detailId = id;
    this.sun.castShadow = d.shadow > 0;
    if (d.shadow) { this.sun.shadow.mapSize.set(d.shadow, d.shadow); this.sun.shadow.map?.dispose(); this.sun.shadow.map = null; }
    this.span = d.shadow > 1024 ? 55 : 38; Object.assign(this.sun.shadow.camera, { left: -this.span, right: this.span, top: this.span, bottom: -this.span }); this.sun.shadow.camera.updateProjectionMatrix();
    this.resize();
  }
  resize() {
    const w = this.canvas.clientWidth, h = this.canvas.clientHeight; if (!w || !h) return;
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, this.detail.pixels)); this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h; this.camera.updateProjectionMatrix(); this.sized = [w, h];
  }

  async loadRiders(onProgress) {
    const l = this.riderFile = new Loader('data/world', this.renderer); l.keepBin = true; this.riderJson = await l.open('riders', onProgress);
  }
  setRider(kit, bike) {
    const key = `${kit}|${bike}`; if (this.riderKey === key) return; this.riderKey = key;
    if (this.you) this.scene.remove(this.you.root);
    this.you = new Rider(this.riderFile, this.riderJson.you[key] ?? this.riderJson.you['road|stealth']); this.scene.add(this.you.root);
  }

  async setCourse(id, onProgress = () => {}) {
    if (this.courseId === id) return;
    const old = this.world; const l = new Loader('data/world', this.renderer), j = await l.open(id, onProgress);
    if (old) { this.scene.remove(old); old.traverse(o => { if (o.geometry) o.geometry.dispose(); for (const m of [o.material].flat()) m?.dispose?.(); }); for (const t of this.courseTex) t.dispose(); }
    const root = this.world = new THREE.Group(); root.matrixAutoUpdate = false; this.lods = [];
    const walk = (node, parent) => {
      const m = parent.clone().multiply(local(node));
      if (node.g != null) {
        const mesh = (g, mat) => {
          const geo = l.geoms[g], k = new THREE.Mesh(geo, l.pick(geo, mat)); k.matrixAutoUpdate = false; k.matrix.copy(m); k.matrixWorld.copy(m); k.matrixWorldAutoUpdate = false;
          k.receiveShadow = true; k.castShadow = !node.noShadow; root.add(k); return k;
        };
        const at = new THREE.Vector3().setFromMatrixPosition(m), levels = [{ d: 0, mesh: mesh(node.g, node.mat) }, ...(node.lod ?? []).map(q => ({ d: q.d, mesh: q.g == null ? null : mesh(q.g, q.mat ?? node.mat) }))];
        if (levels.length > 1) this.lods.push({ at, levels });
      }
      for (const c of node.c ?? []) walk(c, m);
    };
    walk(j.root, new THREE.Matrix4());
    this.scene.add(root); this.courseTex = [...l.tex.values()];
    const c = this.course = this.courses[id], fog = FOG[c.scenery] ?? FOG.parkland; this.layout = this.layouts(id);
    this.scene.fog.near = fog[0]; this.scene.fog.far = fog[1]; this.scene.fog.color.setRGB(...fog[2], THREE.SRGBColorSpace);
    const blob = await fetch(`data/world/tex/${j.sky}`).then(r => r.blob()), sky = new THREE.Texture(await createImageBitmap(blob, { imageOrientation: 'flipY' }));
    sky.flipY = false; sky.colorSpace = THREE.SRGBColorSpace; sky.mapping = THREE.EquirectangularReflectionMapping; sky.needsUpdate = true;
    const pm = new THREE.PMREMGenerator(this.renderer); this.envTarget?.dispose(); this.envTarget = pm.fromEquirectangular(sky); pm.dispose();
    this.scene.background?.dispose?.(); this.scene.background = sky; this.scene.environment = this.envTarget.texture;
    this.courseId = id; this.cam = null; this.showPitch = null; this.displayM = this.feed?.().m ?? 0;
    await tick();
  }
  /** Compile shaders and send everything to the graphics card, so the first metres don't stutter. */
  async prepare() { this.frame(1 / 60); await this.renderer.compileAsync(this.scene, this.camera); this.frame(1 / 60); }

  // ───── Group ─────
  buildGroup() {
    this.bunch = this.riderJson.bunch.map((d, i) => { const fade = { value: 1 }, r = new Rider(this.riderFile, d, fade); this.scene.add(r.root); return Object.assign(r, { crankA: i * 0.7, wheelA: 0, leanA: 0 }); });
    this.pacerTag = tag(this.bunch[0], 1.85); this.starTag = tag(this.bunch.at(-1), 2.65);
    this.power = label(0.3); this.power.position.y = 0.57; this.starTag.group.add(this.power); this.powerAge = 1; this.scene.add(this.pacerTag.group, this.starTag.group);
  }
  /** Where a place on the course is on screen, as [x, y] in 0…1 from the top left; false if it's behind the camera. */
  project(m, lateral, up) {
    const p = this.layout.pose(m, lateral), v = new THREE.Vector3(p.x, p.y + up, p.z).applyMatrix4(this.camera.matrixWorldInverse);
    if (v.z >= -0.5) return false; const f = 0.5 / Math.tan(this.camera.fov * Math.PI / 360);
    return [0.5 + v.x / -v.z * f / this.camera.aspect, 0.5 - v.y / -v.z * f];
  }
  drawGroup(riders, userM, userLateral, dt) {
    const on = riders.length > 0;
    if (!on) { if (this.bunch) { for (const r of this.bunch) r.root.visible = false; this.pacerTag.group.visible = this.starTag.group.visible = false; } return; }
    if (!this.bunch) this.buildGroup();
    const eye = this.camera.position, last = riders.length - 1;
    riders.forEach((r, i) => {
      const b = this.bunch[i], away = Math.abs(r.m - userM), t = i === 0 ? this.pacerTag : i === last ? this.starTag : null;
      if (away >= 220) { b.root.visible = false; if (t) t.group.visible = false; return; }
      b.root.visible = true;      // riders close behind stay solid, even half in frame
      const p = this.layout.pose(r.m, r.lateral), a = this.layout.pose(r.m + 1.5, r.lateral);
      b.leanA += (this.layout.lean(r.m, r.speed) - b.leanA) * Math.min(1, dt * 5); b.place(p, Math.atan2(a.y - p.y, 1.5), b.leanA);
      b.crankA += r.cadence / 60 * 2 * Math.PI * dt; b.wheelA += r.speed / 0.34 * dt;
      if (away < 90) b.turn(b.crankA, b.wheelA);
      b.detail(Math.hypot(p.x - eye.x, p.y - eye.y, p.z - eye.z) / this.detail.lod * 1.6);
      if (t) {
        t.group.visible = i === last || away > this.pacerTagBeyondM; t.group.position.set(p.x, p.y + 0.05 + t.y, p.z); t.group.quaternion.copy(this.camera.quaternion);
        const s = i === last ? clamp(away / 22, 1, 6) : 1; t.group.scale.setScalar(s);
        t.arrow.position.y = 0.08 + 0.05 * (1 - Math.cos(performance.now() / 600 * Math.PI));
      }
    });
    this.powerAge += dt; if (this.powerAge > 0.5) { this.powerAge = 0; this.power.write(`${(riders[last].wkg ?? 0).toFixed(1)} W/kg`, '#ffffff'); }
  }

  // ───── Every frame ─────
  frame(dt) {
    dt = Math.min(Math.max(dt, 0), 0.25);
    const L = this.layout; if (!L || !this.you) return;
    if (!this.sized || this.sized[0] !== this.canvas.clientWidth || this.sized[1] !== this.canvas.clientHeight) this.resize();
    const live = this.feed?.() ?? { m: 0, speed: 0, cadence: 0 };
    this.showSpeed += (live.speed - this.showSpeed) * Math.min(1, dt * 3); this.showCadence += (live.cadence - this.showCadence) * Math.min(1, dt * 4);
    const err = live.m - this.displayM;
    if (Math.abs(err) > 60) { this.displayM = live.m; this.cam = null; } else this.displayM += Math.max(0, this.showSpeed * dt + err * Math.min(1, dt * 1.5));
    const m = this.displayM; this.onFrame?.(L, m, dt);
    const p = L.pose(m, this.lateral), a = L.pose(m + 1.5, this.lateral), pitch = Math.atan2(a.y - p.y, 1.5);
    this.showPitch = this.showPitch == null ? pitch : this.showPitch + (pitch - this.showPitch) * Math.min(1, dt * 6);
    this.lean += (L.lean(m, this.showSpeed) - this.lean) * Math.min(1, dt * 5);
    this.you.place(p, this.showPitch, this.lean);
    this.crank += this.showCadence / 60 * 2 * Math.PI * dt; this.wheel += this.showSpeed / 0.34 * dt; this.you.turn(this.crank, this.wheel);
    this.heading = this.cam ? this.heading + angle(p.heading - this.heading) * Math.min(1, dt * 2.5) : p.heading;
    const want = new THREE.Vector3(p.x - Math.sin(this.heading) * 3.6, p.y + 1.55, p.z - Math.cos(this.heading) * 3.6);
    if (this.cam) this.cam.lerp(want, Math.min(1, dt * 4)); else this.cam = want.clone();
    this.camera.position.copy(this.cam); this.camera.lookAt(p.x + Math.sin(this.heading) * 6, p.y + 0.9, p.z + Math.cos(this.heading) * 6); this.camera.updateMatrixWorld();
    this.drawGroup(this.riders?.() ?? [], m, this.lateral, dt);
    for (const l of this.lods) {
      const d = this.cam.distanceTo(l.at) / this.detail.lod; let s = 0;
      for (let i = 1; i < l.levels.length; i++) if (d >= l.levels[i].d) s = i;
      if (l.now === s) continue; l.now = s; l.levels.forEach((x, i) => { if (x.mesh) x.mesh.visible = i === s; });
    }
    if (this.sun.castShadow) {              // the shadow map slides along with you, in whole-texel steps so edges don't crawl
      const ahead = this.span * 0.55, step = 2 * this.span / this.sun.shadow.mapSize.x, c = new THREE.Vector3(p.x + Math.sin(this.heading) * ahead, p.y, p.z + Math.cos(this.heading) * ahead);
      const inv = this.sunFrame ??= new THREE.Matrix4().lookAt(this.sunDir, new THREE.Vector3(), Y); const q = c.clone().applyMatrix4(inv.clone().transpose()); q.x = Math.round(q.x / step) * step; q.y = Math.round(q.y / step) * step; c.copy(q.applyMatrix4(inv));
      this.sun.target.position.copy(c); this.sun.position.copy(c).addScaledVector(this.sunDir, 200);
    }
    this.renderer.render(this.scene, this.camera);
  }
}
