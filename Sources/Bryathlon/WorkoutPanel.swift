import SwiftUI
import TrainerCore

/// Workout picker (before START) and progress (during a workout).
struct WorkoutPanel: View {
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var settings: UserSettings
    let onCreate: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if player.isActive { activeHeader } else { pickerRow }
            if let w = player.workout {
                WorkoutProfile(segments: w.segments, elapsed: player.elapsed, showMarker: player.isActive)
                    .frame(height: 74)
            }
            if let m = player.message {
                Text(m).font(.callout).foregroundStyle(Theme.subtext)
            }
        }
        .card()
    }

    private var pickerRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "list.bullet.rectangle.portrait").foregroundStyle(Theme.accent)
            Menu {
                Button("Free ride (no workout)") { player.select(nil) }
                Divider()
                ForEach(player.library) { f in
                    Button("\(f.workout.name)  (\(Self.clock(f.workout.totalDuration)))") { player.select(f) }
                }
                Divider()
                Button("Open .zwo file…") { player.openFile() }
                Button("Reload workouts") { player.reloadLibrary() }
            } label: {
                Text(player.workout.map { $0.name } ?? "Free ride (no workout)")
                    .font(.headline)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            if let w = player.workout {
                Text("\(Self.clock(w.totalDuration)) · \(Self.stressPoints(w)) stress pts")
                    .foregroundStyle(Theme.subtext)
            }
            Spacer()
            if player.workout != nil {
                Button("Edit", action: onEdit).buttonStyle(AccentButtonStyle(prominent: false))
            }
            Button(action: onCreate) {
                Label("Create workout", systemImage: "plus.square.on.square")
            }
            .buttonStyle(AccentButtonStyle())
        }
    }

    private var activeHeader: some View {
        let w = player.workout!
        let pos = player.position
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(w.name).font(.title3.bold()).foregroundStyle(Theme.text)
                Spacer()
                Text("\(Self.clock(Int(player.elapsed))) / \(Self.clock(w.totalDuration))")
                    .monospacedDigit().foregroundStyle(Theme.subtext)
                Button(player.manuallyPaused ? "Resume" : "Pause") { player.togglePause() }
                    .buttonStyle(AccentButtonStyle(prominent: false))
                Button("Skip") { player.skipSegment() }.buttonStyle(AccentButtonStyle(prominent: false))
                Button("End workout") { player.end(holdZ2: true) }.buttonStyle(AccentButtonStyle(prominent: false))
            }
            if let pos {
                HStack(spacing: 16) {
                    Text("Step \(pos.index + 1)/\(w.segments.count)").foregroundStyle(Theme.subtext)
                    if let f = pos.ftpFraction, let watts = player.targetWatts {
                        Text("\(Int((f * 100).rounded()))% FTP → \(watts) W").bold().foregroundStyle(Theme.accent)
                    } else {
                        Text("Free ride (ERG off)").bold().foregroundStyle(Theme.accent)
                    }
                    Text("\(Self.clock(Int(pos.segmentRemaining.rounded(.up)))) left").monospacedDigit()
                    if let c = w.segments[pos.index].cadence { Text("Cadence \(c)") }
                    Spacer()
                    Text("Bias \(player.biasPercent >= 0 ? "+" : "")\(player.biasPercent)%")
                        .foregroundStyle(player.biasPercent == 0 ? Theme.subtext : Theme.glow)
                }
                if pos.index + 1 < w.segments.count {
                    Text("Next: " + Self.describe(w.segments[pos.index + 1], ftp: settings.ftp, bias: player.biasPercent))
                        .font(.callout).foregroundStyle(Theme.subtext)
                }
            }
            if player.manuallyPaused {
                Text("Paused").foregroundStyle(.orange)
            } else if player.waitingForPedalling {
                Text("Timer held: start pedalling").foregroundStyle(.orange)
            }
        }
    }

    static func describe(_ s: WorkoutSegment, ftp: Int, bias: Int) -> String {
        let len = clock(s.duration)
        switch s.kind {
        case .steady(let p):
            return "\(Int((p * 100).rounded()))% (\(Workout.watts(fraction: p, ftp: ftp, biasPercent: bias)) W) for \(len)"
        case .ramp(let a, let b):
            return "ramp \(Int((a * 100).rounded()))→\(Int((b * 100).rounded()))% for \(len)"
        case .freeRide:
            return "free ride for \(len)"
        }
    }

    /// Zwift's "stress points" are TSS: hours × IF² × 100 (free ride counted as 50%).
    static func stressPoints(_ w: Workout) -> Int { stressPoints(w.segments) }

    static func stressPoints(_ segments: [WorkoutSegment]) -> Int {
        var sum = 0.0
        for s in segments {
            let n = max(s.duration, 1)
            for i in stride(from: 0, to: n, by: 10) {
                let p = s.power(at: Double(i) + 5) ?? 0.5
                sum += p * p * Double(min(10, n - i))
            }
        }
        return Int((sum / 3600 * 100).rounded())
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(seconds, 0)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Draws workout segments as zone-coloured bars and ramps.
enum ProfilePainter {
    static func peak(_ segments: [WorkoutSegment]) -> Double {
        max(1.3, segments.map(maxPower).max() ?? 1)
    }

    static func maxPower(_ s: WorkoutSegment) -> Double {
        switch s.kind {
        case .steady(let p): return p
        case .ramp(let a, let b): return max(a, b)
        case .freeRide: return 0
        }
    }

    static func draw(_ segments: [WorkoutSegment], in rect: CGRect, peak: Double, ctx: GraphicsContext) {
        let total = Double(max(segments.reduce(0) { $0 + $1.duration }, 1))
        func x(_ t: Double) -> CGFloat { rect.minX + CGFloat(t / total) * rect.width }
        func y(_ p: Double) -> CGFloat { rect.maxY - CGFloat(min(p, peak) / peak) * rect.height }
        var t = 0.0
        for s in segments {
            let x0 = x(t), x1 = max(x(t + Double(s.duration)) - 0.5, x(t) + 0.5)
            var path = Path()
            switch s.kind {
            case .steady(let p):
                path.addRoundedRect(in: CGRect(x: x0, y: y(p), width: x1 - x0, height: rect.maxY - y(p)),
                                    cornerSize: CGSize(width: 2, height: 2))
                ctx.fill(path, with: .color(Theme.zoneColor(p)))
            case .ramp(let a, let b):
                path.move(to: CGPoint(x: x0, y: rect.maxY))
                path.addLine(to: CGPoint(x: x0, y: y(a)))
                path.addLine(to: CGPoint(x: x1, y: y(b)))
                path.addLine(to: CGPoint(x: x1, y: rect.maxY))
                path.closeSubpath()
                let g = Gradient(colors: [Theme.zoneColor(a), Theme.zoneColor(b)])
                ctx.fill(path, with: .linearGradient(g, startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)))
            case .freeRide:
                path.addRect(CGRect(x: x0, y: rect.maxY - rect.height * 0.35, width: x1 - x0, height: rect.height * 0.35))
                ctx.fill(path, with: .color(.white.opacity(0.3)))
            }
            t += Double(s.duration)
        }
    }
}

struct WorkoutProfile: View {
    let segments: [WorkoutSegment]
    let elapsed: Double
    let showMarker: Bool

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ProfilePainter.draw(segments, in: rect, peak: ProfilePainter.peak(segments), ctx: ctx)
            if showMarker {
                let total = Double(max(segments.reduce(0) { $0 + $1.duration }, 1))
                let mx = CGFloat(min(elapsed, total) / total) * size.width
                ctx.fill(Path(CGRect(x: 0, y: 0, width: mx, height: size.height)), with: .color(.black.opacity(0.25)))
                ctx.fill(Path(CGRect(x: mx - 1.5, y: 0, width: 3, height: size.height)), with: .color(Theme.accent))
            }
        }
    }
}
