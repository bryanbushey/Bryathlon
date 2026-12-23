import AppKit
import SceneKit
import TrainerCore
import simd

/// 2D polygon/polyline helpers (x, z as SIMD2.x, .y).
enum Geo {
    static func contains(_ ring: [SIMD2<Double>], _ p: SIMD2<Double>) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let a = ring[i], b = ring[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    static func distance(_ pts: [SIMD2<Double>], _ p: SIMD2<Double>, closed: Bool) -> Double {
        var best = Double.infinity
        let n = pts.count
        for i in 0..<(closed ? n : n - 1) {
            let a = pts[i], b = pts[(i + 1) % n], v = b - a
            let t = min(max(simd_dot(p - a, v) / max(simd_length_squared(v), 1e-9), 0), 1)
            best = min(best, simd_distance(p, a + v * t))
        }
        return best
    }

    static func area(_ r: [SIMD2<Double>]) -> Double {
        var s = 0.0
        for i in 0..<r.count { let a = r[i], b = r[(i + 1) % r.count]; s += a.x * b.y - b.x * a.y }
        return abs(s) / 2
    }

    /// Ear-clipping triangulation of a simple polygon.
    static func triangulate(_ ring: [SIMD2<Float>]) -> [(SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)] {
        var pts = ring
        if let f = pts.first, let l = pts.last, simd_distance(f, l) < 0.01 { pts.removeLast() }
        guard pts.count >= 3 else { return [] }
        var area: Float = 0
        for i in 0..<pts.count { let p = pts[i], q = pts[(i + 1) % pts.count]; area += p.x * q.y - q.x * p.y }
        if area < 0 { pts.reverse() }
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var out: [(SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)] = []
        var guardCount = 0
        while pts.count > 3, guardCount < 4000 {
            guardCount += 1
            var clipped = false
            for i in 0..<pts.count {
                let a = pts[(i + pts.count - 1) % pts.count], b = pts[i], c = pts[(i + 1) % pts.count]
                guard cross(a, b, c) > 1e-6 else { continue }
                var empty = true
                for (k, p) in pts.enumerated() where k != i && k != (i + 1) % pts.count && k != (i + pts.count - 1) % pts.count {
                    if cross(a, b, p) >= 0, cross(b, c, p) >= 0, cross(c, a, p) >= 0 { empty = false; break }
                }
                if empty { out.append((a, b, c)); pts.remove(at: i); clipped = true; break }
            }
            if !clipped { pts.remove(at: 0) }   // degenerate outline: give up on one corner
        }
        if pts.count == 3 { out.append((pts[0], pts[1], pts[2])) }
        return out
    }

    /// Smallest rectangle around the ring: centre, unit long axis, length (long), width (short).
    static func rect(_ r: [SIMD2<Double>]) -> (c: SIMD2<Double>, axis: SIMD2<Double>, len: Double, wid: Double) {
        var best: (Double, SIMD2<Double>, SIMD2<Double>, Double, Double) = (.infinity, .zero, [1, 0], 0, 0)
        for i in 0..<r.count {
            let e = r[(i + 1) % r.count] - r[i]
            guard simd_length(e) > 0.3 else { continue }
            let u = simd_normalize(e), v = SIMD2(-u.y, u.x)
            var lo = SIMD2<Double>(.infinity, .infinity), hi = -lo
            for p in r { let q = SIMD2(simd_dot(p, u), simd_dot(p, v)); lo = simd_min(lo, q); hi = simd_max(hi, q) }
            let s = hi - lo
            if s.x * s.y < best.0 {
                let mid = (lo + hi) / 2
                best = (s.x * s.y, u * mid.x + v * mid.y, s.x >= s.y ? u : v, max(s.x, s.y), min(s.x, s.y))
            }
        }
        return (best.1, best.2, best.3, best.4)
    }
}

/// Real elevation grid (heights in course metres) with bilinear sampling, clamped at its edges.
struct DEM {
    let ox: Double, oz: Double, cell: Double, cols: Int, rows: Int, heights: [Float], scale: Double
    var minX: Double { ox * scale }
    var maxX: Double { (ox + Double(cols - 1) * cell) * scale }
    var minZ: Double { oz * scale }
    var maxZ: Double { (oz + Double(rows - 1) * cell) * scale }

    func height(_ x: Double, _ z: Double) -> Double {
        let fx = min(max((x / scale - ox) / cell, 0), Double(cols - 1) - 0.001)
        let fz = min(max((z / scale - oz) / cell, 0), Double(rows - 1) - 0.001)
        let i = Int(fx), j = Int(fz), u = Float(fx - Double(i)), v = Float(fz - Double(j))
        let a = heights[j * cols + i], b = heights[j * cols + i + 1]
        let c = heights[(j + 1) * cols + i], d = heights[(j + 1) * cols + i + 1]
        return Double((a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v)
    }
}

/// Mapped surroundings of a real circuit, in layout coordinates (the outline's scale applied).
struct SiteData {
    struct Area {
        var name: String, ring: [SIMD2<Double>]
        /// Surveyed height of the eaves, rise of the roof above them, and the roof's colour (nil = made up).
        var measured: (eaves: Float, rise: Float, roof: SIMD3<Float>)?
        var lo: SIMD2<Double> { ring.reduce(SIMD2(repeating: .infinity)) { simd_min($0, $1) } }
        var hi: SIMD2<Double> { ring.reduce(SIMD2(repeating: -.infinity)) { simd_max($0, $1) } }
        var centroid: SIMD2<Double> { ring.reduce(.zero, +) / Double(ring.count) }
    }
    struct Line { var name: String, width: Double, pts: [SIMD2<Double>] }

    var buildings: [Area] = [], paved: [Area] = [], water: [Area] = []
    var roads: [Line] = [], streams: [Line] = [], barriers: [Line] = []
    var dem: DEM?
    /// Mapped woodland cover 0...1 on a grid (same sampling as the DEM). Nil = woods from noise.
    var forest: DEM?
    /// Local text for the trackside boards.
    var region = "LAKEVILLE CT"
    private var occupied = Set<Int64>()
    private static let occCell = 6.0

    static func forCourse(_ c: Course, scale s: Double) -> SiteData? {
        var d = SiteData()
        func pts(_ p: [(Double, Double)]) -> [SIMD2<Double>] { p.map { SIMD2($0.0 * s, $0.1 * s) } }
        switch c.id {
        case "limerock":
            d.buildings = LimeRockScenery.buildings.map { Area(name: $0.name, ring: pts($0.ring)) }
            d.paved = LimeRockScenery.paved.map { Area(name: $0.name, ring: pts($0.ring)) }
            d.water = LimeRockScenery.water.map { Area(name: $0.name, ring: pts($0.ring)) }
            d.roads = LimeRockScenery.roads.map { Line(name: $0.name, width: $0.width, pts: pts($0.line)) }
            d.streams = LimeRockScenery.streams.map { Line(name: $0.name, width: $0.width, pts: pts($0.line)) }
            d.barriers = LimeRockScenery.barriers.map { Line(name: $0.kind, width: 0, pts: pts($0.line)) }
            d.dem = DEM(ox: LimeRockTerrain.originX, oz: LimeRockTerrain.originZ, cell: LimeRockTerrain.cell,
                        cols: LimeRockTerrain.columns, rows: LimeRockTerrain.rows, heights: LimeRockTerrain.heights, scale: s)
        case "nordschleife":
            d.region = "EIFEL"
            d.buildings = NordschleifeScenery.buildings.map { Area(name: $0.name, ring: pts($0.ring)) }
            d.paved = NordschleifeScenery.paved.map { Area(name: $0.name, ring: pts($0.ring)) }
            d.water = NordschleifeScenery.water.map { Area(name: $0.name, ring: pts($0.ring)) }
            d.roads = NordschleifeScenery.roads.map { Line(name: $0.name, width: $0.width, pts: pts($0.line)) }
            d.streams = NordschleifeScenery.streams.map { Line(name: $0.name, width: $0.width, pts: pts($0.line)) }
            // (Mapped fences here are mostly spectator fencing along the track; drawn as sheets they read as walls.)
            typealias T = NordschleifeTerrain
            d.dem = DEM(ox: T.originX, oz: T.originZ, cell: T.cell, cols: T.columns, rows: T.rows, heights: T.heights, scale: s)
            d.forest = DEM(ox: T.originX, oz: T.originZ, cell: T.cell, cols: T.columns, rows: T.rows, heights: T.forest, scale: s)
        default:
            return nil
        }
        d.markOccupied()
        return d
    }

    private static func key(_ i: Int, _ j: Int) -> Int64 { Int64(i) << 32 | Int64(UInt32(bitPattern: Int32(j))) }

    /// Cells trees must keep out of: buildings, paved areas, water, roads and streams (with a margin).
    private mutating func markOccupied() {
        let c = Self.occCell
        func mark(_ lo: SIMD2<Double>, _ hi: SIMD2<Double>, _ test: (SIMD2<Double>) -> Bool) {
            for i in Int(floor(lo.x / c))...Int(floor(hi.x / c)) {
                for j in Int(floor(lo.y / c))...Int(floor(hi.y / c)) {
                    let p = SIMD2((Double(i) + 0.5) * c, (Double(j) + 0.5) * c)
                    if test(p) { occupied.insert(Self.key(i, j)) }
                }
            }
        }
        for a in buildings + paved + water {
            let r = a.ring
            mark(a.lo - 8, a.hi + 8) { Geo.contains(r, $0) || Geo.distance(r, $0, closed: true) < 7 }
        }
        for l in roads + streams where l.pts.count > 1 {
            let reach = l.width / 2 + 5
            for i in 0..<(l.pts.count - 1) {   // segment by segment: long roads would otherwise scan huge boxes
                let seg = [l.pts[i], l.pts[i + 1]]
                mark(simd_min(seg[0], seg[1]) - reach, simd_max(seg[0], seg[1]) + reach) { Geo.distance(seg, $0, closed: false) < reach }
            }
        }
    }

    func blocked(_ x: Double, _ z: Double) -> Bool {
        occupied.contains(Self.key(Int(floor(x / Self.occCell)), Int(floor(z / Self.occCell))))
    }
}

extension SiteData {
    /// Copper Springs' invented roadside settlement: a main street just after the start, a ranch half way round and
    /// a lone shack. Footprints are laid out along the road, so they follow whatever shape the loop has.
    static func copperSprings(_ l: CourseLayout) -> SiteData {
        var d = SiteData()
        d.region = "COPPER SPRINGS"
        // (course metres, side: + = left, set-back from the centre line, length along the road, depth)
        let lots: [(Double, Double, Double, Double, Double)] = [
            (175, 1, 17, 14, 9), (212, 1, 19, 10, 8), (248, -1, 16, 18, 10), (300, 1, 21, 22, 12), (338, -1, 18, 9, 7),
            (370, -1, 26, 6, 5), (408, 1, 17, 12, 9), (452, -1, 19, 26, 14), (498, 1, 23, 8, 6), (556, -1, 17, 11, 8),
            (620, 1, 30, 30, 16), (8600, 1, 46, 16, 10), (8640, 1, 62, 24, 12), (8575, 1, 74, 6, 5), (12_900, -1, 24, 8, 6),
        ]
        for (m, side, back, len, depth) in lots {
            let p = l.pose(at: m, lateral: side * (back + depth / 2))
            let along = SIMD2(sin(p.heading), cos(p.heading)) * (len / 2), across = SIMD2(cos(p.heading), -sin(p.heading)) * (depth / 2)
            let c = SIMD2(p.x, p.z)
            d.buildings.append(Area(name: "", ring: [c - along - across, c + along - across, c + along + across, c - along + across]))
        }
        d.markOccupied()
        return d
    }
}

/// Simple, original buildings on the real footprints, plus paddocks, ponds, roads, streams and barriers.
@MainActor
enum SiteBuilder {
    static func build(_ site: SiteData, terrain: Terrain) -> SCNNode {
        let root = SCNNode()
        root.addChildNode(buildings(site, terrain: terrain))

        // Paddocks / parking: asphalt slabs on their flattened pads.
        for a in site.paved {
            let y = terrain.height(a.centroid.x, a.centroid.y)
            let m = ProcTex.tiled(ProcTex.asphalt, metres: 1, rough: 0.85)
            let size = a.hi - a.lo
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(CGFloat(size.x / 7), CGFloat(size.y / 7), 1)
            m.multiply.contents = NSColor(white: 1, alpha: 1)
            m.emission.contents = NSColor(white: 0.06, alpha: 1)   // weathered, lighter than the track
            root.addChildNode(extruded(a.ring, ground: y - 0.5, height: 0.58, wall: m, roof: m, below: 0))
        }
        // Ponds sit in their hollows.
        let water = WorldController.mat(NSColor(red: 0.12, green: 0.2, blue: 0.22, alpha: 1), metal: 0.1, rough: 0.06)
        for a in site.water {
            let y = terrain.height(a.centroid.x, a.centroid.y)
            root.addChildNode(extruded(a.ring, ground: y - 0.5, height: 0.6 + 0.15, wall: water, roof: water, below: 0))
        }
        // Roads (draped on the terrain, stopping short of the circuit), streams, and the map's guard rails and fences:
        // each kind merged into one mesh per 600 m square of the map.
        func add(_ lines: [SiteData.Line], lift: (SiteData.Line) -> Double, vertical: (SiteData.Line) -> Double, material: SCNMaterial,
                 shadows: Bool) {
            var blocks: [Int: MeshBuf] = [:]
            for l in lines where l.pts.count > 1 {
                let mid = l.pts[l.pts.count / 2]
                drape(into: &blocks[Int(floor(mid.x / 600)) * 100_000 + Int(floor(mid.y / 600)), default: MeshBuf()], l, terrain: terrain,
                      lift: lift(l), vertical: vertical(l))
            }
            for (_, m) in blocks.sorted(by: { $0.key < $1.key }) where !m.isEmpty { root.addChildNode(m.node(material, shadows: shadows)) }
        }
        let asphalt = ProcTex.painted(ProcTex.asphalt, rough: 1, doubleSided: true)
        asphalt.diffuse.contentsTransform = SCNMatrix4MakeScale(1 / 7.0, 1 / 7.0, 1)
        add(site.roads, lift: { _ in 0.28 }, vertical: { _ in 0 }, material: asphalt, shadows: false)
        let stream = ProcTex.painted(rough: 0.06, metal: 0.1, doubleSided: true)
        stream.diffuse.contents = NSColor(red: 0.12, green: 0.2, blue: 0.22, alpha: 1)
        add(site.streams, lift: { _ in 0.08 }, vertical: { _ in 0 }, material: stream, shadows: false)
        let rail = ProcTex.painted(rough: 0.35, metal: 0.7, doubleSided: true)
        rail.diffuse.contents = NSColor(white: 0.78, alpha: 1)
        add(site.barriers.map { var l = $0; l.width = 0.12; return l }, lift: { $0.name == "fence" ? 1.0 : 0.62 },
            vertical: { $0.name == "fence" ? 1.6 : 0.33 }, material: rail, shadows: true)
        return root
    }

    /// Merge a tree of nodes into one mesh. SceneKit's flattenedClone loses nested groups' transforms, so lift
    /// every geometry node to the top level with its full transform first.
    static func merged(_ root: SCNNode) -> SCNNode {
        let flat = SCNNode()
        func walk(_ n: SCNNode, _ m: simd_float4x4) {
            let t = m * n.simdTransform
            if let g = n.geometry {
                let leaf = SCNNode(geometry: g)
                leaf.simdTransform = t
                flat.addChildNode(leaf)
            }
            for c in n.childNodes { walk(c, t) }
        }
        for c in root.childNodes { walk(c, matrix_identity_float4x4) }
        return flat.flattenedClone()
    }

    // MARK: Buildings

    /// Original buildings on the real footprints: houses and barns with pitched roofs, windows and chimneys; sheds and
    /// halls with flat roofs. Styles follow the region (rendered Eifel villages, New England clapboard and barns).
    /// Everything is merged into one mesh per wall or roof covering.
    private static func buildings(_ site: SiteData, terrain: Terrain) -> SCNNode {
        let german = site.region == "EIFEL"
        // Meshes per 600 m square of the map, so villages that are out of view cost nothing.
        struct Block { var walls = [MeshBuf](repeating: MeshBuf(), count: ProcTex.Facade.allCases.count)
                       var tiles = MeshBuf(), metal = MeshBuf(), plain = MeshBuf() }
        var blocks: [Int: Block] = [:]
        let storey: Float = 2.9, bay: Float = 3.2, below: Float = 1.5
        func rgb(_ r: Float, _ g: Float, _ b: Float) -> SIMD4<Float> { [r, g, b, 0] }
        let stuccoTints = [rgb(0.95, 0.94, 0.9), rgb(0.93, 0.89, 0.78), rgb(0.9, 0.84, 0.66), rgb(0.86, 0.86, 0.84), rgb(0.92, 0.8, 0.72),
                           rgb(0.8, 0.83, 0.78)]
        let boardTints = [rgb(0.94, 0.94, 0.92), rgb(0.9, 0.88, 0.8), rgb(0.62, 0.68, 0.72), rgb(0.78, 0.74, 0.62), rgb(0.5, 0.56, 0.48)]
        let barnTints = [rgb(0.6, 0.16, 0.12), rgb(0.5, 0.14, 0.11), rgb(0.42, 0.3, 0.22), rgb(0.82, 0.82, 0.8)]
        let metalTints = [rgb(0.82, 0.83, 0.84), rgb(0.7, 0.74, 0.78), rgb(0.86, 0.84, 0.78), rgb(0.55, 0.6, 0.58)]
        let tileTints = german ? [rgb(0.3, 0.31, 0.35), rgb(0.24, 0.25, 0.28), rgb(0.62, 0.3, 0.2), rgb(0.5, 0.24, 0.18)]
                               : [rgb(0.3, 0.3, 0.32), rgb(0.4, 0.36, 0.32), rgb(0.26, 0.28, 0.3)]
        let sheetTints = [rgb(0.5, 0.52, 0.55), rgb(0.28, 0.3, 0.33), rgb(0.42, 0.22, 0.18), rgb(0.26, 0.38, 0.3)]

        /// An upright wall from a to b (x, z), with whole window bays along it and whole storeys up it.
        func wall(_ out: inout MeshBuf, _ a: SIMD2<Float>, _ b: SIMD2<Float>, ground: Float, height: Float, outward: SIMD2<Float>,
                  tint: SIMD4<Float>) {
            let len = simd_distance(a, b)
            guard len > 0.05 else { return }
            let bays = max(1, (len / bay).rounded()), floors = height / storey
            var p0 = a, p1 = b
            let d = p1 - p0
            if simd_dot(SIMD2(d.y, -d.x), outward) > 0 { swap(&p0, &p1) }   // counter-clockwise seen from outside
            out.face([p0.x, ground - below, p0.y], [p1.x, ground - below, p1.y], [p1.x, ground + height, p1.y], [p0.x, ground + height, p0.y],
                     tint, uv0: [0, 0], uv1: [bays, floors + below / storey])
        }

        for (n, b) in site.buildings.enumerated() {
            // Skip map features that sit on the circuit itself (pit wall / timing booths drawn over the track).
            if terrain.touchesTrack(b.ring, margin: 11) { continue }
            let blockID = Int(floor(b.centroid.x / 600)) * 100_000 + Int(floor(b.centroid.y / 600))
            var blk = blocks.removeValue(forKey: blockID) ?? Block()   // taken out while it is filled: no copying
            defer { blocks[blockID] = blk }
            func h(_ k: Int) -> Float { Noise.hash(n, k, 99) }
            func pick(_ a: [SIMD4<Float>], _ k: Int) -> SIMD4<Float> { a[Int(h(k) * Float(a.count)) % a.count] }
            let area = Geo.area(b.ring)
            let ground = Float(b.ring.map { terrain.height($0.x, $0.y) }.min() ?? 0)
            let ring = b.ring.map { SIMD2<Float>(Float($0.x), Float($0.y)) }
            let centre = ring.reduce(.zero, +) / Float(ring.count)
            let r = Geo.rect(b.ring)
            let boxy = area / (r.len * r.wid) > 0.86

            // What kind of building this footprint is.
            let kind: ProcTex.Facade
            var floors: Float
            if b.name == "Tower" { kind = .metal; floors = 2 }
            else if area > 420 { kind = .metal; floors = area > 1500 ? 3 : 2 }
            else if area < 40 { kind = german ? (h(1) < 0.5 ? .barn : .stucco) : (h(1) < 0.6 ? .barn : .clapboard); floors = 1 }
            else if german { kind = h(1) < 0.84 ? .stucco : .barn; floors = area > 75 && h(2) < 0.7 ? 2 : 1 }
            else { kind = h(1) < 0.5 ? .clapboard : h(1) < 0.8 ? .barn : .metal; floors = area > 110 && h(2) < 0.6 ? 2 : 1 }
            if kind == .barn, area > 90 { floors = 1.7 }
            let tint = kind == .stucco ? pick(stuccoTints, 3) : kind == .clapboard ? pick(boardTints, 3)
                     : kind == .barn ? pick(barnTints, 3) : pick(metalTints, 3)
            var height = floors * storey + (area < 40 ? -0.3 : 0)
            if let m = b.measured { height = m.eaves; floors = max(1, (height / storey).rounded()) }

            if boxy, area < 650, b.name != "Tower" {
                // Pitched roof, ridge along the long side.
                var local = MeshBuf(), roof = MeshBuf(), extra = MeshBuf()
                let L = Float(r.len), W = Float(r.wid)
                let c: [SIMD2<Float>] = [[-L / 2, -W / 2], [L / 2, -W / 2], [L / 2, W / 2], [-L / 2, W / 2]]
                for k in 0..<4 { wall(&local, c[k], c[(k + 1) % 4], ground: 0, height: height, outward: (c[k] + c[(k + 1) % 4]) / 2, tint: tint) }
                var pitch: Float = german ? 0.75 : (area < 160 ? 0.62 : 0.4)
                if let m = b.measured { pitch = atan(m.rise / (W / 2)) }
                let o: Float = 0.45, rise = W / 2 * tan(pitch)
                let top = height + rise, eaveY = height - o * tan(pitch)
                let hx = L / 2 + o, hz = W / 2 + o
                let slope = hypot(hz, top - eaveY)
                let sheet = !german && h(4) < 0.55 || kind == .metal
                let roofTint = b.measured.map { SIMD4($0.roof, 0) } ?? (sheet ? pick(sheetTints, 5) : pick(tileTints, 5))
                let uvs: SIMD2<Float> = sheet ? [2 * hx / 3.2, slope / 4] : [2 * hx / 2.4, slope / 2.2]
                roof.face([-hx, eaveY, hz], [hx, eaveY, hz], [hx, top, 0], [-hx, top, 0], roofTint, uv0: [0, 0], uv1: uvs)
                roof.face([hx, eaveY, -hz], [-hx, eaveY, -hz], [-hx, top, 0], [hx, top, 0], roofTint, uv0: [0, 0], uv1: uvs)
                // Gable ends: the plain strip of the facade above the windows.
                for sx: Float in [1, -1] {
                    let n = SIMD3<Float>(sx, 0, 0)
                    let k = local.vertex([sx * L / 2, height, sx * W / 2], n, tint, [0, 0.2])
                    local.vertex([sx * L / 2, height, -sx * W / 2], n, tint, [W / bay, 0.2])
                    local.vertex([sx * L / 2, top, 0], n, tint, [W / bay / 2, 0.02])
                    local.tri(k, k + 1, k + 2)
                }
                if kind != .metal, area > 55, h(6) < 0.75 {   // chimney on the ridge
                    extra.box(center: [L * (h(7) - 0.5) * 0.6, top + 0.25, 0], size: [0.7, 1.5, 0.7],
                              color: german ? rgb(0.5, 0.3, 0.24) : rgb(0.52, 0.28, 0.22))
                }
                if kind == .barn || area < 40 {   // a big door on one long side
                    extra.box(center: [L * (h(8) - 0.5) * 0.4, 1.15, W / 2 + 0.03], size: [min(2.6, L * 0.5), 2.3, 0.06], color: rgb(0.24, 0.2, 0.17))
                } else {                          // front door with a step
                    extra.box(center: [L * (h(8) - 0.5) * 0.5, 1.05, W / 2 + 0.03], size: [1.0, 2.1, 0.06], color: rgb(0.28, 0.2, 0.16))
                    extra.box(center: [L * (h(8) - 0.5) * 0.5, 0.08, W / 2 + 0.5], size: [1.5, 0.16, 0.9], color: rgb(0.62, 0.62, 0.6))
                }
                let t = simd_float4x4.place([Float(r.c.x), ground, Float(r.c.y)], yaw: Float(atan2(-r.axis.y, r.axis.x)))
                blk.walls[kind.rawValue].append(local, t)
                if sheet { blk.metal.append(roof, t) } else { blk.tiles.append(roof, t) }
                blk.plain.append(extra, t)
            } else {
                // Any other outline: walls around it and a flat roof with a raised edge.
                var area2: Float = 0
                for i in 0..<ring.count { let p = ring[i], q = ring[(i + 1) % ring.count]; area2 += p.x * q.y - q.x * p.y }
                for i in 0..<ring.count {
                    let p = ring[i], q = ring[(i + 1) % ring.count], d = q - p
                    let out = SIMD2(d.y, -d.x) * (area2 > 0 ? 1 : -1)
                    wall(&blk.walls[kind.rawValue], p, q, ground: ground, height: height + 0.35, outward: out, tint: tint)
                }
                let roofTint = b.name == "Tower" ? rgb(0.3, 0.32, 0.35) : pick([rgb(0.42, 0.43, 0.45), rgb(0.55, 0.55, 0.53), rgb(0.33, 0.34, 0.37)], 5)
                for t in Geo.triangulate(ring) {
                    let k = blk.plain.vertex([t.0.x, ground + height, t.0.y], [0, 1, 0], roofTint)
                    blk.plain.vertex([t.1.x, ground + height, t.1.y], [0, 1, 0], roofTint)
                    blk.plain.vertex([t.2.x, ground + height, t.2.y], [0, 1, 0], roofTint)
                    blk.plain.tri(k, k + 1, k + 2)
                }
                if b.name == "Tower" {   // glazed race-control deck with an oversailing roof
                    let inner = ring.map { centre + ($0 - centre) * 0.82 }, y = ground + height + 0.35
                    for i in 0..<inner.count {
                        let p = inner[i], q = inner[(i + 1) % inner.count], d = q - p
                        let out = SIMD2(d.y, -d.x) * (area2 > 0 ? 1 : -1)
                        var p0 = p, p1 = q
                        if simd_dot(SIMD2((p1 - p0).y, -(p1 - p0).x), out) > 0 { swap(&p0, &p1) }
                        blk.plain.face([p0.x, y, p0.y], [p1.x, y, p1.y], [p1.x, y + 2.8, p1.y], [p0.x, y + 2.8, p0.y], rgb(0.13, 0.2, 0.27))
                    }
                    for t in Geo.triangulate(ring) {
                        for (yy, up) in [(y + 2.8, false), (y + 3.05, true)] {
                            let k = blk.plain.vertex([t.0.x, yy, t.0.y], [0, up ? 1 : -1, 0], rgb(0.9, 0.9, 0.88))
                            blk.plain.vertex([t.1.x, yy, t.1.y], [0, up ? 1 : -1, 0], rgb(0.9, 0.9, 0.88))
                            blk.plain.vertex([t.2.x, yy, t.2.y], [0, up ? 1 : -1, 0], rgb(0.9, 0.9, 0.88))
                            blk.plain.tri(k, k + 1, k + 2)
                        }
                    }
                } else if kind == .metal, area > 300 {   // roller doors along the longest wall
                    var best = 0
                    for i in 0..<ring.count where simd_distance(ring[i], ring[(i + 1) % ring.count]) > simd_distance(ring[best], ring[(best + 1) % ring.count]) { best = i }
                    let p = ring[best], q = ring[(best + 1) % ring.count], d = simd_normalize(q - p), len = simd_distance(p, q)
                    let out = simd_normalize(SIMD2(d.y, -d.x) * (area2 > 0 ? 1 : -1))
                    var x: Float = 3
                    while x + 4 < len {
                        let m = p + d * (x + 1.8) + out * 0.04
                        var door = MeshBuf()
                        door.box(center: [0, 1.7, 0], size: [3.6, 3.4, 0.06], color: rgb(0.34, 0.37, 0.4))
                        blk.plain.append(door, .place([m.x, ground, m.y], yaw: atan2(out.x, out.y)))
                        x += 6.5
                    }
                }
            }
        }
        let node = SCNNode()
        let wallMats = ProcTex.Facade.allCases.map { f in
            ProcTex.painted(ProcTex.facades[f.rawValue], rough: f == .metal ? 0.55 : 0.85, metal: f == .metal ? 0.3 : 0, doubleSided: true)
        }
        let tileMat = ProcTex.painted(ProcTex.roofTiles, rough: 0.8, doubleSided: true)
        let sheetMat = ProcTex.painted(ProcTex.roofMetal, rough: 0.45, metal: 0.4, doubleSided: true)
        let plainMat = ProcTex.painted(rough: 0.7, doubleSided: true)
        for (_, blk) in blocks.sorted(by: { $0.key < $1.key }) {
            for (i, w) in blk.walls.enumerated() where !w.isEmpty { node.addChildNode(w.node(wallMats[i])) }
            if !blk.tiles.isEmpty { node.addChildNode(blk.tiles.node(tileMat)) }
            if !blk.metal.isEmpty { node.addChildNode(blk.metal.node(sheetMat)) }
            if !blk.plain.isEmpty { node.addChildNode(blk.plain.node(plainMat)) }
        }
        return node
    }

    /// Extrude a footprint up from `ground` (and `below` metres into the ground for slopes).
    private static func extruded(_ ring: [SIMD2<Double>], ground: Double, height: Double, wall: SCNMaterial, roof: SCNMaterial,
                                 below: Double = 1.5) -> SCNNode {
        let c = ring.reduce(.zero, +) / Double(ring.count)
        let path = NSBezierPath()
        for (i, p) in ring.enumerated() {
            let q = NSPoint(x: p.x - c.x, y: -(p.y - c.y))
            i == 0 ? path.move(to: q) : path.line(to: q)
        }
        path.close()
        let depth = height + below
        let shape = SCNShape(path: path, extrusionDepth: CGFloat(depth))
        shape.materials = [roof, roof, wall]
        let node = SCNNode(geometry: shape)
        node.simdOrientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        node.simdPosition = [Float(c.x), Float(ground - below + depth / 2), Float(c.y)]
        return node
    }

    /// A strip along a polyline, following the terrain; with `vertical` it stands up as a rail/fence instead.
    private static func drape(into m: inout MeshBuf, _ line: SiteData.Line, terrain: Terrain, lift: Double, vertical: Double = 0) {
        var dense: [SIMD2<Double>] = []
        for i in 0..<(line.pts.count - 1) {
            let a = line.pts[i], b = line.pts[i + 1]
            let n = max(1, Int(simd_distance(a, b) / 3))
            for k in 0..<n { dense.append(a + (b - a) * Double(k) / Double(n)) }
        }
        if let last = line.pts.last { dense.append(last) }
        let first = m.pos.count
        var run = 0.0, prevOK = false
        let clearance = 4.6 + line.width / 2 - 1
        for (i, p) in dense.enumerated() {
            let prev = dense[max(i - 1, 0)], next = dense[min(i + 1, dense.count - 1)]
            let dir = simd_normalize(next - prev + SIMD2(1e-9, 0))
            let side = SIMD2(-dir.y, dir.x) * (line.width / 2)
            if i > 0 { run += simd_distance(p, prev) }
            let ok = terrain.distanceToTrack(p.x, p.y) > clearance
            let y = terrain.height(p.x, p.y) + lift
            let k: UInt32
            if vertical > 0 {
                k = m.vertex([Float(p.x), Float(y), Float(p.y)], [0, 1, 0], [1, 1, 1, 0], [0, Float(run)])
                m.vertex([Float(p.x), Float(y + vertical), Float(p.y)], [0, 1, 0], [1, 1, 1, 0], [Float(line.width), Float(run)])
            } else {
                k = m.vertex([Float(p.x + side.x), Float(y), Float(p.y + side.y)], [0, 1, 0], [1, 1, 1, 0], [0, Float(run)])
                m.vertex([Float(p.x - side.x), Float(y), Float(p.y - side.y)], [0, 1, 0], [1, 1, 1, 0], [Float(line.width), Float(run)])
            }
            if ok && prevOK {
                // Flat strips face up whichever way the line was drawn.
                let a = m.pos[Int(k - 2)], b = m.pos[Int(k)], c = m.pos[Int(k - 1)]
                if vertical > 0 || simd_cross(b - a, c - a).y > 0 { m.tri(k - 2, k, k - 1); m.tri(k - 1, k, k + 1) }
                else { m.tri(k - 2, k - 1, k); m.tri(k - 1, k + 1, k) }
            }
            prevOK = ok
        }
        m.smoothNormals(from: first)
    }
}

extension SiteData {
    /// Lime Rock's buildings by index: eaves (m), roof rise (m), roof colour. From the 2023 lidar and spring aerial photo.
    private static let limeRockRoofs: [Int: (Float, Float, Float, Float, Float)] = [
        0: (3.5, 1.3, 127, 124, 119), 1: (3.3, 0.9, 136, 133, 126), 2: (6.3, 3.6, 111, 126, 129), 3: (3.5, 0.8, 87, 101, 112),
        4: (5.4, 0.6, 133, 132, 130), 5: (2.7, 3.6, 126, 115, 129), 6: (3.7, 3.0, 145, 138, 130), 7: (2.9, 3.6, 99, 98, 103),
        8: (2.9, 3.6, 106, 98, 96), 9: (3.6, 1.7, 105, 113, 126), 10: (4.2, 3.6, 120, 115, 111), 11: (6.0, 3.6, 70, 79, 98),
        12: (2.2, 0.8, 139, 133, 137), 13: (4.8, 3.6, 73, 72, 80), 14: (4.6, 3.6, 103, 104, 108), 15: (4.0, 2.7, 166, 171, 175),
        17: (3.2, 2.8, 120, 126, 140), 19: (3.3, 3.6, 90, 81, 84), 22: (4.5, 3.6, 88, 88, 96), 23: (4.3, 3.6, 104, 98, 112),
        24: (6.4, 3.6, 41, 47, 63), 27: (3.9, 3.6, 193, 133, 123), 28: (4.9, 3.6, 202, 200, 201), 31: (5.1, 0.6, 190, 189, 187),
        32: (5.8, 3.6, 75, 75, 85), 33: (3.3, 2.3, 89, 86, 93), 34: (4.1, 3.6, 96, 93, 102), 36: (5.1, 3.6, 125, 115, 116),
        37: (4.7, 3.6, 115, 107, 104), 39: (7.5, 3.6, 77, 83, 97), 43: (5.1, 3.6, 76, 78, 75), 44: (5.3, 3.6, 84, 93, 108),
        47: (2.6, 1.9, 165, 165, 157), 53: (3.5, 3.6, 127, 119, 116), 54: (2.4, 0.8, 100, 100, 108), 57: (2.8, 1.8, 103, 100, 107),
        58: (7.5, 3.6, 115, 107, 104), 59: (3.8, 3.6, 78, 79, 83), 62: (3.6, 3.6, 118, 119, 121), 65: (4.4, 3.6, 148, 142, 142),
        66: (7.0, 3.6, 150, 146, 145), 68: (5.9, 3.1, 88, 92, 104), 69: (2.2, 3.6, 131, 122, 123), 70: (6.0, 3.6, 118, 116, 117),
        73: (6.5, 3.1, 122, 128, 140), 75: (7.2, 3.6, 134, 123, 117), 77: (3.6, 3.6, 91, 90, 98), 78: (5.8, 3.6, 105, 100, 104),
        79: (7.5, 3.6, 130, 129, 135), 80: (7.5, 3.6, 112, 106, 106), 81: (7.5, 3.6, 119, 118, 116), 82: (3.4, 3.6, 96, 84, 86),
        83: (7.5, 3.6, 125, 124, 129), 84: (2.8, 3.6, 175, 173, 178), 85: (3.3, 3.6, 114, 114, 116), 86: (7.5, 3.6, 119, 118, 124),
        87: (5.6, 3.6, 75, 75, 85), 88: (5.2, 3.6, 110, 114, 126), 89: (4.0, 3.6, 73, 75, 87), 90: (7.5, 3.6, 119, 119, 127),
        91: (3.9, 3.6, 141, 130, 124), 92: (7.5, 3.6, 90, 87, 96), 93: (4.1, 2.3, 119, 110, 111), 94: (3.3, 3.6, 57, 44, 51),
        95: (5.4, 3.6, 103, 102, 110), 96: (2.9, 1.9, 121, 124, 107), 97: (3.5, 3.6, 111, 91, 100), 98: (3.0, 0.6, 91, 98, 106),
        100: (2.0, 3.2, 167, 170, 175), 101: (6.8, 3.6, 96, 99, 106), 102: (2.9, 1.3, 60, 67, 77), 103: (2.2, 2.1, 66, 70, 79),
        104: (5.4, 2.4, 131, 123, 121), 106: (4.0, 3.6, 93, 87, 91), 107: (3.5, 3.3, 108, 100, 97), 108: (5.6, 3.6, 150, 138, 140),
        109: (5.8, 3.6, 106, 102, 99), 113: (7.5, 3.6, 129, 130, 135), 114: (3.6, 3.6, 20, 34, 60), 115: (5.1, 2.3, 108, 117, 114),
        116: (5.7, 3.6, 134, 124, 125), 120: (3.6, 3.6, 117, 120, 125), 122: (4.4, 3.6, 93, 99, 113), 124: (3.1, 1.3, 139, 126, 118),
        125: (5.1, 3.6, 111, 111, 119), 126: (4.5, 3.3, 128, 127, 133), 127: (7.5, 3.6, 36, 47, 67), 129: (5.3, 3.6, 80, 84, 96),
        130: (2.8, 1.0, 75, 78, 87), 131: (2.6, 1.6, 144, 136, 134), 132: (3.5, 3.6, 86, 90, 93), 134: (6.9, 3.6, 134, 125, 118),
        135: (4.7, 3.6, 94, 94, 102), 136: (4.5, 3.6, 143, 133, 131), 137: (4.6, 3.6, 65, 71, 93), 139: (3.4, 3.3, 88, 77, 73),
        141: (7.1, 3.6, 102, 105, 112), 142: (2.9, 1.3, 127, 122, 119), 143: (7.5, 3.6, 132, 121, 117),
    ]

    /// Use the surveyed heights and roof colours, and leave out what the map builder draws itself.
    mutating func survey(scale: Double) {
        for (i, r) in Self.limeRockRoofs where i < buildings.count {
            buildings[i].measured = (r.0, r.1, SIMD3(r.2, r.3, r.4) / 255 * 0.8)
        }
        buildings.removeAll { $0.name == "Tower" }
    }
}
