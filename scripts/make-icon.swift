// Draws the Bryathlon app icon (original design) to assets/AppIcon-1024.png.
// Run: swift scripts/make-icon.swift
import AppKit

let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r/255, green: g/255, blue: b/255, alpha: a) }
let space = CGColorSpaceCreateDeviceRGB()

// macOS icon grid: 824 px rounded square centred, radius ~185.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(rgb(40, 98, 145)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
// background gradient: brand blue -> deep blue
let bg = CGGradient(colorsSpace: space, colors: [rgb(92, 170, 222), rgb(67, 144, 199), rgb(30, 78, 122)] as CFArray, locations: [0, 0.45, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// soft glow behind the letter
let glow = CGGradient(colorsSpace: space, colors: [rgb(150, 215, 255, 0.55), rgb(150, 215, 255, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 520), startRadius: 0, endCenter: CGPoint(x: 512, y: 520), endRadius: 420, options: [])

// chainring: thick ring with teeth
let c = CGPoint(x: 512, y: 512)
let teeth = 36
let ringOuter: CGFloat = 330, ringInner: CGFloat = 282, toothH: CGFloat = 22
let ring = CGMutablePath()
for i in 0..<teeth {
    let a0 = CGFloat(i) / CGFloat(teeth) * 2 * .pi
    let a1 = a0 + 2 * .pi / CGFloat(teeth) * 0.45
    let a2 = a0 + 2 * .pi / CGFloat(teeth) * 0.55
    let a3 = a0 + 2 * .pi / CGFloat(teeth)
    func p(_ a: CGFloat, _ r: CGFloat) -> CGPoint { CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r) }
    if i == 0 { ring.move(to: p(a0, ringOuter)) }
    ring.addLine(to: p(a0 + 0.02, ringOuter + toothH))
    ring.addLine(to: p(a1, ringOuter + toothH))
    ring.addLine(to: p(a2, ringOuter))
    ring.addLine(to: p(a3, ringOuter))
}
ring.closeSubpath()
ring.addEllipse(in: CGRect(x: c.x - ringInner, y: c.y - ringInner, width: ringInner * 2, height: ringInner * 2))
ctx.addPath(ring)
ctx.setFillColor(rgb(222, 242, 255, 0.28))
ctx.fillPath(using: .evenOdd)

// speed streaks on the left
ctx.setLineCap(.round)
for (i, y) in [600, 520, 440].enumerated() {
    ctx.setStrokeColor(rgb(222, 242, 255, 0.85 - CGFloat(i) * 0.2))
    ctx.setLineWidth(26)
    ctx.move(to: CGPoint(x: 150 + CGFloat(i) * 40, y: CGFloat(y)))
    ctx.addLine(to: CGPoint(x: 300 + CGFloat(i) * 10, y: CGFloat(y)))
    ctx.strokePath()
}
ctx.restoreGState()

// The B: Futura Condensed ExtraBold, leaned forward, white -> ice-blue gradient, dark offset shadow.
let font = NSFont(name: "Futura-CondensedExtraBold", size: 640) ?? NSFont.boldSystemFont(ofSize: 600)
let line = CTLineCreateWithAttributedString(NSAttributedString(string: "B", attributes: [.font: font]))
let bounds = CTLineGetImageBounds(line, ctx)
let glyphs = CGMutablePath()
for run in (CTLineGetGlyphRuns(line) as! [CTRun]) {
    let n = CTRunGetGlyphCount(run)
    var gs = [CGGlyph](repeating: 0, count: n); var ps = [CGPoint](repeating: .zero, count: n)
    CTRunGetGlyphs(run, CFRange(), &gs); CTRunGetPositions(run, CFRange(), &ps)
    for k in 0..<n { if let gp = CTFontCreatePathForGlyph(font as CTFont, gs[k], nil) { glyphs.addPath(gp, transform: CGAffineTransform(translationX: ps[k].x, y: ps[k].y)) } }
}
var t = CGAffineTransform(translationX: 512 - bounds.midX + 20, y: 512 - bounds.midY)
t = t.concatenating(CGAffineTransform(translationX: -512, y: -512))
    .concatenating(CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)) // forward lean
    .concatenating(CGAffineTransform(translationX: 512, y: 512))
let letter = glyphs.copy(using: &t)!

ctx.saveGState()
ctx.translateBy(x: 14, y: -14)
ctx.addPath(letter); ctx.setFillColor(rgb(10, 40, 70, 0.55)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 40, color: rgb(150, 215, 255, 0.9))
ctx.addPath(letter); ctx.setFillColor(rgb(255, 255, 255)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(letter); ctx.clip()
let lg = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255), rgb(222, 242, 255), rgb(150, 215, 255)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(lg, start: CGPoint(x: 512, y: 860), end: CGPoint(x: 512, y: 180), options: [])
ctx.restoreGState()

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "assets/AppIcon-1024.png")
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("wrote \(out.path)")
