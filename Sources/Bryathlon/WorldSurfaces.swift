import AppKit
import SceneKit
import simd

/// More procedural surfaces (no image files): road with painted lines, kerbs, gravel, sand, rock, foliage,
/// building fronts and roofs, plus the materials that use them. All original, drawn in code.
extension ProcTex {
    // MARK: Helpers

    /// Draw with Core Graphics (origin bottom-left, y up) into a bitmap.
    static func draw(_ w: Int, _ h: Int, _ body: (CGContext, CGFloat, CGFloat) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        body(ctx, CGFloat(w), CGFloat(h))
        return ctx.makeImage()!
    }

    private static func smooth(_ a: Float, _ b: Float, _ v: Float) -> Float {
        let t = min(max((v - a) / (b - a), 0), 1); return t * t * (3 - 2 * t)
    }

    /// A material for merged scenery meshes: vertex colours times an optional tiling detail texture.
    static func painted(_ img: CGImage? = nil, rough: CGFloat = 0.9, metal: CGFloat = 0, doubleSided: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = img ?? NSColor.white
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.roughness.contents = rough
        m.metalness.contents = metal
        m.isDoubleSided = doubleSided
        return m
    }

    /// A cut-out material (grass tufts): pixels are either there or not, so no sorting is needed.
    static func cutout(_ img: CGImage, rough: CGFloat = 0.95, metal: CGFloat = 0) -> SCNMaterial {
        let m = painted(img, rough: rough, metal: metal, doubleSided: true)
        m.shaderModifiers = [.fragment: "#pragma body\nif (_surface.diffuse.a < 0.4) { discard_fragment(); }"]
        return m
    }

    /// Vertex colours times a detail texture projected along the three world axes and blended by the surface normal:
    /// no UV seams or stretching on lumpy shapes (tree crowns, boulders, cliffs). `metres` = size of one tile.
    static func triplanar(_ img: CGImage, metres: Float, rough: CGFloat = 0.95, doubleSided: Bool = false) -> SCNMaterial {
        let m = painted(nil, rough: rough, doubleSided: doubleSided)
        m.shaderModifiers = [.surface: """
        #pragma arguments
        texture2d<float> detailTex;
        float detailScale;
        #pragma body
        constexpr sampler detailSampler(filter::linear, mip_filter::linear, address::repeat);
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz * detailScale;
        float3 wn = abs(normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz));
        wn = wn * wn;
        wn /= (wn.x + wn.y + wn.z);
        float3 d = detailTex.sample(detailSampler, wp.zy).rgb * wn.x + detailTex.sample(detailSampler, wp.xz).rgb * wn.y
                 + detailTex.sample(detailSampler, wp.xy).rgb * wn.z;
        _surface.diffuse.rgb *= d;
        """]
        m.setValue(SCNMaterialProperty(contents: img), forKey: "detailTex")
        m.setValue(NSNumber(value: 1 / metres), forKey: "detailScale")
        return m
    }

    /// Smooth blotches at two scales (red: broad, green: finer), sampled by `breakTiling`.
    static let macro: CGImage = image(256, 256) { x, y in
        let fx = Double(x) / 256, fy = Double(y) / 256
        return [Noise.fbm(fx * 4, fy * 4, octaves: 4, seed: 151, period: 4), Noise.fbm(fx * 16, fy * 16, octaves: 3, seed: 152, period: 16),
                Noise.fbm(fx * 6, fy * 6, octaves: 2, seed: 153, period: 6), 1]
    }

    /// Ground materials tile visibly over hundreds of metres. This lays broad blotches over the tile (lighter, darker,
    /// drier), so no two patches of grass or sand look alike. `dry` is the colour the driest patches lean towards.
    static func breakTiling(_ m: SCNMaterial, metres: Float, strength: Float = 1, dry: SIMD3<Float> = [1.25, 1.1, 0.7]) {
        m.shaderModifiers = [.surface: """
        #pragma arguments
        texture2d<float> macroTex;
        float macroScale;
        float macroStrength;
        float3 macroDry;
        #pragma body
        constexpr sampler macroSampler(filter::linear, mip_filter::linear, address::repeat);
        float2 tc = _surface.diffuseTexcoord * macroScale;
        float4 a = macroTex.sample(macroSampler, tc);
        float4 b = macroTex.sample(macroSampler, tc * 0.17 + float2(0.37, 0.61));
        float k = (a.g - 0.5) * 0.5 + (b.r - 0.5) * 0.9;
        float dry = smoothstep(0.52, 0.72, a.b * 0.5 + b.g * 0.5);
        _surface.diffuse.rgb *= (1.0 + k * macroStrength) * mix(float3(1.0), macroDry, dry * 0.45 * macroStrength);
        """]
        m.setValue(SCNMaterialProperty(contents: macro), forKey: "macroTex")
        m.setValue(NSNumber(value: metres / 130), forKey: "macroScale")   // diffuse texcoords arrive in tiles
        m.setValue(NSNumber(value: strength), forKey: "macroStrength")
        m.setValue(NSValue(scnVector3: SCNVector3(dry)), forKey: "macroDry")
    }

    // MARK: Road

    /// Road surface mapped across the full 8 m width (u) and a `length` m tile along it (v): aggregate, a darker
    /// polished line where tyres run, a paving seam, sealed cracks, and painted lines that have worn a little.
    static func road(highway: Bool) -> CGImage {
        let w = 512, h = 1024
        return image(w, h) { x, y in
            let u = Double(x) / Double(w), v = Double(y) / Double(h)
            let grain = Noise.value(u * 256, v * 512, seed: 22, period: 256)
            let fineGrain = Noise.hash(x, y, 23)
            let blotch = Noise.fbm(u * 4, v * 8, octaves: 3, seed: 21, period: 4)
            var g: Float = 0.235 + 0.05 * (grain - 0.5) + 0.05 * (blotch - 0.5)
            if fineGrain > 0.94 { g += 0.07 } else if fineGrain < 0.05 { g -= 0.04 }
            let off = abs(Float(u) - 0.5)
            // Tyres polish and darken the middle; the edges weather pale.
            g -= 0.035 * (1 - smooth(0.12, 0.34, off)) * (0.6 + 0.8 * Noise.fbm(u * 2, v * 6, octaves: 2, seed: 24, period: 2))
            g += 0.045 * smooth(0.36, 0.5, off)
            // Paving seam down the middle and sealed cracks.
            if !highway, abs(u - 0.5) < 0.003 { g -= 0.035 }
            let crack = abs(Noise.fbm(u * 3 + 0.5, v * 5, octaves: 3, seed: 25, period: 1) - 0.5)
            let where_ = Noise.fbm(u * 2, v * 3, octaves: 2, seed: 26, period: 1)
            if crack < 0.004, where_ > 0.55 { g = 0.11 }
            if blotch > 0.69 { g -= 0.03 }   // darker patched repairs
            var c = SIMD3<Float>(g * 0.98, g, g * 1.05)
            // Paint: solid edge lines; the highway adds a dashed yellow centre line.
            let wear = Noise.fbm(u * 64, v * 96, octaves: 3, seed: 27, period: 64)
            let chipped = wear < 0.3 ? Float(0.45) : 1
            let edge = min(u, 1 - u)
            if edge > 0.014, edge < 0.034 {
                c = simd_mix(c, SIMD3(0.86, 0.86, 0.84) * (0.85 + 0.3 * wear), SIMD3(repeating: 0.92 * chipped))
            }
            if highway, abs(u - 0.5) < 0.0095, v < 0.25 {
                c = simd_mix(c, SIMD3(0.92, 0.72, 0.16) * (0.85 + 0.3 * wear), SIMD3(repeating: 0.9 * chipped))
            }
            return SIMD4(c, 1)
        }
    }

    static let roadCircuit: CGImage = road(highway: false)
    static let roadHighway: CGImage = road(highway: true)

    static func roadMaterial(highway: Bool) -> SCNMaterial {
        let m = painted(highway ? roadHighway : roadCircuit, rough: 0.8, doubleSided: true)
        return m
    }

    /// Kerb stones across (u) and along (v, two stones per tile): red and white with rubber marks.
    static let kerb: CGImage = image(128, 256) { x, y in
        let u = Float(x) / 128, v = Float(y) / 256
        let red = v < 0.5
        var c: SIMD3<Float> = red ? [0.72, 0.08, 0.07] : [0.9, 0.9, 0.88]
        let dirt = Noise.fbm(Double(u) * 6, Double(v) * 6, octaves: 3, seed: 71, period: 6)
        c *= 0.78 + 0.34 * dirt
        // Tyre rubber along the track side.
        c *= 1 - 0.35 * (1 - smooth(0.0, 0.5, u)) * Noise.fbm(Double(u) * 3, Double(v) * 12, octaves: 2, seed: 72, period: 3)
        let joint = min(abs(v - 0.5), min(v, 1 - v))
        if joint < 0.012 { c *= 0.6 }
        return SIMD4(c, 1)
    }

    /// Gravel trap: pale crushed stone.
    static let gravel: CGImage = image(256, 256) { x, y in
        let fx = Double(x) / 256, fy = Double(y) / 256
        let stones = Noise.value(fx * 128, fy * 128, seed: 81, period: 128)
        let rake = Noise.fbm(fx * 6, fy * 6, octaves: 2, seed: 82, period: 6)
        let l = 0.56 + 0.3 * (stones - 0.5) + 0.12 * (rake - 0.5) + (Noise.hash(x, y, 83) > 0.9 ? 0.1 : 0)
        return [l * 1.04, l, l * 0.9, 1]
    }

    // MARK: Ground and rock

    /// Desert sand (near neutral, tinted by vertex colours): grain, wind ripples, scattered pebbles.
    static let sand: CGImage = image(512, 512) { x, y in
        let fx = Double(x) / 512, fy = Double(y) / 512
        let warp = Double(Noise.fbm(fx * 4, fy * 4, octaves: 2, seed: 91, period: 4))
        let ripple = Float(sin((fy * 46 + warp * 5 + fx * 4) * 2 * .pi))
        let drift = Noise.fbm(fx * 6, fy * 6, octaves: 4, seed: 92, period: 6)
        let grain = Noise.value(fx * 256, fy * 256, seed: 93, period: 256)
        var l = 0.86 + 0.035 * ripple * smooth(0.35, 0.7, drift) + 0.2 * (drift - 0.5) + 0.1 * (grain - 0.5)
        let peb = Noise.hash(x / 2, y / 2, 94)
        if peb > 0.985 { l *= 0.62 } else if peb > 0.97 { l *= 1.12 }
        let warm = 0.05 * (Noise.fbm(fx * 3, fy * 3, octaves: 2, seed: 95, period: 3) - 0.5)
        return [l * (1 + warm), l * 0.99, l * (0.96 - warm), 1]
    }

    /// Weathered rock (near neutral): horizontal bedding, vertical cracks, pitting.
    static let rock: CGImage = image(512, 512) { x, y in
        let fx = Double(x) / 512, fy = Double(y) / 512
        let beds = Noise.fbm(fx * 2, fy * 28, octaves: 3, seed: 101, period: 2)
        let cracks = abs(Noise.fbm(fx * 14, fy * 3, octaves: 3, seed: 102, period: 1) - 0.5)
        let pit = Noise.value(fx * 128, fy * 128, seed: 103, period: 128)
        var l = 0.72 + 0.4 * (beds - 0.5) + 0.14 * (pit - 0.5)
        if cracks < 0.012 { l *= 0.6 }
        return [l * 1.02, l, l * 0.97, 1]
    }

    /// Foliage detail (near neutral): leaf clusters with dark gaps between them.
    static let leaves: CGImage = image(256, 256) { x, y in
        let fx = Double(x) / 256, fy = Double(y) / 256
        let cluster = Noise.fbm(fx * 10, fy * 10, octaves: 3, seed: 111, period: 10)
        let leaf = Noise.value(fx * 64, fy * 64, seed: 112, period: 64)
        let t = smooth(0.3, 0.62, cluster)
        let l = 0.72 + 0.34 * t + 0.2 * (leaf - 0.5)
        let hue = Noise.fbm(fx * 5, fy * 5, octaves: 2, seed: 113, period: 5) - 0.5
        return [l * (1 + hue * 0.14), l, l * (1 - hue * 0.16), 1]
    }

    /// Bark and weathered timber (near neutral): vertical grooves.
    static let bark: CGImage = image(128, 256) { x, y in
        let fx = Double(x) / 128, fy = Double(y) / 256
        let groove = Noise.fbm(fx * 12, fy * 3, octaves: 3, seed: 121, period: 3)
        let l = 0.7 + 0.6 * (groove - 0.5)
        return [l, l * 0.98, l * 0.95, 1]
    }

    /// A clump of grass blades on a transparent background (for crossed cut-out quads).
    static func tuft(dry: Bool, flowers: Bool = false) -> CGImage {
        draw(128, 128) { c, w, h in
            var rng = SeededRNG(seed: dry ? 0x7A11 : 0x6EA5)
            for i in 0..<46 {
                let spread = CGFloat.random(in: -1...1, using: &rng)
                let x0 = w * (0.5 + spread * 0.13)
                let lean = spread * 0.34 + CGFloat.random(in: -0.08...0.08, using: &rng)
                let top = h * CGFloat.random(in: 0.5...0.98, using: &rng) * (1 - abs(spread) * 0.45)
                let shade = CGFloat.random(in: 0.55...1.1, using: &rng)
                let col = dry ? NSColor(red: 0.78 * shade, green: 0.66 * shade, blue: 0.36 * shade, alpha: 1)
                              : NSColor(red: 0.3 * shade, green: 0.52 * shade, blue: 0.16 * shade, alpha: 1)
                c.setFillColor(col.cgColor)
                let bw = w * 0.028
                c.move(to: CGPoint(x: x0 - bw, y: 0))
                c.addQuadCurve(to: CGPoint(x: x0 + lean * w, y: top), control: CGPoint(x: x0 - bw + lean * w * 0.3, y: top * 0.6))
                c.addQuadCurve(to: CGPoint(x: x0 + bw, y: 0), control: CGPoint(x: x0 + bw + lean * w * 0.3, y: top * 0.6))
                c.fillPath()
                if flowers, i % 9 == 0 {
                    c.setFillColor((i % 2 == 0 ? NSColor(red: 0.98, green: 0.86, blue: 0.25, alpha: 1) : NSColor(white: 0.97, alpha: 1)).cgColor)
                    c.fillEllipse(in: CGRect(x: x0 + lean * w - 5, y: top - 5, width: 10, height: 10))
                }
            }
        }
    }

    static let tuftGreen: CGImage = tuft(dry: false, flowers: true)
    static let tuftDry: CGImage = tuft(dry: true)

    // MARK: Buildings

    enum Facade: Int, CaseIterable { case stucco, clapboard, barn, metal }

    /// One bay (about 3.2 m wide) of one storey (about 2.9 m), tiled around a building. Near white, so vertex colours tint it.
    static func facade(_ kind: Facade) -> CGImage {
        draw(256, 256) { c, w, h in
            func fill(_ r: CGRect, _ g: CGFloat, _ a: CGFloat = 1) { c.setFillColor(NSColor(white: g, alpha: a).cgColor); c.fill(r) }
            fill(CGRect(x: 0, y: 0, width: w, height: h), 0.93)
            var rng = SeededRNG(seed: 0xFACADE &+ UInt64(kind.rawValue))
            switch kind {
            case .stucco:
                for _ in 0..<900 {   // mottled render
                    fill(CGRect(x: .random(in: 0...w, using: &rng), y: .random(in: 0...h, using: &rng), width: 5, height: 4),
                         .random(in: 0.84...1, using: &rng), 0.35)
                }
                fill(CGRect(x: 0, y: 0, width: w, height: h * 0.06), 0.7)   // plinth / floor band
            case .clapboard:
                for k in 0..<13 { fill(CGRect(x: 0, y: CGFloat(k) * h / 13, width: w, height: 2.5), 0.7) }
            case .barn:
                for k in 0..<16 {
                    fill(CGRect(x: CGFloat(k) * w / 16, y: 0, width: 2.5, height: h), 0.66)
                    fill(CGRect(x: CGFloat(k) * w / 16 + 2.5, y: 0, width: w / 16 - 2.5, height: h), .random(in: 0.86...0.97, using: &rng))
                }
            case .metal:
                for k in 0..<32 {
                    fill(CGRect(x: CGFloat(k) * w / 32, y: 0, width: w / 64, height: h), 0.98)
                    fill(CGRect(x: CGFloat(k) * w / 32 + w / 64, y: 0, width: w / 64, height: h), 0.8)
                }
                fill(CGRect(x: 0, y: h * 0.94, width: w, height: h * 0.06), 0.62)
            }
            guard kind != .metal else { return }
            // A window: trim, dark glass with a sky reflection, glazing bars, a sill.
            let big = kind == .stucco
            let win = kind == .barn ? CGRect(x: w * 0.4, y: h * 0.42, width: w * 0.2, height: h * 0.26)
                                    : CGRect(x: w * (big ? 0.31 : 0.34), y: h * 0.3, width: w * (big ? 0.38 : 0.32), height: h * 0.46)
            fill(win.insetBy(dx: -7, dy: -7), 1)
            c.setFillColor(NSColor(red: 0.16, green: 0.21, blue: 0.27, alpha: 1).cgColor); c.fill(win)
            c.setFillColor(NSColor(red: 0.5, green: 0.62, blue: 0.74, alpha: 0.55).cgColor)
            c.move(to: CGPoint(x: win.minX, y: win.maxY)); c.addLine(to: CGPoint(x: win.maxX, y: win.maxY))
            c.addLine(to: CGPoint(x: win.maxX, y: win.midY + 8)); c.addLine(to: CGPoint(x: win.minX, y: win.maxY - 10)); c.fillPath()
            fill(CGRect(x: win.midX - 2, y: win.minY, width: 4, height: win.height), 1)
            fill(CGRect(x: win.minX, y: win.midY + win.height * 0.12, width: win.width, height: 4), 1)
            fill(CGRect(x: win.minX - 11, y: win.minY - 13, width: win.width + 22, height: 6), 0.78)
            if kind == .stucco {   // shutters
                c.setFillColor(NSColor(red: 0.3, green: 0.36, blue: 0.3, alpha: 1).cgColor)
                c.fill(CGRect(x: win.minX - 30, y: win.minY, width: 22, height: win.height))
                c.fill(CGRect(x: win.maxX + 8, y: win.minY, width: 22, height: win.height))
            }
        }
    }

    static let facades: [CGImage] = Facade.allCases.map { facade($0) }

    /// Roof covering (near white, tinted): courses of tiles or shingles running along u.
    static let roofTiles: CGImage = image(256, 256) { x, y in
        let v = Float(y) / 256 * 8
        let row = Int(v), f = v - Float(row)
        let ux = (Float(x) / 256 * 12) + (row % 2 == 0 ? 0 : 0.5)
        let col = Int(ux), fu = ux - Float(col)
        var l: Float = 0.74 + 0.22 * Noise.hash(col, row, 131)
        l *= 0.72 + 0.4 * f            // each course shadows the one below
        if fu < 0.07 { l *= 0.72 }
        l += 0.08 * (Noise.value(Double(x) / 4, Double(y) / 4, seed: 132, period: 64) - 0.5)
        return [l, l, l, 1]
    }

    /// Standing-seam metal roof (near white, tinted).
    static let roofMetal: CGImage = image(128, 128) { x, y in
        let fu = (Float(x) / 128 * 8).truncatingRemainder(dividingBy: 1)
        var l: Float = 0.86 + 0.08 * (Noise.fbm(Double(x) / 128 * 4, Double(y) / 128 * 4, octaves: 2, seed: 141, period: 4) - 0.5)
        if fu < 0.08 { l *= 1.1 } else if fu < 0.16 { l *= 0.7 }
        return [l, l, l, 1]
    }

    // MARK: Sky

    /// Equirectangular sky: zenith to hazy horizon, perspective cumulus, and far blue ranges painted on the horizon.
    static func skyImage(zenith: SIMD3<Float>, mid: SIMD3<Float>, horizon: SIMD3<Float>, cover: Float,
                         ranges: SIMD3<Float>, seed: UInt32) -> CGImage {
        let w = 2048, h = 1024
        return image(w, h) { x, y in
            let lon = Double(x) / Double(w) * 2 * .pi
            let e = (0.5 - Double(y) / Double(h)) * .pi   // elevation angle, +up
            if e <= 0.0 { return SIMD4(horizon * 0.97, 1) }
            let t = Float(min(e / 1.2, 1))
            var c = t < 0.22 ? simd_mix(horizon, mid, SIMD3(repeating: smooth(0, 1, t / 0.22)))
                             : simd_mix(mid, zenith, SIMD3(repeating: (t - 0.22) / 0.78))
            // Cloud layer: project the view ray onto a plane, so clouds shrink and flatten toward the horizon.
            let r = 1.0 / tan(max(e, 0.035))
            let px = cos(lon) * r * 1.6, pz = sin(lon) * r * 1.6
            let shape = Noise.fbm(px + 40, pz + 40, octaves: 6, seed: seed)
            let field = Noise.fbm(px * 0.25, pz * 0.25, octaves: 2, seed: seed &+ 1)
            var d = (shape - (0.6 - cover * 0.1 - 0.14 * field)) * 3.6
            d = max(0, min(1, d))
            if d > 0 {
                // Lit tops, grey bases: thicker cloud is darker underneath.
                let billow = Noise.fbm(px * 2.2 + 3, pz * 2.2 + 7, octaves: 4, seed: seed &+ 2)
                let base = SIMD3<Float>(0.66, 0.7, 0.77), top = SIMD3<Float>(1, 1, 0.99)
                let lit = min(1, max(0, 0.25 + billow * 1.25 - d * 0.28))
                let cloud = simd_mix(base, top, SIMD3(repeating: lit))
                let fade = Float(min(1, e / 0.07))   // melt into the haze at the horizon
                c = simd_mix(c, simd_mix(horizon, cloud, SIMD3(repeating: fade)), SIMD3(repeating: smooth(0, 1, d) * 0.96))
            }
            // Two far ridgelines, the nearer one darker.
            let far = 0.012 + 0.03 * Double(Noise.fbm(lon * 5, 1.5, octaves: 4, seed: seed &+ 3, period: 0))
            let near = 0.003 + 0.022 * Double(Noise.fbm(lon * 9 + 4, 7.5, octaves: 4, seed: seed &+ 4, period: 0))
            let wrap = Float(min(lon, 2 * .pi - lon) < 0.15 ? min(lon, 2 * .pi - lon) / 0.15 : 1)   // hide the seam
            let soft = 0.0025   // about a pixel: no stair-steps along the ridgelines
            c = simd_mix(c, ranges, SIMD3(repeating: 0.3 * smooth(0, 1, Float((far * Double(wrap) - e) / soft + 0.5))))
            c = simd_mix(c, ranges * 0.86, SIMD3(repeating: 0.42 * smooth(0, 1, Float((near * Double(wrap) - e) / soft + 0.5))))
            return SIMD4(c, 1)
        }
    }

    static let skyParkland: CGImage = skyImage(zenith: [0.2, 0.44, 0.8], mid: [0.47, 0.68, 0.91], horizon: [0.8, 0.87, 0.93],
                                               cover: 1, ranges: [0.42, 0.55, 0.66], seed: 31)
    static let skyDesert: CGImage = skyImage(zenith: [0.13, 0.4, 0.82], mid: [0.45, 0.68, 0.92], horizon: [0.9, 0.86, 0.8],
                                             cover: -0.6, ranges: [0.62, 0.47, 0.5], seed: 37)
}
