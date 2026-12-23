// Lime Rock Park: turn the downloaded rasters into the app's ground photo, terrain grids and tree list.
// Usage: build <workdir with dem.tif dsm.tif demW.tif dsmW.tif naip.jpg naipW.jpg leafoff.jpg> <LimeRockScenery.swift> <outdir>
import AppKit
import simd
struct Grid { var w = 0, h = 0, v: [Float] = [] }
func tif(_ p: String) -> Grid {   // uncompressed tiled float32, as the image server writes it
    let b = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: p)))
    func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    let d = u32(4); var t: [Int: (Int, Int, Int)] = [:]
    for i in 0..<u16(d) { let o = d + 2 + 12 * i; t[u16(o)] = (u16(o + 2), u32(o + 4), o + 8) }
    func vals(_ k: Int) -> [Int] {
        let (ty, c, o) = t[k]!; let s = ty == 3 ? 2 : 4, at = c * s > 4 ? u32(o) : o
        return (0..<c).map { ty == 3 ? u16(at + $0 * 2) : u32(at + $0 * 4) }
    }
    let w = vals(256)[0], h = vals(257)[0], tw = vals(322)[0], th = vals(323)[0], nx = (w + tw - 1) / tw
    var g = Grid(w: w, h: h, v: [Float](repeating: 0, count: w * h))
    for (k, off) in vals(324).enumerated() {
        for r in 0..<th { let y = k / nx * th + r; guard y < h else { break }
            for c in 0..<tw { let x = k % nx * tw + c; guard x < w else { break }
                g.v[y * w + x] = Float(bitPattern: UInt32(u32(off + (r * tw + c) * 4))) } }
    }
    return g
}
struct Img { var w = 0, h = 0, p: [UInt8] = []
    func at(_ x: Int, _ y: Int) -> SIMD3<Float> { let k = (min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)) * 4; return [Float(p[k]), Float(p[k + 1]), Float(p[k + 2])] } }
func img(_ p: String) -> Img {
    let c = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: p)))!.cgImage!
    var m = Img(w: c.width, h: c.height, p: [UInt8](repeating: 0, count: c.width * c.height * 4))
    CGContext(data: &m.p, width: m.w, height: m.h, bitsPerComponent: 8, bytesPerRow: m.w * 4, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(c, in: CGRect(x: 0, y: 0, width: m.w, height: m.h))
    return m
}
func save(_ m: Img, _ p: String, _ q: Double) {
    var d = m.p
    let c = CGContext(data: &d, width: m.w, height: m.h, bitsPerComponent: 8, bytesPerRow: m.w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: q])!.write(to: URL(fileURLWithPath: p))
}
let W = CommandLine.arguments[1], SRC = CommandLine.arguments[2], OUT = CommandLine.arguments[3]
let FT: Float = 0.3048006
let X0 = -960.0, Z0 = -500.0            // near rasters: 1 m, 1560 x 1220
let dem = tif("\(W)/dem.tif"), dsm = tif("\(W)/dsm.tif"), demW = tif("\(W)/demW.tif"), dsmW = tif("\(W)/dsmW.tif")
let base: Float = Float(CommandLine.arguments.count > 4 ? Double(CommandLine.arguments[4])! : 0)   // feet: lidar height of course elevation 0
func blob<T>(_ a: [T], _ name: String) { try! a.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: URL(fileURLWithPath: "\(OUT)/\(name)")) }
// Terrain, centimetres near (2 m grid) and decimetres wide (12 m grid, decimated), relative to the course profile.
var near: [Int16] = []
for j in 0..<610 { for i in 0..<780 {
    var s: Float = 0; for (a, b) in [(0, 0), (1, 0), (0, 1), (1, 1)] { s += dem.v[(j * 2 + b) * dem.w + i * 2 + a] }
    near.append(Int16((s / 4 - base) * FT * 100)) } }
blob(near, "terrain-near.i16")
var wide: [Int16] = [], canopy: [UInt8] = []
for j in stride(from: 0, to: 825, by: 2) { for i in stride(from: 0, to: 825, by: 2) {
    let k = j * 825 + i; wide.append(Int16((demW.v[k] - base) * FT * 10)); canopy.append(UInt8(min(max((dsmW.v[k] - demW.v[k]) * FT, 0), 40) * 5)) } }
blob(wide, "terrain-wide.i16"); blob(canopy, "canopy-wide.u8")

// Footprints: no trees on buildings.
let src = try! String(contentsOfFile: SRC, encoding: .utf8)
func rings(_ name: String) -> [[(Double, Double)]] {
    let a = src.range(of: "let \(name):")!.upperBound, b = src.range(of: "\n    ]", range: a..<src.endIndex)!.lowerBound
    return src[a..<b].split(separator: "\n").dropFirst().map { l in
        let s = String(l), re = try! NSRegularExpression(pattern: "\\((-?[0-9.]+), (-?[0-9.]+)\\)")
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
            (Double(s[Range(m.range(at: 1), in: s)!])!, Double(s[Range(m.range(at: 2), in: s)!])!) } }
}
func inside(_ r: [(Double, Double)], _ x: Double, _ z: Double) -> Bool {
    var o = false, j = r.count - 1
    for i in 0..<r.count { if (r[i].1 > z) != (r[j].1 > z), x < (r[j].0 - r[i].0) * (z - r[i].1) / (r[j].1 - r[i].1) + r[i].0 { o.toggle() }; j = i }
    return o
}
let naip = img("\(W)/naip.jpg"), leafoff = img("\(W)/leafoff.jpg"), naipW = img("\(W)/naipW.jpg")
var mask = [Bool](repeating: false, count: 1560 * 1220)
var facts = "", n = 0
for r in rings("buildings") {
    let xs = r.map(\.0), zs = r.map(\.1); var hs: [Float] = [], cs: [SIMD3<Float>] = []
    for j in Int(zs.min()! - Z0) - 2...Int(zs.max()! - Z0) + 2 { for i in Int(xs.min()! - X0) - 2...Int(xs.max()! - X0) + 2 where i >= 0 && j >= 0 && i < 1560 && j < 1220 {
        let near = [(0.5, 0.5), (-1.0, 0.5), (2.0, 0.5), (0.5, -1.0), (0.5, 2.0)].contains { inside(r, X0 + Double(i) + $0.0, Z0 + Double(j) + $0.1) }
        if near { mask[j * 1560 + i] = true }
        if inside(r, X0 + Double(i) + 0.5, Z0 + Double(j) + 0.5) { hs.append((dsm.v[j * 1560 + i] - dem.v[j * 1560 + i]) * FT); cs.append(leafoff.at(i, j)) }
    } }
    hs.sort(); let c = cs.sorted { $0.sum() < $1.sum() }
    if hs.count > 4, hs[hs.count / 2] > 1.5 {   // eaves height, ridge height, roof colour
        let m = c[c.count * 6 / 10]
        facts += String(format: "        %d: (%.1f, %.1f, %d, %d, %d),\n", n, hs[hs.count / 5], hs[hs.count * 97 / 100], Int(m.x), Int(m.y), Int(m.z))
    }
    n += 1
}
try! facts.write(toFile: "\(W)/buildings.txt", atomically: true, encoding: .utf8)

// Trees: crown tops are local maxima of the canopy height (surface minus ground).
var chm = [Float](repeating: 0, count: 1560 * 1220)
for k in chm.indices where !mask[k] { chm[k] = min(max((dsm.v[k] - dem.v[k]) * FT, 0), 45) }
var sm = chm
for j in 1..<1219 { for i in 1..<1559 { let k = j * 1560 + i
    sm[k] = (4 * chm[k] + 2 * (chm[k - 1] + chm[k + 1] + chm[k - 1560] + chm[k + 1560]) + chm[k - 1561] + chm[k - 1559] + chm[k + 1559] + chm[k + 1561]) / 16 } }
struct Tree { var x: Double, z: Double, h: Float, r: Float, ever: Bool, c: SIMD3<Float> }
var trees: [Tree] = []
let noTrees: [(Double, Double, Double, Double, Double)] = [(230.7, 45.7, 196.4, 121.4, 5), (-546, -78, -512, -42, 10)]   // the two bridges
for j in 6..<1214 { for i in 6..<1554 {
    let h = sm[j * 1560 + i]; guard h > 2.5 else { continue }
    let R = h < 8 ? 2 : h < 16 ? 3 : 4; var top = true
    search: for b in -R...R { for a in -R...R where a * a + b * b <= R * R && (a != 0 || b != 0) {
        let q = sm[(j + b) * 1560 + i + a]; if q > h || (q == h && (b < 0 || b == 0 && a < 0)) { top = false; break search } } }
    guard top else { continue }
    let x = X0 + Double(i) + 0.5, z = Z0 + Double(j) + 0.5
    if noTrees.contains(where: { q in
        let vx = q.2 - q.0, vz = q.3 - q.1, t = min(max(((x - q.0) * vx + (z - q.1) * vz) / (vx * vx + vz * vz), 0), 1)
        return hypot(x - q.0 - vx * t, z - q.1 - vz * t) < q.4 }) { continue }
    // Crown radius: how far out the canopy stays above half height, on average over 8 directions.
    var rad: Float = 0
    for d in 0..<8 { let a = Double(d) * .pi / 4; var r = 1.0
        while r < 9 { let q = sm[min(max(j + Int((sin(a) * r).rounded()), 0), 1219) * 1560 + min(max(i + Int((cos(a) * r).rounded()), 0), 1559)]; if q < h * 0.5 || (r > 2.5 && q > h * 1.02) { break }; r += 0.7 }
        rad += Float(r) / 8 }
    // Poles and wires: a lone narrow spike.
    var cover = 0; for b in -1...1 { for a in -1...1 where chm[(j + b) * 1560 + i + a] > h * 0.4 { cover += 1 } }
    guard cover >= 6 else { continue }
    // Lorries and awnings in the car parks: low, and the summer photo shows no green there.
    if h < 7 { let q = naip.at(Int((Double(i) + 0.5) * 4096 / 1560), Int((Double(j) + 0.5) * 4096 / 1560)); if (q.max() - q.min()) / max(q.max(), 1) < 0.17 { continue } }
    // Still green in the leaf-off (spring) photo = evergreen.
    var g: SIMD3<Float> = .zero, s: SIMD3<Float> = .zero
    for b in -1...1 { for a in -1...1 { g += leafoff.at(i + a, j + b) / 9; s += naip.at(Int((Double(i + a) + 0.5) * 4096 / 1560), Int((Double(j + b) + 0.5) * 4096 / 1560)) / 9 } }
    trees.append(Tree(x: x, z: z, h: h, r: min(max(rad, 1), 7), ever: g.y > g.x * 1.03 && h > 4, c: s))
} }
var tb: [UInt8] = []
for t in trees {
    let x = UInt16((t.x - X0) * 10), z = UInt16((t.z - Z0) * 10)
    tb += [UInt8(x & 255), UInt8(x >> 8), UInt8(z & 255), UInt8(z >> 8), UInt8(min(t.h * 5, 255)), UInt8(t.r * 20), t.ever ? 1 : 0, UInt8(t.c.x), UInt8(t.c.y), UInt8(t.c.z)]
}
blob(tb, "trees.bin")
let hs = trees.map(\.h).sorted()
print("trees", trees.count, "evergreen", trees.filter(\.ever).count, "median height", hs[hs.count / 2], "p95", hs[hs.count * 95 / 100])

// Ground photo: the summer aerial, graded (it is flat and pale), slightly sharpened contrast.
func grade(_ m: Img) -> Img {
    var o = m
    for k in stride(from: 0, to: m.p.count, by: 4) {
        var c = SIMD3<Float>(Float(m.p[k]), Float(m.p[k + 1]), Float(m.p[k + 2])) / 255
        c = simd_max((c - 0.10) / 0.86, .zero)
        c = SIMD3(pow(c.x, 1.45), pow(c.y, 1.4), pow(c.z, 1.45))
        let l = simd_dot(c, [0.3, 0.6, 0.1]), sat = (c.max() - c.min()) / max(c.max(), 0.01)
        c = SIMD3(repeating: l) + (c - l) * (sat > 0.16 ? 1.35 : 0.9)
        if sat > 0.16 { c *= [0.8, 0.97, 0.95] }   // the film is yellower than Connecticut in June
        if sat <= 0.16 { c *= 0.66 }   // weathered asphalt photographs much paler than it looks from the saddle
        c = simd_clamp(c, .zero, .one)
        o.p[k] = UInt8(c.x * 255); o.p[k + 1] = UInt8(c.y * 255); o.p[k + 2] = UInt8(c.z * 255)
    }
    return o
}
save(grade(naip), "\(OUT)/ground-near.jpg", 0.8)
save(grade(naipW), "\(OUT)/ground-wide.jpg", 0.72)
