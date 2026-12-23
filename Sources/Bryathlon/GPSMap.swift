import SwiftUI
import TrainerCore

/// The ride screen's map, like a bike computer's: zoomed in on the rider, with the way they're facing always up.
/// The road turns and slides under a fixed arrow; the road ahead is bright, the road behind is grey.
struct GPSMap: View {
    let course: Course
    /// Where the rider is drawn in the 3D world right now (course metres). Read every frame, so the map glides with it.
    let position: () -> Double
    /// Group rides: the pacer's place on the course and across the road. The guest star is never on the map.
    var pacer: () -> (m: Double, lateral: Double)? = { nil }
    var imperial = true

    /// Points per metre: the panel shows about 180 m of road ahead (roughly 20 s at 20 mph).
    private let scale = 0.75
    /// How much of the lap ahead counts as "coming up".
    private let aheadM = 600.0

    var body: some View {
        let layout = LayoutCache.layout(course)
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let m = position(), p = pacer()
            Canvas { ctx, size in draw(ctx, size, layout, m, p) }
        }
        .background(
            LinearGradient(colors: course.scenery == .parkland
                           ? [Color(red: 0.42, green: 0.6, blue: 0.32), Color(red: 0.24, green: 0.42, blue: 0.22)]
                           : [Color(red: 0.78, green: 0.62, blue: 0.42), Color(red: 0.62, green: 0.46, blue: 0.30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipped()   // a canvas can draw outside its frame
        .accessibilityLabel("Map of the road ahead")
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ layout: CourseLayout, _ m: Double, _ pacer: (m: Double, lateral: Double)?) {
        guard layout.count > 1 else { return }
        let me = layout.pose(at: m)
        let h = Self.heading(layout, at: m)
        // The rider sits low in the panel, so most of it shows what's coming.
        let anchor = CGPoint(x: size.width / 2, y: size.height * 0.74)
        // heading = atan2(dx, dz) with x east and z south, so forward is (sin h, cos h) and right is (-cos h, sin h).
        let fx = sin(h), fz = cos(h)
        func map(_ x: Double, _ z: Double) -> CGPoint {
            let dx = x - me.x, dz = z - me.z
            return CGPoint(x: anchor.x + (-dx * fz + dz * fx) * scale, y: anchor.y - (dx * fx + dz * fz) * scale)
        }

        // Every stretch of the lap near the rider, so neighbouring parts of the circuit show too.
        let reach = hypot(size.width, size.height) / scale + 4 * layout.spacing
        let n = layout.count
        func near(_ i: Int) -> Bool { hypot(layout.xs[i % n] - me.x, layout.zs[i % n] - me.z) < reach }
        var runs: [(start: Int, path: Path)] = []
        var open = false
        for i in 0...n {   // n = back at the start line, closing the loop
            guard near(i) else { open = false; continue }
            let p = map(layout.xs[i % n], layout.zs[i % n])
            if open { runs[runs.count - 1].path.addLine(to: p) } else {
                var path = Path(); path.move(to: p)
                runs.append((i, path)); open = true
            }
        }
        let panel = CGRect(origin: .zero, size: size).insetBy(dx: -20, dy: -20)
        var ahead = Path()
        ahead.move(to: map(me.x, me.z))
        for d in stride(from: layout.spacing, through: min(aheadM, course.lapLengthM / 2), by: layout.spacing) {
            let p = layout.pose(at: m + d)
            let q = map(p.x, p.z)
            ahead.addLine(to: q)
            if !panel.contains(q) { break }   // off the panel: don't light up a later stretch that happens to pass by
        }

        let round = StrokeStyle(lineWidth: 17, lineCap: .round, lineJoin: .round)
        for r in runs { ctx.stroke(r.path, with: .color(.black.opacity(0.4)), style: round) }
        for r in runs {
            ctx.stroke(r.path, with: .color(Color(red: 0.42, green: 0.45, blue: 0.5)),
                       style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
        }
        ctx.stroke(ahead, with: .color(Theme.blue), style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
        // Centre dashes, fixed to the road so they stream past as you ride.
        let dash = [7.0, 9.0]
        for r in runs {
            ctx.stroke(r.path, with: .color(.white.opacity(0.85)),
                       style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: dash.map { CGFloat($0) },
                                          dashPhase: CGFloat((Double(r.start) * layout.spacing * scale)
                                              .truncatingRemainder(dividingBy: dash[0] + dash[1]))))
        }

        // Start / finish: a white bar with a red core across the road.
        if near(0) {
            let a = layout.pose(at: 0, lateral: -14), b = layout.pose(at: 0, lateral: 14)
            let bar = Path { $0.move(to: map(a.x, a.z)); $0.addLine(to: map(b.x, b.z)) }
            ctx.stroke(bar, with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            ctx.stroke(bar, with: .color(.red), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }

        // Rider: always the same spot, always pointing up.
        var arrow = Path()
        arrow.move(to: CGPoint(x: anchor.x, y: anchor.y - 15)); arrow.addLine(to: CGPoint(x: anchor.x + 10, y: anchor.y + 11))
        arrow.addLine(to: CGPoint(x: anchor.x, y: anchor.y + 5)); arrow.addLine(to: CGPoint(x: anchor.x - 10, y: anchor.y + 11))
        arrow.closeSubpath()
        ctx.fill(Path(ellipseIn: CGRect(x: anchor.x - 20, y: anchor.y - 20, width: 40, height: 40)), with: .color(Theme.glow.opacity(0.35)))
        ctx.fill(arrow, with: .color(Color(red: 1, green: 0.42, blue: 0.2)))
        ctx.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineJoin: .round))

        if let pacer { drawPacer(ctx, size, layout, from: m, pacer, map) }

        // Compass: north is -z, so on the map it points (-fx, -fz) in (right, forward) terms.
        let c = CGPoint(x: 24, y: 24)
        let north = CGVector(dx: -fx, dy: fz)   // screen direction, y down
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 15, y: c.y - 15, width: 30, height: 30)), with: .color(.black.opacity(0.45)))
        let side = CGVector(dx: -north.dy, dy: north.dx)
        var needle = Path()
        needle.move(to: CGPoint(x: c.x + north.dx * 14, y: c.y + north.dy * 14))
        needle.addLine(to: CGPoint(x: c.x + north.dx * 7 + side.dx * 4, y: c.y + north.dy * 7 + side.dy * 4))
        needle.addLine(to: CGPoint(x: c.x + north.dx * 7 - side.dx * 4, y: c.y + north.dy * 7 - side.dy * 4))
        needle.closeSubpath()
        ctx.fill(needle, with: .color(.red))
        ctx.draw(Text("N").font(.system(size: 11, weight: .heavy)).foregroundColor(.white), at: c)
    }

    /// The pacer as a blue dot, or, once off the map, an arrow where the road towards them leaves it. Both carry the
    /// distance along the road. (Pointing straight at them would mislead: on a circuit, a rider ahead can be behind you
    /// as the crow flies.)
    private func drawPacer(_ ctx: GraphicsContext, _ size: CGSize, _ layout: CourseLayout, from m: Double,
                           _ pacer: (m: Double, lateral: Double), _ map: (Double, Double) -> CGPoint) {
        let blue = GroupPacePanel.pacerBlue
        let gap = pacer.m - m
        let tag = PacerTag(ctx, gap: gap, imperial: imperial, fontSize: 13)

        let p = layout.pose(at: pacer.m, lateral: pacer.lateral)
        let dot = map(p.x, p.z)
        if CGRect(origin: .zero, size: size).insetBy(dx: 7, dy: 7).contains(dot) {
            let r = CGRect(x: dot.x - 7, y: dot.y - 7, width: 14, height: 14)
            ctx.fill(Path(ellipseIn: r), with: .color(blue))
            ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 2)
            let side: CGFloat = dot.x > size.width * 0.6 ? -1 : 1
            tag.draw(CGPoint(x: dot.x + side * (tag.size.width / 2 + 27), y: max(dot.y, 52 + tag.size.height / 2)), in: size)   // clear of the grade and the compass
            return
        }

        // Follow the road towards the pacer until it leaves the map.
        let edge = CGRect(origin: .zero, size: size).insetBy(dx: 18, dy: 18)
        let way = gap > 0 ? 1.0 : -1.0
        var last = map(layout.pose(at: m).x, layout.pose(at: m).z), at = last
        for d in stride(from: 4.0, through: max(abs(gap), 4), by: 4) {
            let q = layout.pose(at: m + way * d)
            last = at; at = map(q.x, q.z)
            if !edge.contains(at) { break }
        }
        let len = max(hypot(at.x - last.x, at.y - last.y), 0.01)
        let u = CGVector(dx: (at.x - last.x) / len, dy: (at.y - last.y) / len)
        var tip = CGPoint(x: min(max(at.x, edge.minX), edge.maxX), y: min(max(at.y, edge.minY), edge.maxY))
        if tip.y < 50 { tip.x = min(max(tip.x, 58), size.width - 92) }   // clear of the compass and the grade
        PacerTag.arrow(ctx, at: tip, direction: u)
        // The words go on the inside of the arrow: below it at the top of the map, else beside it.
        if tip.y < 50 { tag.draw(CGPoint(x: tip.x, y: tip.y + 27), in: size) }
        else { tag.draw(CGPoint(x: tip.x + (tip.x < size.width / 2 ? 1 : -1) * (tag.size.width / 2 + 21), y: tip.y), in: size) }
    }

    /// Direction of travel averaged over the 20 m around the rider, so the map swings through corners instead of twitching.
    static func heading(_ layout: CourseLayout, at m: Double) -> Double {
        var x = 0.0, z = 0.0
        for d in stride(from: -10.0, through: 10, by: 5) {
            let h = layout.pose(at: m + d).heading
            x += sin(h); z += cos(h)
        }
        return atan2(x, z)
    }
}

/// Course layouts are slow to measure, so each is worked out once.
@MainActor
private enum LayoutCache {
    static var layouts: [String: CourseLayout] = [:]
    static func layout(_ c: Course) -> CourseLayout {
        if let l = layouts[c.id] { return l }
        let l = CourseLayout(course: c)   // same spacing as the 3D world, so the two agree
        layouts[c.id] = l
        return l
    }
}
