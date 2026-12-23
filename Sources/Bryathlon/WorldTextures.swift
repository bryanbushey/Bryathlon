import AppKit
import SceneKit
import simd

/// Value noise (hash lattice, smooth interpolation), optionally tiling with a lattice `period`.
enum Noise {
    @inline(__always) static func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 374_761_393 &+ UInt32(truncatingIfNeeded: y) &* 668_265_263 &+ seed &* 2_246_822_519
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
    }

    static func value(_ x: Double, _ y: Double, seed: UInt32 = 0, period: Int = 0) -> Float {
        let xf = floor(x), yf = floor(y)
        var x0 = Int(xf), y0 = Int(yf)
        let u = Float(x - xf), v = Float(y - yf)
        var x1 = x0 + 1, y1 = y0 + 1
        if period > 0 {
            x0 = ((x0 % period) + period) % period; y0 = ((y0 % period) + period) % period
            x1 = ((x1 % period) + period) % period; y1 = ((y1 % period) + period) % period
        }
        let su = u * u * (3 - 2 * u), sv = v * v * (3 - 2 * v)
        let a = hash(x0, y0, seed), b = hash(x1, y0, seed), c = hash(x0, y1, seed), d = hash(x1, y1, seed)
        return (a + (b - a) * su) + ((c + (d - c) * su) - (a + (b - a) * su)) * sv
    }

    /// Fractal sum, roughly 0...1.
    static func fbm(_ x: Double, _ y: Double, octaves: Int = 4, seed: UInt32 = 0, period: Int = 0) -> Float {
        var sum: Float = 0, amp: Float = 0.5, norm: Float = 0, f = 1.0, p = period
        for o in 0..<octaves {
            sum += amp * value(x * f, y * f, seed: seed &+ UInt32(o) &* 1013, period: p)
            norm += amp; amp *= 0.5; f *= 2; p *= 2
        }
        return sum / norm
    }
}

/// Procedural textures (no image files): grass, asphalt, a cloudy sky, chain-link, trackside boards.
@MainActor
enum ProcTex {
    static func image(_ w: Int, _ h: Int, alpha: Bool = false, _ pixel: (Int, Int) -> SIMD4<Float>) -> CGImage {
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        // Rows are independent (the pixel functions are pure), so paint them on all cores.
        buf.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: h) { y in
                for x in 0..<w {
                    let p = simd_clamp(pixel(x, y), SIMD4<Float>(repeating: 0), SIMD4<Float>(repeating: 1))
                    let i = (y * w + x) * 4
                    let a = alpha ? p.w : 1
                    buf[i] = UInt8(p.x * a * 255); buf[i + 1] = UInt8(p.y * a * 255)
                    buf[i + 2] = UInt8(p.z * a * 255); buf[i + 3] = UInt8(a * 255)
                }
            }
        }
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    /// Repeating texture material helper: `metres` = world size of one tile (UVs are in metres).
    static func tiled(_ img: CGImage, metres: CGFloat, rough: CGFloat = 0.9) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = img
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(1 / metres, 1 / metres, 1)
        m.roughness.contents = rough
        return m
    }

    /// Near-neutral grass detail (multiplied by the terrain's vertex colours): clumps, blades, mower stripes.
    static let grass: CGImage = image(512, 512) { x, y in
        let fx = Double(x) / 512, fy = Double(y) / 512
        let clump = Noise.fbm(fx * 8, fy * 8, octaves: 4, seed: 11, period: 8)
        let fine = Noise.value(fx * 128, fy * 128, seed: 12, period: 128)
        let blades = Noise.value(fx * 256, fy * 64, seed: 13, period: 256)
        var l = 0.78 + 0.32 * clump + 0.12 * (fine - 0.5) + 0.1 * (blades - 0.5)
        l *= 1 + 0.035 * Float(sin(fy * 2 * .pi * 2))   // faint mowing bands
        let warm = 0.04 * (Noise.fbm(fx * 4, fy * 4, octaves: 2, seed: 14, period: 4) - 0.5)
        return [l * (1 + warm * 2), l, l * (0.92 - warm), 1]
    }

    /// Forest canopy seen from a distance: rounded crowns with dark gaps (multiplied by vertex colours).
    static let canopy: CGImage = image(512, 512) { x, y in
        let fx = Double(x) / 512, fy = Double(y) / 512
        let crowns = Noise.fbm(fx * 12, fy * 12, octaves: 3, seed: 61, period: 12)
        let leaf = Noise.value(fx * 96, fy * 96, seed: 62, period: 96)
        let t = min(max((crowns - 0.38) / 0.3, 0), 1)
        let l = 0.45 + 0.75 * t * t * (3 - 2 * t) + 0.12 * (leaf - 0.5)
        let hue = Noise.fbm(fx * 3, fy * 3, octaves: 2, seed: 63, period: 3) - 0.5
        return [l * (1 + hue * 0.3), l, l * (1 - hue * 0.2), 1]
    }

    /// Track asphalt: aggregate speckle, patched repairs, slight polish.
    static let asphalt: CGImage = image(512, 512) { x, y in
        let fx = Double(x) / 512, fy = Double(y) / 512
        let patch = Noise.fbm(fx * 3, fy * 3, octaves: 3, seed: 21, period: 3)
        let grain = Noise.value(fx * 256, fy * 256, seed: 22, period: 256)
        let stone = Noise.hash(x, y, 23) > 0.93 ? Float(0.08) : 0
        var g = 0.27 + 0.06 * (patch - 0.5) + 0.06 * (grain - 0.5) + stone
        if patch > 0.66 { g -= 0.035 }   // darker sealed repairs
        return [g * 0.98, g, g * 1.04, 1]
    }

    /// Chain-link catch fence (alpha cut-out).
    static let chainLink: CGImage = image(64, 64, alpha: true) { x, y in
        let a = abs(((x + y) % 32) - 16), b = abs(((x - y + 64) % 32) - 16)
        let wire: Float = (a >= 15 || b >= 15) ? 1 : 0
        return [0.62, 0.64, 0.66, wire]
    }

    /// A trackside advertising board (original text only).
    static func board(_ text: String, bg: NSColor, fg: NSColor) -> NSImage {
        let img = NSImage(size: NSSize(width: 512, height: 96))
        img.lockFocus()
        bg.setFill(); NSRect(x: 0, y: 0, width: 512, height: 96).fill()
        let font = NSFont(name: "Futura-CondensedExtraBold", size: 66) ?? .boldSystemFont(ofSize: 60)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
        let s = NSAttributedString(string: text, attributes: attrs)
        let sz = s.size()
        s.draw(at: NSPoint(x: (512 - sz.width) / 2, y: (96 - sz.height) / 2))
        img.unlockFocus()
        return img
    }

    /// Equirectangular sky: deep blue zenith to hazy horizon, with perspective cumulus on a cloud layer.
    static let sky: CGImage = {
        let w = 2048, h = 1024
        let zenith = SIMD3<Float>(0.22, 0.46, 0.80), mid = SIMD3<Float>(0.45, 0.66, 0.90)
        let horizon = SIMD3<Float>(0.80, 0.87, 0.93)
        return image(w, h) { x, y in
            let lon = Double(x) / Double(w) * 2 * .pi
            let e = (0.5 - Double(y) / Double(h)) * .pi   // elevation angle, +up
            if e <= 0.002 { return SIMD4(horizon * 0.97, 1) }
            let t = Float(min(e / 1.2, 1))
            var c = t < 0.25 ? simd_mix(horizon, mid, SIMD3(repeating: t / 0.25))
                             : simd_mix(mid, zenith, SIMD3(repeating: (t - 0.25) / 0.75))
            // Cloud layer: project the view ray onto a plane, so clouds shrink and flatten toward the horizon.
            let r = 1.0 / tan(max(e, 0.035))
            let px = cos(lon) * r * 1.6, pz = sin(lon) * r * 1.6
            let shape = Noise.fbm(px + 40, pz + 40, octaves: 5, seed: 31)
            let cover = Noise.fbm(px * 0.25, pz * 0.25, octaves: 2, seed: 32)
            var d = (shape - (0.56 - 0.12 * cover)) * 3.2
            d = max(0, min(1, d))
            if d > 0 {
                let shade = Noise.fbm(px * 2.2 + 3, pz * 2.2 + 7, octaves: 3, seed: 33)
                let base = SIMD3<Float>(0.74, 0.77, 0.82), top = SIMD3<Float>(1, 1, 1)
                let cloud = simd_mix(base, top, SIMD3(repeating: min(1, 0.35 + shade * 0.9)))
                let fade = Float(min(1, e / 0.06))   // melt into the haze at the horizon
                c = simd_mix(c, simd_mix(horizon, cloud, SIMD3(repeating: fade)), SIMD3(repeating: d * 0.95))
            }
            return SIMD4(c, 1)
        }
    }()
}
