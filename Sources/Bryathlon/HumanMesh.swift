import AppKit
import SceneKit
import simd

/// The rider's body: a sculpted, rigged human mesh (see HumanMeshData), loaded from its binary glTF, turned to the
/// bike's axes (x sideways with +x the rider's left, y up, +z forward), scaled, smoothed by subdivision and skinned
/// to a flat list of bone nodes that `HumanBody` poses.
enum HumanMesh {
    /// The mesh is 1.95 m tall as modelled; this brings the rider to about 1.85 m.
    static let scale: Float = 0.95

    struct Joint {
        var name: String
        var parent: Int                 // index into `joints`, -1 for the root; parents always come first
        var pos: SIMD3<Float>           // rest position of the joint (bone head)
        var rot: simd_float3x3          // rest orientation; the bone runs along its +y
        var relT: SIMD3<Float>          // rest offset from the parent, in the parent's frame
        var relR: simd_float3x3
    }

    struct Model {
        var joints: [Joint] = []
        var index: [String: Int] = [:]
        // The mesh as modelled (one entry per glTF vertex), for baking textures.
        var basePos: [SIMD3<Float>] = []        // bike axes, scaled
        var baseUV: [SIMD2<Float>] = []
        var baseTris: [Int] = []
        var baseWeights: [Float] = []           // joints.count per vertex
        // The smoothed mesh standing at rest, one entry per triangle corner, for painting textures.
        var bakePos: [SIMD3<Float>] = []
        var bakeUV: [SIMD2<Float>] = []
        var bakeGroups: [SIMD3<Float>] = []     // how much of each corner belongs to an arm, a hand, the head
        // The smoothed, skinned mesh.
        var geometry = SCNGeometry()
        var boneWeights = SCNGeometrySource(vertices: [])
        var boneIndices = SCNGeometrySource(vertices: [])
        var inverseBind: [NSValue] = []
        var paintJoints: [SIMD3<Float>] = []    // joints before `broaden`, matching the bake arrays
    }

    static let model: Model = load()

    static func m4(_ r: simd_float3x3, _ t: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(SIMD4<Float>(r.columns.0, 0), SIMD4<Float>(r.columns.1, 0), SIMD4<Float>(r.columns.2, 0), SIMD4<Float>(t, 1))
    }

    private static func load() -> Model {
        let data = Data(base64Encoded: HumanMeshData.glbBase64)!
        func u32(_ o: Int) -> Int { Int(data.subdata(in: o..<(o + 4)).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) }
        let jsonLen = u32(12)
        let json = try! JSONSerialization.jsonObject(with: data.subdata(in: 20..<(20 + jsonLen))) as! [String: Any]
        let bin = data.subdata(in: (20 + jsonLen + 8)..<data.count)
        let accessors = json["accessors"] as! [[String: Any]]
        let views = json["bufferViews"] as! [[String: Any]]
        func floats(_ a: Int) -> [Float] {
            let acc = accessors[a], view = views[acc["bufferView"] as! Int]
            let comps = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16][acc["type"] as! String]!
            let count = acc["count"] as! Int, type = acc["componentType"] as! Int
            let size = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][type]!
            let stride = (view["byteStride"] as? Int) ?? comps * size
            let base = ((view["byteOffset"] as? Int) ?? 0) + ((acc["byteOffset"] as? Int) ?? 0)
            var out = [Float](); out.reserveCapacity(count * comps)
            bin.withUnsafeBytes { raw in
                for i in 0..<count { for c in 0..<comps {
                    let o = base + i * stride + c * size
                    switch type {
                    case 5126: out.append(raw.loadUnaligned(fromByteOffset: o, as: Float.self))
                    case 5125: out.append(Float(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)))
                    case 5123: out.append(Float(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self)))
                    case 5121: out.append(Float(raw.loadUnaligned(fromByteOffset: o, as: UInt8.self)))
                    default: out.append(0)
                    }
                } }
            }
            return out
        }

        // Node tree → world transforms in the file's axes.
        let nodes = json["nodes"] as! [[String: Any]]
        var local: [simd_float4x4] = [], children: [[Int]] = [], parent = [Int](repeating: -1, count: nodes.count)
        for (i, n) in nodes.enumerated() {
            func f(_ key: String) -> [Float]? { (n[key] as? [NSNumber])?.map { $0.floatValue } }
            let t = f("translation") ?? [0, 0, 0], q = f("rotation") ?? [0, 0, 0, 1]
            var m = simd_float4x4(simd_quatf(ix: q[0], iy: q[1], iz: q[2], r: q[3]))
            m.columns.3 = [t[0], t[1], t[2], 1]
            local.append(m)
            let kids = (n["children"] as? [Int]) ?? []
            children.append(kids)
            for k in kids { parent[k] = i }
        }
        var world = [simd_float4x4](repeating: matrix_identity_float4x4, count: nodes.count)
        func walk(_ i: Int, _ p: simd_float4x4) { world[i] = p * local[i]; for k in children[i] { walk(k, world[i]) } }
        for i in nodes.indices where parent[i] < 0 { walk(i, matrix_identity_float4x4) }

        // File axes (x forward, z to the rider's right) → bike axes, scaled.
        let k = scale
        func bike(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(-v.z, v.y, v.x) }
        let skin = (json["skins"] as! [[String: Any]])[0]
        let skinJoints = skin["joints"] as! [Int]
        let ib = floats(skin["inverseBindMatrices"] as! Int)
        var skinM: [simd_float4x4] = []          // file-space bind-pose skinning matrices (identity if rest = bind)
        for (j, n) in skinJoints.enumerated() {
            let c = (0..<4).map { col in SIMD4<Float>(ib[j * 16 + col * 4], ib[j * 16 + col * 4 + 1], ib[j * 16 + col * 4 + 2], ib[j * 16 + col * 4 + 3]) }
            skinM.append(world[n] * simd_float4x4(c[0], c[1], c[2], c[3]))
        }

        var m = Model()
        // Joints, parents first.
        let jointOf = Dictionary(uniqueKeysWithValues: skinJoints.enumerated().map { ($1, $0) })
        var order: [Int] = []                    // skin joint numbers in parents-first order
        func visit(_ n: Int) { if let j = jointOf[n] { order.append(j) }; for c in children[n] { visit(c) } }
        for i in nodes.indices where parent[i] < 0 { visit(i) }
        var newIndex = [Int](repeating: 0, count: skinJoints.count)
        for (new, old) in order.enumerated() { newIndex[old] = new }
        for old in order {
            let n = skinJoints[old], w = world[n]
            func col(_ c: SIMD4<Float>) -> SIMD3<Float> { simd_normalize(bike([c.x, c.y, c.z])) }
            let rot = simd_float3x3(col(w.columns.0), col(w.columns.1), col(w.columns.2))
            let pos = bike([w.columns.3.x, w.columns.3.y, w.columns.3.z]) * k
            var p = parent[n]
            while p >= 0, jointOf[p] == nil { p = parent[p] }
            let pj = p >= 0 ? newIndex[jointOf[p]!] : -1
            var j = Joint(name: (nodes[n]["name"] as? String) ?? "", parent: pj, pos: pos, rot: rot, relT: pos, relR: rot)
            if pj >= 0 {
                j.relT = m.joints[pj].rot.transpose * (pos - m.joints[pj].pos)
                j.relR = m.joints[pj].rot.transpose * rot
            }
            m.index[j.name] = m.joints.count
            m.joints.append(j)
        }
        let nJ = m.joints.count

        // Mesh, moved to its bind pose in bike axes.
        let prim = (((json["meshes"] as! [[String: Any]])[0]["primitives"] as! [[String: Any]])[0])
        let attrs = prim["attributes"] as! [String: Int]
        let p = floats(attrs["POSITION"]!), uv = floats(attrs["TEXCOORD_0"]!)
        let jn = floats(attrs["JOINTS_0"]!), wt = floats(attrs["WEIGHTS_0"]!)
        let nV = p.count / 3
        m.baseWeights = [Float](repeating: 0, count: nV * nJ)
        for i in 0..<nV {
            let v = SIMD4<Float>(p[i * 3], p[i * 3 + 1], p[i * 3 + 2], 1)
            var sum = SIMD4<Float>(repeating: 0), total: Float = 0
            for c in 0..<4 where wt[i * 4 + c] > 0 {
                let j = Int(jn[i * 4 + c]), w = wt[i * 4 + c]
                sum += (skinM[j] * v) * w; total += w
                m.baseWeights[i * nJ + newIndex[j]] += w
            }
            if total > 0 { sum /= total; for j in 0..<nJ { m.baseWeights[i * nJ + j] /= total } }
            m.basePos.append(bike([sum.x, sum.y, sum.z]) * k)
            m.baseUV.append([uv[i * 2], uv[i * 2 + 1]])
        }
        m.baseTris = floats(prim["indices"] as! Int).map { Int($0) }
        m.paintJoints = m.joints.map { $0.pos }
        buildGeometry(&m)
        m.inverseBind = m.joints.map { j in
            return NSValue(scnMatrix4: SCNMatrix4(m4(j.rot.transpose, -(j.rot.transpose * j.pos))))
        }
        return m
    }

    // MARK: - Smoothing (Loop subdivision) and the SceneKit geometry

    private struct Tris {
        var pos: [SIMD3<Float>]
        var w: [Float]                  // nJ per vertex
        var tris: [Int]
        var cuv: [SIMD2<Float>]         // one per triangle corner
    }

    private static func subdivide(_ m: Tris, nJ: Int) -> Tris {
        let nV = m.pos.count
        var edgeIndex: [UInt64: Int] = [:], edgeEnds: [(Int, Int)] = [], edgeOpp: [[Int]] = []
        func key(_ a: Int, _ b: Int) -> UInt64 { UInt64(min(a, b)) << 32 | UInt64(max(a, b)) }
        var triEdges = [Int](repeating: 0, count: m.tris.count)
        for t in 0..<(m.tris.count / 3) {
            for e in 0..<3 {
                let a = m.tris[t * 3 + e], b = m.tris[t * 3 + (e + 1) % 3], c = m.tris[t * 3 + (e + 2) % 3]
                let kk = key(a, b)
                var id = edgeIndex[kk] ?? -1
                if id < 0 { id = edgeEnds.count; edgeIndex[kk] = id; edgeEnds.append((a, b)); edgeOpp.append([]) }
                edgeOpp[id].append(c)
                triEdges[t * 3 + e] = id
            }
        }
        var neighbours = [[Int]](repeating: [], count: nV), boundary = [[Int]](repeating: [], count: nV)
        for (id, e) in edgeEnds.enumerated() {
            neighbours[e.0].append(e.1); neighbours[e.1].append(e.0)
            if edgeOpp[id].count == 1 { boundary[e.0].append(e.1); boundary[e.1].append(e.0) }
        }
        var out = Tris(pos: [SIMD3<Float>](repeating: .zero, count: nV + edgeEnds.count),
                       w: [Float](repeating: 0, count: (nV + edgeEnds.count) * nJ), tris: [], cuv: [])
        func add(_ dst: Int, _ src: Int, _ f: Float) {
            out.pos[dst] += m.pos[src] * f
            for j in 0..<nJ { out.w[dst * nJ + j] += m.w[src * nJ + j] * f }
        }
        for v in 0..<nV {
            if boundary[v].count == 2 {
                add(v, v, 0.75); add(v, boundary[v][0], 0.125); add(v, boundary[v][1], 0.125)
            } else {
                let n = neighbours[v].count
                let beta: Float = n == 3 ? 3.0 / 16 : 3.0 / (8 * Float(max(n, 1)))
                add(v, v, 1 - Float(n) * beta)
                for nb in neighbours[v] { add(v, nb, beta) }
            }
        }
        for (id, e) in edgeEnds.enumerated() {
            let dst = nV + id
            if edgeOpp[id].count == 2 {
                add(dst, e.0, 0.375); add(dst, e.1, 0.375); add(dst, edgeOpp[id][0], 0.125); add(dst, edgeOpp[id][1], 0.125)
            } else {
                add(dst, e.0, 0.5); add(dst, e.1, 0.5)
            }
        }
        for t in 0..<(m.tris.count / 3) {
            let a = m.tris[t * 3], b = m.tris[t * 3 + 1], c = m.tris[t * 3 + 2]
            let ab = nV + triEdges[t * 3], bc = nV + triEdges[t * 3 + 1], ca = nV + triEdges[t * 3 + 2]
            let ua = m.cuv[t * 3], ub = m.cuv[t * 3 + 1], uc = m.cuv[t * 3 + 2]
            let uab = (ua + ub) / 2, ubc = (ub + uc) / 2, uca = (uc + ua) / 2
            out.tris += [a, ab, ca, ab, b, bc, ca, bc, c, ab, bc, ca]
            out.cuv += [ua, uab, uca, uab, ub, ubc, uca, ubc, uc, uab, ubc, uca]
        }
        return out
    }

    private static func buildGeometry(_ m: inout Model) {
        let nJ = m.joints.count
        // Weld the file's vertices (split along UV seams) so the surface smooths as one skin.
        var weld: [SIMD3<Int32>: Int] = [:], remap: [Int] = []
        var t = Tris(pos: [], w: [], tris: [], cuv: [])
        for (i, p) in m.basePos.enumerated() {
            let q = SIMD3<Int32>(Int32((p.x * 2e4).rounded()), Int32((p.y * 2e4).rounded()), Int32((p.z * 2e4).rounded()))
            if let w = weld[q] { remap.append(w); continue }
            weld[q] = t.pos.count; remap.append(t.pos.count)
            t.pos.append(p)
            t.w += m.baseWeights[(i * nJ)..<((i + 1) * nJ)]
        }
        for i in m.baseTris { t.tris.append(remap[i]); t.cuv.append(m.baseUV[i]) }
        t = subdivide(subdivide(t, nJ: nJ), nJ: nJ)

        shapeMuscles(&t.pos, t.tris, m)
        let isHand = { (n: String) in n.hasPrefix("hand") || n.hasPrefix("f_") || n.hasPrefix("thumb") }
        let isArm = { (n: String) in n.hasPrefix("upper_arm") || n.hasPrefix("forearm") || isHand(n) }
        var groups = [SIMD3<Float>](repeating: .zero, count: t.pos.count)
        for (j, joint) in m.joints.enumerated() {
            let g = SIMD3<Float>(isArm(joint.name) ? 1 : 0, isHand(joint.name) ? 1 : 0,
                                 joint.name == "spine.005" || joint.name == "spine.004" ? 1 : 0)
            if g == .zero { continue }
            for v in t.pos.indices { groups[v] += g * t.w[v * nJ + j] }
        }
        for (c, v) in t.tris.enumerated() {
            m.bakePos.append(t.pos[v]); m.bakeUV.append(t.cuv[c]); m.bakeGroups.append(groups[v])
        }

        broaden(&t.pos, arms: groups, &m)
        steadyHips(&t.w, t.pos, m)

        // Tuck the bare feet inside the shoes (which are separate models on the foot bones).
        for side in ["L", "R"] {
            let foot = m.index["foot.\(side)"]!, toe = m.index["toe.\(side)"]!, heel = m.index["heel.02.\(side)"]!
            let ankle = m.joints[foot].pos
            for v in t.pos.indices {
                let w = t.w[v * nJ + foot] + t.w[v * nJ + toe] + t.w[v * nJ + heel]
                if w > 0.02 {
                    let s = 1 - 0.5 * min(w * 1.3, 1)
                    var d = t.pos[v] - ankle
                    d.x *= s; d.z *= s; d.y *= 1 - 0.25 * min(w * 1.3, 1)
                    t.pos[v] = ankle + d
                }
            }
        }

        // The head is a separate sculpt (RiderHead): draw the mannequin's own head down inside its neck.
        let neckTop = m.joints[m.index["spine.005"]!].pos
        for v in t.pos.indices where t.pos[v].y > 0.645 * scale {
            let f = Sculpt.step(0.645, 0.69, t.pos[v].y / scale)
            t.pos[v] = neckTop + (t.pos[v] - neckTop) * (1 - 0.62 * f) - [0, 0.012 * f, 0.010 * f]
        }

        // Smooth normals on the welded surface.
        var normal = [SIMD3<Float>](repeating: .zero, count: t.pos.count)
        for f in 0..<(t.tris.count / 3) {
            let a = t.tris[f * 3], b = t.tris[f * 3 + 1], c = t.tris[f * 3 + 2]
            let n = simd_cross(t.pos[b] - t.pos[a], t.pos[c] - t.pos[a])
            normal[a] += n; normal[b] += n; normal[c] += n
        }
        // One output vertex per (position, UV) pair.
        struct Key: Hashable { var v: Int; var u: Int32; var w: Int32 }
        var seen: [Key: UInt32] = [:]
        var pos: [SCNVector3] = [], nrm: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [UInt32] = []
        var bw: [Float] = [], bi: [UInt16] = []
        for (c, v) in t.tris.enumerated() {
            let uv = t.cuv[c]
            let key = Key(v: v, u: Int32((uv.x * 16384).rounded()), w: Int32((uv.y * 16384).rounded()))
            if let i = seen[key] { idx.append(i); continue }
            let i = UInt32(pos.count)
            seen[key] = i; idx.append(i)
            pos.append(SCNVector3(t.pos[v]))
            let n = simd_length(normal[v]) > 0 ? simd_normalize(normal[v]) : SIMD3<Float>(0, 1, 0)
            nrm.append(SCNVector3(n))
            uvs.append(CGPoint(x: CGFloat(uv.x), y: CGFloat(uv.y)))
            // Four strongest bones.
            var top: [(Float, Int)] = []
            for j in 0..<nJ where t.w[v * nJ + j] > 0.001 { top.append((t.w[v * nJ + j], j)) }
            top.sort { $0.0 > $1.0 }
            top = Array(top.prefix(4))
            let total = top.reduce(Float(0)) { $0 + $1.0 }
            for s in 0..<4 {
                bw.append(s < top.count ? top[s].0 / total : 0)
                bi.append(s < top.count ? UInt16(top[s].1) : 0)
            }
        }
        m.geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm),
                                           SCNGeometrySource(textureCoordinates: uvs)],
                                 elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        m.boneWeights = SCNGeometrySource(data: bw.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .boneWeights,
                                          vectorCount: pos.count, usesFloatComponents: true, componentsPerVector: 4,
                                          bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        m.boneIndices = SCNGeometrySource(data: bi.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .boneIndices,
                                          vectorCount: pos.count, usesFloatComponents: false, componentsPerVector: 4,
                                          bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
    }

    /// Keeps the jersey and the seat of the shorts on the pelvis. The base body lets each thigh bone tug at the skin well up the
    /// back, so the hem and seat slid up and down with every pedal stroke; here the thigh's pull ends at the crease under the seat.
    private static func steadyHips(_ w: inout [Float], _ pos: [SIMD3<Float>], _ m: Model) {
        let nJ = m.joints.count, thighs = [m.index["thigh.L"]!, m.index["thigh.R"]!], root = m.index["spine"]!
        for v in pos.indices {
            let p = pos[v] / scale, old = w[v * nJ + thighs[0]] + w[v * nJ + thighs[1]]
            guard old > 0, p.y > -0.20 else { continue }
            let back = Sculpt.step(0.05, -0.05, p.z)                    // 1 behind the hip joint, 0 in front of it
            let top = 0.10 - 0.05 * back, bottom = -0.06 - 0.11 * back
            let keep = Sculpt.step(top, bottom, p.y), new = old * keep
            if old > 0.98 {
                for j in thighs { w[v * nJ + j] *= keep }
                w[v * nJ + root] += old - new
            } else {
                let rest = (1 - new) / (1 - old)
                for j in 0..<nJ { w[v * nJ + j] *= thighs.contains(j) ? keep : rest }
            }
        }
    }

    // MARK: - Build

    /// Gives the torso a solid, Zwift-like build: broad across the lats and shoulders, easing in to a sturdy waist and hips. Done after the kit is
    /// laid out on the body, so the paint stretches with it. The arms move out whole, joints included.
    private static func broaden(_ pos: inout [SIMD3<Float>], arms: [SIMD3<Float>], _ m: inout Model) {
        let out: Float = 0.010 * scale
        func width(_ y: Float) -> Float {          // sideways scale by height on the standing body
            let keys: [(Float, Float)] = [(-0.36, 1), (-0.22, 0.95), (-0.10, 0.94), (0.02, 1.02), (0.14, 1.10), (0.24, 1.17), (0.35, 1.29), (0.44, 1.32), (0.52, 1.13), (0.60, 1.02), (0.66, 1)]
            if y <= keys[0].0 { return 1 }
            for (a, b) in zip(keys, keys.dropFirst()) where y < b.0 { return a.1 + (b.1 - a.1) * Sculpt.step(a.0, b.0, y) }
            return 1
        }
        for v in pos.indices {
            let p = pos[v] / scale, arm = min(arms[v].x, 1), side: Float = p.x < 0 ? -1 : 1
            let torso = p.x * (width(p.y) - 1) * scale
            pos[v].x += torso * (1 - arm) + side * out * arm
            // A flat, lean belly.
            let lean = Sculpt.step(0.05, 0.16, p.y) * Sculpt.step(0.40, 0.26, p.y) * Sculpt.step(0.0, 0.08, p.z)
            pos[v].z -= 0.008 * lean * (1 - arm)
        }
        for j in m.joints.indices {
            let n = m.joints[j].name
            guard n.hasPrefix("upper_arm") || n.hasPrefix("forearm") || n.hasPrefix("hand") || n.hasPrefix("f_") || n.hasPrefix("thumb") || n.hasPrefix("palm") else { continue }
            m.joints[j].pos.x += m.joints[j].pos.x < 0 ? -out : out
        }
        for j in m.joints.indices where m.joints[j].parent >= 0 {
            let p = m.joints[m.joints[j].parent]
            m.joints[j].relT = p.rot.transpose * (m.joints[j].pos - p.pos)
        }
    }

    // MARK: - Muscle

    /// Swells the smooth base body into an athletic, slightly stylised one. Works on the standing body, along the
    /// surface normals. `muscle` (metres of swell) also drives the painted shading.
    private static func shapeMuscles(_ pos: inout [SIMD3<Float>], _ tris: [Int], _ m: Model) {
        var n = [SIMD3<Float>](repeating: .zero, count: pos.count)
        for f in 0..<(tris.count / 3) {
            let a = tris[f * 3], b = tris[f * 3 + 1], c = tris[f * 3 + 2]
            let x = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
            n[a] += x; n[b] += x; n[c] += x
        }
        for v in pos.indices where simd_length(n[v]) > 0 { pos[v] += simd_normalize(n[v]) * (muscle(pos[v] / scale) + girth(pos[v] / scale)) * scale }
    }

    /// Overall thickness added to the slim base body: thighs, calves, arms and trunk. Fades out before the neck, wrists and ankles.
    private static func girth(_ p: SIMD3<Float>) -> Float {
        let x = abs(p.x), S = Sculpt.step
        let trunk = 0.004 * S(0.56, 0.46, p.y)
        let leg = x < 0.27 ? S(0.02, -0.16, p.y) * (0.0045 + 0.0055 * S(-0.42, -0.28, p.y)) * S(-0.80, -0.62, p.y) : 0
        let arm = S(0.19, 0.29, x) * S(0.05, 0.12, p.y) * S(0.49, 0.42, x) * 0.0085
        // Round off the point of the shoulder, so the slope from the neck runs on into the arm.
        let q = (SIMD3<Float>(x, p.y, p.z) - [0.215, 0.615, -0.027]) / [0.055, 0.050, 0.075]
        return p.y < -0.60 ? leg : max(trunk, leg, arm) - 0.016 * exp(-simd_dot(q, q))
    }

    /// Bump on a limb: centred at `s` along it and `deg` round it (0 = front, 90 = outside, 180 = back).
    private static func bump(_ s: Float, _ deg: Float, _ s0: Float, _ d0: Float, _ rs: Float, _ rd: Float) -> Float {
        var d = abs(deg - d0); if d > 180 { d = 360 - d }
        let a = (s - s0) / rs, b = d / rd
        return exp(-(a * a + b * b))
    }

    static func muscle(_ p0: SIMD3<Float>) -> Float {
        let p = SIMD3<Float>(abs(p0.x), p0.y, p0.z)
        // Trim hips (the seat stays about as wide as the back)
        func dip(_ c: SIMD3<Float>, _ r: SIMD3<Float>) -> Float { let q = (p - c) / r; return exp(-simd_dot(q, q)) }
        let trim = p.x < 0.25 && p.y < 0.2 ? -0.012 * dip([0.168, -0.120, 0.000], [0.055, 0.150, 0.130]) - 0.013 * dip([0.100, -0.090, -0.090], [0.075, 0.080, 0.055]) : 0
        return trim + flesh(p)
    }

    private static func flesh(_ p: SIMD3<Float>) -> Float {
        func round(_ c: SIMD3<Float>) -> Float { atan2(p.x - c.x, p.z - c.z) * 180 / .pi }
        if p.y < -0.06 && p.x < 0.25 {              // legs
            let hip = SIMD3<Float>(0.098, -0.018, 0.0176), knee = SIMD3<Float>(0.088, -0.413, -0.0014), ankle = SIMD3<Float>(0.068, -0.915, -0.0162)
            let y = p.y, c = y > knee.y ? hip + (knee - hip) * ((y - hip.y) / (knee.y - hip.y)) : knee + (ankle - knee) * ((y - knee.y) / (ankle.y - knee.y))
            let a = round(c)
            var h: Float = 0
            h += 0.0070 * bump(y, a, -0.250, 50, 0.095, 38)       // outer thigh
            h += 0.0120 * bump(y, a, -0.338, -42, 0.042, 34)      // teardrop above the knee
            h += 0.0070 * bump(y, a, -0.335, 48, 0.040, 26)
            h += 0.0060 * bump(y, a, -0.205, 4, 0.085, 26)        // front of the thigh
            h -= 0.0050 * bump(y, a, -0.365, 4, 0.022, 26)
            h += 0.0070 * bump(y, a, -0.413, 2, 0.026, 34)        // kneecap
            h -= 0.0040 * bump(y, a, -0.452, 0, 0.018, 26)
            h += 0.0055 * bump(y, a, -0.250, 162, 0.080, 40)      // hamstrings
            h -= 0.0075 * bump(y, a, -0.420, 180, 0.036, 32)      // hollow of the knee
            h += 0.0135 * bump(y, a, -0.545, -148, 0.058, 36)     // calf, inner head lower than the outer
            h += 0.0115 * bump(y, a, -0.525, 146, 0.052, 34)
            h -= 0.0040 * bump(y, a, -0.590, 180, 0.050, 13)
            h -= 0.0050 * bump(y, a, -0.690, 180, 0.050, 60)
            h += 0.0040 * bump(y, a, -0.555, 38, 0.080, 24)       // shin muscle
            return h
        }
        let sh = SIMD3<Float>(0.1953, 0.5846, -0.0267), el = SIMD3<Float>(0.3724, 0.3091, -0.0085), wr = SIMD3<Float>(0.5094, 0.1161, 0.0308)
        if p.x > 0.17 && p.y > 0.12 && p.x > 0.17 + max(0, (0.52 - p.y) * 0.2) {     // arms
            let upper = simd_dot(p - el, simd_normalize(sh - el)) > 0
            let o = upper ? sh : el, d = simd_normalize(upper ? el - sh : wr - el)
            let s = simd_dot(p - o, d), q = p - o - d * s
            let out = simd_normalize(SIMD3<Float>(d.y, -d.x, 0) * -1)
            let a = atan2(simd_dot(q, out), q.z) * 180 / .pi
            if upper {
                return 0.0085 * bump(s, a, 0.075, 92, 0.055, 75) + 0.0070 * bump(s, a, 0.185, 0, 0.062, 42)
                    + 0.0070 * bump(s, a, 0.150, 172, 0.070, 46) - 0.0035 * bump(s, a, 0.140, 88, 0.028, 26)
            }
            return 0.0075 * bump(s, a, 0.055, 55, 0.055, 50) + 0.0050 * bump(s, a, 0.075, -70, 0.060, 45) - 0.0030 * bump(s, a, 0.205, 90, 0.035, 200)
        }
        func blob(_ c: SIMD3<Float>, _ r: SIMD3<Float>) -> Float { let q = (p - c) / r; return exp(-simd_dot(q, q)) }
        var h: Float = 0                              // torso
        h += 0.0160 * blob([0.085, 0.610, -0.045], [0.050, 0.050, 0.050])       // trapezius: neck slopes into the shoulder
        h += 0.0070 * blob([0.150, 0.420, -0.020], [0.050, 0.100, 0.070])       // lats
        h += 0.0050 * blob([0.085, 0.500, -0.110], [0.050, 0.055, 0.050])       // shoulder blades
        h -= 0.0050 * blob([0.000, 0.380, -0.095], [0.016, 0.180, 0.050])       // spine
        h -= 0.0050 * blob([0.145, 0.215, 0.030], [0.040, 0.075, 0.100])        // waist
        h += 0.0040 * blob([0.070, 0.480, 0.150], [0.060, 0.045, 0.050])        // chest
        return h
    }

    // MARK: - Kit textures, painted in the mesh's own UV layout

    /// What each texel of the body is: decided once per cut from where that point sits on the standing body.
    enum Region: UInt8, CaseIterable {
        case none, skin, jersey, side, yoke, pinstripe, collar, sleeve, cuff, cuffLine, shorts, shortsPanel, gripper, hem,
             sock, sockBand, sockBand2, glove, gloveTrim, shoe, pocket, wordmark, zip,
             bandBlue, bandRed, bandBlack, bandYellow, bandGreen      // world champion's stripes, top to bottom
    }
    static let textureSize = 1024

    /// The painted body, one texel at a time, shared by every rider in the same cut: what it is, and its shading.
    private struct Paint { var region: [UInt8]; var shade: [UInt8]; var normal: NSImage }
    private static var paints: [RiderKit.Cut: Paint] = [:]
    static func normalMap(_ cut: RiderKit.Cut) -> NSImage { paint(cut).normal }

    private typealias Lettering = (w: Int, h: Int, on: [Bool])
    private static let wordmark = lettering("BRYATHLON"), uae = lettering("UAE"), uaeTeam = lettering("UAE TEAM EMIRATES")
    private static func lettering(_ text: String) -> Lettering {
        let w = 1200, h = 200
        let img = RiderModel.paint(w, h) { c, cw, ch in
            c.setFillColor(.black); c.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
            let font = NSFont(name: "Futura-CondensedExtraBold", size: 190) ?? .boldSystemFont(ofSize: 190)
            let t = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .kern: 6])
            let s = t.size(), k = min(cw / s.width, 1.05)
            c.translateBy(x: (cw - s.width * k) / 2, y: (ch - s.height * k) / 2); c.scaleBy(x: k, y: k)
            t.draw(at: .zero)
        }
        let rep = img.representations[0] as! NSBitmapImageRep, d = rep.bitmapData!, row = rep.bytesPerRow
        return (w, h, (0..<(w * h)).map { d[($0 / w) * row + ($0 % w) * 4] > 127 })
    }
    /// Is a point (metres from the middle, reading direction and up) inside the wordmark drawn `width` wide?
    private static func inWordmark(_ x: Float, _ y: Float, width: Float, _ t: Lettering = wordmark) -> Bool {
        let u = x / width + 0.5, v = 0.5 - y / (width * Float(t.h) / Float(t.w))
        guard u >= 0, u < 1, v >= 0, v < 1 else { return false }
        return t.on[Int(v * Float(t.h)) * t.w + Int(u * Float(t.w))]
    }

    private struct Limbs { var shoulder: SIMD3<Float>, armDir: SIMD3<Float>, wrist: SIMD3<Float>, handDir: SIMD3<Float> }

    private static func hemLine(_ p: SIMD3<Float>, tri: Bool) -> Float { tri ? 0.1 : 0.052 + 0.083 * Sculpt.step(-0.06, 0.1, p.z) }
    /// The V-shaped yoke across the shoulders, deeper in the middle: > 0 inside it.
    private static func yoke(_ p: SIMD3<Float>) -> Float {
        // Steeper toward the arm, so the panel ends on the slope of the shoulder instead of capping it.
        p.y - (0.462 + 0.60 * abs(p.x) + 0.75 * max(abs(p.x) - 0.085, 0))
    }

    /// The world champion's jersey: white, with the five stripes round the chest and sleeves.
    /// Turns what the road cut has at a point into this one.
    private static func champion(_ p: SIMD3<Float>, _ road: Region, _ l: Limbs) -> Region {
        let bands: [Region] = [.bandBlue, .bandRed, .bandBlack, .bandYellow, .bandGreen]
        func band(_ below: Float, _ each: Float) -> Region? {        // `below` = metres under the top stripe's upper edge
            below >= 0 && below < each * 5 ? bands[min(Int(below / each), 4)] : nil
        }
        switch road {
        case .sleeve, .cuff, .cuffLine: return band(simd_dot(p - l.shoulder, l.armDir) - 0.140, 0.0095) ?? .sleeve
        case .yoke, .pinstripe, .side, .jersey, .wordmark, .zip:
            if abs(p.x) > 0.2 { return .sleeve }
            if let b = band(0.430 - p.y, 0.0135) { return b }
            if p.z > 0.03 { return inWordmark(p.x, p.y - 0.510, width: 0.30, uae) ? .wordmark : road == .zip ? .zip : .jersey }
            return inWordmark(-p.x, p.y - 0.330, width: 0.215, uaeTeam) ? .wordmark : .jersey
        default: return road
        }
    }

    /// Region of a point on the standing body. `p` is in metres as modelled (unscaled), bike axes.
    private static func region(_ p: SIMD3<Float>, arm: Float, hand: Float, tri: Bool, _ l: Limbs) -> Region {
        let ax = abs(p.x)
        if hand > 0.5 || (arm > 0.5 && !tri && simd_dot(p - l.wrist, l.handDir) > -0.022) {
            if tri { return .skin }
            let s = simd_dot(p - l.wrist, l.handDir)
            if s < -0.022 { return .skin }
            return s > 0.112 ? .skin : s > 0.105 || s < -0.012 ? .gloveTrim : .glove
        }
        let s = simd_dot(p - l.shoulder, l.armDir)
        if arm > 0.5 && (s > 0.03 || ax > 0.2) {
            if tri { return s > 0.150 ? .skin : s > 0.136 ? .cuff : yoke(p) > 0 ? .yoke : yoke(p) > -0.011 ? .pinstripe : .sleeve }
            if s > 0.215 { return .skin }
            if s > 0.187 { return .cuff }
            if s > 0.179 { return .cuffLine }
            return yoke(p) > 0 ? .yoke : yoke(p) > -0.011 ? .pinstripe : .sleeve
        }
        if p.y > 0.672 { return .skin }
        if p.y < -0.9 { return .shoe }
        if p.y < -0.725 { return p.y > -0.752 ? .sockBand : (p.y < -0.760 && p.y > -0.768 ? .sockBand2 : .sock) }
        if p.y < -0.262 { return .skin }
        if p.y < -0.232 { return .gripper }
        let hem = hemLine(p, tri: tri)
        if p.y < hem {
            let mid = 0.018 - 0.02 * Sculpt.step(0, -0.25, p.y)
            return ax > 0.09 && abs(p.z - mid) < 0.030 + 0.012 * Sculpt.step(-0.2, 0.1, p.y) ? .shortsPanel : .shorts
        }
        if p.y > 0.654 { return .collar }
        let front = p.z > 0.03
        if front && ax < 0.0035 { return .zip }
        let panel = ax > 0.105 && p.y < 0.47 && abs(p.z - 0.032) < 0.026 + 0.045 * Sculpt.step(0.42, 0.12, p.y)
        if tri {
            if panel { return .side }
            if yoke(p) > 0 { return .yoke }
            if yoke(p) > -0.011 { return .pinstripe }
            if inWordmark(front ? p.x - 0.066 : -p.x, p.y - (front ? 0.435 : 0.36), width: front ? 0.085 : 0.21) { return .wordmark }
            return .jersey
        }
        if p.y < hem + 0.020 { return .hem }
        if panel { return .side }
        if yoke(p) > 0 { return .yoke }
        if yoke(p) > -0.011 { return .pinstripe }
        if front { return inWordmark(p.x - 0.066, p.y - 0.435, width: 0.085) ? .wordmark : .jersey }
        if inWordmark(-p.x, p.y - 0.345, width: 0.215) { return .wordmark }
        if ax < 0.128 && abs(p.y - pocketTop(p)) < 0.0035 { return .pocket }
        return .jersey
    }
    private static func pocketTop(_ p: SIMD3<Float>) -> Float { 0.262 - 0.35 * max(abs(p.x) - 0.048, 0) * 0.5 }

    /// Height of the clothing's surface detail in metres (cloth edges, seams, pockets, folds), for the normal map.
    private static func relief(_ p: SIMD3<Float>, _ r: Region, tri: Bool, _ l: Limbs) -> Float {
        let ax = abs(p.x)
        func ridge(_ d: Float, _ w: Float) -> Float { exp(-(d / w) * (d / w)) }
        var h: Float = 0
        switch r {
        case .none, .skin, .shoe: return 0
        case .glove:
            h = 0.0014
            let s = simd_dot(p - l.wrist, l.handDir)
            h += 0.0010 * ridge(s - 0.055, 0.010)
            return h
        case .gloveTrim: return 0.0020
        case .sock, .sockBand, .sockBand2:                                // ribbed knit
            return 0.0012 + 0.00022 * sin(atan2(p.x - (p.x > 0 ? 0.068 : -0.068), p.z + 0.016) * 44) + (r == .sockBand ? 0.0006 : 0)
        case .shorts, .shortsPanel, .gripper:
            h = 0.0013 + (r == .gripper ? 0.0006 : 0)
            let mid = 0.018 - 0.02 * Sculpt.step(0, -0.25, p.y), edge = 0.030 + 0.012 * Sculpt.step(-0.2, 0.1, p.y)
            if ax > 0.09 { h -= 0.0009 * ridge(abs(p.z - mid) - edge, 0.0018) }
            // Creases fanning out of the hip fold
            h += 0.0012 * Sculpt.step(-0.16, -0.05, p.y) * Sculpt.step(0.02, 0.09, p.z) * sin((p.y * 1.0 + ax * 0.55) * 210)
            return h
        default: break
        }
        h = 0.0018
        if r == .cuff || r == .hem || r == .collar { h += 0.0008 }
        if r == .zip { return h + 0.0008 + 0.0005 * sin(p.y * 1500) }
        if p.z > 0.03 { h -= 0.0008 * ridge(ax - 0.0075, 0.0016) }
        let s = simd_dot(p - l.shoulder, l.armDir)
        let sleeve = Sculpt.step(0.02, 0.07, s) * Sculpt.step(0.17, 0.2, ax)
        // Set-in sleeve seam, side seams, pocket openings and stitching
        if s < 0.12 { h -= 0.0010 * ridge(ax - 0.158 - 0.05 * (p.y - 0.5), 0.0020) * Sculpt.step(0.44, 0.47, p.y) }
        if !tri && p.z < 0.0 && ax < 0.128 && p.y < 0.275 {
            let below = pocketTop(p) - p.y
            h += 0.0022 * Sculpt.step(-0.001, 0.001, below) * Sculpt.step(0.0, 0.02, p.y - hemLine(p, tri: false))
            h -= 0.0016 * ridge(ax - 0.046, 0.0022) * Sculpt.step(0, 0.004, below)
            h += 0.0016 * ridge(below - 0.045 - 0.012 * cos(p.x * 70), 0.020) * Sculpt.step(0, 0.01, below)     // something in the pockets
        }
        // Folds: across the waist where the body bends, up from the hips, out of the armpits, and round the sleeves.
        // Each is a run of soft creases that wander and fade in and out, so no two look alike.
        func folds(_ along: Float, _ pitch: Float, _ seed: Float) -> Float {
            let w = noise(p * 9 + seed), on = Sculpt.step(0.34, 0.68, noise(p * 13 + seed * 2.3))
            let c = sin((along / pitch + w * 2.6) * 2 * .pi) * 0.5 + 0.5
            return c * c * on
        }
        h += 0.0026 * Sculpt.step(0.34, 0.20, p.y) * Sculpt.step(0.04, 0.12, p.z) * folds(p.y, 0.050, 3.1)
        h += 0.0018 * Sculpt.step(0.09, 0.14, ax) * Sculpt.step(0.45, 0.30, p.y) * folds(p.y + p.z * 0.6, 0.058, 7.7)
        let pit = exp(-pow((ax - 0.150) / 0.050, 2) - pow((p.y - 0.455) / 0.065, 2))
        h += 0.0026 * pit * folds(p.y * 0.8 - ax * 0.9 + p.z * 0.25, 0.034, 5.2)
        h += 0.0012 * Sculpt.step(0.03, -0.02, p.z) * exp(-pow((p.y - 0.20) / 0.09, 2)) * folds(p.y + ax * 0.8, 0.062, 1.4)
        h += 0.0020 * sleeve * Sculpt.step(0.200, 0.15, s) * folds(s + p.z * 0.45, 0.044, 9.6)
        return h
    }

    /// Smooth random field, 0…1, features about one unit across.
    private static func noise(_ p: SIMD3<Float>) -> Float {
        let f = p.rounded(.down), t = p - f, u = t * t * (SIMD3<Float>(repeating: 3) - 2 * t)
        let x = Int(f.x), y = Int(f.y), z = Int(f.z)
        func c(_ i: Int, _ j: Int, _ k: Int) -> Float { Sculpt.hash(x + i + (z + k) * 57, y + j + (z + k) * 131) }
        func l(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        return l(l(l(c(0,0,0), c(1,0,0), u.x), l(c(0,1,0), c(1,1,0), u.x), u.y), l(l(c(0,0,1), c(1,0,1), u.x), l(c(0,1,1), c(1,1,1), u.x), u.y), u.z)
    }

    /// Averages `a` over a (2r+1)² square, counting only the texels that belong to the body.
    private static func blur(_ a: [Float], _ on: [Bool], _ n: Int, _ r: Int) -> [Float] {
        var tmp = [Float](repeating: 0, count: n * n), cnt = tmp, out = tmp
        tmp.withUnsafeMutableBufferPointer { t in cnt.withUnsafeMutableBufferPointer { c in
            let t = t, c = c
            DispatchQueue.concurrentPerform(iterations: n) { y in
                var s: Float = 0, k: Float = 0
                for x in -r..<n {
                    if x + r < n, on[y * n + x + r] { s += a[y * n + x + r]; k += 1 }
                    if x - r - 1 >= 0, on[y * n + x - r - 1] { s -= a[y * n + x - r - 1]; k -= 1 }
                    if x >= 0 { t[y * n + x] = s; c[y * n + x] = k }
                }
            }
        } }
        out.withUnsafeMutableBufferPointer { o in
            let o = o
            DispatchQueue.concurrentPerform(iterations: n) { x in
                var s: Float = 0, k: Float = 0
                for y in -r..<n {
                    if y + r < n { s += tmp[(y + r) * n + x]; k += cnt[(y + r) * n + x] }
                    if y - r - 1 >= 0 { s -= tmp[(y - r - 1) * n + x]; k -= cnt[(y - r - 1) * n + x] }
                    if y >= 0 { o[y * n + x] = k > 0.5 ? s / k : 0 }
                }
            }
        }
        return out
    }

    private static func paint(_ cut: RiderKit.Cut) -> Paint {
        if let p = paints[cut] { return p }
        let tri = cut == .tri
        let m = model, n = textureSize * 2, k = scale
        func jp(_ name: String) -> SIMD3<Float> { m.paintJoints[m.index[name]!] / k }
        let limbs = ["L", "R"].map { s in          // index 0 = left (+x), 1 = right
            Limbs(shoulder: jp("upper_arm.\(s)"), armDir: simd_normalize(jp("forearm.\(s)") - jp("upper_arm.\(s)")),
                  wrist: jp("hand.\(s)"), handDir: simd_normalize(jp("f_middle.01.\(s)") - jp("hand.\(s)")))
        }
        _ = (wordmark, uae, uaeTeam)
        // Which triangle covers each texel (a little overlap along the edges never overwrites a real texel).
        var owner = [Int32](repeating: -1, count: n * n)
        let count = m.bakePos.count / 3
        for t in 0..<count {
            let q0 = m.bakeUV[t * 3] * Float(n), q1 = m.bakeUV[t * 3 + 1] * Float(n), q2 = m.bakeUV[t * 3 + 2] * Float(n)
            let lo = simd_min(simd_min(q0, q1), q2), hi = simd_max(simd_max(q0, q1), q2)
            let area = (q1.x - q0.x) * (q2.y - q0.y) - (q1.y - q0.y) * (q2.x - q0.x)
            if abs(area) < 1e-9 { continue }
            let e: Float = -1.2 / max(abs(area).squareRoot(), 1)
            for py in max(Int(lo.y) - 2, 0)...min(Int(hi.y) + 2, n - 1) { for px in max(Int(lo.x) - 2, 0)...min(Int(hi.x) + 2, n - 1) {
                let cx = Float(px) + 0.5, cy = Float(py) + 0.5
                let b1 = ((cx - q0.x) * (q2.y - q0.y) - (cy - q0.y) * (q2.x - q0.x)) / area
                let b2 = ((q1.x - q0.x) * (cy - q0.y) - (q1.y - q0.y) * (cx - q0.x)) / area
                let b0 = 1 - b1 - b2
                if b0 < e || b1 < e || b2 < e { continue }
                if (b0 < 0 || b1 < 0 || b2 < 0) && owner[py * n + px] >= 0 { continue }
                owner[py * n + px] = Int32(t)
            } }
        }
        var reg = [UInt8](repeating: 0, count: n * n), height = [Float](repeating: 0, count: n * n)
        var swell = height, size = height
        reg.withUnsafeMutableBufferPointer { rb in height.withUnsafeMutableBufferPointer { hb in
        swell.withUnsafeMutableBufferPointer { sb in size.withUnsafeMutableBufferPointer { zb in
            let rb = rb, hb = hb, sb = sb, zb = zb
            DispatchQueue.concurrentPerform(iterations: n) { py in
                for px in 0..<n {
                    let o = py * n + px
                    if owner[o] < 0 { continue }
                    let t = Int(owner[o]) * 3
                    let q0 = m.bakeUV[t] * Float(n), q1 = m.bakeUV[t + 1] * Float(n), q2 = m.bakeUV[t + 2] * Float(n)
                    let area = (q1.x - q0.x) * (q2.y - q0.y) - (q1.y - q0.y) * (q2.x - q0.x)
                    let cx = Float(px) + 0.5, cy = Float(py) + 0.5
                    let b1 = ((cx - q0.x) * (q2.y - q0.y) - (cy - q0.y) * (q2.x - q0.x)) / area
                    let b2 = ((q1.x - q0.x) * (cy - q0.y) - (q1.y - q0.y) * (cx - q0.x)) / area
                    let b0 = 1 - b1 - b2
                    let p = (m.bakePos[t] * b0 + m.bakePos[t + 1] * b1 + m.bakePos[t + 2] * b2) / k
                    let g = m.bakeGroups[t] * b0 + m.bakeGroups[t + 1] * b1 + m.bakeGroups[t + 2] * b2
                    let l = limbs[p.x >= 0 ? 0 : 1]
                    var r = region(p, arm: g.x, hand: g.y, tri: tri, l)
                    if cut == .champion { r = champion(p, r, l) }
                    rb[o] = r.rawValue; hb[o] = relief(p, r, tri: tri, l); sb[o] = muscle(p)
                    zb[o] = (simd_length(simd_cross(m.bakePos[t + 1] - m.bakePos[t], m.bakePos[t + 2] - m.bakePos[t])) / abs(area)).squareRoot()
                }
            }
        } } } }
        let on = owner.map { $0 >= 0 }
        height = blur(height, on, n, 1)
        let wide = blur(height, on, n, 9), around = blur(swell, on, n, 60)
        // Painted shading: dark in the creases and beside raised edges, light on the crests and over the muscles.
        var shade = [UInt8](repeating: 128, count: n * n)
        shade.withUnsafeMutableBufferPointer { b in
            let b = b
            DispatchQueue.concurrentPerform(iterations: n) { y in for x in 0..<n {
                let o = y * n + x
                if !on[o] { continue }
                var s = min(max((height[o] - wide[o]) * 260, -0.30), 0.12)
                s += min(max((swell[o] - around[o]) * 21, -0.075), 0.11)
                b[o] = UInt8(min(max(128 + s * 256, 0), 255))
            } }
        }
        // Normal map from the relief, at the texture's own size.
        let half = n / 2
        let normal = Sculpt.image(half, half) { y, row in
            for x in 0..<half {
                let o = (y * 2) * n + x * 2
                var nn = SIMD3<Float>(0, 0, 1)
                if x > 0 && y > 0 && x < half - 1 && y < half - 1 && on[o] && on[o - 2] && on[o + 2] && on[o - 2 * n] && on[o + 2 * n] {
                    let d = max(size[o], 1e-6) * 4
                    let gx = (height[o + 2] - height[o - 2]) / d, gy = (height[o + 2 * n] - height[o - 2 * n]) / d
                    nn = simd_normalize([min(max(-gx, -1), 1), min(max(gy, -1), 1), 1])
                }
                Sculpt.put(nn * 0.5 + 0.5, row + x * 4)
            }
        }
        // Bleed past the island edges so texture filtering never picks up empty texels.
        var edge = (0..<(n * n)).filter { !on[$0] }
        for _ in 0..<8 {
            var fill: [(Int, Int)] = [], rest: [Int] = []
            for o in edge {
                let x = o % n, y = o / n
                if x > 0, reg[o - 1] != 0 { fill.append((o, o - 1)) } else if x < n - 1, reg[o + 1] != 0 { fill.append((o, o + 1)) }
                else if y > 0, reg[o - n] != 0 { fill.append((o, o - n)) } else if y < n - 1, reg[o + n] != 0 { fill.append((o, o + n)) }
                else { rest.append(o) }
            }
            for (a, b) in fill { reg[a] = reg[b]; shade[a] = shade[b] }
            edge = rest
        }
        let p = Paint(region: reg, shade: shade, normal: normal)
        paints[cut] = p
        return p
    }

    /// Paints the body texture from a palette (region → colour). `fine` gives the rider nearest the camera twice the detail.
    static func texture(_ cut: RiderKit.Cut, palette: [Region: NSColor], fine: Bool) -> NSImage {
        let src = paint(cut), n = textureSize * 2
        var lut = [SIMD3<Float>](repeating: [0.5, 0.5, 0.5], count: 256)
        for (r, c) in palette { lut[Int(r.rawValue)] = Sculpt.rgb(c) }
        lut[0] = lut[Int(Region.skin.rawValue)]
        func texel(_ o: Int) -> SIMD3<Float> {
            let s = (Float(src.shade[o]) - 128) / 256, c = lut[Int(src.region[o])]
            // Shadows run warm on skin; highlights lift dark cloth enough to show its folds.
            if s >= 0 { return c + (SIMD3<Float>(repeating: 1) - c) * s * 0.42 }
            let warm: SIMD3<Float> = src.region[o] == Region.skin.rawValue ? [0.8, 1.15, 1.2] : [1.05, 1, 0.95]
            return c * (SIMD3<Float>(repeating: 1) + warm * s * 1.5)
        }
        if fine {
            return Sculpt.image(n, n) { y, row in       // softened over neighbours so stripe edges stay smooth close up
                for x in 0..<n {
                    var sum = SIMD3<Float>.zero
                    for dy in -1...1 { for dx in -1...1 {
                        let o = min(max(y + dy, 0), n - 1) * n + min(max(x + dx, 0), n - 1)
                        sum += texel(o) * Float((2 - abs(dx)) * (2 - abs(dy)))
                    } }
                    Sculpt.put(sum / 16, row + x * 4)
                }
            }
        }
        return Sculpt.image(n / 2, n / 2) { y, row in
            for x in 0..<(n / 2) {
                let o = y * 2 * n + x * 2
                Sculpt.put((texel(o) + texel(o + 1) + texel(o + n) + texel(o + n + 1)) / 4, row + x * 4)
            }
        }
    }
}

/// One rider's body: the shared mesh skinned to its own bones, posed on the bike.
final class HumanBody {
    let skin: SCNNode
    private let bones: [SCNNode]
    private var R: [simd_float3x3]
    private var T: [SIMD3<Float>]
    private let legJoints: [[Int]]          // per side (0 = left, +x): thigh, shin, foot, toe, heel
    private let thighLen: Float, shinLen: Float
    private var girth: [Float] = []         // how stout each bone's flesh is (1 = as modelled)

    struct Seat {
        var hips: SIMD3<Float>              // midpoint between the hip joints
        var hands: SIMD3<Float>             // left wrist (+x); the right is mirrored
        var pelvisPitch: Float = 0.50       // radians forward from upright
        var spinePitch: SIMD3<Float> = [0.42, 0.38, 0.12]   // extra forward lean at the waist, ribs, chest
        var neckPitch: Float = 0.95         // absolute: the neck carries on the line of the back
        var neckLean: Float = 0.80, neckLength: Float = 0.176     // base of the neck to the middle of the head
        var headPitch: Float = 0.22          // absolute: chin slightly down, eyes up the road
    }

    /// `parent` gets the bones and the skin; `seat` says where the hips and hands go.
    init(parent: SCNNode, material: SCNMaterial, seat: Seat, torso: Float = 1, limbs: Float = 1) {
        let m = HumanMesh.model
        let geo = m.geometry.copy() as! SCNGeometry
        geo.materials = [material]
        bones = m.joints.map { j in let n = SCNNode(); n.name = j.name; parent.addChildNode(n); return n }
        skin = SCNNode(geometry: geo)
        skin.name = "skin"
        let skinner = SCNSkinner(baseGeometry: geo, bones: bones, boneInverseBindTransforms: m.inverseBind,
                                 boneWeights: m.boneWeights, boneIndices: m.boneIndices)
        skinner.skeleton = parent
        skin.skinner = skinner
        parent.addChildNode(skin)
        R = m.joints.map { $0.rot }
        T = m.joints.map { $0.pos }
        legJoints = ["L", "R"].map { s in ["thigh", "shin", "foot", "toe", "heel.02"].map { m.index["\($0).\(s)"]! } }
        thighLen = simd_distance(m.joints[legJoints[0][0]].pos, m.joints[legJoints[0][1]].pos)
        shinLen = simd_distance(m.joints[legJoints[0][1]].pos, m.joints[legJoints[0][2]].pos)
        girth = m.joints.map { j in
            if ["spine.001", "spine.002", "spine.003"].contains(j.name) { return torso }
            return ["thigh", "shin", "upper_arm", "forearm"].contains { j.name.hasPrefix($0) } ? limbs : 1
        }
        poseUpperBody(seat)
        for j in m.joints.indices { apply(j) }
    }

    private func apply(_ j: Int) {
        bones[j].simdTransform = HumanMesh.m4(R[j] * simd_float3x3(diagonal: [girth[j], 1, girth[j]]), T[j])
    }

    private func fk(_ j: Int) {
        let jt = HumanMesh.model.joints[j]
        guard jt.parent >= 0 else { return }
        R[j] = R[jt.parent] * jt.relR
        T[j] = T[jt.parent] + R[jt.parent] * jt.relT
    }

    private static func rx(_ a: Float) -> simd_float3x3 { simd_float3x3(simd_quatf(angle: a, axis: [1, 0, 0])) }
    /// Frame with +y along `along`; `side` (roughly sideways) fixes the roll.
    private static func frame(along: SIMD3<Float>, side: SIMD3<Float>) -> simd_float3x3 {
        let y = simd_normalize(along)
        let x = simd_normalize(side - y * simd_dot(side, y))
        return simd_float3x3(x, y, simd_cross(x, y))
    }
    /// Rotation that takes a limb from (along0, hint0) to (along1, hint1).
    private static func turn(_ a0: SIMD3<Float>, _ h0: SIMD3<Float>, _ a1: SIMD3<Float>, _ h1: SIMD3<Float>) -> simd_float3x3 {
        frame(along: a1, side: h1) * frame(along: a0, side: h0).transpose
    }
    /// Middle joint of a two-bone chain from `a` to `c`, bending toward `pole`.
    private static func bend(_ a: SIMD3<Float>, _ c: SIMD3<Float>, _ l1: Float, _ l2: Float, pole: SIMD3<Float>) -> SIMD3<Float> {
        var d = simd_distance(a, c)
        let dir = (c - a) / d
        d = min(d, l1 + l2 - 0.004)
        let along = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
        let h = max(l1 * l1 - along * along, 0).squareRoot()
        let perp = simd_normalize(pole - dir * simd_dot(pole, dir))
        return a + dir * along + perp * h
    }

    private func poseUpperBody(_ seat: Seat) {
        let m = HumanMesh.model
        func id(_ n: String) -> Int { m.index[n]! }
        let root = id("spine")
        let mid0 = (m.joints[id("thigh.L")].pos + m.joints[id("thigh.R")].pos) / 2
        R[root] = Self.rx(seat.pelvisPitch) * m.joints[root].rot
        T[root] = seat.hips - Self.rx(seat.pelvisPitch) * (mid0 - m.joints[root].pos)
        let spinePitch: [String: Float] = ["spine.001": seat.spinePitch.x, "spine.002": seat.spinePitch.y,
                                           "spine.003": seat.spinePitch.z]
        for j in m.joints.indices where j != root {
            let name = m.joints[j].name
            fk(j)
            if let a = spinePitch[name] { R[j] = Self.rx(a) * R[j] }
            if name == "spine.004" || name == "spine.005" { R[j] = Self.rx(seat.neckPitch) * m.joints[j].rot }
            guard let s = name.last, s == "L" || s == "R" else { continue }
            let sx: Float = s == "L" ? 1 : -1
            let wrist = seat.hands * SIMD3<Float>(sx, 1, 1)
            let fore = id("forearm.\(s)"), hand = id("hand.\(s)")
            if name.hasPrefix("shoulder") {            // collarbones reach forward a little, and the shoulders hang down
                R[j] = simd_float3x3(simd_quatf(angle: -0.27 * sx, axis: simd_normalize(R[j] * m.joints[j].rot.transpose * [0, 0, 1]))) * simd_float3x3(simd_quatf(angle: -0.2 * sx, axis: [0, 1, 0])) * R[j]
            } else if name.hasPrefix("upper_arm") {
                let l1 = simd_distance(m.joints[j].pos, m.joints[fore].pos), l2 = simd_distance(m.joints[fore].pos, m.joints[hand].pos)
                if ProcessInfo.processInfo.environment["HUMAN_DEBUG"] != nil { print("chord deg", atan2(T[j].y - seat.hips.y, T[j].z - seat.hips.z) * 57.3, "shoulder", T[j], "wrist", wrist, "reach", simd_distance(T[j], wrist), "arm", l1 + l2) }
                let elbow = Self.bend(T[j], wrist, l1, l2, pole: [0.02 * sx, -1, -0.4])
                // At rest the arm hangs with its front (inner elbow, thumb) facing forward; riding, that side faces up and in.
                R[j] = Self.turn(m.joints[fore].pos - m.joints[j].pos, [1, 0, 0], elbow - T[j], [1, 0.3 * sx, 0]) * m.joints[j].rot
            } else if name.hasPrefix("forearm") {
                R[j] = Self.turn(m.joints[hand].pos - m.joints[j].pos, [1, 0, 0], wrist - T[j], [1, 0.6 * sx, 0]) * m.joints[j].rot
            } else if name.hasPrefix("hand") {
                // Hand on the hood: fingers forward and down around it, thumb side up.
                let mid = id("f_middle.01.\(s)")
                R[j] = Self.turn(m.joints[mid].pos - m.joints[j].pos, [1, 0, 0], [0.0 * sx, -0.3, 1], [1, 1.0 * sx, 0]) * m.joints[j].rot
            } else if name.hasPrefix("f_") {           // fingers curl round the hood
                let curl: Float = name.contains(".01") ? 0.9 : name.contains(".02") ? 1.1 : 0.7
                R[j] = R[j] * Self.rx(curl)
            } else if name.hasPrefix("thumb") {
                R[j] = R[j] * Self.rx(name.contains(".01") ? 0.1 : 0.35)
            }
        }
    }

    /// World (parent-space) transform that carries something modelled on the standing body along with a bone.
    func attachment(_ joint: String, restPosition: SIMD3<Float>) -> simd_float4x4 {
        let m = HumanMesh.model, j = m.index[joint]!
        let r = R[j] * m.joints[j].rot.transpose
        return HumanMesh.m4(r, T[j] + r * (restPosition * HumanMesh.scale - m.joints[j].pos))
    }

    /// Where the head sits: carried forward and up from the base of the neck. RiderHead's neck is sculpted to fit.
    func headTransform(_ seat: Seat) -> simd_float4x4 {
        let base = T[HumanMesh.model.index["spine.004"]!]
        return HumanMesh.m4(Self.rx(seat.headPitch), base + seat.neckLength * [0, cos(seat.neckLean), sin(seat.neckLean)])
    }
    func collarTransform(_ seat: Seat) -> simd_float4x4 {
        let q = Self.rx(1.1)
        return HumanMesh.m4(q, T[HumanMesh.model.index["spine.004"]!] + q * [0, 0.006, 0])
    }

    var hipJoints: [SIMD3<Float>] { [T[legJoints[0][0]], T[legJoints[1][0]]] }

    /// Two-bone leg IK, knees forward. `ankles` and `footPitch` are per side (0 = left); pitch > 0 points the toes down.
    func setLegs(ankles: [SIMD3<Float>], footPitch: [Float]) {
        let m = HumanMesh.model
        for s in 0..<2 {
            let j = legJoints[s]
            let hip = T[j[0]], ankle = ankles[s]
            let knee = Self.bend(hip, ankle, thighLen, shinLen, pole: [0, 0.35, 1])
            let side = SIMD3<Float>(1, 0, 0)
            R[j[0]] = Self.turn(m.joints[j[1]].pos - m.joints[j[0]].pos, side, knee - hip, side) * m.joints[j[0]].rot
            fk(j[1])
            R[j[1]] = Self.turn(m.joints[j[2]].pos - m.joints[j[1]].pos, side, ankle - T[j[1]], side) * m.joints[j[1]].rot
            fk(j[2])
            R[j[2]] = Self.rx(footPitch[s]) * m.joints[j[2]].rot
            fk(j[3]); fk(j[4])
            for b in j { apply(b) }
        }
    }
}
