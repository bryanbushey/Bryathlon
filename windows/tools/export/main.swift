// Exports Bryathlon's generated 3D content (courses, riders, bikes) from the Mac app's own scene code to files the
// Windows version loads. Reads the Mac sources, changes nothing there. Run with windows/tools/export.sh.
import AppKit
import CryptoKit
import SceneKit
import simd

let args = CommandLine.arguments
let what = args[1]
let out = URL(fileURLWithPath: args[2])
let texDir = out.deletingLastPathComponent().appendingPathComponent("tex")
try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
try? FileManager.default.createDirectory(at: texDir, withIntermediateDirectories: true)

func hashed(_ d: Data) -> String { SHA256.hash(data: d).prefix(10).map { String(format: "%02x", $0) }.joined() }

@MainActor
final class Exporter {
    var bin = Data()
    var geos: [[String: Any]] = [], mats: [[String: Any]] = []
    private var geoByHash: [String: Int] = [:], matByKey: [String: Int] = [:], texByObject: [ObjectIdentifier: String] = [:]
    private var keep: [AnyObject] = []          // so object identities stay unique
    var verts = 0, tris = 0

    func put(_ d: Data) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        let o = bin.count
        bin.append(d)
        return o
    }

    /// Planes of 16-bit numbers as differences, low bytes then high bytes: the same data, but it zips far smaller.
    func pack(_ planes: [[UInt16]]) -> Int {
        var d = Data()
        for p in planes {
            var lo = [UInt8](repeating: 0, count: p.count), hi = lo, last: UInt16 = 0
            for i in p.indices {
                let s = Int16(bitPattern: p[i] &- last); last = p[i]
                let z = UInt16(bitPattern: (s << 1) ^ (s >> 15))
                lo[i] = UInt8(z & 255); hi[i] = UInt8(z >> 8)
            }
            d.append(contentsOf: lo); d.append(contentsOf: hi)
        }
        return put(d)
    }
    func packBytes(_ planes: [[UInt8]]) -> Int {
        var d = Data()
        for p in planes { var last: UInt8 = 0; var o = p; for i in p.indices { o[i] = p[i] &- last; last = p[i] }; d.append(contentsOf: o) }
        return put(d)
    }

    // MARK: Textures

    func texture(_ any: Any?) -> String? {
        var cg: CGImage?
        if let p = any as? SCNMaterialProperty { return texture(p.contents) }
        guard let any else { return nil }
        let obj = any as AnyObject
        if let n = texByObject[ObjectIdentifier(obj)] { return n }
        if let i = any as? NSImage { cg = i.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        else if CFGetTypeID(obj) == CGImage.typeID { cg = (obj as! CGImage) }
        guard let img = cg else { return nil }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let w = img.width, h = img.height
        // Take the pixel values as they are (they were drawn as device RGB, which SceneKit shows as sRGB).
        let same = img.copy(colorSpace: srgb) ?? img
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(same, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = Data(bytes: ctx.data!, count: w * h * 4)
        var alpha = false
        px.withUnsafeBytes { b in var i = 3; while i < b.count { if b[i] < 250 { alpha = true; break }; i += 4 } }
        let name = hashed(px) + (alpha || w * h <= 65536 ? ".png" : ".jpg")
        let url = texDir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
            let data = name.hasSuffix("png") ? rep.representation(using: .png, properties: [:])! : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88])!
            try! data.write(to: url)
        }
        keep.append(obj)
        texByObject[ObjectIdentifier(obj)] = name
        return name
    }

    // MARK: Materials

    func rgb(_ any: Any?) -> [Double]? {
        guard let c = any as? NSColor, let s = c.usingColorSpace(.sRGB) else { return nil }
        return [s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent].map { (Double($0) * 10000).rounded() / 10000 }
    }
    func num(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }

    func material(_ m: SCNMaterial) -> Int {
        var j: [String: Any] = [:]
        if let t = texture(m.diffuse.contents) {
            j["map"] = t
            j["clamp"] = m.diffuse.wrapS == .clamp ? (m.diffuse.wrapT == .clamp ? 2 : 1) : m.diffuse.wrapT == .clamp ? 3 : 0
            let k = m.diffuse.contentsTransform
            if k.m11 != 1 || k.m22 != 1 { j["uv"] = [Double(k.m11), Double(k.m22)] }
            if m.diffuse.magnificationFilter == .nearest { j["nearest"] = true }
        } else { j["color"] = rgb(m.diffuse.contents) ?? [1, 1, 1, 1] }
        if let c = rgb(m.multiply.contents), c[0] < 0.999 || c[1] < 0.999 || c[2] < 0.999 { j["tint"] = c }
        if let e = rgb(m.emission.contents), e[0] + e[1] + e[2] > 0.001 { j["emissive"] = e }
        if let n = texture(m.normal.contents) { j["normal"] = n }
        j["rough"] = num(m.roughness.contents) ?? 0.5
        j["metal"] = num(m.metalness.contents) ?? 0
        if let c = num(m.clearCoat.contents), c > 0 { j["coat"] = c; j["coatRough"] = num(m.clearCoatRoughness.contents) ?? 0 }
        if m.isDoubleSided { j["double"] = true }
        if m.cullMode == .front { j["back"] = true }
        if m.lightingModel == .constant { j["flat"] = true }
        if !m.writesToDepthBuffer { j["noDepth"] = true }
        let mods = (m.shaderModifiers ?? [:]).values.joined(separator: "\n")
        if mods.contains("grassTex") {
            j["mod"] = "photo"; j["grass"] = texture(m.value(forKey: "grassTex")); j["stone"] = texture(m.value(forKey: "stoneTex"))
        } else if mods.contains("macroTex") {
            j["mod"] = "tiling"; j["macro"] = texture(m.value(forKey: "macroTex"))
            j["macroScale"] = num(m.value(forKey: "macroScale")); j["macroStrength"] = num(m.value(forKey: "macroStrength"))
            if let d = (m.value(forKey: "macroDry") as? NSValue)?.scnVector3Value { j["macroDry"] = [Double(d.x), Double(d.y), Double(d.z)] }
        } else if mods.contains("detailTex") {
            j["mod"] = "triplanar"; j["detail"] = texture(m.value(forKey: "detailTex")); j["detailScale"] = num(m.value(forKey: "detailScale"))
        }
        if mods.contains("discard_fragment") { j["cutout"] = 0.4 }
        else if mods.contains("_geometry.normal * 0.022") { j["mod"] = "outline" }
        else if m.transparencyMode == .aOne && (j["map"] as? String)?.hasSuffix(".png") == true && (m.blendMode == .alpha) { j["blend"] = true }
        let key = String(data: try! JSONSerialization.data(withJSONObject: j, options: .sortedKeys), encoding: .utf8)!
        if let k = matByKey[key] { return k }
        mats.append(j); matByKey[key] = mats.count - 1
        return mats.count - 1
    }

    // MARK: Geometry

    static func half(_ f: Float) -> UInt16 {
        let b = f.bitPattern, s = UInt16((b >> 16) & 0x8000)
        let e = Int((b >> 23) & 0xff) - 112
        if e <= 0 { return s }
        if e >= 31 { return s | 0x7bff }
        return s | UInt16(e << 10) | UInt16((b >> 13) & 0x3ff)
    }

    func floats(_ s: SCNGeometrySource) -> [[Float]] {
        let n = s.vectorCount, c = s.componentsPerVector, d = s.data
        var r = [[Float]](repeating: [Float](repeating: 0, count: n), count: c)
        d.withUnsafeBytes { p in
            for i in 0..<n { for k in 0..<c {
                let o = s.dataOffset + i * s.dataStride + k * s.bytesPerComponent
                switch (s.usesFloatComponents, s.bytesPerComponent) {
                case (true, 4): r[k][i] = p.loadUnaligned(fromByteOffset: o, as: Float.self)
                case (true, 8): r[k][i] = Float(p.loadUnaligned(fromByteOffset: o, as: Double.self))
                case (false, 1): r[k][i] = Float(p[o])
                case (false, 2): r[k][i] = Float(p.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                default: fatalError("source format \(s)")
                }
            } }
        }
        return r
    }

    /// Triangles of one element, whatever way they are packed.
    func triangles(_ e: SCNGeometryElement) -> [UInt32] {
        let b = e.bytesPerIndex, d = e.data
        func at(_ p: UnsafeRawBufferPointer, _ i: Int) -> UInt32 {
            b == 4 ? p.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) : b == 2 ? UInt32(p.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self)) : UInt32(p[i])
        }
        return d.withUnsafeBytes { p -> [UInt32] in
            var t: [UInt32] = []
            switch e.primitiveType {
            case .triangles: for i in 0..<(e.primitiveCount * 3) { t.append(at(p, i)) }
            case .triangleStrip:
                for i in 0..<e.primitiveCount { let a = at(p, i), c = at(p, i + 1), f = at(p, i + 2); if a != c, c != f, a != f { t += i % 2 == 0 ? [a, c, f] : [c, a, f] } }
            case .polygon:
                var o = e.primitiveCount
                for q in 0..<e.primitiveCount { let n = Int(at(p, q)); for k in 1..<(n - 1) { t += [at(p, o), at(p, o + k), at(p, o + k + 1)] }; o += n }
            default: break
            }
            return t
        }
    }

    struct Mesh { var pos: [[Float]] = [[], [], []], nrm: [[Float]]?, col: [[Float]]?, uv: [[Float]]?, idx: [UInt32] = [], groups: [[Int]] = [] }

    func mesh(_ g: SCNGeometry) -> Mesh? {
        guard let ps = g.sources(for: .vertex).first else { fatalError("no vertices: \(g)") }
        var m = Mesh()
        m.pos = floats(ps)
        // SceneKit hands out default-sized boxes and cylinders until its pending changes are committed.
        let bb = g.boundingBox, want = [Float(bb.min.x), Float(bb.min.y), Float(bb.min.z), Float(bb.max.x), Float(bb.max.y), Float(bb.max.z)]
        let got = m.pos.map { $0.min()! } + m.pos.map { $0.max()! }, room = max((0..<3).map { want[$0 + 3] - want[$0] }.max()! * 0.05, 0.002)
        if zip(want, got).contains(where: { abs($0 - $1) > room }) { print("WRONG SIZE", type(of: g), want, got) }
        m.nrm = g.sources(for: .normal).first.map(floats); m.col = g.sources(for: .color).first.map(floats); m.uv = g.sources(for: .texcoord).first.map(floats)
        for (i, e) in g.elements.enumerated() { let t = triangles(e); if !t.isEmpty { m.groups.append([m.idx.count, t.count, i]); m.idx += t } }
        return m.idx.isEmpty ? nil : m
    }

    func geometry(_ g: SCNGeometry, skin: SCNSkinner? = nil, textured: Bool = true) -> Int? { mesh(g).flatMap { geometry($0, skin: skin, textured: textured) } }

    /// `textured: false` leaves out texture coordinates nothing will use.
    func geometry(_ m: Mesh, skin: SCNSkinner? = nil, textured: Bool = true) -> Int? {
        let pos = m.pos, n = pos[0].count, nrm = m.nrm, col = m.col, uv = textured ? m.uv : nil, idx = m.idx
        var h = SHA256()
        func feed(_ a: [Float]) { a.withUnsafeBytes { h.update(bufferPointer: $0) } }
        pos.forEach(feed); nrm?.forEach(feed); col?.forEach(feed); uv?.forEach(feed)
        idx.withUnsafeBytes { h.update(bufferPointer: $0) }
        m.groups.flatMap { $0 }.withUnsafeBytes { h.update(bufferPointer: $0) }
        let key = h.finalize().prefix(12).map { String(format: "%02x", $0) }.joined() + (skin == nil ? "" : "s")
        if let k = geoByHash[key] { return k }
        verts += n; tris += idx.count / 3
        var j: [String: Any] = ["n": n]
        // Positions: 16-bit steps in a cube where that is finer than about 4 mm, plain floats otherwise.
        let lo = pos.map { $0.min()! }, hi = pos.map { $0.max()! }
        let size = max((0..<3).map { hi[$0] - lo[$0] }.max()!, 1e-6)
        j["lo"] = lo.map(Double.init); j["hi"] = hi.map(Double.init)
        if size < 260 {
            j["q"] = pack((0..<3).map { k in pos[k].map { UInt16((($0 - lo[k]) / size * 65535).rounded()) } }); j["size"] = Double(size)
        } else {
            var q = [Float](repeating: 0, count: n * 3)
            for i in 0..<n { for k in 0..<3 { q[i * 3 + k] = pos[k][i] } }
            j["p"] = q.withUnsafeBytes { put(Data($0)) }
        }
        if let nrm { j["nrm"] = packBytes(nrm.map { $0.map { UInt8(bitPattern: Int8(max(-127, min(127, ($0 * 127).rounded())))) } }) }
        if let col, (0..<3).contains(where: { k in col[k].contains { abs($0 - 1) > 0.002 } }) {
            j["col"] = packBytes((0..<3).map { k in col[k].map { UInt8((min(max($0, 0) / 2, 1).squareRoot() * 255).rounded()) } })   // square-root steps, up to 2
        }
        if let uv {
            var q = [Float](repeating: 0, count: n * 2)
            for i in 0..<n { q[i * 2] = uv[0][i]; q[i * 2 + 1] = uv[1][i] }
            j["uv"] = q.withUnsafeBytes { put(Data($0)) }
        }
        if let skin {
            let w = floats(skin.boneWeights), b = floats(skin.boneIndices)
            var q = [Float](repeating: 0, count: n * 4), r = [UInt16](repeating: 0, count: n * 4)
            for i in 0..<n { for k in 0..<4 { q[i * 4 + k] = w[k][i]; r[i * 4 + k] = UInt16(b[k][i]) } }
            j["w"] = q.withUnsafeBytes { put(Data($0)) }; j["b"] = r.withUnsafeBytes { put(Data($0)) }
        }
        if n < 65536 { j["i2"] = pack([idx.map(UInt16.init)]) }
        else { j["i4"] = pack([idx.map { UInt16($0 & 0xffff) }, idx.map { UInt16($0 >> 16) }]) }
        j["ni"] = idx.count
        if m.groups.count > 1 { j["groups"] = m.groups }
        geos.append(j); geoByHash[key] = geos.count - 1
        return geos.count - 1
    }

    /// Everything under a "merged" node as one shape per material, in the node's own space.
    func merged(_ root: SCNNode) -> [String: Any] {
        var byMat: [Int: Mesh] = [:]
        func walk(_ n: SCNNode, _ t: simd_float4x4) {
            if let g = n.geometry, let m = mesh(g) {
                precondition(n.simdPivot == matrix_identity_float4x4)
                let r = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z), SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z), SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z)).inverse.transpose
                for gr in m.groups {
                    let k = material(g.materials[gr[2] % max(g.materials.count, 1)])
                    var o = byMat[k] ?? Mesh(nrm: [[], [], []], col: [[], [], []], uv: [[], []])
                    var map: [UInt32: UInt32] = [:]
                    for i in m.idx[gr[0]..<(gr[0] + gr[1])] {
                        if let q = map[i] { o.idx.append(q); continue }
                        let v = Int(i), p = t * SIMD4<Float>(m.pos[0][v], m.pos[1][v], m.pos[2][v], 1)
                        let nn = m.nrm.map { simd_normalize(r * SIMD3<Float>($0[0][v], $0[1][v], $0[2][v])) } ?? [0, 1, 0]
                        for c in 0..<3 { o.pos[c].append(p[c]); o.nrm![c].append(nn[c]); o.col![c].append(m.col?[c][v] ?? 1) }
                        for c in 0..<2 { o.uv![c].append(m.uv?[c][v] ?? 0) }
                        map[i] = UInt32(o.pos[0].count - 1); o.idx.append(map[i]!)
                    }
                    byMat[k] = o
                }
            }
            for c in n.childNodes { walk(c, t * c.simdTransform) }
        }
        walk(root, matrix_identity_float4x4)
        var j: [String: Any] = ["m": Self.flat(root.simdTransform)]
        j["c"] = byMat.sorted { $0.key < $1.key }.compactMap { k, m -> [String: Any]? in
            var m = m; m.groups = [[0, m.idx.count, 0]]
            guard let g = geometry(m, textured: usesUV(k)) else { return nil }
            var o: [String: Any] = ["g": g, "mat": [k]]
            if !root.castsShadow { o["noShadow"] = true }
            return o
        }
        return j
    }
    func usesUV(_ m: Int) -> Bool { mats[m]["map"] != nil || mats[m]["normal"] != nil || mats[m]["mod"] as? String == "tiling" }

    // MARK: Nodes

    static func flat(_ m: simd_float4x4) -> [Double] {
        [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }.map { Double(($0 * 1e6).rounded() / 1e6) }
    }

    func node(_ n: SCNNode, skipBones: Set<ObjectIdentifier> = []) -> [String: Any]? {
        if skipBones.contains(ObjectIdentifier(n)) { return nil }
        var j: [String: Any] = [:]
        if n.name == "merged" { return merged(n) }
        if let name = n.name { j["name"] = name }
        if n.simdTransform != matrix_identity_float4x4 { j["m"] = Self.flat(n.simdTransform) }
        if n.simdPivot != matrix_identity_float4x4 { j["pivot"] = Self.flat(n.simdPivot.inverse) }
        if let g = n.geometry, let k = geometry(g, skin: n.skinner, textured: g.materials.contains { usesUV(material($0)) }) {
            j["g"] = k
            j["mat"] = g.elements.indices.map { material(g.materials[$0 % max(g.materials.count, 1)]) }
            if !n.castsShadow { j["noShadow"] = true }
            if n.skinner != nil { j["skin"] = true }
            if let lods = g.levelsOfDetail, !lods.isEmpty {
                j["lod"] = lods.map { l -> [String: Any] in
                    var o: [String: Any] = ["d": Double(l.worldSpaceDistance)]
                    if let lg = l.geometry, let k = geometry(lg, textured: lg.materials.contains { usesUV(material($0)) }) { o["g"] = k; o["mat"] = lg.elements.indices.map { material(lg.materials[$0 % max(lg.materials.count, 1)]) } }
                    return o
                }
            }
        }
        let kids = n.childNodes.compactMap { node($0, skipBones: skipBones) }
        if !kids.isEmpty { j["c"] = kids }
        return j["g"] == nil && kids.isEmpty && n.name == nil ? nil : j
    }

    func write(_ extra: [String: Any]) {
        var j = extra
        j["geos"] = geos; j["mats"] = mats
        try! JSONSerialization.data(withJSONObject: j, options: [.sortedKeys]).write(to: out.appendingPathExtension("json"))
        try! bin.write(to: out.appendingPathExtension("bin"))
        print("\(out.lastPathComponent): \(verts) vertices, \(tris) triangles, \(geos.count) shapes, \(mats.count) materials, \(bin.count / 1_000_000) MB")
    }
}

/// The parts of a rider that move, sampled round one crank turn.
@MainActor
func rider(_ x: Exporter, _ r: RiderModel) -> [String: Any] {
    let body = r.node.childNodes.first { $0.childNode(withName: "skin", recursively: false) != nil }!
    let skin = body.childNode(withName: "skin", recursively: false)!, sk = skin.skinner!
    let bones = sk.bones
    let skip = Set(bones.map(ObjectIdentifier.init))
    // Shoes are the nodes whose place changes with the crank, besides the bones, wheels, crank and pedals.
    r.update(crankAngle: 0, wheelAngle: 0, effort: 0)
    let kids = body.childNodes.filter { !skip.contains(ObjectIdentifier($0)) }
    let before = kids.map(\.simdTransform), bonesBefore = bones.map(\.simdTransform)
    r.update(crankAngle: 1.3, wheelAngle: 1, effort: 0)
    let shoes = kids.enumerated().filter { $0.element.simdTransform != before[$0.offset] }.map(\.element)
    let moving = bones.indices.filter { bones[$0].simdTransform != bonesBefore[$0] }
    precondition(shoes.count == 2, "found \(shoes.count) shoes")
    for (i, s) in shoes.enumerated() { s.name = "shoe\(i)" }
    let wheels = r.node.childNodes.filter { $0 !== body && $0.simdOrientation.angle > 0.9 && abs($0.simdPosition.z) > 0.4 }
    precondition(wheels.count == 2, "found \(wheels.count) wheels")
    let crank = r.node.childNodes.first { $0.childNode(withName: "pedal", recursively: false) != nil }!
    crank.name = "crank"
    for w in wheels { w.name = "wheel" }
    body.name = "body"
    let steps = 72
    var data: [Float] = []
    for k in 0..<steps {
        r.update(crankAngle: Double(k) / Double(steps) * 2 * .pi, wheelAngle: 0, effort: 0)
        for m in moving.map({ bones[$0].simdTransform }) + shoes.map(\.simdTransform) {
            for c in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] { data += [c.x, c.y, c.z, c.w] }
        }
    }
    r.update(crankAngle: 0, wheelAngle: 0, effort: 0)
    return ["node": x.node(r.node, skipBones: skip)!,
            "bones": bones.map { Exporter.flat($0.simdTransform) },
            "inverse": (sk.boneInverseBindTransforms ?? []).map { v in Exporter.flat(simd_float4x4(v.scnMatrix4Value)) },
            "moving": moving, "steps": steps, "poses": data.withUnsafeBytes { x.put(Data($0)) }]
}

MainActor.assumeIsolated {
    let x = Exporter()
    if what == "riders" {
        @MainActor func committed(_ r: RiderModel) -> [String: Any] { SCNTransaction.flush(); return rider(x, r) }
        var you: [String: Any] = [:]
        for kit in RiderKit.all { for bike in BikeStyle.all { you["\(kit.id)|\(bike.id)"] = committed(RiderModel(kit: kit, bike: bike)) } }
        let group = GroupRideWorld()
        let bunch = group.exportModels()
        x.write(["you": you, "bunch": bunch.map(committed),
                 "kits": RiderKit.all.map { [$0.id, $0.name] },
                 "bikes": BikeStyle.all.map { b in [b.id, b.name] + (x.rgb(b.frame) ?? []).prefix(3).map { String($0) } }])
    } else {
        let course = Course.named(what), layout = CourseLayout(course: course)
        let root = WorldBuilder.build(layout: layout)
        SCNTransaction.flush()
        let sky = course.scenery == .parkland ? ProcTex.skyParkland : ProcTex.skyDesert
        x.write(["root": x.node(root)!, "sky": x.texture(sky)!])
    }
    // Check picture: the Mac's own view of a fixed spot, to compare the Windows version against.
    if what != "riders" {
        let world = WorldController()
        world.setCourse(Course.named(what)); world.setKit("road", bike: "stealth"); world.demo = true
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        r.scene = world.view.scene
        for (i, m) in [40.0, 700, 1500].enumerated() {
            world.targetM = m
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            r.pointOfView = world.camera
            let img = r.snapshot(atTime: 0, with: CGSize(width: 1280, height: 720), antialiasingMode: .multisampling4X)
            let d = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            try! d.write(to: URL(fileURLWithPath: args[3]).appendingPathComponent("mac-\(what)-\(i)-at-\(Int(world.displayM)).png"))
        }
    }
    exit(0)
}
