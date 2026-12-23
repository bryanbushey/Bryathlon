import AppKit
import SceneKit
import simd

/// Helmet, glasses and shoes, sculpted like the head (see Sculpt). Helmet and glasses share the head's space.
enum RiderGear {
    typealias V3 = SIMD3<Float>
    private static let hc = V3(0, 0.050, -0.010)            // helmet centre

    // MARK: Helmet

    /// The outside of the helmet before the vents are cut: compact, with a full crown and a short, blunt back.
    static func helmetSolid(_ p: V3) -> Float {
        // A superellipsoid, squarer toward the back so it drops almost straight to the nape.
        let n = 2.05 + 0.30 * Sculpt.step(0.03, -0.09, p.z)
        let r = V3(0.0985, 0.0985, p.z > hc.z ? 0.1290 : 0.1200), tuck = Sculpt.step(0.045, -0.030, p.y) * Sculpt.step(0.01, -0.09, p.z)
        let q = simd_abs((p - hc) * V3(1 + 0.13 * tuck, 1, 1 + 0.05 * tuck)) / r          // drawn in at the nape
        let sum = pow(q.x, n) + pow(q.y, n) + pow(q.z, n), k = pow(max(sum, 1e-6), 1 / n)
        let g = pow(k, 1 - n) * V3(pow(q.x, n - 1) / r.x, pow(q.y, n - 1) / r.y, pow(q.z, n - 1) / r.z)
        var d = (k - 1) / max(simd_length(g), 4)
        // Smooth crown panel: narrow at the brow, wide at the back, where it ends in a lip over the rear exhaust.
        let half = 0.041 - 0.017 * Sculpt.step(-0.06, 0.09, p.z)
        d -= 0.0034 * Sculpt.step(half + 0.0035, half - 0.0010, abs(p.x)) * Sculpt.step(0.05, 0.09, p.y)
            * Sculpt.step(-0.0935, -0.0895, p.z)
        // Lower edge: above the brow, over the ears, down behind the head.
        let edge: Float = 0.014 + 0.019 * Sculpt.step(0.015, 0.085, p.z) - 0.032 * Sculpt.step(-0.045, -0.088, p.z)
        return Sculpt.smax(d, edge - p.y, 0.008)
    }
    /// Vents: a few large angled openings. Side ones are outlined in side view (z, y); front and rear ones as seen
    /// from the front and back (x, y). All are mirrored left to right.
    private static let sideVents: [[SIMD2<Float>]] = [
        [[0.0930, 0.0730], [0.0945, 0.0775], [0.0680, 0.0985], [0.0250, 0.1125], [0.0140, 0.1070]],
        [[-0.0062, 0.0600], [0.0740, 0.0560], [0.0760, 0.0610], [0.0370, 0.0800], [-0.0147, 0.0882], [-0.0246, 0.0709]],
        [[-0.0868, 0.0710], [-0.0589, 0.0777], [-0.0572, 0.0896], [-0.0859, 0.0878], [-0.0927, 0.0778]],
        [[-0.0834, 0.0277], [-0.0600, 0.0452], [-0.0682, 0.0556], [-0.1000, 0.0602], [-0.1020, 0.0331]],
    ]
    private static let frontVents: [[SIMD2<Float>]] = [
        [[-0.0040, 0.1000], [0.0040, 0.1000], [0.0120, 0.1290], [-0.0120, 0.1290]],
        [[0.0130, 0.0700], [0.0210, 0.0660], [0.0300, 0.0960], [0.0215, 0.1010]],
        [[0.0230, 0.0475], [0.0600, 0.0490], [0.0540, 0.0560], [0.0270, 0.0540]],
    ]
    private static let rearVents: [[SIMD2<Float>]] = [
        [[0.0333, 0.0990], [0.0300, 0.1170], [-0.0300, 0.1170], [-0.0333, 0.0990]],
        [[0.0151, 0.0400], [0.0273, 0.0785], [-0.0273, 0.0785], [-0.0151, 0.0400]],
    ]
    /// Signed distance to a polygon, negative inside.
    private static func polygon(_ p: SIMD2<Float>, _ v: [SIMD2<Float>]) -> Float {
        var d = Float.greatestFiniteMagnitude, inside = false, j = v.count - 1
        for i in 0..<v.count {
            let e = v[j] - v[i], w = p - v[i]
            d = min(d, simd_length(w - e * min(max(simd_dot(w, e) / simd_dot(e, e), 0), 1)))
            if (v[i].y > p.y) != (v[j].y > p.y), p.x < e.x * w.y / e.y + v[i].x { inside.toggle() }
            j = i
        }
        return inside ? -d : d
    }
    private static func shell(_ p: V3) -> Float {
        let solid = helmetSolid(p)
        var d = Sculpt.smax(solid, -Sculpt.ellipsoid(p, [0, 0.030, -0.012], [0.0830, 0.0890, 0.1010]), 0.004)
        if abs(solid) < 0.03 {
            let side = SIMD2<Float>(p.z, p.y), face = SIMD2<Float>(abs(p.x), p.y), round: Float = 0.0035
            for v in sideVents where abs(p.x) > 0.02 { d = Sculpt.smax(d, round - polygon(side, v), 0.003) }
            for v in p.z > 0 ? frontVents : rearVents { d = Sculpt.smax(d, round - polygon(face, v), 0.003) }
        }
        return d
    }
    private static func axial(_ yc: Float, _ z0: Float, _ z1: Float) -> (V3) -> SIMD2<Float> {
        { p in [atan2(p.x, p.y - yc) / (2 * .pi) + 0.5, (p.z - z0) / (z1 - z0)] }
    }
    /// Painted from the side: u runs tail to brow, v upward, the same on both sides.
    private static func sideOn(_ p: V3) -> SIMD2<Float> { [(p.z + 0.16) / 0.30, (p.y + 0.04) / 0.21] }
    static var helmet: Sculpt.Shape {
        Sculpt.shape("helmet", near: 0.0019, far: 0.0050) {
            Sculpt.mesh([-0.112, -0.035, -0.175], [0.112, 0.162, 0.145], cell: $0, uv: sideOn, shell)
        }
    }
    static var liner: Sculpt.Shape {
        Sculpt.shape("liner", near: 0.0045, far: 0.0070) {
            Sculpt.mesh([-0.112, -0.035, -0.175], [0.112, 0.162, 0.145], cell: $0, uv: sideOn) { p in
                Sculpt.smax(helmetSolid(p) + 0.0105, -Sculpt.ellipsoid(p, [0, 0.026, -0.012], [0.0770, 0.0860, 0.0960]), 0.003)
            }
        }
    }

    /// One glossy colour all over, with the fine seam between the upper and lower shells (see sideOn).
    static func helmetTexture(base: NSColor) -> NSImage {
        let b = Sculpt.rgb(base), dark = b * 0.45
        return Sculpt.image(512, 512) { row0, row in
            let y = (Float(row0) + 0.5) / 512 * 0.21 - 0.04
            for x in 0..<512 {
                let z = (Float(x) + 0.5) / 512 * 0.30 - 0.16
                let over = y - (0.0365 + 0.060 * max(-z - 0.02, 0))
                Sculpt.put(Sculpt.mix(b, dark, Sculpt.step(0.0007, 0.0001, abs(over))), row + x * 4)
            }
        }
    }

    /// The wordmark low on the back and the reflective strip between the rear vents: a thin patch laid on the shell.
    private static let rearPatch: SCNGeometry = {
        var v: [SCNVector3] = [], n: [SCNVector3] = [], uv: [CGPoint] = [], idx: [UInt32] = []
        let nu = 32, nv = 48, x0: Float = 0.034, y0: Float = -0.006, y1: Float = 0.096
        for j in 0...nv { for i in 0...nu {
            let f = Float(i) / Float(nu), g = Float(j) / Float(nv)
            var p = V3(x0 * (1 - 2 * f), y0 + (y1 - y0) * g, -0.17)            // seen from behind, u runs left to right
            for _ in 0..<40 { p.z += max(helmetSolid(p) - 0.0005, 0) * 0.8 }
            v.append(SCNVector3(p)); n.append(SCNVector3(Sculpt.grad(p, helmetSolid, 0.002)))
            uv.append(CGPoint(x: CGFloat(f), y: CGFloat(1 - g)))
            if i < nu, j < nv {
                let a = UInt32(j * (nu + 1) + i), b = a + 1, c = a + UInt32(nu + 1), e = c + 1
                idx += [a, b, e, a, e, c]
            }
        } }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n), SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }()
    private static func rearPrint(_ ink: NSColor) -> NSImage {
        RiderModel.paint(512, 768) { c, w, h in
            let mm = h / 102                                                    // the patch is 68 x 102 mm
            c.clear(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(NSColor(white: 0.93, alpha: 1).cgColor)
            c.fill(CGRect(x: 7.5 * mm, y: 94.6 * mm, width: w - 15 * mm, height: 4.2 * mm))
            RiderModel.wordmark(ink, width: 46 * mm, centre: CGPoint(x: w / 2, y: 21 * mm))
        }
    }

    /// A point on the head's surface near `p`, lifted by `lift` (for straps).
    private static func onHead(_ p: V3, _ lift: Float) -> V3 {
        var q = p
        for _ in 0..<6 { q -= Sculpt.grad(q, RiderHead.field) * (RiderHead.field(q) - lift) * 0.8 }
        return q
    }
    private static let strapPaths: [[V3]] = {
        func run(_ pts: [V3]) -> [V3] {
            var out: [V3] = []
            for i in 0..<(pts.count - 1) { for k in 0..<5 { out.append(onHead(pts[i] + (pts[i + 1] - pts[i]) * Float(k) / 5, 0.0018)) } }
            out.append(onHead(pts.last!, 0.0018))
            return out
        }
        return [run([[0.078, 0.020, 0.034], [0.071, -0.018, 0.029], [0.062, -0.054, 0.016]]),
                run([[0.080, 0.006, -0.046], [0.074, -0.036, -0.022], [0.062, -0.054, 0.016]]),
                run([[0.062, -0.054, 0.016], [0.044, -0.090, 0.022], [0.018, -0.112, 0.030], [0, -0.115, 0.032]])]
    }()

    static func helmetNode(base: NSColor, accent: NSColor, trim: NSColor) -> SCNNode {
        let root = SCNNode()
        let m = RiderModel.texMat(helmetTexture(base: base), rough: 0.2)
        m.clearCoat.contents = 1.0; m.clearCoatRoughness.contents = 0.06
        let web = RiderModel.mat(NSColor(white: 0.05, alpha: 1), rough: 0.8)
        for (i, path) in strapPaths.enumerated() { for s: Float in [-1, 1] {
            let rings = path.map { LoftRing($0 * V3(s, 1, 1), 0.0042, 0.0009) }
            root.addChildNode(RiderModel.loftNode(rings, side: i == 2 ? [0, 0.35, 1] : [0, 0, 1], segments: 8, subdiv: 1, mat: web))
        } }
        let dial = SCNNode(geometry: SCNCylinder(radius: 0.011, height: 0.008))          // fit dial at the nape
        dial.geometry!.materials = [web]
        dial.simdPosition = [0, -0.022, -0.103]
        dial.simdOrientation = simd_quatf(angle: .pi / 2 + 0.15, axis: [1, 0, 0])
        root.addChildNode(dial)
        RiderModel.merge(root)
        let shellNode = SCNNode(geometry: helmet.geometry(m))
        shellNode.name = "shell"
        root.addChildNode(shellNode)
        let print = SCNNode(geometry: rearPatch.copy() as? SCNGeometry)
        let ink = RiderModel.contrast(accent, base) > 0.25 ? accent : RiderModel.contrast(trim, base) > 0.25 ? trim : RiderModel.contrast(base, .black) > 0.5 ? .black : .white
        let pm = RiderModel.texMat(rearPrint(ink), rough: 0.35)
        pm.isDoubleSided = true; pm.blendMode = .alpha; pm.writesToDepthBuffer = false
        print.geometry!.materials = [pm]
        print.name = "print"
        root.addChildNode(print)
        root.addChildNode(SCNNode(geometry: liner.geometry(RiderModel.mat(NSColor(white: 0.035, alpha: 1), rough: 0.85))))
        return root
    }

    // MARK: Jersey collar (standing-body coordinates about the base of the neck)

    static let collarRest = V3(0, 0.655, -0.0085)
    static var collar: Sculpt.Shape {
        Sculpt.shape("collar", near: 0.0018, far: 0.0040) {
            Sculpt.mesh([-0.08, -0.05, -0.085], [0.08, 0.035, 0.085], cell: $0, uv: { _ in [0, 0] }) { p in
                let flare = 1 - p.y * 0.9                              // wider at the base
                let r = simd_length(SIMD2<Float>(p.x / (0.0585 * flare), p.z / (0.0640 * flare)))
                var d = abs((r - 1) * 0.060) - 0.0017
                let top: Float = 0.0150 - 0.0100 * Sculpt.step(0.0, 0.055, p.z)
                d = Sculpt.smax(d, p.y - top, 0.0025)
                d = Sculpt.smax(d, -0.040 - p.y, 0.002)
                let notch = 0.0010 + max(p.y + 0.016, 0) * 0.32         // zip pulled down a touch
                if p.z > 0 { d = Sculpt.smax(d, notch - abs(p.x), 0.002) }
                return d
            }
        }
    }

    // MARK: Glasses

    private static func lensPoint(_ a: Float, _ y: Float) -> V3 {
        [0.0835 * sin(a), y, 0.0070 + 0.1040 * cos(a) - 0.10 * max(0.012 - y, 0) * 0.9]
    }
    private static func lensTop(_ a: Float) -> Float { 0.0285 - 0.006 * a * a }
    private static func lensBottom(_ a: Float) -> Float {
        let x = abs(a), cheek: Float = -0.0245 + 0.030 * Sculpt.step(0.55, 1.18, x)
        return cheek + 0.019 * exp(-(x / 0.135) * (x / 0.135))         // notch over the nose
    }
    private static let lensGeometry: SCNGeometry = {
        var v: [SCNVector3] = [], n: [SCNVector3] = [], uv: [CGPoint] = [], idx: [UInt32] = []
        let nu = 48, nv = 8
        for j in 0...nv { for i in 0...nu {
            let a = (Float(i) / Float(nu) * 2 - 1) * 1.16, t = Float(j) / Float(nv)
            let y = lensTop(a) + (lensBottom(a) - lensTop(a)) * t
            v.append(SCNVector3(lensPoint(a, y))); n.append(SCNVector3(simd_normalize(V3(sin(a) * 1.1, (t < 0.5 ? 0.12 : 0.02) - t * 0.35, cos(a)))))
            uv.append(CGPoint(x: Double(i) / Double(nu), y: Double(t)))
        } }
        let w = UInt32(nu + 1)
        for j in 0..<UInt32(nv) { for i in 0..<UInt32(nu) { let a = j * w + i; idx += [a, a + w, a + 1, a + 1, a + w, a + w + 1] } }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n), SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }()
    private static let tints: [[(CGFloat, CGFloat, CGFloat)]] = [
        [(1.0, 0.52, 0.16), (0.86, 0.22, 0.38), (0.30, 0.16, 0.56)],       // sunset
        [(0.30, 0.86, 0.92), (0.12, 0.44, 0.86), (0.10, 0.12, 0.42)],      // ice blue
        [(0.72, 0.95, 0.36), (0.12, 0.62, 0.46), (0.05, 0.20, 0.30)],      // green
        [(0.36, 0.38, 0.42), (0.14, 0.15, 0.18), (0.05, 0.05, 0.07)],      // smoke
    ]

    static func glassesNode(tint: Int, frame: NSColor) -> SCNNode {
        let root = SCNNode()
        let lens = RiderModel.mat(.white, metal: 0.55, rough: 0.12)
        let stops = tints[tint % tints.count].map { NSColor(red: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
        lens.diffuse.contents = RiderModel.paint(256, 64) { c, w, h in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: stops.map(\.cgColor) as CFArray, locations: [0, 0.5, 1])!
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: .zero, options: [])
            c.setFillColor(NSColor(white: 1, alpha: 0.20).cgColor)          // a painted streak of sky across each side
            for x in [w * 0.27, w * 0.66] {
                c.move(to: CGPoint(x: x, y: h)); c.addLine(to: CGPoint(x: x + 20, y: h)); c.addLine(to: CGPoint(x: x + 4, y: 0)); c.addLine(to: CGPoint(x: x - 16, y: 0))
                c.fillPath()
            }
        }
        lens.clearCoat.contents = 1.0; lens.clearCoatRoughness.contents = 0.03
        lens.isDoubleSided = true
        let g = lensGeometry.copy() as! SCNGeometry
        g.materials = [lens]
        root.addChildNode(SCNNode(geometry: g))
        let fm = RiderModel.mat(frame, rough: 0.35)
        let steps = (0...16).map { (Float($0) / 8 - 1) * 1.16 }
        root.addChildNode(RiderModel.loftNode(steps.map { LoftRing(lensPoint($0, lensTop($0)), 0.0032, 0.0026) }, side: [0, 1, 0],
                                              segments: 8, subdiv: 2, mat: fm))
        root.addChildNode(RiderModel.loftNode(steps.map { LoftRing(lensPoint($0, lensBottom($0)), 0.0015, 0.0018) }, side: [0, 1, 0],
                                              segments: 6, subdiv: 2, mat: fm))
        for s: Float in [-1, 1] {
            let end = lensPoint(1.16 * s, 0.016)
            root.addChildNode(RiderModel.loftNode([LoftRing(end, 0.0070, 0.0018), LoftRing([0.0820 * s, 0.0150, 0.022], 0.0046, 0.0016),
                                                   LoftRing([0.0825 * s, 0.0125, -0.012], 0.0032, 0.0016)],
                                                  side: [0, 1, 0], segments: 8, subdiv: 3, mat: fm))
        }
        RiderModel.merge(root)
        return root
    }

    // MARK: Shoes (origin at the ankle, toe toward +z)

    private static func upper(_ p: V3) -> Float {
        typealias S = Sculpt
        var d = S.ellipsoid(p, [0, -0.052, -0.040], [0.0335, 0.040, 0.0370])                        // heel
        d = S.smin(d, S.limb(p, [0, -0.050, -0.020], [0, -0.062, 0.060], 0.0340, 0.0270), 0.02)     // instep
        d = S.smin(d, S.ellipsoid(p, [0, -0.0680, 0.0820], [0.0445, 0.0235, 0.0480]), 0.02)         // ball of the foot
        d = S.smin(d, S.ellipsoid(p, [0, -0.0730, 0.1220], [0.0350, 0.0170, 0.0360]), 0.02)         // toe
        d = S.smin(d, S.limb(p, [0, -0.040, -0.026], [0, 0.010, -0.014], 0.0345, 0.0375), 0.02)     // collar
        d = S.smin(d, S.limb(p, [0, -0.012, 0.018], [0, -0.034, 0.058], 0.0180, 0.0150), 0.02)      // tongue
        d = S.smax(d, p.y - (-0.006 + 0.30 * abs(p.z + 0.012)), 0.005)                              // cut round the ankle
        d = S.smax(d, -S.ellipsoid(p, [0, 0.006, -0.012], [0.0320, 0.030, 0.0380]), 0.004)
        return S.smax(d, -0.0865 - p.y, 0.005)
    }
    private static func sole(_ p: V3) -> Float {
        typealias S = Sculpt
        let half: Float = 0.030 + 0.0165 * S.step(-0.01, 0.075, p.z) - 0.020 * S.step(0.105, 0.155, p.z)
        let ends = max(p.z - 0.1555, -0.0745 - p.z)
        let outline = S.smax(abs(p.x) - half, ends, 0.030)
        var d = S.smax(outline, abs(p.y + 0.0875) - 0.0042, 0.003)
        d = S.smin(d, S.smax(S.smax(abs(p.x) - 0.024, abs(p.z + 0.045) - 0.018, 0.012), abs(p.y + 0.094) - 0.0055, 0.003), 0.004)
        return S.smin(d, S.smax(S.smax(abs(p.x) - 0.026, abs(p.z - 0.072) - 0.030, 0.014), abs(p.y + 0.0945) - 0.005, 0.003), 0.003)
    }
    static var shoeUpper: Sculpt.Shape {
        Sculpt.shape("shoe", near: 0.0024, far: 0.0052) {
            Sculpt.mesh([-0.055, -0.1, -0.09], [0.055, 0.03, 0.17], cell: $0, uv: axial(-0.055, -0.09, 0.17), upper)
        }
    }
    static var shoeSole: Sculpt.Shape {
        Sculpt.shape("sole", near: 0.0028, far: 0.0052) {
            Sculpt.mesh([-0.06, -0.112, -0.09], [0.06, -0.075, 0.17], cell: $0, uv: axial(-0.055, -0.09, 0.17), sole)
        }
    }
    /// White shoe with a coloured heel, a closure strap and seam lines. u goes round (0.5 = top), v heel to toe.
    static func shoeTexture(body: NSColor, accent: NSColor, dark: NSColor) -> NSImage {
        let b = Sculpt.rgb(body), a = Sculpt.rgb(accent), k = Sculpt.rgb(dark)
        return Sculpt.image(512, 512) { y, row in
            let z = -0.09 + (Float(y) + 0.5) / 512 * 0.26
            for x in 0..<512 {
                let ang = abs((Float(x) + 0.5) / 512 - 0.5) * 2 * .pi
                var c = b
                func line(_ d: Float, _ w: Float) -> Float { Sculpt.step(w, w * 0.4, abs(d)) }
                c = Sculpt.mix(c, a, Sculpt.step(0.0012, 0, z + 0.036 - 0.010 * cos(ang * 2)))          // heel cup
                c = Sculpt.mix(c, b * 0.72, line(z + 0.030 - 0.010 * cos(ang * 2), 0.0016))
                if ang < 0.62 { c = Sculpt.mix(c, k, Sculpt.step(0.62, 0.55, ang) * Sculpt.step(-0.022, -0.014, z) * Sculpt.step(0.066, 0.058, z) * 0.85) }  // tongue
                for z0 in [Float(0.012), 0.046] where ang < 1.5 {                                       // straps over it
                    c = Sculpt.mix(c, b * 0.93, Sculpt.step(0.0075, 0.0065, abs(z - z0)))
                    c = Sculpt.mix(c, b * 0.60, line(abs(z - z0) - 0.0072, 0.0011))
                }
                c = Sculpt.mix(c, b * 0.66, line(z - 0.092 - 0.012 * cos(ang), 0.0014))                 // toe cap seam
                if ang < 0.8, z > 0.074 && z < 0.094 { c = Sculpt.mix(c, k, 0.75 * Sculpt.step(0.55, 0.9, sin(z * 1900) * cos(ang * 22))) }   // mesh
                c = c * (1 - 0.35 * Sculpt.step(1.75, 2.25, ang))
                Sculpt.put(c, row + x * 4)
            }
        }
    }
    static func shoeNode(side s: Float, body: NSColor, accent: NSColor, texture: NSImage) -> SCNNode {
        let root = SCNNode()
        // Two dials on the outside
        for z: Float in [0.012, 0.046] {
            for (r, h, m) in [(CGFloat(0.0088), CGFloat(0.005), RiderModel.mat(NSColor(white: 0.09, alpha: 1), rough: 0.35)),
                              (0.0060, 0.0066, RiderModel.mat(accent, rough: 0.4))] {
                let dial = SCNNode(geometry: SCNCylinder(radius: r, height: h))
                dial.geometry!.materials = [m]
                let dir = simd_normalize(V3(0.80 * s, 0.60, 0.05))
                var p = V3(0, -0.055, z) + dir * 0.06
                for _ in 0..<12 { p -= dir * upper(p) }
                dial.simdPosition = p + dir * 0.001
                dial.simdOrientation = simd_quatf(from: [0, 1, 0], to: dir)
                root.addChildNode(dial)
            }
        }
        RiderModel.merge(root)
        root.addChildNode(SCNNode(geometry: shoeUpper.geometry(RiderModel.texMat(texture, rough: 0.34))))
        root.addChildNode(SCNNode(geometry: shoeSole.geometry(RiderModel.mat(NSColor(white: 0.045, alpha: 1), rough: 0.35))))
        return root
    }
}
