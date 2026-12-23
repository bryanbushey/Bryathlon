import AppKit
import SceneKit
import TrainerCore
import simd

/// Green, hilly scenery for real circuits (Lime Rock Park, the Nordschleife). With site data (map + elevation grid)
/// the valley, ridges, buildings, paddocks, roads and ponds are where they really are; without it, generic rolling
/// parkland. Trackside furniture (kerbs, Armco, fences, gravel, tyre walls, marshal posts) follows the corners.
@MainActor
enum ParklandBuilder {
    static func add(to root: SCNNode, layout l: CourseLayout, rng: inout SeededRNG) {
        let course = l.course
        let lap = course.lapLengthM
        let long = lap > 5000
        let site = SiteData.forCourse(course, scale: l.outlineScale)
        let terrain = Terrain(layout: l, site: site)
        // Armco distance from the centre line: the Nordschleife's rails run close to the road, with the woods behind.
        let barrier = long ? 9.0 : 13.5

        // Grass verges right up to the road, dropping slightly onto the terrain (same grass, same world-space pattern).
        let mown = SIMD4<Float>(0.29, 0.45, 0.16, 0)
        var verge = MeshBuf()
        verge.strip(l, from: 0, to: lap, profile: [(9.5, -0.32, 0), (6.5, -0.15, 0), (4.0, -0.015, 0)], color: mown, worldUV: true)
        verge.strip(l, from: 0, to: lap, profile: [(-4.0, -0.015, 0), (-6.5, -0.15, 0), (-9.5, -0.32, 0)], color: mown, worldUV: true)
        root.addChildNode(verge.node(Terrain.grassMaterial, shadows: false))
        root.addChildNode(terrain.node())

        root.addChildNode(kerbsAndRunOff(l, barrier: barrier, gravel: !long))
        root.addChildNode(armco(l, lat: barrier, rails: long ? 2 : 1))

        // Start/finish line and grid slots.
        let start = l.pose(at: 0)
        let line = SCNNode(geometry: SCNBox(width: 8, height: 0.02, length: 1.2, chamferRadius: 0))
        let chequer = WorldController.mat(.white, rough: 0.6)
        chequer.diffuse.contents = ProcTex.draw(128, 24) { c, w, h in
            for i in 0..<16 { for j in 0..<3 {
                c.setFillColor((i + j) % 2 == 0 ? NSColor(white: 0.06, alpha: 1).cgColor : NSColor(white: 0.92, alpha: 1).cgColor)
                c.fill(CGRect(x: CGFloat(i) * w / 16, y: CGFloat(j) * h / 3, width: w / 16, height: h / 3))
            } }
        }
        line.geometry!.materials = [chequer]
        line.simdPosition = [Float(start.x), Float(start.y) + 0.012, Float(start.z)]
        line.simdOrientation = simd_quatf(angle: Float(start.heading), axis: [0, 1, 0])
        root.addChildNode(line)
        var paint = MeshBuf()
        let white = SIMD4<Float>(0.86, 0.86, 0.84, 0)
        for k in 0..<(long ? 0 : 12) {
            let m = lap - 10 - Double(k) * 8, lat = k % 2 == 0 ? 1.8 : -1.8
            paint.strip(l, from: m, to: m + 0.14, step: 0.14, profile: [(lat + 1.1, 0.014, 0), (lat - 1.1, 0.014, 1)], color: white)
            for s in [1.1, -1.1] {
                paint.strip(l, from: m - 1.0, to: m, step: 1.0, profile: [(lat + s + 0.07, 0.014, 0), (lat + s - 0.07, 0.014, 1)], color: white)
            }
        }
        if !paint.isEmpty { root.addChildNode(paint.node(ProcTex.painted(rough: 0.6, doubleSided: true), shadows: false)) }

        // Outside of the start straight: catch fence on a low wall.
        let b = l.bounds
        let centre = SIMD2((b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2)
        let left = SIMD2(cos(start.heading), -sin(start.heading))   // +lateral is the rider's left
        let insideLat: Double = simd_dot(left, centre - SIMD2(start.x, start.z)) > 0 ? 1 : -1
        root.addChildNode(catchFence(l, from: -260, to: 140, lateral: -insideLat * (barrier + 0.7)))
        root.addChildNode(boards(l, region: site?.region ?? "LAKEVILLE CT", lateral: barrier - 0.15))
        root.addChildNode(marshalPosts(l, terrain: terrain, lateral: barrier + 2.4))

        if let site {
            root.addChildNode(SiteBuilder.build(site, terrain: terrain))
        } else {
            root.addChildNode(grandstand(l, at: 40, lateral: -insideLat * 19, facing: insideLat))
        }
        root.addChildNode(forest(l, terrain: terrain, site: site, barrier: barrier, rng: &rng))
    }

    // MARK: Kerbs, run-off, barriers, fences, boards

    /// Turn rate (rad/m) at `m`; positive = turning left.
    private static func turn(_ l: CourseLayout, _ m: Double) -> Double {
        let a = l.pose(at: m - 8), b = l.pose(at: m + 8)
        return remainder(b.heading - a.heading, 2 * .pi) / 16
    }

    /// Stretches of the lap that turn harder than `rate`: (from, to, direction, peak rate).
    private static func corners(_ l: CourseLayout, rate: Double) -> [(from: Double, to: Double, left: Bool, peak: Double)] {
        var out: [(from: Double, to: Double, left: Bool, peak: Double)] = []
        var m = 0.0, begin: Double?, peak = 0.0, sign = 1.0
        while m <= l.course.lapLengthM {
            let t = turn(l, m)
            if abs(t) > rate, begin == nil || t * sign > 0 {
                if begin == nil { begin = m; sign = t > 0 ? 1 : -1; peak = 0 }
                peak = max(peak, abs(t))
            } else if let s = begin {
                out.append((s, m, sign > 0, peak)); begin = nil
                continue   // look at this point again: it may start a turn the other way
            }
            m += 5
        }
        if let s = begin { out.append((s, l.course.lapLengthM, sign > 0, peak)) }
        return out
    }

    /// Sloped red-and-white kerbs on the inside of each bend and on the outside of the tight ones, with a gravel trap
    /// and a tyre wall in front of the Armco there.
    private static func kerbsAndRunOff(_ l: CourseLayout, barrier: Double, gravel wantGravel: Bool) -> SCNNode {
        var kerbs = MeshBuf(), gravel = MeshBuf(), tyres = MeshBuf()
        func kerb(_ from: Double, _ to: Double, side s: Double) {
            let p: [(lat: Double, dy: Float, u: Float)] = [(5.2, -0.02, 1), (5.0, 0.065, 0.88), (4.2, 0.04, 0.12), (3.98, 0.012, 0)]
            let prof = s > 0 ? p : p.reversed().map { (lat: -$0.lat, dy: $0.dy, u: $0.u) }
            kerbs.strip(l, from: from, to: to, step: 2.5, profile: prof, vMetres: 2)
        }
        let black = SIMD4<Float>(0.07, 0.07, 0.075, 0), painted = [SIMD4<Float>(0.8, 0.8, 0.78, 0), SIMD4<Float>(0.7, 0.1, 0.08, 0)]
        for c in corners(l, rate: 0.012) {
            let inside: Double = c.left ? 1 : -1
            kerb(c.from - 12, c.to + 8, side: inside)
            guard c.peak > 0.02 else { continue }
            kerb((c.from + c.to) / 2, c.to + 30, side: -inside)   // exit kerb
            if wantGravel {
                let o = -inside
                let p: [(lat: Double, dy: Float, u: Float)] = [(barrier - 1.7, -0.25, 0), (9.5, -0.27, 0), (5.3, -0.05, 0)]
                let prof = o > 0 ? p : p.reversed().map { (lat: -$0.lat, dy: $0.dy, u: $0.u) }
                gravel.strip(l, from: c.from - 25, to: c.to + 15, profile: prof, worldUV: true)
            }
            // Tyre wall: two staggered rows, every sixth stack painted.
            var m = c.from - 10, k = 0
            while m < c.to + 10 {
                for row in 0..<2 {
                    let p = l.pose(at: m + Double(row) * 0.33, lateral: -inside * (barrier - 0.8 - Double(row) * 0.62))
                    let base = SIMD3<Float>(Float(p.x), Float(p.y) - 0.3, Float(p.z))
                    let col = (k / 2) % 6 == 0 ? painted[(k / 12) % 2] : black
                    tyres.tube(base, base + [0, 1.25, 0], r0: 0.33, r1: 0.33, sides: 8, color: col, cap: true)
                }
                m += 0.66; k += 2
            }
        }
        let node = SCNNode()
        if !kerbs.isEmpty { node.addChildNode(kerbs.node(ProcTex.painted(ProcTex.kerb, rough: 0.6, doubleSided: true), shadows: false)) }
        if !gravel.isEmpty {
            let m = ProcTex.painted(ProcTex.gravel, rough: 1, doubleSided: true)
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(1 / 3.0, 1 / 3.0, 1)
            node.addChildNode(gravel.node(m, shadows: false))
        }
        if !tyres.isEmpty { node.addChildNode(tyres.node(ProcTex.painted(rough: 0.92))) }
        return node
    }

    /// Armco: W-profile galvanised rails (one or two high) on posts, both sides of the whole lap.
    private static func armco(_ l: CourseLayout, lat: Double, rails: Int) -> SCNNode {
        var rail = MeshBuf(), posts = MeshBuf()
        let lap = l.course.lapLengthM
        let steel = SIMD4<Float>(0.74, 0.76, 0.78, 0), post = SIMD4<Float>(0.42, 0.43, 0.44, 0)
        let wave: [(Double, Float)] = [(0, 0), (1, 0.05), (1, 0.12), (0, 0.16), (1, 0.2), (1, 0.27), (0, 0.32)]
        for side in [1.0, -1.0] {
            for r in 0..<rails {
                let y0 = Float(0.1 + Double(r) * 0.35)
                rail.strip(l, from: 0, to: lap, profile: wave.map { (lat: side * (lat - $0.0 * 0.06), dy: y0 + $0.1, u: $0.1) },
                           color: steel)
            }
            let top = Float(0.1 + Double(rails) * 0.35)
            for i in 0..<l.count {
                let p = l.pose(at: Double(i) * l.spacing, lateral: side * (lat + 0.07))
                let base = SIMD3<Float>(Float(p.x), Float(p.y) - 0.5, Float(p.z))
                posts.tube(base, base + [0, top + 0.5, 0], r0: 0.06, r1: 0.06, sides: 4, color: post)
            }
        }
        let node = SCNNode()
        node.addChildNode(rail.node(ProcTex.painted(rough: 0.4, metal: 0.8, doubleSided: true)))
        node.addChildNode(posts.node(ProcTex.painted(rough: 0.6, metal: 0.5), shadows: false))
        return node
    }

    /// Marshal posts every few hundred metres: a small orange-and-white hut behind the rail with a flag pole.
    private static func marshalPosts(_ l: CourseLayout, terrain: Terrain, lateral: Double) -> SCNNode {
        var m = MeshBuf()
        let lap = l.course.lapLengthM
        let gap = lap > 5000 ? 520.0 : 300.0
        let orange = SIMD4<Float>(0.92, 0.42, 0.08, 0), white = SIMD4<Float>(0.9, 0.9, 0.88, 0), dark = SIMD4<Float>(0.2, 0.22, 0.25, 0)
        var d = gap * 0.6, k = 0
        while d < lap - 60 {
            let side: Double = turn(l, d) > 0 ? -1 : 1   // outside of the bend, where marshals can see
            let p = l.pose(at: d, lateral: side * lateral)
            let y = Float(terrain.height(p.x, p.z))
            var hut = MeshBuf()
            hut.box(center: [0, 0.15, 0], size: [2.6, 0.3, 2.2], color: dark)          // plinth
            hut.box(center: [0, 0.85, 0], size: [2.2, 1.1, 1.8], color: orange)
            hut.box(center: [0, 1.85, 0], size: [2.2, 0.9, 1.8], color: white)
            hut.box(center: [0, 2.38, 0.15], size: [2.7, 0.14, 2.4], color: dark)      // roof
            hut.box(center: [0, 1.85, 0.905], size: [1.6, 0.6, 0.02], color: [0.12, 0.17, 0.22, 0])   // window to the track
            hut.tube([1.5, 0, 0.9], [1.5, 3.6, 0.9], r0: 0.04, r1: 0.03, sides: 5, color: white)
            let flag: SIMD4<Float> = k % 3 == 0 ? [0.95, 0.85, 0.1, 0] : k % 3 == 1 ? [0.1, 0.55, 0.2, 0] : [0.2, 0.35, 0.8, 0]
            hut.box(center: [1.95, 3.25, 0.9], size: [0.9, 0.6, 0.03], color: flag)
            // The window faces the track.
            m.append(hut, .place([Float(p.x), y, Float(p.z)], yaw: Float(p.heading) + (side > 0 ? -.pi / 2 : .pi / 2)))
            d += gap; k += 1
        }
        return m.node(ProcTex.painted(rough: 0.7, doubleSided: true))
    }

    private static func catchFence(_ l: CourseLayout, from: Double, to: Double, lateral: Double) -> SCNNode {
        var verts: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [Int32] = []
        var wallV: [SCNVector3] = [], wallI: [Int32] = []
        var d = from, k: Int32 = 0
        while d <= to {
            let p = l.pose(at: d, lateral: lateral)
            verts += [SCNVector3(p.x, p.y + 0.9, p.z), SCNVector3(p.x, p.y + 4.6, p.z)]
            uvs += [CGPoint(x: (d - from) / 1.2, y: 0), CGPoint(x: (d - from) / 1.2, y: 3.7 / 1.2)]
            wallV += [SCNVector3(p.x, p.y - 0.3, p.z), SCNVector3(p.x, p.y + 0.9, p.z)]
            if d > from { idx += [k - 2, k, k - 1, k - 1, k, k + 1]; wallI += [k - 2, k, k - 1, k - 1, k, k + 1] }
            k += 2; d += 2
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(textureCoordinates: uvs)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = ProcTex.chainLink
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.metalness.contents = 0.6; m.roughness.contents = 0.4
        m.isDoubleSided = true
        m.transparencyMode = .aOne
        m.blendMode = .alpha
        g.materials = [m]
        let node = SCNNode()
        let mesh = SCNNode(geometry: g)
        mesh.castsShadow = false
        node.addChildNode(mesh)
        let wall = SCNGeometry(sources: [SCNGeometrySource(vertices: wallV)],
                               elements: [SCNGeometryElement(indices: wallI, primitiveType: .triangles)])
        let concrete = WorldController.mat(NSColor(white: 0.8, alpha: 1), rough: 0.9)
        concrete.isDoubleSided = true
        wall.materials = [concrete]
        node.addChildNode(SCNNode(geometry: wall))
        // posts
        var posts = MeshBuf()
        d = from
        while d <= to {
            let p = l.pose(at: d, lateral: lateral)
            let base = SIMD3<Float>(Float(p.x), Float(p.y) - 0.3, Float(p.z))
            posts.tube(base, base + [0, 4.95, 0], r0: 0.05, r1: 0.05, sides: 5, color: [0.5, 0.5, 0.52, 0])
            d += 4
        }
        node.addChildNode(posts.node(ProcTex.painted(rough: 0.4, metal: 0.7), shadows: false))
        return node
    }

    /// Advertising boards on the Armco at the corners (Bryathlon's own texts only).
    private static func boards(_ l: CourseLayout, region: String, lateral: Double) -> SCNNode {
        let node = SCNNode()
        let texts = [("BRYATHLON", NSColor(red: 0.26, green: 0.56, blue: 0.78, alpha: 1), NSColor.white),
                     ("RIDE ON", NSColor.white, NSColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1)),
                     (region, NSColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1), NSColor(red: 1, green: 0.8, blue: 0.2, alpha: 1)),
                     ("FTP", NSColor(red: 0.9, green: 0.35, blue: 0.1, alpha: 1), NSColor.white)]
        let mats = texts.map { t -> SCNMaterial in
            let m = WorldController.mat(.white, rough: 0.6)
            m.diffuse.contents = ProcTex.board(t.0, bg: t.1, fg: t.2)
            return m
        }
        let back = WorldController.mat(NSColor(white: 0.3, alpha: 1))
        var m = 30.0, k = 0, lastPlaced = -1000.0
        let gap = l.course.lapLengthM > 5000 ? 350.0 : 60   // long laps: a set every few corners, not every one
        while m < l.course.lapLengthM - 30 {
            let t = turn(l, m)
            if abs(t) > 0.015, m - lastPlaced > gap {
                let outside: Double = t > 0 ? -1 : 1
                for j in 0..<3 {
                    let p = l.pose(at: m + Double(j) * 4.4, lateral: outside * lateral)
                    let g = SCNBox(width: 4.2, height: 0.85, length: 0.05, chamferRadius: 0)
                    g.materials = [mats[(k + j) % mats.count], back, back, back, back, back]
                    let b = SCNNode(geometry: g)
                    b.simdPosition = [Float(p.x), Float(p.y) + 1.25, Float(p.z)]
                    // Box +z faces the track side: face the rider's view along the road.
                    b.simdOrientation = simd_quatf(angle: Float(p.heading) + (outside > 0 ? -.pi / 2 : .pi / 2), axis: [0, 1, 0])
                    node.addChildNode(b)
                }
                lastPlaced = m; k += 1
            }
            m += 5
        }
        return node
    }

    /// Generic tiered seating (courses without real site data).
    private static func grandstand(_ l: CourseLayout, at d: Double, lateral: Double, facing: Double) -> SCNNode {
        let p = l.pose(at: d, lateral: lateral)
        let node = SCNNode()
        let concrete = WorldController.mat(NSColor(white: 0.78, alpha: 1), rough: 0.9)
        let seats = [NSColor(red: 67 / 255, green: 144 / 255, blue: 199 / 255, alpha: 1), NSColor(white: 0.92, alpha: 1)]
            .map { WorldController.mat($0, rough: 0.6) }
        let length: CGFloat = 70
        for t in 0..<7 {
            let step = SCNNode(geometry: SCNBox(width: 1.6, height: 0.9 + CGFloat(t) * 0.9, length: length, chamferRadius: 0))
            step.geometry!.materials = [concrete]
            step.simdPosition = [Float(Double(t) * 1.5 * -facing), Float(0.45 + Double(t) * 0.45), 0]
            node.addChildNode(step)
            let row = SCNNode(geometry: SCNBox(width: 0.5, height: 0.45, length: length - 2, chamferRadius: 0.05))
            row.geometry!.materials = [seats[t % 2]]
            row.simdPosition = [Float(Double(t) * 1.5 * -facing + 0.3 * facing), Float(1.1 + Double(t) * 0.9), 0]
            node.addChildNode(row)
        }
        node.simdPosition = [Float(p.x), Float(p.y) - 0.3, Float(p.z)]
        node.simdOrientation = simd_quatf(angle: Float(p.heading), axis: [0, 1, 0])
        return node
    }

    // MARK: Trees

    /// Summer woods where the terrain's forest mask says: stands of spruce and of beech-like broadleaf, some birch,
    /// undergrowth at the edges, lone trees in the open, and long grass along the rails. Detail falls with distance
    /// from the road; beyond ~300 m the terrain mesh itself carries a lumpy canopy instead.
    private static func forest(_ l: CourseLayout, terrain: Terrain, site: SiteData?, barrier: Double, rng: inout SeededRNG) -> SCNNode {
        let leafTints: [SIMD3<Float>] = [[0.25, 0.46, 0.15], [0.3, 0.52, 0.18], [0.35, 0.56, 0.2], [0.21, 0.4, 0.14], [0.4, 0.58, 0.22],
                                         [0.33, 0.5, 0.14]]
        let spruceTints: [SIMD3<Float>] = [[0.13, 0.28, 0.16], [0.11, 0.25, 0.15], [0.17, 0.32, 0.17]]
        let b = l.bounds
        let lap = l.course.lapLengthM
        let margin = 360.0
        // Long laps (the Nordschleife): sample along the road instead of over the whole box, more trees, and group
        // them by stretch of road so each group can be culled when it's out of view.
        let long = lap > 5000
        let minD = long ? barrier + 4 : 22.0
        var trees = Planting(), grass = Tufts()
        for _ in 0..<(long ? 170_000 : 60000) where trees.count < (long ? 34000 : 9500) {
            let x: Double, z: Double
            var cell: Int
            if long {
                let m = Double.random(in: 0..<lap, using: &rng)
                let side: Double = Bool.random(using: &rng) ? 1 : -1
                let p = l.pose(at: m, lateral: side * Double.random(in: minD...260, using: &rng))
                x = p.x; z = p.z; cell = Int(m / 400)
            } else {
                x = Double.random(in: (b.minX - margin)...(b.maxX + margin), using: &rng)
                z = Double.random(in: (b.minZ - margin)...(b.maxZ + margin), using: &rng)
                cell = Int((x - b.minX + margin) / 300) * 1000 + Int((z - b.minZ + margin) / 300)
            }
            let near = terrain.nearest(x, z)
            guard near.d > minD, near.d < 340 else { continue }
            if let site, site.blocked(x, z) { continue }
            let mask = terrain.forestMask(x, z, d: near.d)
            let chance = Double(mask) * 0.95 + (near.d > 30 ? 0.012 : 0)
            guard Double.random(in: 0...1, using: &rng) < chance else { continue }
            let y = Float(terrain.height(x, z))
            let detail = near.d < 42 ? 2 : near.d < 150 ? 1 : 0
            cell = cell * 4 + detail
            // Stands: mostly one kind of tree together, as planted forest is.
            let stand = Noise.fbm(x / 170 + 11, z / 170 + 5, octaves: 2, seed: 77)
            let pick = Float.random(in: 0...1, using: &rng)
            let spruceShare: Float = long ? (stand > 0.5 ? 0.82 : 0.14) : 0.16
            let s = Float.random(in: 0.8...1.3, using: &rng)
            let pos = SIMD3<Float>(Float(x), y - 0.2, Float(z))
            let jitter = SIMD3<Float>(repeating: 1) + SIMD3<Float>.random(in: -0.08...0.08, using: &rng)
            if pick < spruceShare {
                trees.add(.spruce, cell: cell, at: pos, detail: detail, scale: s, tint: spruceTints.randomElement(using: &rng)! * jitter, rng: &rng)
            } else if pick < spruceShare + 0.1 {
                trees.add(.birch, cell: cell, at: pos, detail: detail, scale: s, tint: SIMD3(0.42, 0.6, 0.22) * jitter, rng: &rng)
            } else {
                trees.add(.broadleaf, cell: cell, at: pos, detail: detail, scale: s, tint: leafTints.randomElement(using: &rng)! * jitter, rng: &rng)
            }
            // Undergrowth where the wood meets the open ground near the road.
            if detail == 2, Float.random(in: 0...1, using: &rng) < 0.55 {
                let a = Double.random(in: 0...6.28, using: &rng), r = Double.random(in: 2.5...5, using: &rng)
                let bx = x + cos(a) * r, bz = z + sin(a) * r
                if terrain.nearest(bx, bz).d > minD - 1.5, !(site?.blocked(bx, bz) ?? false) {
                    trees.add(.bush, cell: cell, at: [Float(bx), Float(terrain.height(bx, bz)) - 0.1, Float(bz)], detail: 2,
                              scale: Float.random(in: 0.7...1.3, using: &rng), tint: SIMD3(0.24, 0.42, 0.15) * jitter, standIn: false, rng: &rng)
                }
            }
        }
        // Long grass and wild flowers behind the rails, where the mower doesn't reach.
        var m = 0.0
        while m < lap {
            for side in [1.0, -1.0] {
                let p = l.pose(at: m + Double.random(in: 0...1.4, using: &rng),
                               lateral: side * (barrier + 0.25 + pow(Double.random(in: 0...1, using: &rng), 2) * 6))
                if let site, site.blocked(p.x, p.z) { continue }
                guard terrain.nearest(p.x, p.z).d > barrier else { continue }
                let shade = Float.random(in: 0.75...1.15, using: &rng)
                grass.add(cell: Int(m / 400), at: [Float(p.x), Float(terrain.height(p.x, p.z)) - 0.04, Float(p.z)],
                          size: Float.random(in: 0.45...0.95, using: &rng), tint: [shade, shade, shade * 0.9], rng: &rng)
            }
            m += long ? 1.6 : 1.1
        }
        let forest = SCNNode()
        // Far trees cast no shadows; detailed patches swap to rough stand-ins a few hundred metres from the camera.
        forest.addChildNode(trees.node(ProcTex.triplanar(ProcTex.leaves, metres: 3.2), shadows: { $0 % 4 != 0 },
                                       swapAt: { $0 % 4 == 2 ? 360 : $0 % 4 == 1 ? 620 : nil }))
        forest.addChildNode(grass.node(ProcTex.cutout(ProcTex.tuftGreen)))
        return forest
    }
}

// MARK: - Terrain

/// Height field around the circuit: hugs the road (just under it), then follows the real elevation grid (or generic
/// rolling hills). Buildings and paddocks sit on flattened pads, ponds in hollows; far woods get a lumpy canopy.
struct Terrain {
    struct Pad { var ring: [SIMD2<Double>]; var lo: SIMD2<Double>; var hi: SIMD2<Double>; var y: Double; var drop: Double }

    private var xs: [Double] = [], zs: [Double] = [], ys: [Double] = []
    private let mean: Double
    private let dem: DEM?
    private let woods: DEM?
    /// Lime Rock's lidar survey: fine enough to be used as it is, right up to the verges.
    private let survey: LimeRockGround?
    /// A long lap (the Nordschleife): the 6 m terrain mesh only covers a band along the road.
    private let long: Bool
    /// Dry basin instead of green hills (Copper Springs): sand, washes and a slow rise to the mesas.
    let desert: Bool
    private(set) var pads: [Pad] = []
    let lo: SIMD2<Double>, hi: SIMD2<Double>

    /// Bucket grid over the area (64 m cells, CSR lists) of centreline segments and pads, so lookups stay cheap on a
    /// 20 km lap with thousands of buildings.
    private static let gCell = 64.0, gRings = 10
    private var gOX = 0.0, gOZ = 0.0, gNX = 0, gNZ = 0
    private var segStart: [Int32] = [], segList: [Int32] = []
    private var padStart: [Int32] = [], padList: [Int32] = []

    init(layout l: CourseLayout, site: SiteData?, desert: Bool = false, survey: LimeRockGround? = nil) {
        self.desert = desert
        self.survey = survey
        for i in stride(from: 0, to: l.count, by: 2) {
            let p = l.pose(at: Double(i) * l.spacing)
            xs.append(p.x); zs.append(p.z); ys.append(p.y)
        }
        mean = ys.reduce(0, +) / Double(max(ys.count, 1))
        dem = site?.dem
        woods = site?.forest
        long = l.course.lapLengthM > 5000
        let b = l.bounds
        lo = [b.minX, b.minZ]; hi = [b.maxX, b.maxZ]
        let margin = 1700.0
        gOX = b.minX - margin; gOZ = b.minZ - margin
        gNX = Int((b.maxX - b.minX + 2 * margin) / Self.gCell) + 1
        gNZ = Int((b.maxZ - b.minZ + 2 * margin) / Self.gCell) + 1
        let n = xs.count
        (segStart, segList) = bucket(count: n) { a in
            let c = (a + 1) % n
            return (SIMD2(min(xs[a], xs[c]), min(zs[a], zs[c])), SIMD2(max(xs[a], xs[c]), max(zs[a], zs[c])))
        }
        guard let site else { return }
        var pads: [Pad] = []
        for a in site.paved + site.buildings {
            pads.append(Pad(ring: a.ring, lo: a.lo, hi: a.hi, y: base(a.centroid.x, a.centroid.y), drop: 0))
        }
        for a in site.water {
            pads.append(Pad(ring: a.ring, lo: a.lo, hi: a.hi, y: base(a.centroid.x, a.centroid.y), drop: 1.6))
        }
        self.pads = pads
        (padStart, padList) = bucket(count: pads.count) { (pads[$0].lo - 10, pads[$0].hi + 10) }
    }

    /// CSR bucket lists: every item goes in each grid cell its box touches.
    private func bucket(count: Int, box: (Int) -> (SIMD2<Double>, SIMD2<Double>)) -> ([Int32], [Int32]) {
        var cells = [[Int32]](repeating: [], count: gNX * gNZ)
        for k in 0..<count {
            let (a, b) = box(k)
            let i0 = max(Int(floor((a.x - gOX) / Self.gCell)), 0), i1 = min(Int(floor((b.x - gOX) / Self.gCell)), gNX - 1)
            let j0 = max(Int(floor((a.y - gOZ) / Self.gCell)), 0), j1 = min(Int(floor((b.y - gOZ) / Self.gCell)), gNZ - 1)
            guard i0 <= i1, j0 <= j1 else { continue }
            for j in j0...j1 { for i in i0...i1 { cells[j * gNX + i].append(Int32(k)) } }
        }
        var start: [Int32] = [0], list: [Int32] = []
        for c in cells { list += c; start.append(Int32(list.count)) }
        return (start, list)
    }

    /// Distance to the track centreline and the road's elevation at the nearest point. With `cap` (≤ 640 m), anything
    /// further away just reports `cap`, which skips the slow exhaustive search.
    func nearest(_ x: Double, _ z: Double, cap: Double? = nil) -> (d: Double, y: Double) {
        let n = xs.count
        var best = Double.infinity, bestY = mean
        @inline(__always) func test(_ a: Int) {
            let b = (a + 1) % n
            let vx = xs[b] - xs[a], vz = zs[b] - zs[a]
            let len2 = max(vx * vx + vz * vz, 1e-6)
            let t = min(max(((x - xs[a]) * vx + (z - zs[a]) * vz) / len2, 0), 1)
            let dx = x - (xs[a] + vx * t), dz = z - (zs[a] + vz * t)
            let d2 = dx * dx + dz * dz
            if d2 < best { best = d2; bestY = ys[a] + (ys[b] - ys[a]) * t }
        }
        // Rings of grid cells outward; anything not yet scanned after ring r is at least r cells away.
        let ci = Int(floor((x - gOX) / Self.gCell)), cj = Int(floor((z - gOZ) / Self.gCell))
        if ci >= 0, cj >= 0, ci < gNX, cj < gNZ {
            for r in 0...Self.gRings {
                if r > 0 { let reach = Double(r - 1) * Self.gCell; if reach * reach >= best { break } }
                for j in max(cj - r, 0)...min(cj + r, gNZ - 1) {
                    for i in max(ci - r, 0)...min(ci + r, gNX - 1) where max(abs(i - ci), abs(j - cj)) == r {
                        let k = j * gNX + i
                        for s in segStart[k]..<segStart[k + 1] { test(Int(segList[Int(s)])) }
                    }
                }
            }
            let sure = Double(Self.gRings) * Self.gCell
            if best <= sure * sure { return (min(best.squareRoot(), cap ?? .infinity), bestY) }
            if let cap, cap <= sure { return (cap, mean) }
        }
        best = .infinity
        for a in 0..<n { test(a) }
        return (best.squareRoot(), bestY)
    }

    func distanceToTrack(_ x: Double, _ z: Double) -> Double { nearest(x, z).d }

    /// True if the track runs through, or within `margin` of, the polygon (e.g. a footbridge mapped as a building).
    func touchesTrack(_ ring: [SIMD2<Double>], margin: Double) -> Bool {
        let lo = ring.reduce(SIMD2(repeating: Double.infinity)) { simd_min($0, $1) } - margin - 12
        let hi = ring.reduce(SIMD2(repeating: -Double.infinity)) { simd_max($0, $1) } + margin + 12
        for i in 0..<xs.count {
            let j = (i + 1) % xs.count
            let a = SIMD2(xs[i], zs[i]), b = SIMD2(xs[j], zs[j])
            guard simd_max(a, b).x > lo.x, simd_min(a, b).x < hi.x, simd_max(a, b).y > lo.y, simd_min(a, b).y < hi.y else { continue }
            for k in 0...10 {
                let p = a + (b - a) * Double(k) / 10
                if Geo.contains(ring, p) || Geo.distance(ring, p, closed: true) < margin { return true }
            }
        }
        return false
    }

    /// Ground away from the road.
    func open(_ x: Double, _ z: Double) -> Double {
        if let survey { return survey.height(x, z) }
        if let dem { return dem.height(x, z) }
        if desert {
            let dunes = 10 * (Double(Noise.fbm(x / 420, z / 420, octaves: 3, seed: 201)) - 0.5)
                      + 2.4 * (Double(Noise.fbm(x / 60, z / 60, octaves: 2, seed: 202)) - 0.5)
            let c = (lo + hi) / 2, reach = simd_length(hi - lo) / 2
            let far = min(max((hypot(x - c.x, z - c.y) - reach * 0.8) / 3500, 0), 1)
            return mean - 1.5 + dunes - 2.2 * Double(wash(x, z)) + far * far * 90
        }
        let d = nearest(x, z).d
        let swell = 2.5 * sin(x * 0.011 + 1.3) * sin(z * 0.009 + 0.4) + 1.5 * sin((x + z) * 0.017)
        let far = min(max((d - 250) / 900, 0), 1)
        let ridge = far * far * (70 + 45 * sin(x * 0.0021 + 0.7) * cos(z * 0.0017 + 2.1) + 25 * sin(z * 0.004 + x * 0.002))
        return mean + swell + ridge
    }

    /// 0...1: how deep in a dry wash (a winding stream bed) this point is.
    func wash(_ x: Double, _ z: Double) -> Float {
        let w = abs(Noise.fbm(x / 700 + 3, z / 700 + 9, octaves: 2, seed: 203) - 0.5)
        return 1 - smoothstep(0.004, 0.03, w)
    }

    /// Terrain without pads: road-hugging near the track, blending out to the open ground.
    func base(_ x: Double, _ z: Double) -> Double {
        let (d, y) = nearest(x, z, cap: 200)   // beyond the blend the road no longer matters
        let road = y - 0.3
        let t = survey != nil ? smooth(min(max((d - 10.5) / 12, 0), 1)) : smooth(min(max((d - 9) / (dem == nil ? 110 : 45), 0), 1))
        return road + (open(x, z) - road) * t
    }

    func height(_ x: Double, _ z: Double) -> Double {
        var h = base(x, z)
        let p = SIMD2(x, z)
        let ci = Int(floor((x - gOX) / Self.gCell)), cj = Int(floor((z - gOZ) / Self.gCell))
        guard !pads.isEmpty, ci >= 0, cj >= 0, ci < gNX, cj < gNZ else { return h }
        let k = cj * gNX + ci
        for s in padStart[k]..<padStart[k + 1] {
            let pad = pads[Int(padList[Int(s)])]
            guard x > pad.lo.x - 10 && x < pad.hi.x + 10 && z > pad.lo.y - 10 && z < pad.hi.y + 10 else { continue }
            let inside = Geo.contains(pad.ring, p)
            let w = inside ? 1 : smooth(max(0, 1 - Geo.distance(pad.ring, p, closed: true) / 10))
            if w > 0 { h += (pad.y - pad.drop * (inside ? 1 : 0.5) - h) * w }
        }
        return h
    }

    /// 0...1: how wooded the ground is here (clumped noise, more on slopes and further from the track).
    func forestMask(_ x: Double, _ z: Double, d: Double) -> Float {
        if let woods {   // mapped woodland, with ragged edges
            let v = Float(woods.height(x, z)) + (Noise.fbm(x / 70 + 3, z / 70 + 7, octaves: 2, seed: 43) - 0.5) * 0.6
            return d < 13 ? 0 : smoothstep(0.4, 0.62, v) * Float(min(max((d - 13) / 10, 0), 1))   // the woods come close to the Armco
        }
        guard d > 26 else { return 0 }
        var v = Noise.fbm(x / 240 + 5, z / 240 + 9, octaves: 3, seed: 41)
        v += Float((d - 140) / 600)
        if dem != nil {
            let gx = open(x + 12, z) - open(x - 12, z), gz = open(x, z + 12) - open(x, z - 12)
            v += Float(min(hypot(gx, gz) / 24, 0.5)) * 1.4
        }
        let near = Float(min(max((d - 26) / 30, 0), 1))
        return smoothstep(0.55, 0.72, v) * near
    }

    private func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    private func smoothstep(_ a: Float, _ b: Float, _ v: Float) -> Float {
        let t = min(max((v - a) / (b - a), 0), 1); return t * t * (3 - 2 * t)
    }

    /// Grass for the fine mesh and the verges (UVs are world metres), with larger-scale variation so it doesn't tile.
    @MainActor
    static let grassMaterial: SCNMaterial = {
        let m = ProcTex.tiled(ProcTex.grass, metres: 9, rough: 1)
        ProcTex.breakTiling(m, metres: 9, strength: 1.1)
        m.multiply.contents = NSColor(white: 1, alpha: 1)
        return m
    }()

    @MainActor
    static let sandMaterial: SCNMaterial = {
        let m = ProcTex.tiled(ProcTex.sand, metres: 6, rough: 1)
        ProcTex.breakTiling(m, metres: 6, strength: 0.9, dry: [1.12, 0.92, 0.8])
        return m
    }()
    @MainActor
    static let farSandMaterial: SCNMaterial = ProcTex.tiled(ProcTex.sand, metres: 500, rough: 1)

    /// Desert ground colour: pale sand, red earth, darker stony flats, bleached wash beds, a gravel shoulder.
    func desertColour(_ x: Double, _ z: Double, d: Double) -> SIMD3<Float> {
        let sand = SIMD3<Float>(0.86, 0.7, 0.49), red = SIMD3<Float>(0.8, 0.49, 0.33)
        let stony = SIMD3<Float>(0.62, 0.52, 0.41), pale = SIMD3<Float>(0.93, 0.83, 0.66), shoulder = SIMD3<Float>(0.72, 0.64, 0.52)
        var c = simd_mix(sand, red, SIMD3(repeating: smoothstep(0.42, 0.68, Noise.fbm(x / 320, z / 320, octaves: 3, seed: 211))))
        c = simd_mix(c, stony, SIMD3(repeating: 0.7 * smoothstep(0.52, 0.72, Noise.fbm(x / 95 + 7, z / 95 + 3, octaves: 2, seed: 212))))
        c = simd_mix(c, pale, SIMD3(repeating: 0.8 * wash(x, z)))
        c = simd_mix(shoulder, c, SIMD3(repeating: Float(min(max((d - 6) / 6, 0), 1))))
        return c
    }

    /// Fine mesh near the circuit, coarser out to the ridges, very coarse to the horizon.
    @MainActor
    func node() -> SCNNode {
        let root = SCNNode()
        let c = (lo + hi) / 2
        let inner = (lo - 330, hi + 330)
        let midR = dem.map { max(abs($0.minX - c.x), abs($0.maxX - c.x), abs($0.minZ - c.y), abs($0.maxZ - c.y)) }
            ?? max(2600, max(hi.x - lo.x, hi.y - lo.y) / 2 + 900)
        let mid = (c - midR, c + midR)
        let far = (c - 9000, c + 9000)
        // On a long lap the fine mesh is a band along the road (a full box would be millions of vertices); the 24 m
        // mesh fills in beyond it, sunk a little where they overlap so the fine one wins.
        root.addChildNode(mesh(inner.0, inner.1, cell: 6, hole: nil, keepWithin: long ? 345 : nil))
        root.addChildNode(mesh(mid.0, mid.1, cell: 24, hole: inner, holeWithin: long ? 300 : nil))
        root.addChildNode(mesh(far.0, far.1, cell: 240, hole: mid))
        return root
    }

    @MainActor
    private func mesh(_ a: SIMD2<Double>, _ b: SIMD2<Double>, cell: Double, hole: (SIMD2<Double>, SIMD2<Double>)?,
                      keepWithin: Double? = nil, holeWithin: Double? = nil) -> SCNNode {
        let nx = Int(((b.x - a.x) / cell).rounded(.up)) + 1, nz = Int(((b.y - a.y) / cell).rounded(.up)) + 1
        var h = [Double](repeating: 0, count: nx * nz)
        var ds = [Double](repeating: 0, count: nx * nz)
        var cols = [SIMD4<Float>](repeating: .zero, count: nx * nz)
        // Banded mesh: a coarse distance pass first (distance changes at most metre for metre), so most of the box
        // is ruled out without a lookup per vertex.
        let coarse = 48.0, cnx = Int((b.x - a.x) / coarse) + 2, cnz = Int((b.y - a.y) / coarse) + 2
        var coarseD = [Double](repeating: 0, count: keepWithin == nil ? 0 : cnx * cnz)
        if keepWithin != nil {
            coarseD.withUnsafeMutableBufferPointer { out in
                DispatchQueue.concurrentPerform(iterations: cnz) { cj in
                    for ci in 0..<cnx { out[cj * cnx + ci] = nearest(a.x + Double(ci) * coarse, a.y + Double(cj) * coarse, cap: 600).d }
                }
            }
        }
        let mown = SIMD3<Float>(0.29, 0.45, 0.16), meadow = SIMD3<Float>(0.33, 0.44, 0.17)
        let floorC = SIMD3<Float>(0.2, 0.26, 0.11), canopy = SIMD3<Float>(0.1, 0.2, 0.07)
        // Rows are independent (the lookups are pure), so fill them on all cores.
        h.withUnsafeMutableBufferPointer { h in ds.withUnsafeMutableBufferPointer { ds in cols.withUnsafeMutableBufferPointer { cols in
        DispatchQueue.concurrentPerform(iterations: nz) { j in
            for i in 0..<nx {
                let x = a.x + Double(i) * cell, z = a.y + Double(j) * cell
                let inHole = hole.map { x > $0.0.x + cell && x < $0.1.x - cell && z > $0.0.y + cell && z < $0.1.y - cell } ?? false
                if inHole, holeWithin == nil {
                    continue   // covered by the finer mesh
                }
                if let keepWithin {
                    let ci = Int((Double(i) * cell / coarse).rounded()), cj = Int((Double(j) * cell / coarse).rounded())
                    if coarseD[min(cj, cnz - 1) * cnx + min(ci, cnx - 1)] - coarse > keepWithin + 31 { ds[j * nx + i] = .infinity; continue }
                }
                // With mapped woods nothing here changes beyond ~420 m, so far points needn't be exact.
                let d = cell > 100 ? 2000 : nearest(x, z, cap: keepWithin.map { $0 + 31 } ?? (woods != nil || desert ? 600 : nil)).d
                ds[j * nx + i] = d
                if let keepWithin, d > keepWithin + 30 { continue }   // well outside the band (a margin keeps edge normals right)
                var y = cell > 100 ? open(x, z) : height(x, z)
                if inHole, d < 420 { y -= 0.6 }
                if desert {
                    h[j * nx + i] = y
                    cols[j * nx + i] = SIMD4(desertColour(x, z, d: d), 1)
                    continue
                }
                let f = d > 2000 ? Float(0.85) : forestMask(x, z, d: d)
                // Canopy bulk where the 3D trees stop.
                let canopyW = Float(min(max((d - 290) / 80, 0), 1)) * f
                let lump = Double(Noise.fbm(x / 22, z / 22, octaves: 2, seed: 51))
                y += Double(canopyW) * (11 + 9 * lump)
                h[j * nx + i] = y
                var col = d < 30 ? mown : simd_mix(mown, meadow, SIMD3(repeating: Float(min((d - 30) / 60, 1))))
                col = simd_mix(col, floorC, SIMD3(repeating: f * 0.8))
                let tone = Float(lump) - 0.5
                col = simd_mix(col, canopy * (1 + tone * 0.5), SIMD3(repeating: canopyW))
                let v = 0.05 * (Noise.fbm(x / 35, z / 35, octaves: 2, seed: 52) - 0.5)
                cols[j * nx + i] = SIMD4(col + SIMD3(v, v, v * 0.5), 1)
            }
        }
        } } }
        // Triangles, gathered into square patches: each patch is its own node, so SceneKit only draws the ground
        // that is in view instead of the whole map every frame.
        let per = max(1, Int((cell > 100 ? 1e9 : cell > 20 ? 1200 : 480) / cell))
        var patches: [Int: [Int32]] = [:]
        for j in 0..<(nz - 1) {
            for i in 0..<(nx - 1) {
                let p = Int32(j * nx + i), q = p + 1, r = p + Int32(nx), s = r + 1
                let far = [p, q, r, s].map { ds[Int($0)] }.max()!
                if let keepWithin, far > keepWithin { continue }
                if let hole {
                    let cx = a.x + (Double(i) + 0.5) * cell, cz = a.y + (Double(j) + 0.5) * cell
                    if cx > hole.0.x + cell, cx < hole.1.x - cell, cz > hole.0.y + cell, cz < hole.1.y - cell,
                       holeWithin.map({ far < $0 }) ?? true { continue }
                }
                patches[(j / per) * 100_000 + i / per, default: []] += [p, r, q, q, r, s]
            }
        }
        let material = desert ? (cell > 100 ? Self.farSandMaterial : Self.sandMaterial)
                              : cell > 20 ? ProcTex.tiled(ProcTex.canopy, metres: cell > 100 ? 600 : 70, rough: 1) : Self.grassMaterial
        let root = SCNNode()
        var remap = [Int32](repeating: -1, count: nx * nz)
        for (_, quads) in patches.sorted(by: { $0.key < $1.key }) {
            // Only the vertices this patch uses (normals come from the whole height grid, so patches meet seamlessly).
            var idx = quads, used: [Int] = []
            for k in idx.indices {
                let v = Int(idx[k])
                if remap[v] < 0 { remap[v] = Int32(used.count); used.append(v) }
                idx[k] = remap[v]
            }
            var mesh = MeshBuf()
            mesh.pos.reserveCapacity(used.count)
            for v in used {
                remap[v] = -1
                let j = v / nx, i = v % nx
                let x = a.x + Double(i) * cell, z = a.y + Double(j) * cell
                let hl = h[j * nx + max(i - 1, 0)], hr = h[j * nx + min(i + 1, nx - 1)]
                let hd = h[max(j - 1, 0) * nx + i], hu = h[min(j + 1, nz - 1) * nx + i]
                mesh.vertex([Float(x), Float(h[v]), Float(z)], SIMD3<Float>(simd_normalize(SIMD3<Double>(hl - hr, 2 * cell, hd - hu))),
                            cols[v], [Float(x), Float(z)])
            }
            mesh.idx = idx.map { UInt32($0) }
            root.addChildNode(mesh.node(material, shadows: false))
        }
        return root
    }
}
