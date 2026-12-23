import AppKit
import SceneKit
import simd

/// Original low-poly plants and rocks, generated in code. Each kind has a few variants at three levels of detail
/// (2 = beside the road, 1 = middle distance, 0 = far from the road), built once and stamped into merged meshes.
/// Foliage vertices are tintable (see MeshBuf), so one template gives trees of many greens.
enum Flora {
    enum Kind: Int, CaseIterable { case broadleaf, spruce, birch, bush, saguaro, joshua, sage, rock }

    static let variants = 5
    private static let bark: SIMD4<Float> = [0.3, 0.23, 0.17, 0]

    /// templates[kind][variant][detail]
    static let templates: [[[MeshBuf]]] = Kind.allCases.map { kind in
        (0..<variants).map { v in (0...2).map { build(kind, seed: UInt32(kind.rawValue * 100 + v * 7 + 3), detail: $0) } }
    }

    static func template(_ kind: Kind, variant: Int, detail: Int) -> MeshBuf {
        templates[kind.rawValue][variant % variants][min(max(detail, 0), 2)]
    }

    private static func rnd(_ seed: UInt32, _ k: Int, _ a: Float, _ b: Float) -> Float {
        a + (b - a) * Noise.hash(Int(seed), k, 977)
    }

    static func build(_ kind: Kind, seed s: UInt32, detail: Int) -> MeshBuf {
        var m = MeshBuf()
        switch kind {
        case .broadleaf, .birch:
            let birch = kind == .birch
            let h = birch ? rnd(s, 1, 11, 15) : rnd(s, 1, 10, 15)
            let R = h * (birch ? 0.2 : rnd(s, 2, 0.3, 0.37))
            let trunkTop = h * (birch ? 0.5 : 0.42)
            let trunkCol: SIMD4<Float> = birch ? [0.86, 0.86, 0.82, 0] : bark
            let lean = SIMD3<Float>(rnd(s, 3, -0.5, 0.5), 0, rnd(s, 4, -0.5, 0.5))
            m.tube([0, -0.6, 0], SIMD3(0, trunkTop, 0) + lean * 0.5, r0: birch ? 0.17 : rnd(s, 5, 0.26, 0.4), r1: birch ? 0.1 : 0.18,
                   sides: detail == 2 ? 7 : 4, color: trunkCol)
            let cc = SIMD3<Float>(0, h * (birch ? 0.7 : 0.64), 0) + lean
            let stretch: Float = birch ? 1.45 : 0.86
            if detail == 0 {
                m.blob(center: cc, radius: [R * 1.2, R * stretch * 1.15, R * 1.2], level: 1, seed: s, lump: 0.3, shade: 0.6, normalFrom: cc - [0, R, 0])
                return m
            }
            let shadeFrom = cc - [0, R * 0.9, 0]
            // Beside the road: a finely lumpy main crown with three boughs around it. Further off: a plainer crown and two boughs.
            m.blob(center: cc, radius: [R, R * stretch, R], level: detail, seed: s, lump: 0.34, shade: 0.6, normalFrom: shadeFrom)
            let sides = detail == 2 ? 3 : 2
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi + rnd(s, 10 + k, -0.5, 0.5)
                let drop = rnd(s, 20 + k, 0.05, 0.5) * R
                let c = cc + SIMD3(cos(a) * R * 0.72, -drop, sin(a) * R * 0.72)
                let r = R * rnd(s, 30 + k, 0.58, 0.74)
                m.blob(center: c, radius: [r, r * 0.85 * stretch, r], level: 1, seed: s &+ UInt32(k + 1), lump: 0.32,
                       color: [0.9, 0.9, 0.9, 1], normalFrom: shadeFrom)
                if detail == 2 {   // a limb reaching into the lower crown
                    m.tube(SIMD3(0, trunkTop * 0.82, 0) + lean * 0.4, c - [0, r * 0.3, 0], r0: 0.12, r1: 0.04, sides: 3, color: trunkCol)
                }
            }
        case .spruce:
            let h = rnd(s, 1, 14, 22)
            let R = h * rnd(s, 2, 0.17, 0.22)
            m.tube([0, -0.6, 0], [0, h * 0.9, 0], r0: 0.3, r1: 0.04, sides: detail == 2 ? 6 : 4, color: bark)
            let tiers = detail == 2 ? 6 : detail == 1 ? 4 : 3
            let sides = detail == 2 ? 10 : 8
            for k in 0..<tiers {
                let t = Float(k) / Float(max(tiers - 1, 1))
                let rimY = h * (0.14 + 0.62 * t), rad = R * (1 - 0.78 * t)
                let apex = rimY + h * (detail == 0 ? 0.4 : 0.3) * (1 - 0.35 * t)
                let first = m.idx.count
                let top = m.vertex([0, min(apex, h), 0], [0, 1, 0], [0.5, 0.5, 0.5, 1], [0.5, apex * 0.25])
                var rim: [UInt32] = []
                for j in 0..<sides {
                    let a = Float(j) / Float(sides) * 2 * .pi + Float(k) * 0.7
                    let jag: Float = j % 2 == 0 ? 1 : 0.68
                    let droop = (j % 2 == 0 ? 0.0 : 0.06) * h * (1 - t)
                    let p = SIMD3<Float>(cos(a) * rad * jag, rimY + droop - rad * 0.12, sin(a) * rad * jag)
                    rim.append(m.vertex(p, simd_normalize([cos(a), 0.55, sin(a)]), [1.05, 1.05, 1.05, 1], [Float(j) * 0.5, p.y * 0.25]))
                }
                for j in 0..<sides { m.tri(top, rim[j], rim[(j + 1) % sides]) }
                m.orient(from: first, away: [0, rimY - h, 0])
            }
        case .bush:
            let r = rnd(s, 1, 1.0, 1.8)
            m.blob(center: [0, r * 0.45, 0], radius: [r, r * 0.7, r], level: detail == 2 ? 1 : 0, seed: s, lump: 0.4, normalFrom: [0, -r, 0])
            if detail == 2 {
                m.blob(center: [r * 0.7, r * 0.3, rnd(s, 2, -0.5, 0.5)], radius: [r * 0.6, r * 0.5, r * 0.6], level: 0, seed: s &+ 1,
                       lump: 0.4, color: [0.9, 0.9, 0.9, 1], normalFrom: [0, -r, 0])
            }
        case .saguaro:
            let h = rnd(s, 1, 4.5, 8.5), r: Float = 0.3
            let green: SIMD4<Float> = [0.24, 0.36, 0.17, 1], tip: SIMD4<Float> = [0.31, 0.43, 0.2, 1]
            let sides = detail == 2 ? 10 : 6
            m.tube([0, -0.3, 0], [0, h, 0], r0: r * 1.05, r1: r * 0.92, sides: sides, color: green, color1: tip, ribs: 0.3)
            m.blob(center: [0, h, 0], radius: SIMD3(repeating: r * 0.94), level: 0, seed: s, lump: 0, color: tip, shade: 0.1)
            let arms = detail == 0 ? 1 : Int(rnd(s, 2, 1, 3.99))
            for k in 0..<arms {
                let a = rnd(s, 10 + k, 0, 6.28) + Float(k) * 2.2
                let y0 = h * rnd(s, 20 + k, 0.35, 0.6), out = rnd(s, 30 + k, 0.7, 1.1), up = rnd(s, 40 + k, 1.2, 2.6)
                let dir = SIMD3<Float>(cos(a), 0, sin(a))
                let elbow = SIMD3<Float>(0, y0 + 0.25, 0) + dir * out, ar = r * 0.72
                m.tube([0, y0, 0], elbow, r0: ar, r1: ar, sides: sides, color: green, ribs: 0.3)
                m.blob(center: elbow, radius: SIMD3(repeating: ar * 1.02), level: 0, seed: s, lump: 0, color: green, shade: 0.1)
                m.tube(elbow, elbow + [0, up, 0], r0: ar, r1: ar * 0.9, sides: sides, color: green, color1: tip, ribs: 0.3)
                m.blob(center: elbow + [0, up, 0], radius: SIMD3(repeating: ar * 0.92), level: 0, seed: s, lump: 0, color: tip, shade: 0.1)
            }
        case .joshua:
            let trunk: SIMD4<Float> = [0.42, 0.34, 0.26, 0]
            let h = rnd(s, 1, 2.2, 3.6)
            m.tube([0, -0.3, 0], [0, h, 0], r0: 0.24, r1: 0.18, sides: 6, color: trunk)
            let limbs = detail == 0 ? 2 : Int(rnd(s, 2, 2, 4.99))
            for k in 0..<limbs {
                let a = Float(k) / Float(limbs) * 2 * .pi + rnd(s, 10 + k, -0.6, 0.6)
                let end = SIMD3<Float>(cos(a) * rnd(s, 20 + k, 0.8, 1.6), h + rnd(s, 30 + k, 0.8, 2.0), sin(a) * rnd(s, 20 + k, 0.8, 1.6))
                m.tube([0, h * 0.92, 0], end, r0: 0.16, r1: 0.12, sides: 5, color: trunk)
                // A spiky head of leaves.
                let first = m.pos.count
                m.blob(center: end, radius: SIMD3(repeating: 0.34), level: detail == 2 ? 1 : 0, seed: s &+ UInt32(k), lump: 0,
                       color: [0.3, 0.37, 0.16, 1], shade: 0.5)
                for i in first..<m.pos.count where i % 2 == 0 {
                    m.pos[i] = end + (m.pos[i] - end) * 2.1
                    m.col[i] = [0.42, 0.48, 0.22, 1]
                }
            }
        case .sage:
            let r = rnd(s, 1, 0.55, 1.1)
            let first = m.pos.count
            m.blob(center: [0, r * 0.4, 0], radius: [r, r * 0.62, r], level: detail == 2 ? 1 : 0, seed: s, lump: 0.5, shade: 0.75,
                   normalFrom: [0, -r * 0.6, 0])
            for i in first..<m.pos.count where i % 3 == 0 {   // twiggy outline
                m.pos[i] = SIMD3(0, r * 0.4, 0) + (m.pos[i] - SIMD3(0, r * 0.4, 0)) * 1.28
            }
        case .rock:
            let r = SIMD3<Float>(rnd(s, 1, 0.8, 1.3), rnd(s, 2, 0.5, 0.85), rnd(s, 3, 0.8, 1.2))
            var b = MeshBuf()
            b.blob(center: [0, r.y * 0.35, 0], radius: r, level: detail == 0 ? 0 : 1, seed: s, lump: 0.55, shade: 0.35, uvScale: 0.6)
            m = b.flatShaded()
        }
        return m
    }
}

/// Collects plants into a mesh per patch of ground, so SceneKit can skip patches that are out of view. Each detailed
/// patch also gets a rough stand-in (the far-distance models of the same plants) that takes over when the camera is
/// a few hundred metres away: long views down the road stay cheap.
@MainActor
struct Planting {
    private var cells: [Int: MeshBuf] = [:]
    private var rough: [Int: MeshBuf] = [:]
    private(set) var count = 0

    /// `standIn: false` for small plants that can simply vanish at a distance.
    mutating func add(_ kind: Flora.Kind, cell: Int, at p: SIMD3<Float>, detail: Int, scale: Float, tint: SIMD3<Float>,
                      standIn: Bool = true, rng: inout SeededRNG) {
        let variant = Int.random(in: 0..<Flora.variants, using: &rng)
        let squash = Float.random(in: 0.9...1.12, using: &rng)
        let t = simd_float4x4.place(p, yaw: Float.random(in: 0...6.28, using: &rng), scale: [scale, scale * squash, scale])
        cells[cell, default: MeshBuf()].append(Flora.template(kind, variant: variant, detail: detail), t, tint: tint)
        if detail > 0 {
            if standIn { rough[cell, default: MeshBuf()].append(Flora.template(kind, variant: variant, detail: 0), t, tint: tint) }
            else if rough[cell] == nil { rough[cell] = MeshBuf() }
        }
        count += 1
    }

    /// One node per patch. `shadows` says, per patch id, whether it casts shadows; `swapAt` the camera distance at which
    /// a patch's stand-in takes over (nil = never).
    func node(_ material: SCNMaterial, shadows: (Int) -> Bool = { _ in true }, swapAt: (Int) -> CGFloat? = { _ in nil }) -> SCNNode {
        let root = SCNNode()
        for (k, m) in cells.sorted(by: { $0.key < $1.key }) where !m.isEmpty {
            // SceneKit measures the swap distance to the node's position, so each patch sits at its own centre.
            let c = m.centre
            let n = m.moved(by: -c).node(material, shadows: shadows(k))
            n.simdPosition = c
            if let d = swapAt(k), let low = rough[k] {
                n.geometry!.levelsOfDetail = [SCNLevelOfDetail(geometry: low.isEmpty ? nil : low.moved(by: -c).geometry(material),
                                                               worldSpaceDistance: d)]
            }
            root.addChildNode(n)
        }
        return root
    }

    var triangles: Int { cells.values.reduce(0) { $0 + $1.triangles } }
}

/// Crossed cut-out quads (grass tufts, weeds), merged per patch.
@MainActor
struct Tufts {
    private var cells: [Int: MeshBuf] = [:]

    mutating func add(cell: Int, at p: SIMD3<Float>, size: Float, tint: SIMD3<Float>, rng: inout SeededRNG) {
        cells[cell, default: MeshBuf()].tuft(at: p, size: size, tint: tint, yaw: Float.random(in: 0...3.14, using: &rng))
    }

    /// One node per patch; each disappears beyond `hideAt` metres (blades of grass are long since sub-pixel there).
    func node(_ material: SCNMaterial, hideAt: CGFloat = 480) -> SCNNode {
        let root = SCNNode()
        for (_, m) in cells.sorted(by: { $0.key < $1.key }) where !m.isEmpty {
            let c = m.centre
            let n = m.moved(by: -c).node(material, shadows: false)
            n.simdPosition = c
            n.geometry!.levelsOfDetail = [SCNLevelOfDetail(geometry: nil, worldSpaceDistance: hideAt)]
            root.addChildNode(n)
        }
        return root
    }
}

extension MeshBuf {
    /// Two crossed upright quads. Normals point up so the blades take the same light as the ground they stand on.
    mutating func tuft(at p: SIMD3<Float>, size: Float, tint: SIMD3<Float>, yaw: Float) {
        let c = SIMD4<Float>(tint, 0), low = SIMD4<Float>(tint * 0.7, 0)
        for k in 0..<2 {
            let a = yaw + Float(k) * .pi / 2
            let d = SIMD3<Float>(cos(a), 0, sin(a)) * size * 0.6
            let up = SIMD3<Float>(0, size, 0)
            let i = vertex(p - d, [0, 1, 0], low, [0, 1])
            vertex(p + d, [0, 1, 0], low, [1, 1]); vertex(p + d + up, [0, 1, 0], c, [1, 0]); vertex(p - d + up, [0, 1, 0], c, [0, 0])
            quad(i, i + 1, i + 2, i + 3)
        }
    }
}
