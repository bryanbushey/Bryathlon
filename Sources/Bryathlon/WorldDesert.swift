import AppKit
import SceneKit
import TrainerCore
import simd

/// Copper Springs: an invented high-desert basin (not a real place). Sand and red earth with dry washes, sagebrush,
/// cacti and boulders, banded mesas, a roadside settlement, power lines and ranch fencing. All generated in code.
@MainActor
enum DesertBuilder {
    static func add(to root: SCNNode, layout l: CourseLayout, rng: inout SeededRNG) {
        let lap = l.course.lapLengthM
        let site = SiteData.copperSprings(l)
        let terrain = Terrain(layout: l, site: site, desert: true)
        root.addChildNode(terrain.node())

        // Gravel shoulders from the edge line down onto the sand.
        let tan = SIMD4<Float>(0.78, 0.69, 0.56, 0)
        var shoulder = MeshBuf()
        shoulder.strip(l, from: 0, to: lap, profile: [(9.5, -0.33, 0), (6.4, -0.12, 0), (4.0, -0.012, 0)], color: tan, worldUV: true)
        shoulder.strip(l, from: 0, to: lap, profile: [(-4.0, -0.012, 0), (-6.4, -0.12, 0), (-9.5, -0.33, 0)], color: tan, worldUV: true)
        let gravel = ProcTex.painted(ProcTex.gravel, rough: 1, doubleSided: true)
        gravel.diffuse.contentsTransform = SCNMatrix4MakeScale(1 / 3.0, 1 / 3.0, 1)
        root.addChildNode(shoulder.node(gravel, shadows: false))

        root.addChildNode(SiteBuilder.build(site, terrain: terrain))
        root.addChildNode(furniture(l, terrain: terrain))
        root.addChildNode(landmarks(l, terrain: terrain))
        root.addChildNode(plants(l, terrain: terrain, site: site, rng: &rng))
        root.addChildNode(mesas(l, terrain: terrain, rng: &rng))
    }

    private static func turn(_ l: CourseLayout, _ m: Double) -> Double {
        let a = l.pose(at: m - 20), b = l.pose(at: m + 20)
        return remainder(b.heading - a.heading, 2 * .pi) / 40
    }

    // MARK: Roadside furniture

    /// Power line on the left, ranch fencing on the right, delineator posts, curve signs and a few billboards.
    private static func furniture(_ l: CourseLayout, terrain: Terrain) -> SCNNode {
        let lap = l.course.lapLengthM
        var m = MeshBuf()
        let wood = SIMD4<Float>(0.36, 0.27, 0.2, 0), weathered = SIMD4<Float>(0.44, 0.37, 0.3, 0), wire = SIMD4<Float>(0.08, 0.08, 0.09, 0)
        func ground(_ d: Double, _ lat: Double) -> SIMD3<Float> {
            let p = l.pose(at: d, lateral: lat)
            return [Float(p.x), Float(terrain.height(p.x, p.z)), Float(p.z)]
        }
        // Power poles with a crossarm and three sagging wires.
        let span = 55.0, poles = Int(lap / span)
        var tops: [[SIMD3<Float>]] = []
        for k in 0..<poles {
            let d = Double(k) * lap / Double(poles)
            let base = ground(d, 11.5), h = l.pose(at: d).heading
            let across = SIMD3<Float>(Float(cos(h)), 0, Float(-sin(h)))
            m.tube(base - [0, 0.5, 0], base + [0, 8.6, 0], r0: 0.15, r1: 0.1, sides: 6, color: wood)
            let arm = base + [0, 8.0, 0]
            m.tube(arm - across * 1.15, arm + across * 1.15, r0: 0.06, r1: 0.06, sides: 4, color: wood, cap: true)
            var t: [SIMD3<Float>] = []
            for o: Float in [-1.0, 0, 1.0] {
                let p = arm + across * o + [0, 0.07, 0]
                m.tube(p, p + [0, 0.16, 0], r0: 0.035, r1: 0.03, sides: 4, color: [0.75, 0.8, 0.8, 0])
                t.append(p + [0, 0.16, 0])
            }
            tops.append(t)
        }
        for k in 0..<poles {
            let a = tops[k], b = tops[(k + 1) % poles]
            for w in 0..<3 {
                var prev = a[w]
                for s in 1...4 {
                    let f = Float(s) / 4
                    var p = a[w] + (b[w] - a[w]) * f
                    p.y -= 0.9 * 4 * f * (1 - f)
                    m.tube(prev, p, r0: 0.018, r1: 0.018, sides: 3, color: wire)
                    prev = p
                }
            }
        }
        // Ranch fence on the right, in long runs with gaps: weathered posts and two rails.
        var d = 0.0
        while d < lap {
            let run = Noise.fbm(d / 700, 3.3, octaves: 2, seed: 231) > 0.47
            if run {
                let to = min(d + 240, lap)
                for rail: Float in [0.3, 0.75] {
                    m.strip(l, from: d, to: to, step: 4, profile: [(-12.9, rail, 0), (-12.9, rail + 0.13, 1)], color: weathered)
                }
                var q = d
                while q <= to {
                    let base = ground(q, -13.0), top = Float(l.pose(at: q).y) + 1.05
                    m.tube(base - [0, 0.3, 0], [base.x, max(top, base.y + 0.6), base.z], r0: 0.07, r1: 0.06, sides: 4, color: weathered, cap: true)
                    q += 4
                }
            }
            d += 240
        }
        // Delineator posts both sides.
        d = 0
        while d < lap {
            for side in [5.4, -5.4] {
                let p = l.pose(at: d, lateral: side)
                let base = SIMD3<Float>(Float(p.x), Float(p.y) - 0.25, Float(p.z))
                m.tube(base, base + [0, 1.15, 0], r0: 0.045, r1: 0.04, sides: 4, color: [0.9, 0.9, 0.88, 0], cap: true)
                m.tube(base + [0, 0.86, 0], base + [0, 1.0, 0], r0: 0.05, r1: 0.05, sides: 4, color: side > 0 ? [0.9, 0.7, 0.1, 0] : [0.85, 0.12, 0.1, 0])
            }
            d += 40
        }
        let node = SCNNode()
        node.addChildNode(m.node(ProcTex.painted(rough: 0.85, doubleSided: true)))

        // Curve warning signs ahead of the bends, and billboards (Bryathlon's own texts).
        let signs = [true, false].map { left -> SCNMaterial in ProcTex.cutout(curveSign(left: left), rough: 0.5) }
        var posts = MeshBuf()
        d = 100
        var lastSign = -1000.0
        while d < lap - 100 {
            let t = turn(l, d + 90)
            if abs(t) > 0.0022, d - lastSign > 500 {
                let base = ground(d, -6.6), h = Float(l.pose(at: d).heading)
                posts.tube(base - [0, 0.3, 0], base + [0, 2.1, 0], r0: 0.035, r1: 0.035, sides: 4, color: [0.5, 0.5, 0.5, 0])
                let plane = SCNPlane(width: 0.95, height: 0.95)
                plane.materials = [signs[t > 0 ? 0 : 1]]
                let s = SCNNode(geometry: plane)
                s.simdPosition = base + [0, 2.15, 0]
                s.simdOrientation = simd_quatf(angle: h + .pi, axis: [0, 1, 0])   // faces the oncoming rider
                node.addChildNode(s)
                lastSign = d
            }
            d += 20
        }
        let texts: [(Double, String, NSColor, NSColor)] = [
            (90, "COPPER SPRINGS", NSColor(red: 0.16, green: 0.36, blue: 0.3, alpha: 1), NSColor(red: 0.98, green: 0.93, blue: 0.8, alpha: 1)),
            (5300, "RIDE ON", NSColor(red: 0.26, green: 0.56, blue: 0.78, alpha: 1), .white),
            (11_900, "LAST WATER 5 KM", NSColor(red: 0.95, green: 0.9, blue: 0.75, alpha: 1), NSColor(red: 0.55, green: 0.15, blue: 0.1, alpha: 1)),
        ]
        for (at, text, bg, fg) in texts {
            let base = ground(at, -15), h = Float(l.pose(at: at).heading)
            let box = SCNBox(width: 9.6, height: 1.8, length: 0.12, chamferRadius: 0)
            let face = WorldController.mat(.white, rough: 0.6)
            face.diffuse.contents = ProcTex.board(text, bg: bg, fg: fg)
            let back = WorldController.mat(NSColor(white: 0.35, alpha: 1))
            box.materials = [back, back, face, back, back, back]   // the back (-z) face carries the text
            let b = SCNNode(geometry: box)
            b.simdPosition = base + [0, 4.2, 0]
            b.simdOrientation = simd_quatf(angle: h - 0.25, axis: [0, 1, 0])
            node.addChildNode(b)
            let right = SIMD3<Float>(cos(h - 0.25), 0, -sin(h - 0.25))
            for o: Float in [-3.6, 3.6] {
                posts.tube(base + right * o - [0, 0.5, 0], base + right * o + [0, 3.4, 0], r0: 0.12, r1: 0.12, sides: 5, color: [0.4, 0.31, 0.24, 0])
            }
        }
        node.addChildNode(posts.node(ProcTex.painted(rough: 0.7)))
        return node
    }

    /// A yellow diamond with a bending arrow (drawn here; not a copy of any agency's artwork).
    private static func curveSign(left: Bool) -> CGImage {
        ProcTex.draw(128, 128) { c, w, h in
            c.translateBy(x: w / 2, y: h / 2)
            if left { c.scaleBy(x: -1, y: 1) }
            c.saveGState()
            c.rotate(by: .pi / 4)
            let s = w * 0.66
            c.setFillColor(NSColor(white: 0.08, alpha: 1).cgColor)
            c.fill(CGRect(x: -s / 2, y: -s / 2, width: s, height: s))
            c.setFillColor(NSColor(red: 0.98, green: 0.8, blue: 0.1, alpha: 1).cgColor)
            c.fill(CGRect(x: -s / 2 + 4, y: -s / 2 + 4, width: s - 8, height: s - 8))
            c.restoreGState()
            c.setStrokeColor(NSColor(white: 0.08, alpha: 1).cgColor)
            c.setLineWidth(9); c.setLineCap(.butt)
            c.move(to: CGPoint(x: -10, y: -30))
            c.addQuadCurve(to: CGPoint(x: 16, y: 22), control: CGPoint(x: -12, y: 8))
            c.strokePath()
            c.setFillColor(NSColor(white: 0.08, alpha: 1).cgColor)
            c.move(to: CGPoint(x: 30, y: 34)); c.addLine(to: CGPoint(x: 4, y: 30)); c.addLine(to: CGPoint(x: 24, y: 10)); c.fillPath()
        }
    }

    // MARK: Landmarks

    /// A water tower and a wind pump by the settlement, a second wind pump out at the ranch.
    private static func landmarks(_ l: CourseLayout, terrain: Terrain) -> SCNNode {
        var m = MeshBuf()
        func spot(_ d: Double, _ lat: Double) -> simd_float4x4 {
            let p = l.pose(at: d, lateral: lat)
            return .place([Float(p.x), Float(terrain.height(p.x, p.z)), Float(p.z)], yaw: Float(p.heading))
        }
        // Water tower: a banded tank with a conical roof on braced legs.
        var tower = MeshBuf()
        let steel = SIMD4<Float>(0.86, 0.87, 0.84, 0), rust = SIMD4<Float>(0.62, 0.4, 0.28, 0), dark = SIMD4<Float>(0.3, 0.3, 0.32, 0)
        for k in 0..<4 {
            let a = Float(k) * .pi / 2 + .pi / 4
            let foot = SIMD3<Float>(cos(a) * 3.4, -0.5, sin(a) * 3.4), top = SIMD3<Float>(cos(a) * 2.4, 11, sin(a) * 2.4)
            tower.tube(foot, top, r0: 0.14, r1: 0.12, sides: 5, color: dark)
            let a2 = a + .pi / 2
            let foot2 = SIMD3<Float>(cos(a2) * 3.4, -0.5, sin(a2) * 3.4), top2 = SIMD3<Float>(cos(a2) * 2.4, 11, sin(a2) * 2.4)
            tower.tube(foot + (top - foot) * 0.15, foot2 + (top2 - foot2) * 0.55, r0: 0.04, r1: 0.04, sides: 3, color: dark)
            tower.tube(foot2 + (top2 - foot2) * 0.15, foot + (top - foot) * 0.55, r0: 0.04, r1: 0.04, sides: 3, color: dark)
        }
        tower.tube([0, 10.8, 0], [0, 11.3, 0], r0: 3.3, r1: 3.3, sides: 16, color: rust)
        tower.tube([0, 11.3, 0], [0, 15.2, 0], r0: 3.3, r1: 3.3, sides: 16, color: steel)
        tower.tube([0, 13.1, 0], [0, 13.3, 0], r0: 3.34, r1: 3.34, sides: 16, color: rust)
        tower.tube([0, 15.2, 0], [0, 16.9, 0], r0: 3.5, r1: 0.1, sides: 16, color: [0.5, 0.3, 0.24, 0], cap: true)
        tower.tube([0, -0.5, 0], [0, 10.8, 0], r0: 0.25, r1: 0.25, sides: 6, color: dark)   // riser pipe
        m.append(tower, spot(330, 52))

        // Wind pump: a lattice mast, a many-bladed wheel and a tail vane.
        var pump = MeshBuf()
        let galv = SIMD4<Float>(0.7, 0.72, 0.72, 0)
        for k in 0..<4 {
            let a = Float(k) * .pi / 2 + .pi / 4
            let foot = SIMD3<Float>(cos(a) * 1.5, -0.4, sin(a) * 1.5), top = SIMD3<Float>(cos(a) * 0.22, 9, sin(a) * 0.22)
            pump.tube(foot, top, r0: 0.05, r1: 0.04, sides: 4, color: galv)
            let a2 = a + .pi / 2
            for f: Float in [0.2, 0.45, 0.7] {
                let p = foot + (top - foot) * f
                let q = SIMD3<Float>(cos(a2) * 1.5, -0.4, sin(a2) * 1.5) + (SIMD3<Float>(cos(a2) * 0.22, 9, sin(a2) * 0.22) - SIMD3<Float>(cos(a2) * 1.5, -0.4, sin(a2) * 1.5)) * f
                pump.tube(p, q, r0: 0.025, r1: 0.025, sides: 3, color: galv)
            }
        }
        let hub = SIMD3<Float>(0, 9.3, 0.5)
        pump.tube([0, 9.3, -0.2], hub, r0: 0.08, r1: 0.08, sides: 5, color: dark, cap: true)
        for k in 0..<14 {
            let a = Float(k) / 14 * 2 * .pi, b = a + 0.3
            let i0 = SIMD3<Float>(cos(a) * 0.35, sin(a) * 0.35, 0), o0 = SIMD3<Float>(cos(a) * 1.55, sin(a) * 1.55, 0)
            let o1 = SIMD3<Float>(cos(b) * 1.55, sin(b) * 1.55, 0.18), i1 = SIMD3<Float>(cos(b) * 0.35, sin(b) * 0.35, 0.05)
            pump.face(hub + i0, hub + o0, hub + o1, hub + i1, galv)
        }
        pump.face([0, 9.0, -0.3], [0, 8.75, -2.4], [0, 9.85, -2.4], [0, 9.6, -0.3], [0.7, 0.2, 0.15, 0])   // tail vane
        pump.tube([-0.9, -0.2, 1.6], [-0.9, 0.9, 1.6], r0: 1.2, r1: 1.2, sides: 12, color: galv)              // stock tank
        m.append(pump, spot(470, -46))
        m.append(pump, spot(8650, 88) * simd_float4x4(simd_quatf(angle: 1.1, axis: [0, 1, 0])))
        return m.node(ProcTex.painted(rough: 0.6, metal: 0.2, doubleSided: true))
    }

    // MARK: Plants and rocks

    private static func plants(_ l: CourseLayout, terrain: Terrain, site: SiteData, rng: inout SeededRNG) -> SCNNode {
        let lap = l.course.lapLengthM
        let sageTints: [SIMD3<Float>] = [[0.4, 0.45, 0.27], [0.5, 0.52, 0.36], [0.3, 0.38, 0.18], [0.56, 0.48, 0.26], [0.36, 0.4, 0.2]]
        let rockTints: [SIMD3<Float>] = [[0.86, 0.6, 0.45], [0.72, 0.52, 0.42], [0.95, 0.76, 0.57], [0.8, 0.52, 0.38]]
        var green = Planting(), rocks = Planting(), grass = Tufts()
        for _ in 0..<170_000 where green.count + rocks.count < 30_000 {
            let m = Double.random(in: 0..<lap, using: &rng)
            let side: Double = Bool.random(using: &rng) ? 1 : -1
            // Denser close to the road, where it is seen.
            let p = l.pose(at: m, lateral: side * (7 + pow(Double.random(in: 0...1, using: &rng), 1.7) * 280))
            let d = terrain.nearest(p.x, p.z, cap: 400).d
            guard d > 6.8, !site.blocked(p.x, p.z) else { continue }
            let detail = d < 45 ? 2 : d < 130 ? 1 : 0
            let cell = Int(m / 400) * 4 + detail
            let wash = terrain.wash(p.x, p.z)
            let lush = Noise.fbm(p.x / 150, p.z / 150, octaves: 2, seed: 221) + wash * 0.25   // scrub gathers along the washes
            guard Float.random(in: 0.25...0.8, using: &rng) < lush else { continue }
            let pos = SIMD3<Float>(Float(p.x), Float(terrain.height(p.x, p.z)) - 0.05, Float(p.z))
            let pick = Float.random(in: 0...1, using: &rng)
            let jitter = SIMD3<Float>(repeating: 1) + SIMD3<Float>.random(in: -0.08...0.08, using: &rng)
            if pick < 0.6 {
                green.add(.sage, cell: cell, at: pos, detail: detail, scale: Float.random(in: 0.7...1.6, using: &rng),
                          tint: sageTints.randomElement(using: &rng)! * jitter, rng: &rng)
            } else if pick < 0.78 {
                // Rocks come in scatters: one large, a few small around it.
                let tint = rockTints.randomElement(using: &rng)! * jitter
                let big = pow(Float.random(in: 0...1, using: &rng), 3) * 2.8 + 0.5
                rocks.add(.rock, cell: cell, at: pos, detail: detail, scale: big, tint: tint, rng: &rng)
                for _ in 0..<(detail == 0 ? 0 : Int.random(in: 0...3, using: &rng)) {
                    let o = SIMD3<Float>(Float.random(in: -1...1, using: &rng), 0, Float.random(in: -1...1, using: &rng)) * (big * 1.6 + 0.8)
                    let q = pos + o
                    rocks.add(.rock, cell: cell, at: [q.x, Float(terrain.height(Double(q.x), Double(q.z))) - 0.05, q.z], detail: 1,
                              scale: Float.random(in: 0.25...0.6, using: &rng), tint: tint, rng: &rng)
                }
            } else if pick < 0.9, d > 9 {
                green.add(.saguaro, cell: cell, at: pos, detail: detail, scale: Float.random(in: 0.75...1.25, using: &rng),
                          tint: SIMD3(repeating: 1) * jitter, rng: &rng)
            } else if d > 9 {
                green.add(.joshua, cell: cell, at: pos, detail: detail, scale: Float.random(in: 0.8...1.4, using: &rng),
                          tint: SIMD3(repeating: 1) * jitter, rng: &rng)
            }
        }
        // Dry bunch grass, thickest along the shoulders.
        var m = 0.0
        while m < lap {
            for side in [1.0, -1.0] {
                let p = l.pose(at: m + Double.random(in: 0...0.9, using: &rng),
                               lateral: side * (5.6 + pow(Double.random(in: 0...1, using: &rng), 2.2) * 26))
                guard !site.blocked(p.x, p.z), terrain.nearest(p.x, p.z, cap: 60).d > 5.2 else { continue }
                let shade = Float.random(in: 0.8...1.1, using: &rng)
                grass.add(cell: Int(m / 400), at: [Float(p.x), Float(terrain.height(p.x, p.z)) - 0.03, Float(p.z)],
                          size: Float.random(in: 0.3...0.75, using: &rng), tint: [shade, shade, shade * 0.92], rng: &rng)
            }
            m += 0.8
        }
        let node = SCNNode()
        // Far plants cast no shadows; detailed patches swap to rough stand-ins a few hundred metres from the camera.
        let swap: (Int) -> CGFloat? = { $0 % 4 == 2 ? 340 : $0 % 4 == 1 ? 560 : nil }
        node.addChildNode(green.node(ProcTex.painted(rough: 0.9), shadows: { $0 % 4 != 0 }, swapAt: swap))
        node.addChildNode(rocks.node(ProcTex.triplanar(ProcTex.rock, metres: 2.6, rough: 1), shadows: { $0 % 4 != 0 }, swapAt: swap))
        node.addChildNode(grass.node(ProcTex.cutout(ProcTex.tuftDry)))
        return node
    }

    // MARK: Mesas

    /// A flat-topped butte: scree skirt, fluted cliff with ledges, cap rock; colours banded like bedded sandstone.
    static func mesa(radius R: Float, height H: Float, seed: UInt32) -> MeshBuf {
        var m = MeshBuf()
        let segs = 30
        // (height fraction, radius factor, cliff?) from the foot of the scree to the rim.
        let rings: [(Float, Float, Bool)] = [(0, 1.95, false), (0.12, 1.6, false), (0.3, 1.28, false), (0.42, 1.1, false),
                                             (0.46, 1.0, true), (0.58, 0.985, true), (0.6, 0.955, true), (0.74, 0.945, true),
                                             (0.76, 0.915, true), (0.93, 0.905, true), (0.95, 0.87, true), (1.0, 0.86, true)]
        let bands: [SIMD3<Float>] = [[0.92, 0.48, 0.32], [1.0, 0.62, 0.42], [0.8, 0.4, 0.29], [1.0, 0.7, 0.5], [0.86, 0.45, 0.3], [1.0, 0.8, 0.6]]
        let scree = SIMD3<Float>(0.9, 0.66, 0.48)
        for (ri, ring) in rings.enumerated() {
            for s in 0..<segs {
                let a = Float(s) / Float(segs) * 2 * .pi
                let outline = Noise.fbm(Double(cos(a)) * 1.3 + 5, Double(sin(a)) * 1.3 + 5, octaves: 3, seed: seed)   // plan shape
                let flute = Noise.value(Double(s) * 0.9, 0.5, seed: seed &+ 3)                                         // vertical ribs
                var r = R * ring.1 * (0.72 + 0.56 * outline)
                if ring.2 { r *= 0.94 + 0.12 * flute } else { r *= 0.95 + 0.1 * Noise.hash(s, ri, seed) }
                let y = H * ring.0 + (ring.2 ? 0 : (Noise.hash(s, ri + 20, seed) - 0.5) * H * 0.04)
                let band = bands[min(max(ri - 4, 0), bands.count * 2) / 2 % bands.count]
                let c = ring.2 ? band * (0.88 + 0.2 * flute) : simd_mix(scree, bands[0], SIMD3(repeating: ring.0 * 1.2))
                m.vertex([cos(a) * r, y, sin(a) * r], [0, 1, 0], SIMD4(c, 0))
            }
        }
        for ri in 0..<(rings.count - 1) {
            for s in 0..<segs {
                let a = UInt32(ri * segs + s), b = UInt32(ri * segs + (s + 1) % segs), c = a + UInt32(segs), d = b + UInt32(segs)
                m.tri(a, c, b); m.tri(b, c, d)
            }
        }
        let top = m.vertex([0, H * 1.01, 0], [0, 1, 0], SIMD4(bands[5] * 0.95, 0))
        let last = UInt32((rings.count - 1) * segs)
        for s in 0..<segs { m.tri(top, last + UInt32((s + 1) % segs), last + UInt32(s)) }
        m.orient(from: 0, away: [0, H * 0.3, 0])
        return m.flatShaded()
    }

    /// Mesas and spires around the basin and a few inside the loop, well away from the road.
    private static func mesas(_ l: CourseLayout, terrain: Terrain, rng: inout SeededRNG) -> SCNNode {
        let b = l.bounds
        let cx = (b.minX + b.maxX) / 2, cz = (b.minZ + b.maxZ) / 2
        let radius = max(b.maxX - b.minX, b.maxZ - b.minZ) / 2
        var all = MeshBuf()
        var placed: [(SIMD2<Double>, Double)] = []
        func place(_ x: Double, _ z: Double, r: Float, h: Float, seed: UInt32) {
            guard terrain.nearest(x, z, cap: 640).d > Double(r) * 2.1 + 60 else { return }
            guard placed.allSatisfy({ simd_distance($0.0, SIMD2(x, z)) > $0.1 + Double(r) * 1.6 }) else { return }
            placed.append((SIMD2(x, z), Double(r) * 2))
            let y = Float(terrain.open(x, z)) - h * 0.04
            all.append(mesa(radius: r, height: h, seed: seed),
                       .place([Float(x), y, Float(z)], yaw: Float.random(in: 0...6.28, using: &rng),
                              scale: [1, 1, Float.random(in: 0.6...1.3, using: &rng)]))
        }
        for k in 0..<22 {   // the rim of the basin
            let ang = Double(k) / 22 * 2 * .pi + Double.random(in: -0.12...0.12, using: &rng)
            let dist = radius + Double.random(in: 450...1900, using: &rng)
            place(cx + cos(ang) * dist, cz + sin(ang) * dist, r: Float.random(in: 110...330, using: &rng),
                  h: Float.random(in: 70...190, using: &rng), seed: UInt32(k) &* 17 &+ 5)
        }
        for k in 0..<40 {   // buttes and spires, inside the loop too
            let ang = Double.random(in: 0...(2 * .pi), using: &rng)
            let dist = radius * Double.random(in: 0.05...1.25, using: &rng)
            let spire = k % 3 == 0
            place(cx + cos(ang) * dist, cz + sin(ang) * dist, r: spire ? Float.random(in: 14...28, using: &rng) : Float.random(in: 40...110, using: &rng),
                  h: spire ? Float.random(in: 45...90, using: &rng) : Float.random(in: 35...85, using: &rng), seed: UInt32(k) &* 31 &+ 900)
        }
        return all.node(ProcTex.triplanar(ProcTex.rock, metres: 26, rough: 1))
    }
}
