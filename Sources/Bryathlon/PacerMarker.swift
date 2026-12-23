import SwiftUI
import TrainerCore

/// Marks the pacer over the ride view while they are within 300 ft: a pointer above their head with the distance, or, when
/// they're out of view, an arrow at the edge of the screen (at the bottom when they're behind you).
struct PacerMarker: View {
    @ObservedObject var group: GroupRide
    let world: WorldController
    let imperial: Bool

    /// 300 ft. The map takes over beyond this.
    static let rangeM = 91.44

    var body: some View {
        if group.active {
            TimelineView(.animation) { _ in
                let gap = (group.pacer?.m ?? .infinity) - world.displayM
                let p = abs(gap) <= Self.rangeM ? group.pacer : nil
                Canvas { ctx, size in
                    guard let p, let at = world.project(m: p.m, lateral: p.lateral, up: 2.0, in: size) else { return }
                    Self.draw(ctx, size, at, gap: gap, imperial: imperial)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ at: (point: CGPoint, inFront: Bool), gap: Double, imperial: Bool) {
        let tag = PacerTag(ctx, gap: gap, imperial: imperial, fontSize: 16)
        if !at.inFront {
            let tip = CGPoint(x: size.width / 2, y: size.height - 150)   // just above the power graph
            PacerTag.arrow(ctx, at: tip, direction: CGVector(dx: 0, dy: 1), scale: 1.4)
            tag.draw(CGPoint(x: tip.x, y: tip.y - 34), in: size)
        } else if at.point.x < 20 || at.point.x > size.width - 20 {
            let side: CGFloat = at.point.x < 20 ? -1 : 1
            let tip = CGPoint(x: side < 0 ? 34 : size.width - 34, y: min(max(at.point.y, size.height * 0.4), size.height * 0.6))
            PacerTag.arrow(ctx, at: tip, direction: CGVector(dx: side, dy: 0), scale: 1.4)
            tag.draw(CGPoint(x: tip.x - side * (tag.size.width / 2 + 26), y: tip.y), in: size)
        } else {
            let tip = CGPoint(x: at.point.x, y: max(at.point.y, 60))
            var pointer = Path()
            pointer.move(to: tip); pointer.addLine(to: CGPoint(x: tip.x - 9, y: tip.y - 13)); pointer.addLine(to: CGPoint(x: tip.x + 9, y: tip.y - 13))
            pointer.closeSubpath()
            ctx.fill(pointer, with: .color(GroupPacePanel.pacerBlue))
            ctx.stroke(pointer, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            tag.draw(CGPoint(x: tip.x, y: tip.y - 17 - tag.size.height / 2), in: size)
        }
    }
}

/// "Pacer 120 ft" in a dark pill with a blue rim, and the blue arrow that goes with it. Shared by the map and the ride view.
@MainActor
struct PacerTag {
    let ctx: GraphicsContext
    let label: GraphicsContext.ResolvedText
    /// The pill's size.
    let size: CGSize

    init(_ ctx: GraphicsContext, gap: Double, imperial: Bool, fontSize: CGFloat) {
        self.ctx = ctx
        label = ctx.resolve(Text("Pacer  \(GapText.text(metres: gap, imperial: imperial))")
            .font(.system(size: fontSize, weight: .heavy)).foregroundColor(.white))
        let t = label.measure(in: CGSize(width: 400, height: 100))
        size = CGSize(width: t.width + 14, height: t.height + 6)
    }

    /// Draws the pill at `centre`, nudged to stay inside `area`.
    func draw(_ centre: CGPoint, in area: CGSize) {
        let w = size.width, h = size.height
        let c = CGPoint(x: min(max(centre.x, w / 2 + 6), area.width - w / 2 - 6), y: min(max(centre.y, h / 2 + 6), area.height - h / 2 - 6))
        let box = Path(roundedRect: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), cornerRadius: h / 2)
        ctx.fill(box, with: .color(.black.opacity(0.65)))
        ctx.stroke(box, with: .color(GroupPacePanel.pacerBlue), lineWidth: 1.5)
        ctx.draw(label, at: c)
    }

    /// `direction` is a unit vector on screen (y down).
    static func arrow(_ ctx: GraphicsContext, at tip: CGPoint, direction u: CGVector, scale: CGFloat = 1) {
        func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + (u.dx * along - u.dy * across) * scale, y: tip.y + (u.dy * along + u.dx * across) * scale)
        }
        var a = Path()
        a.move(to: point(13, 0)); a.addLine(to: point(-9, 11)); a.addLine(to: point(-4, 0)); a.addLine(to: point(-9, -11))
        a.closeSubpath()
        ctx.fill(a, with: .color(GroupPacePanel.pacerBlue))
        ctx.stroke(a, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }
}
