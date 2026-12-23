import SwiftUI
import TrainerCore

/// Numbers and the course strip drawn over the 3D world.
struct WorldHUD: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var settings: UserSettings

    var body: some View {
        let course = settings.course
        let speed = settings.speedText(ride.speedMps)
        let dist = settings.distanceText(ride.distanceM)
        let toGo = settings.distanceText(course.lapLengthM - course.lapPosition(ride.courseM))
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    pill(ride.power3s.map(String.init) ?? "--", "W", big: true,
                         sub: ride.power3s.map { String(format: "%.1f W/kg", Double($0) / settings.weightKg) })
                    HStack(spacing: 6) {
                        pill(ride.heartRate.map(String.init) ?? "--", "bpm", icon: "heart.fill")
                        pill(ride.cadence.map(String.init) ?? "--", "rpm", icon: "arrow.triangle.2.circlepath")
                    }
                }
                Spacer()
                VStack(spacing: 4) {
                    gradeBadge
                    Menu {
                        ForEach(Course.all) { c in
                            Button("\(c.name): \(c.summary)") { settings.courseID = c.id }
                        }
                    } label: {
                        Text("\(course.name) · Lap \(course.lap(ride.courseM)) · \(toGo.0) \(toGo.1) to go")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.black.opacity(0.35), in: Capsule())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    pill(speed.0, speed.1, big: true)
                    HStack(spacing: 6) {
                        pill(dist.0, dist.1)
                        pill(WorkoutPanel.clock(Int(ride.elapsed)), "")
                    }
                }
            }
            Spacer()
            ElevationStrip(course: course, positionM: ride.courseM, imperial: settings.imperial)
                .frame(height: 54)
        }
        .padding(12)
        .foregroundStyle(.white)
    }

    private var gradeBadge: some View {
        let g = ride.grade * 100
        let color: Color = g > 2 ? .orange : g > 0.5 ? .yellow : g < -0.5 ? .green : Theme.accent
        return HStack(spacing: 4) {
            Image(systemName: g > 0.5 ? "arrow.up.right" : g < -0.5 ? "arrow.down.right" : "arrow.right")
            Text(String(format: "%+.1f%%", g))
        }
        .font(Theme.number(22))
        .foregroundStyle(color)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(.black.opacity(0.4), in: Capsule())
    }

    private func pill(_ value: String, _ unit: String, big: Bool = false, icon: String? = nil, sub: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.glow) }
                Text(value).font(Theme.number(big ? 40 : 20))
                Text(unit).font(.system(size: big ? 15 : 11, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            if let sub { Text(sub).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent) }
        }
        .padding(.horizontal, 10).padding(.vertical, big ? 4 : 3)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The lap's elevation profile with a dot where the rider is.
struct ElevationStrip: View {
    let course: Course
    let positionM: Double
    let imperial: Bool

    var body: some View {
        Canvas { ctx, size in
            let lo = course.minElevation - 2, hi = max(course.maxElevation + 2, lo + 10)
            let L = max(course.lapLengthM, 1)
            func pt(_ d: Double, _ e: Double) -> CGPoint {
                CGPoint(x: d / L * size.width, y: size.height - (e - lo) / (hi - lo) * size.height)
            }
            var fill = Path()
            fill.move(to: CGPoint(x: 0, y: size.height))
            for p in course.points { fill.addLine(to: pt(p.distanceM, p.elevationM)) }
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [Theme.accent.opacity(0.55), Theme.blue.opacity(0.25)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            var line = Path()
            for (i, p) in course.points.enumerated() {
                i == 0 ? line.move(to: pt(p.distanceM, p.elevationM)) : line.addLine(to: pt(p.distanceM, p.elevationM))
            }
            ctx.stroke(line, with: .color(Theme.accent), lineWidth: 1.5)
            let d = course.lapPosition(positionM)
            let r = pt(d, course.elevation(at: positionM))
            ctx.fill(Path(CGRect(x: r.x - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(.white.opacity(0.5)))
            ctx.fill(Path(ellipseIn: CGRect(x: r.x - 6, y: r.y - 6, width: 12, height: 12)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: r.x - 4, y: r.y - 4, width: 8, height: 8)), with: .color(Theme.blue))
            let rise = course.maxElevation - course.minElevation
            let label = imperial ? String(format: "↕ %.0f ft", rise * 3.281) : String(format: "↕ %.0f m", rise)
            ctx.draw(Text(label).font(.system(size: 10, weight: .bold)).foregroundColor(Theme.accent),
                     at: CGPoint(x: size.width - 4, y: 4), anchor: .topTrailing)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }
}
