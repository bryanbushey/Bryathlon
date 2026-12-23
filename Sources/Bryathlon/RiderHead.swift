import AppKit
import SceneKit
import simd

/// Small digital-sculpting kit: shapes are signed distance fields (negative inside), blended with smooth unions and
/// turned into one closed mesh. The rider's head, helmet and shoes are made this way. Original art, no assets.
enum Sculpt {
    typealias V3 = SIMD3<Float>

    static func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }
    static func smax(_ a: Float, _ b: Float, _ k: Float) -> Float { -smin(-a, -b, k) }
    static func ellipsoid(_ p: V3, _ c: V3, _ r: V3) -> Float {
        let q = p - c, k0 = simd_length(q / r), k1 = simd_length(q / (r * r))
        return k1 < 1e-6 ? -min(r.x, min(r.y, r.z)) : k0 * (k0 - 1) / k1
    }
    static func ball(_ p: V3, _ c: V3, _ r: Float) -> Float { simd_distance(p, c) - r }
    /// Capsule from a to b whose radius runs from ra to rb.
    static func limb(_ p: V3, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> Float {
        let ab = b - a, t = min(max(simd_dot(p - a, ab) / simd_dot(ab, ab), 0), 1)
        return simd_distance(p, a + ab * t) - (ra + (rb - ra) * t)
    }
    static func step(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
    static func grad(_ p: V3, _ f: (V3) -> Float, _ e: Float = 0.0006) -> V3 {
        let g = V3(f(p + [e, 0, 0]) - f(p - [e, 0, 0]), f(p + [0, e, 0]) - f(p - [0, e, 0]), f(p + [0, 0, e]) - f(p - [0, 0, e]))
        return simd_length(g) > 1e-9 ? simd_normalize(g) : [0, 1, 0]
    }

    /// Surface of `f` inside the box as a mesh ("surface nets"), normals from the field. `uv` may wrap in u (0…1).
    static func mesh(_ lo: V3, _ hi: V3, cell h: Float, uv: (V3) -> SIMD2<Float>, _ f: @escaping (V3) -> Float) -> SCNGeometry {
        let nx = Int((hi.x - lo.x) / h) + 2, ny = Int((hi.y - lo.y) / h) + 2, nz = Int((hi.z - lo.z) / h) + 2
        let c = 4, cx = nx / c + 2, cy = ny / c + 2, cz = nz / c + 2
        func at(_ i: Int, _ j: Int, _ k: Int) -> V3 { lo + V3(Float(i), Float(j), Float(k)) * h }
        var coarse = [Float](repeating: 1, count: cx * cy * cz), v = [Float](repeating: 1, count: nx * ny * nz)
        coarse.withUnsafeMutableBufferPointer { b in
            let b = b
            DispatchQueue.concurrentPerform(iterations: cz) { k in
                for j in 0..<cy { for i in 0..<cx { b[(k * cy + j) * cx + i] = f(at(i * c, j * c, k * c)) } }
            }
        }
        let band = Float(c) * h * 2.2
        v.withUnsafeMutableBufferPointer { b in
            let b = b
            DispatchQueue.concurrentPerform(iterations: nz) { k in
                for j in 0..<ny { for i in 0..<nx {
                    let w = coarse[((k / c) * cy + j / c) * cx + i / c]
                    b[(k * ny + j) * nx + i] = abs(w) < band ? f(at(i, j, k)) : w
                } }
            }
        }
        func id(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * ny + j) * nx + i }
        let corner: [(Int, Int, Int)] = [(0,0,0),(1,0,0),(0,1,0),(1,1,0),(0,0,1),(1,0,1),(0,1,1),(1,1,1)]
        let edge: [(Int, Int)] = [(0,1),(2,3),(4,5),(6,7),(0,2),(1,3),(4,6),(5,7),(0,4),(1,5),(2,6),(3,7)]
        var cellVert = [Int32](repeating: -1, count: nx * ny * nz), pts: [V3] = []
        for k in 0..<(nz - 1) { for j in 0..<(ny - 1) { for i in 0..<(nx - 1) {
            let first = v[id(i, j, k)] < 0
            var mixed = false
            for o in corner where (v[id(i + o.0, j + o.1, k + o.2)] < 0) != first { mixed = true; break }
            if !mixed { continue }
            var sum = V3.zero, n: Float = 0
            for (a, b) in edge {
                let ca = corner[a], cb = corner[b]
                let va = v[id(i + ca.0, j + ca.1, k + ca.2)], vb = v[id(i + cb.0, j + cb.1, k + cb.2)]
                if (va < 0) == (vb < 0) { continue }
                let pa = V3(Float(ca.0), Float(ca.1), Float(ca.2)), pb = V3(Float(cb.0), Float(cb.1), Float(cb.2))
                sum += pa + (pb - pa) * (va / (va - vb)); n += 1
            }
            cellVert[id(i, j, k)] = Int32(pts.count)
            pts.append(at(i, j, k) + sum / n * h)
        } } }
        var nrm = [V3](repeating: .zero, count: pts.count)
        pts.withUnsafeMutableBufferPointer { pb in nrm.withUnsafeMutableBufferPointer { nb in
            let pb = pb, nb = nb, chunk = 512
            DispatchQueue.concurrentPerform(iterations: (pb.count + chunk - 1) / chunk) { q in
                for i in (q * chunk)..<min((q + 1) * chunk, pb.count) {
                    let g = grad(pb[i], f), d = f(pb[i])
                    pb[i] -= g * min(max(d, -h * 0.5), h * 0.5)
                    nb[i] = grad(pb[i], f)
                }
            }
        } }
        var uvs = pts.map(uv), seam: [Int: Int] = [:], tri: [UInt32] = []
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            var q = [Int(cellVert[a]), Int(cellVert[b]), Int(cellVert[c]), Int(cellVert[d])]
            if q.contains(-1) { return }
            let us = q.map { uvs[$0].x }
            if us.max()! - us.min()! > 0.5 {        // crosses the texture seam: use copies with u + 1
                for n in 0..<4 where us[n] < 0.5 {
                    if let s = seam[q[n]] { q[n] = s; continue }
                    let s = pts.count
                    pts.append(pts[q[n]]); nrm.append(nrm[q[n]]); uvs.append(uvs[q[n]] + [1, 0])
                    seam[q[n]] = s; q[n] = s
                }
            }
            let face = simd_cross(pts[q[1]] - pts[q[0]], pts[q[2]] - pts[q[0]])
            let out = nrm[q[0]] + nrm[q[1]] + nrm[q[2]] + nrm[q[3]]
            let o = simd_dot(face, out) >= 0 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2]
            for n in o { tri.append(UInt32(q[n])) }
        }
        for k in 1..<(nz - 1) { for j in 1..<(ny - 1) { for i in 1..<(nx - 1) {
            let s = v[id(i, j, k)] < 0
            if s != (v[id(i + 1, j, k)] < 0) { quad(id(i, j - 1, k - 1), id(i, j, k - 1), id(i, j, k), id(i, j - 1, k)) }
            if s != (v[id(i, j + 1, k)] < 0) { quad(id(i - 1, j, k - 1), id(i, j, k - 1), id(i, j, k), id(i - 1, j, k)) }
            if s != (v[id(i, j, k + 1)] < 0) { quad(id(i - 1, j - 1, k), id(i, j - 1, k), id(i, j, k), id(i - 1, j, k)) }
        } } }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pts.map { SCNVector3($0) }),
                                     SCNGeometrySource(normals: nrm.map { SCNVector3($0) }),
                                     SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })],
                           elements: [SCNGeometryElement(indices: tri, primitiveType: .triangles)])
    }

    /// A shared shape in two weights: `near` for the rider in front of the camera, `far` for the rest of the bunch.
    struct Shape {
        var near: SCNGeometry, far: SCNGeometry
        var farFrom: CGFloat = 6                // metres from the camera
        /// This rider's own copy, in its own material; SceneKit swaps to the light version with distance.
        func geometry(_ m: SCNMaterial) -> SCNGeometry {
            let a = near.copy() as! SCNGeometry, b = far.copy() as! SCNGeometry
            a.materials = [m]; b.materials = [m]
            a.levelsOfDetail = [SCNLevelOfDetail(geometry: b, worldSpaceDistance: farFrom)]
            return a
        }
    }
    private static var shapes: [String: Shape] = [:]
    /// Builds a shape once per launch (and keeps it on disk between launches).
    static func shape(_ name: String, near: Float, far: Float, farFrom: CGFloat = 6, _ make: (Float) -> SCNGeometry) -> Shape {
        if let s = shapes[name] { return s }
        let s: Shape
        if let c = ModelCache.load(name), let a = c["near"] as? SCNGeometry, let b = c["far"] as? SCNGeometry {
            s = Shape(near: a, far: b, farFrom: farFrom)
        } else {
            s = Shape(near: make(near), far: make(far), farFrom: farFrom)
            ModelCache.save(name, ["near": s.near, "far": s.far])
        }
        shapes[name] = s
        return s
    }

    /// Packs RGB rows into an image.
    static func image(_ w: Int, _ h: Int, _ row: @escaping (Int, UnsafeMutablePointer<UInt8>) -> Void) -> NSImage {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        px.withUnsafeMutableBufferPointer { b in
            let b = b
            DispatchQueue.concurrentPerform(iterations: h) { y in row(y, b.baseAddress! + y * w * 4) }
        }
        let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                          provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return NSImage(cgImage: img, size: NSSize(width: w, height: h))
    }
    static func rgb(_ c: NSColor) -> V3 {
        let s = c.usingColorSpace(.sRGB) ?? c
        return V3(Float(s.redComponent), Float(s.greenComponent), Float(s.blueComponent))
    }
    static func mix(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * min(max(t, 0), 1) }
    static func put(_ c: V3, _ o: UnsafeMutablePointer<UInt8>) {
        let q = simd_clamp(c, V3.zero, V3.one) * 255
        o[0] = UInt8(q.x); o[1] = UInt8(q.y); o[2] = UInt8(q.z)
    }
    static func hash(_ x: Int, _ y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263)
        h = (h ^ (h >> 13)) &* 1274126177
        return Float((h ^ (h >> 16)) & 0xffff) / 65535
    }
}

/// Who is on the bike: skin, hair, build and eyewear. Kits are separate (RiderKit).
struct RiderLook {
    var skin = NSColor(red: 0.86, green: 0.64, blue: 0.50, alpha: 1)
    var hair: NSColor?                      // nil = the kit's hair colour
    var eyes = NSColor(red: 0.24, green: 0.42, blue: 0.55, alpha: 1)
    var torso: Float = 1, limbs: Float = 1  // girth
    var glasses = true
    var lens = 0                            // which mirror tint
    var banana = false                      // ride food in the back pocket

    static let you = RiderLook(banana: true)

    /// A steady mix of people for the bunch.
    static func bunch(_ i: Int) -> RiderLook {
        let skins: [(CGFloat, CGFloat, CGFloat)] = [(0.86, 0.64, 0.50), (0.45, 0.28, 0.19), (0.92, 0.73, 0.61), (0.68, 0.46, 0.32),
                                                    (0.80, 0.58, 0.42), (0.33, 0.20, 0.14), (0.89, 0.69, 0.55)]
        let hairs: [(CGFloat, CGFloat, CGFloat)] = [(0.16, 0.10, 0.07), (0.05, 0.04, 0.04), (0.60, 0.42, 0.22), (0.09, 0.06, 0.05),
                                                    (0.28, 0.17, 0.10), (0.04, 0.03, 0.03), (0.45, 0.20, 0.09)]
        let builds: [(Float, Float)] = [(1, 1), (0.92, 0.91), (1.09, 1.07), (0.96, 1.03), (1.04, 0.96)]
        let s = skins[i % skins.count], h = hairs[i % hairs.count], b = builds[(i * 2 + 1) % builds.count]
        var l = RiderLook()
        l.skin = NSColor(red: s.0, green: s.1, blue: s.2, alpha: 1)
        l.hair = NSColor(red: h.0, green: h.1, blue: h.2, alpha: 1)
        l.eyes = i % 3 == 0 ? NSColor(red: 0.24, green: 0.42, blue: 0.55, alpha: 1) : NSColor(red: 0.26, green: 0.15, blue: 0.08, alpha: 1)
        l.torso = b.0; l.limbs = b.1
        l.glasses = i % 4 != 2
        l.lens = i % 4
        return l
    }
}

/// The sculpted head: a stylised face (strong jaw, cheekbones, clear eyes and brows), ears and short hair.
/// Metres, origin between the ears at eye height, +z out of the face, +x the rider's left.
enum RiderHead {
    typealias V3 = SIMD3<Float>
    static let eye = V3(0.0315, 0.001, 0.0735)
    static let eyeR: Float = 0.0138

    /// Above this line (at depth z) the head has hair.
    static func hairline(_ p: V3) -> Float {
        let front = Sculpt.step(0.02, 0.05, p.z), back = Sculpt.step(-0.02, -0.06, p.z)
        var y = 0.005 + (0.062 - 0.005) * front - 0.052 * back
        if p.z > -0.004 && p.z < 0.022 { y = min(y, -0.024) }       // sideburns
        return y
    }

    /// The eye opening, measured from the centre of the eye: < 0 between the lids.
    private static func almond(_ e: V3) -> Float {
        max(simd_length(SIMD2<Float>(e.x, e.y + 0.0166 - e.x * 0.06)) - 0.0218, simd_length(SIMD2<Float>(e.x, e.y - 0.0172 - e.x * 0.06)) - 0.0214)
    }

    /// The neck's centre line and radius, skull to chest.
    static let neck: [(c: V3, r: Float)] = [([0, -0.050, -0.018], 0.054), ([0, -0.090, -0.043], 0.053),
                                            ([0, -0.125, -0.075], 0.056), ([0, -0.170, -0.130], 0.062)]
    /// Depth of the middle of the head or neck at height y; the face texture wraps round this.
    private static func axis(_ y: Float) -> Float {
        if y >= neck[0].c.y { return neck[0].c.z * Sculpt.step(0, neck[0].c.y, y) }
        for (a, b) in zip(neck, neck.dropFirst()) where y >= b.c.y { return a.c.z + (b.c.z - a.c.z) * (y - a.c.y) / (b.c.y - a.c.y) }
        return neck.last!.c.z
    }

    static func field(_ p0: V3) -> Float {
        let p = V3(abs(p0.x), p0.y, p0.z)
        typealias S = Sculpt
        var d = S.ellipsoid(p, [0, 0.030, -0.012], [0.0755, 0.080, 0.092])
        d = S.smin(d, S.ellipsoid(p, [0, -0.028, 0.026], [0.060, 0.072, 0.060]), 0.03)
        d = S.smin(d, S.limb(p, [0.047, -0.058, 0.004], [0.017, -0.099, 0.064], 0.017, 0.0165), 0.024)         // jaw
        d = S.smin(d, S.ellipsoid(p, [0, -0.072, 0.030], [0.046, 0.032, 0.050]), 0.02)
        d = S.smin(d, S.ellipsoid(p, [0, -0.102, 0.0745], [0.0185, 0.0145, 0.0165]), 0.018)                    // chin
        d = S.smin(d, S.ellipsoid(p, [0.0420, -0.021, 0.054], [0.018, 0.0145, 0.021]), 0.042)                  // cheekbone
        d = S.smax(d, -S.ellipsoid(p, [0.066, -0.062, 0.062], [0.014, 0.022, 0.026]), 0.034)                   // hollow below it
        d = S.smin(d, S.ellipsoid(p, [0, -0.066, 0.0665], [0.031, 0.024, 0.0255]), 0.02)                       // muzzle
        d = S.smin(d, S.limb(p, [0.009, 0.0185, 0.0835], [0.046, 0.0215, 0.0640], 0.0092, 0.0075), 0.014)      // brow
        d = S.smax(d, -S.ellipsoid(p, [0.0310, 0.0025, 0.0965], [0.020, 0.0110, 0.0165]), 0.014)                // eye socket
        // Lids: a shell round the eyeball with an almond opening.
        let e = p - eye
        let open = almond(e)
        d = S.smin(d, S.ball(p, eye, eyeR + 0.0014), 0.004)
        if e.z > 0 { d = S.smax(d, -max(open, S.ball(p, eye, eyeR + 0.012)), 0.0012) }
        // Nose
        d = S.smin(d, S.limb(p, [0, 0.014, 0.0860], [0, -0.030, 0.1020], 0.0062, 0.0074), 0.010)
        d = S.smin(d, S.ellipsoid(p, [0, -0.0365, 0.1025], [0.0098, 0.0084, 0.0095]), 0.010)
        d = S.smin(d, S.ellipsoid(p, [0.0112, -0.0395, 0.0935], [0.0060, 0.0066, 0.0095]), 0.010)
        d = S.smax(d, -S.ellipsoid(p, [0.0058, -0.0472, 0.0990], [0.0030, 0.0040, 0.0050]), 0.003)
        // Lips (the line between them is painted)
        d = S.smin(d, S.limb(p, [0.004, -0.0640, 0.0925], [0.0225, -0.0680, 0.0815], 0.0046, 0.0022), 0.004)
        d = S.smin(d, S.limb(p, [0, -0.0745, 0.0915], [0.0170, -0.0715, 0.0840], 0.0054, 0.0024), 0.004)
        d = S.smax(d, -S.ellipsoid(p, [0, -0.0855, 0.1000], [0.016, 0.0050, 0.0080]), 0.008)                   // below the lip
        // Ear: a tilted dish with a rolled rim and a lobe
        let c = p - V3(0.0790, -0.0060, -0.0060)
        let ey = c.y * 0.97 - c.z * 0.2, ez = c.z * 0.97 + c.y * 0.2, ex = c.x + c.z * 0.32
        let r = simd_length(SIMD2<Float>(ey / 0.0285, ez / 0.0175))
        let rim = simd_length(SIMD2<Float>((r - 1) * 0.019, ex)) - 0.0034
        let dish = max((r - 1) * 0.017, abs(ex + 0.0015) - 0.0022)
        var ear = S.smin(rim, dish, 0.003)
        ear = S.smin(ear, S.limb(V3(ex, ey, ez), [0, 0.012, 0.004], [0, -0.012, -0.007], 0.0026, 0.003), 0.003)
        ear = S.smin(ear, S.ellipsoid(V3(ex, ey, ez), [0, -0.0270, 0.0060], [0.0042, 0.0085, 0.0075]), 0.004)
        d = S.smin(d, ear, 0.005)
        // Neck: one curve from the back of the skull down and back into the line of the spine.
        for i in 0..<(neck.count - 1) { d = S.smin(d, S.limb(p, neck[i].c, neck[i + 1].c, neck[i].r, neck[i + 1].r), i == 0 ? 0.022 : 0.012) }
        d = S.smin(d, S.limb(p, [0.056, -0.045, -0.018], [0.024, -0.150, -0.050], 0.010, 0.011), 0.022)        // neck muscle
        // Hair has a little thickness
        d -= 0.0035 * S.step(-0.003, 0.004, p.y - hairline(p)) * S.step(0.0825, 0.0755, p.x)
        return d
    }

    private static let y0: Float = -0.225, y1: Float = 0.135
    private static let tw = 1024, th = 640

    static var shape: Sculpt.Shape {
        Sculpt.shape("head", near: 0.0021, far: 0.0052) { h in
            Sculpt.mesh([-0.1, -0.24, -0.200], [0.1, 0.125, 0.125], cell: h, uv: { p in
                [atan2(p.x, p.z - axis(p.y)) / (2 * .pi) + 0.5, (y1 - p.y) / (y1 - y0)]
            }, field)
        }
    }

    /// For each texel of the face texture: where it lies on the head, and how sheltered it is.
    private static let texels: (pos: [V3], ao: [Float]) = {
        var pos = [V3](repeating: .zero, count: tw * th), ao = [Float](repeating: 1, count: tw * th)
        pos.withUnsafeMutableBufferPointer { pb in ao.withUnsafeMutableBufferPointer { ab in
            let pb = pb, ab = ab
            DispatchQueue.concurrentPerform(iterations: th) { y in
                let yy = y1 - (Float(y) + 0.5) / Float(th) * (y1 - y0)
                for x in 0..<tw {
                    let a = ((Float(x) + 0.5) / Float(tw) - 0.5) * 2 * .pi, dir = V3(sin(a), 0, cos(a))
                    var r: Float = 0.15
                    for _ in 0..<40 { let d = field(dir * r + [0, yy, axis(yy)]); r -= d * 0.75; if d < 0.0003 || r < 0.004 { break } }
                    let p = dir * max(r, 0.004) + [0, yy, axis(yy)], n = Sculpt.grad(p, field, 0.001)
                    var o: Float = 0
                    for (s, w) in [(Float(0.004), Float(30)), (0.010, 13), (0.022, 6)] {
                        let q = p + n * s
                        let near = min(field(q), RiderGear.helmetSolid(q))
                        o += max(s - near, 0) * w
                    }
                    pb[y * tw + x] = p; ab[y * tw + x] = 1 - min(o, 0.75)
                }
            }
        } }
        return (pos, ao)
    }()

    static func texture(skin: NSColor, hair: NSColor) -> NSImage {
        let t = texels, skin = Sculpt.rgb(skin), hair = Sculpt.rgb(hair)
        let warm = V3(skin.x * 0.96, skin.y * 0.70, skin.z * 0.64), deep = V3(skin.x * 0.62, skin.y * 0.50, skin.z * 0.46)
        let lip = V3(skin.x * 0.86, skin.y * 0.60, skin.z * 0.58)
        return Sculpt.image(tw, th) { y, row in
            for x in 0..<tw {
                let p0 = t.pos[y * tw + x], p = V3(abs(p0.x), p0.y, p0.z)
                func spot(_ c: SIMD2<Float>, _ r: SIMD2<Float>) -> Float { let q = (SIMD2<Float>(p.x, p.y) - c) / r; return exp(-simd_dot(q, q)) }
                let face = Sculpt.step(0.02, 0.05, p.z)
                var c = skin
                c = Sculpt.mix(c, warm, 0.26 * face * spot([0.045, -0.030], [0.020, 0.016]))        // cheeks
                c = Sculpt.mix(c, warm, 0.45 * face * spot([0, -0.038], [0.013, 0.012]))            // nose
                c = Sculpt.mix(c, warm, 0.5 * Sculpt.step(0.077, 0.083, p.x))                       // ears
                c = Sculpt.mix(c, V3(1, 0.95, 0.88), 0.10 * face * (spot([0, 0.045], [0.035, 0.018]) + spot([0, -0.012], [0.004, 0.02])))
                // Shaved beard shadow round the jaw and lip
                let beard = Sculpt.step(-0.046, -0.066, p.y) * Sculpt.step(-0.010, 0.012, p.z) * Sculpt.step(-0.135, -0.108, p.y)
                c = Sculpt.mix(c, Sculpt.mix(skin * 0.72, hair, 0.25), 0.26 * beard)
                // Lips
                let topEdge = -0.0592 - p.x * 0.33 + 0.0016 * exp(-(p.x / 0.003) * (p.x / 0.003)) * -1
                let lowEdge = -0.0808 + p.x * p.x * 19
                if p.z > 0.07 && p.x < 0.0225 {
                    let m = min(Sculpt.step(0, 0.0012, topEdge - p.y), Sculpt.step(0, 0.0012, p.y - lowEdge))
                    c = Sculpt.mix(c, lip, 0.55 * m)
                    c = Sculpt.mix(c, deep * 0.7, 0.8 * m * exp(-pow((p.y + 0.0689) / 0.0009, 2)))
                }
                // Lash line round the eye opening
                let e = p - eye
                if p.z > 0.06 {
                    let open = almond(e)
                    let w: Float = e.y > 0 ? 0.0021 : 0.0010
                    c = Sculpt.mix(c, V3(0.06, 0.04, 0.035), (e.y > 0 ? 0.95 : 0.45) * Sculpt.step(w, w * 0.4, open))
                }
                // Eyebrows: full at the nose, tapering out past the eye
                let bx = (p.x - 0.0105) / 0.0385
                if face > 0.2 && bx > -0.05 && bx < 1.05 {
                    let mid = 0.0185 + 0.0065 * sin(min(max(bx, 0), 1) * 2.3), half = 0.0044 * (1 - 0.72 * bx * bx)
                    let strand = 0.82 + 0.18 * sin((p.x * 1.1 - p.y * 0.8) * 5200)
                    c = Sculpt.mix(c, hair * 0.8, strand * Sculpt.step(half, half * 0.55, abs(p.y - mid)) * Sculpt.step(-0.05, 0.05, bx) * Sculpt.step(1.05, 0.9, bx))
                }
                // Hair, clipped short with a soft edge
                let grain = Sculpt.hash(x / 2, y / 5)
                let hm = Sculpt.step(-0.004, 0.004, p.y - hairline(p) + (grain - 0.5) * 0.004) * Sculpt.step(0.0815, 0.0765, p.x)
                c = Sculpt.mix(c, hair * (0.82 + 0.42 * grain), hm)
                Sculpt.put(c * Sculpt.mix(V3(0.50, 0.40, 0.40), .one, (t.ao[y * tw + x] - 0.25) / 0.75), row + x * 4)
            }
        }
    }

    /// The front of an eyeball, textured straight on.
    private static let eyeCap: SCNGeometry = {
        var v: [SCNVector3] = [], n: [SCNVector3] = [], uv: [CGPoint] = [], idx: [UInt32] = []
        let rings = 10, seg = 28
        for i in 0...rings { for j in 0...seg {
            let t = Float(i) / Float(rings) * 1.5, a = Float(j) / Float(seg) * 2 * .pi
            let d = V3(sin(t) * cos(a), sin(t) * sin(a), cos(t))
            v.append(SCNVector3(d * eyeR)); n.append(SCNVector3(d)); uv.append(CGPoint(x: CGFloat(0.5 + d.x * 0.5), y: CGFloat(0.5 - d.y * 0.5)))
        } }
        let w = UInt32(seg + 1)
        for i in 0..<UInt32(rings) { for j in 0..<UInt32(seg) { let a = i * w + j; idx += [a, a + w, a + 1, a + 1, a + w, a + w + 1] } }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n), SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }()

    private static var textures: [String: NSImage] = [:]

    static func node(look: RiderLook, hair: NSColor) -> SCNNode {
        let root = SCNNode()
        let key = "\(look.skin)|\(hair)"
        let tex = textures[key] ?? texture(skin: look.skin, hair: hair)
        textures[key] = tex
        root.addChildNode(SCNNode(geometry: shape.geometry(RiderModel.texMat(tex, rough: 0.58))))
        let iris = look.eyes
        let eyeMat = RiderModel.texMat(RiderModel.paint(128, 128) { c, w, h in
            func disc(_ r: CGFloat, _ col: NSColor, _ dx: CGFloat = 0, _ dy: CGFloat = 0) {
                c.setFillColor(col.cgColor); c.fillEllipse(in: CGRect(x: w / 2 + dx - r, y: h / 2 + dy - r, width: r * 2, height: r * 2))
            }
            c.setFillColor(NSColor(red: 0.90, green: 0.88, blue: 0.86, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            disc(31, iris.blended(withFraction: 0.6, of: .black) ?? iris); disc(27, iris)
            disc(19, iris.blended(withFraction: 0.25, of: .white) ?? iris); disc(13, .black)
            disc(6, .white, 10, 12)
        }, rough: 0.12)
        for s: Float in [-1, 1] {
            let n = SCNNode(geometry: eyeCap.copy() as? SCNGeometry)
            n.geometry!.materials = [eyeMat]
            n.simdPosition = eye * V3(s, 1, 1)
            n.simdOrientation = simd_quatf(angle: -0.10, axis: [1, 0, 0])       // eyes up the road
            root.addChildNode(n)
        }
        return root
    }
}
