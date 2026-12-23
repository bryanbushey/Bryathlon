import AppKit
import SceneKit
import TrainerCore
import simd

/// A growable triangle mesh (positions, normals, colours, UVs). Scenery is built into a few of these and handed to
/// SceneKit as single geometries, so thousands of trees, posts or kerb stones cost one draw call each.
/// Colour alpha is a "tintable" flag while building (1 = takes the tint in `append`, 0 = keeps its own colour).
struct MeshBuf {
    var pos: [SIMD3<Float>] = []
    var nrm: [SIMD3<Float>] = []
    var col: [SIMD4<Float>] = []
    var uv: [SIMD2<Float>] = []
    var idx: [UInt32] = []

    var isEmpty: Bool { idx.isEmpty }
    var triangles: Int { idx.count / 3 }

    @discardableResult
    mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float> = [0, 1, 0], _ c: SIMD4<Float> = [1, 1, 1, 1],
                         _ t: SIMD2<Float> = .zero) -> UInt32 {
        pos.append(p); nrm.append(n); col.append(c); uv.append(t)
        return UInt32(pos.count - 1)
    }

    mutating func tri(_ a: UInt32, _ b: UInt32, _ c: UInt32) { idx.append(a); idx.append(b); idx.append(c) }
    mutating func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) { tri(a, b, c); tri(a, c, d) }

    /// A flat quad with its own vertices (counter-clockwise seen from the front), UVs 0...1 scaled by `uvScale`.
    mutating func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                       _ color: SIMD4<Float> = [1, 1, 1, 1], uv0: SIMD2<Float> = [0, 0], uv1: SIMD2<Float> = [1, 1]) {
        let n = simd_normalize(simd_cross(b - a, c - a))
        let k = vertex(a, n, color, [uv0.x, uv1.y])
        vertex(b, n, color, [uv1.x, uv1.y]); vertex(c, n, color, [uv1.x, uv0.y]); vertex(d, n, color, [uv0.x, uv0.y])
        quad(k, k + 1, k + 2, k + 3)
    }

    /// Add another mesh, transformed. `tint` multiplies the colours of its tintable vertices.
    mutating func append(_ m: MeshBuf, _ t: simd_float4x4 = matrix_identity_float4x4, tint: SIMD3<Float> = [1, 1, 1]) {
        let base = UInt32(pos.count)
        let r = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z), SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z),
                              SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        let o = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        pos.reserveCapacity(pos.count + m.pos.count)
        for i in 0..<m.pos.count {
            pos.append(r * m.pos[i] + o)
            nrm.append(simd_normalize(r * m.nrm[i]))
            let c = m.col[i]
            let k = SIMD3(c.x, c.y, c.z) * (SIMD3<Float>(repeating: 1) + (tint - 1) * c.w)
            col.append(SIMD4(k, c.w))
        }
        uv.append(contentsOf: m.uv)
        idx.reserveCapacity(idx.count + m.idx.count)
        for i in m.idx { idx.append(i + base) }
    }

    /// Normals from the triangles (area weighted), for everything from vertex `from` on.
    mutating func smoothNormals(from: Int = 0) {
        for i in from..<pos.count { nrm[i] = .zero }
        var t = 0
        while t < idx.count {
            let a = Int(idx[t]), b = Int(idx[t + 1]), c = Int(idx[t + 2])
            t += 3
            guard a >= from, b >= from, c >= from else { continue }
            let n = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
            nrm[a] += n; nrm[b] += n; nrm[c] += n
        }
        for i in from..<pos.count {
            let l = simd_length(nrm[i])
            nrm[i] = l > 1e-9 ? nrm[i] / l : [0, 1, 0]
        }
    }

    /// Flip triangles (from index `from` on) whose front does not face away from `centre`.
    mutating func orient(from: Int, away centre: SIMD3<Float>) {
        var t = from
        while t < idx.count {
            let a = pos[Int(idx[t])], b = pos[Int(idx[t + 1])], c = pos[Int(idx[t + 2])]
            if simd_dot(simd_cross(b - a, c - a), (a + b + c) / 3 - centre) < 0 { idx.swapAt(t + 1, t + 2) }
            t += 3
        }
    }

    /// Give every triangle its own vertices and face normal (crisp rock and roof edges).
    func flatShaded() -> MeshBuf {
        var out = MeshBuf()
        var t = 0
        while t < idx.count {
            let a = Int(idx[t]), b = Int(idx[t + 1]), c = Int(idx[t + 2])
            t += 3
            let n = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
            let l = simd_length(n)
            guard l > 1e-9 else { continue }
            let k = out.vertex(pos[a], n / l, col[a], uv[a])
            out.vertex(pos[b], n / l, col[b], uv[b]); out.vertex(pos[c], n / l, col[c], uv[c])
            out.tri(k, k + 1, k + 2)
        }
        return out
    }

    @MainActor
    func geometry(_ material: SCNMaterial) -> SCNGeometry {
        // Packed (12-byte) vectors: big forests are millions of vertices.
        func packed(_ a: [SIMD3<Float>]) -> Data {
            var out = [Float](repeating: 0, count: a.count * 3)
            for i in a.indices { out[i * 3] = a[i].x; out[i * 3 + 1] = a[i].y; out[i * 3 + 2] = a[i].z }
            return out.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        func source(_ data: Data, _ semantic: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: data, semantic: semantic, vectorCount: pos.count, usesFloatComponents: true,
                              componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
        }
        let g = SCNGeometry(sources: [
            source(packed(pos), .vertex, 3), source(packed(nrm), .normal, 3),
            source(packed(col.map { SIMD3($0.x, $0.y, $0.z) }), .color, 3),
            source(uv.withUnsafeBufferPointer { Data(buffer: $0) }, .texcoord, 2),
        ], elements: [SCNGeometryElement(data: idx.withUnsafeBufferPointer { Data(buffer: $0) }, primitiveType: .triangles,
                                         primitiveCount: idx.count / 3, bytesPerIndex: 4)])
        g.materials = [material]
        return g
    }

    /// Middle of the mesh's bounding box.
    var centre: SIMD3<Float> {
        guard var lo = pos.first else { return .zero }
        var hi = lo
        for p in pos { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        return (lo + hi) / 2
    }

    func moved(by d: SIMD3<Float>) -> MeshBuf {
        var m = self
        for i in m.pos.indices { m.pos[i] += d }
        return m
    }

    @MainActor
    func node(_ material: SCNMaterial, shadows: Bool = true) -> SCNNode {
        let n = SCNNode(geometry: geometry(material))
        n.castsShadow = shadows
        return n
    }
}

// MARK: - Shapes

extension MeshBuf {
    /// Unit icosphere (vertices on the unit sphere), subdivided `level` times: 20, 80, 320 triangles.
    static func icosphere(_ level: Int) -> (v: [SIMD3<Float>], i: [UInt32]) {
        let t = Float((1 + 5.0.squareRoot()) / 2)
        var v: [SIMD3<Float>] = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t],
                                 [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]].map { simd_normalize($0) }
        var f: [UInt32] = [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
                           3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
        for _ in 0..<level {
            var mid: [UInt64: UInt32] = [:]
            func m(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                if let k = mid[key] { return k }
                v.append(simd_normalize(v[Int(a)] + v[Int(b)]))
                mid[key] = UInt32(v.count - 1)
                return UInt32(v.count - 1)
            }
            var g: [UInt32] = []
            for k in stride(from: 0, to: f.count, by: 3) {
                let a = f[k], b = f[k + 1], c = f[k + 2]
                let ab = m(a, b), bc = m(b, c), ca = m(c, a)
                g += [a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]
            }
            f = g
        }
        return (v, f)
    }

    private static let spheres = [icosphere(0), icosphere(1), icosphere(2)]

    /// A lumpy ball: an icosphere pushed in and out by noise. `shade` darkens the underside (cheap ambient occlusion).
    mutating func blob(center: SIMD3<Float>, radius: SIMD3<Float>, level: Int, seed: UInt32, lump: Float = 0.25,
                       color: SIMD4<Float> = [1, 1, 1, 1], shade: Float = 0.45, normalFrom: SIMD3<Float>? = nil,
                       uvScale: Float = 0.4) {
        let s = Self.spheres[min(max(level, 0), 2)]
        let base = UInt32(pos.count)
        let off = Double(seed % 977) * 3.1
        let f = level >= 2 ? 2.4 : 1.7   // finer lumps where there are vertices to carry them
        for v in s.v {
            let n = Noise.fbm(Double(v.x) * f + off, Double(v.y) * f + Double(v.z) * f * 0.77 + off * 0.7, octaves: level >= 2 ? 3 : 2, seed: seed)
            let p = center + v * radius * (1 + (n - 0.5) * 2 * lump)
            let outward = simd_normalize(v / simd_max(radius, SIMD3(repeating: 0.01)))
            let nn = normalFrom.map { simd_normalize(simd_normalize(p - $0) * 0.65 + outward * 0.35) } ?? outward
            let k = 1 - shade * (0.5 - 0.5 * v.y) + (n - 0.5) * 0.3
            vertex(p, nn, SIMD4(SIMD3(color.x, color.y, color.z) * k, color.w), SIMD2(p.x + p.z * 0.7, p.y) * uvScale)
        }
        for i in s.i { idx.append(base + i) }
    }

    /// A tapered tube from a to b (no end caps unless `cap`).
    mutating func tube(_ a: SIMD3<Float>, _ b: SIMD3<Float>, r0: Float, r1: Float, sides: Int = 6,
                       color: SIMD4<Float> = [1, 1, 1, 0], color1: SIMD4<Float>? = nil, cap: Bool = false, ribs: Float = 0) {
        let axis = simd_normalize(b - a)
        let firstIndex = idx.count
        let ref: SIMD3<Float> = abs(axis.y) > 0.95 ? [1, 0, 0] : [0, 1, 0]
        let u = simd_normalize(simd_cross(ref, axis)), w = simd_cross(axis, u)
        let base = UInt32(pos.count)
        let len = simd_distance(a, b)
        for k in 0...sides {
            let ang = Float(k) / Float(sides) * 2 * .pi
            let dir = u * cos(ang) + w * sin(ang)
            let n = simd_normalize(dir + axis * ((r0 - r1) / max(len, 0.001)))
            let rib = SIMD4<Float>(SIMD3(repeating: k % 2 == 0 ? 1 : 1 - ribs), 1)
            vertex(a + dir * r0, n, color * rib, [Float(k) / Float(sides), 0])
            vertex(b + dir * r1, n, (color1 ?? color) * rib, [Float(k) / Float(sides), len])
        }
        for k in 0..<UInt32(sides) {
            let p = base + k * 2
            quad(p, p + 2, p + 3, p + 1)
        }
        if cap, r1 > 0 {
            let c = vertex(b, axis, color1 ?? color)
            for k in 0..<UInt32(sides) {
                let p = base + k * 2 + 1
                let q = vertex(pos[Int(p)], axis, color1 ?? color), r = vertex(pos[Int(p + 2)], axis, color1 ?? color)
                tri(c, q, r)
            }
        }
        orient(from: firstIndex, away: (a + b) / 2 - axis * (cap ? len : 0))
    }

    /// An axis-aligned box (flat faces, UVs 0...1 on each).
    mutating func box(center c: SIMD3<Float>, size s: SIMD3<Float>, color: SIMD4<Float> = [1, 1, 1, 0]) {
        let h = s / 2
        let p: [SIMD3<Float>] = [[-h.x, -h.y, -h.z], [h.x, -h.y, -h.z], [h.x, h.y, -h.z], [-h.x, h.y, -h.z],
                                 [-h.x, -h.y, h.z], [h.x, -h.y, h.z], [h.x, h.y, h.z], [-h.x, h.y, h.z]].map { $0 + c }
        face(p[4], p[5], p[6], p[7], color)   // +z
        face(p[1], p[0], p[3], p[2], color)   // -z
        face(p[5], p[1], p[2], p[6], color)   // +x
        face(p[0], p[4], p[7], p[3], color)   // -x
        face(p[7], p[6], p[2], p[3], color)   // top
        face(p[0], p[1], p[5], p[4], color)   // bottom
    }

    /// A strip along the course between two ride distances. `profile` runs across the road from the rider's left
    /// (+lateral) to the right; `dy` lifts a point above the road surface, `u` is its texture coordinate. The strip
    /// faces up (use a double-sided material for upright profiles). `worldUV` maps the texture in world metres instead.
    mutating func strip(_ l: CourseLayout, from: Double, to: Double, step: Double = 5,
                        profile: [(lat: Double, dy: Float, u: Float)], vMetres: Float = 1,
                        color: SIMD4<Float> = [1, 1, 1, 0], worldUV: Bool = false) {
        let start = pos.count
        let w = UInt32(profile.count)
        var m = from, rows: UInt32 = 0
        while true {
            let d = min(m, to)
            for p in profile {
                let q = l.pose(at: d, lateral: p.lat)
                vertex([Float(q.x), Float(q.y) + p.dy, Float(q.z)], [0, 1, 0], color,
                       worldUV ? [Float(q.x), Float(q.z)] : [p.u, Float(d) / vMetres])
            }
            rows += 1
            if d >= to { break }
            m += step
        }
        guard rows > 1 else { return }
        for r in 0..<(rows - 1) {
            for k in 0..<(w - 1) {
                let a = UInt32(start) + r * w + k, b = a + 1, c = a + w, e = c + 1
                tri(a, b, c); tri(b, e, c)
            }
        }
        smoothNormals(from: start)
    }
}

extension simd_float4x4 {
    /// Translate, rotate about y, then scale.
    static func place(_ p: SIMD3<Float>, yaw: Float = 0, scale: SIMD3<Float> = [1, 1, 1]) -> simd_float4x4 {
        var m = simd_float4x4(simd_quatf(angle: yaw, axis: [0, 1, 0])) * simd_float4x4(diagonal: SIMD4(scale, 1))
        m.columns.3 = SIMD4(p, 1)
        return m
    }
}
