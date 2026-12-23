// Read RLP DGM1 tiles (1 km, 1 m float32 GeoTIFF) with ImageIO, average to 5 m, write one float32 grid (north row first).
import Foundation
import ImageIO
let args = CommandLine.arguments
let dir = args[1], out = args[2]
let e0 = 350, n0 = 5576, nE = 10, nN = 10, cellPx = 5
let per = 1000 / cellPx, W = nE * per, H = nN * per
var grid = [Float](repeating: .nan, count: W * H)
let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".tif") }
for f in files {
    let parts = f.split(separator: "_")
    let e = Int(parts[2])!, n = Int(parts[3])!
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: dir + "/" + f) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("fail", f); continue }
    let data = img.dataProvider!.data! as Data
    let bpr = img.bytesPerRow
    if f == files[0] { print(img.width, img.height, img.bitsPerPixel, img.bitmapInfo.rawValue, bpr) }
    data.withUnsafeBytes { raw in
        let col0 = (e - e0) * per, row0 = (n0 + nN - 1 - n) * per
        for r in 0..<per { for c in 0..<per {
            var s: Float = 0, k: Float = 0
            for y in 0..<cellPx { for x in 0..<cellPx {
                let v = raw.loadUnaligned(fromByteOffset: (r * cellPx + y) * bpr + (c * cellPx + x) * 4, as: Float.self)
                if v > -100 && v < 2000 { s += v; k += 1 }
            } }
            grid[(row0 + r) * W + col0 + c] = k > 0 ? s / k : .nan
        } }
    }
}
let valid = grid.filter { !$0.isNaN }
print("grid", W, H, "valid", valid.count, "min", valid.min()!, "max", valid.max()!)
try grid.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: URL(fileURLWithPath: out))
