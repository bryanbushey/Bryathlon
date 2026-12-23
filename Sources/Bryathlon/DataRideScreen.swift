import SwiftUI
import TrainerCore

/// Data-only workout screen: no 3D world, just the goal power, your power and the workout's structure.
///   top:     workout name, time done and time left
///   middle:  GOAL and YOU side by side as the two biggest things on screen, with an on-target gauge under them,
///            time left in the block, cadence / heart rate / average, and the list of blocks on the right
///   bottom:  the whole workout as a labelled chart with a cursor, then PAUSE / STOP and the intensity control
struct DataRideScreen: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var trainer: TrainerConnection
    @ObservedObject var settings: UserSettings
    let workout: Workout
    let stop: () -> Void

    private var position: Workout.Position? {
        // Before setting off, show the first block; after the end, none.
        player.state == .finished ? nil : (player.position ?? workout.position(at: 0))
    }
    private var goal: Int? {
        player.state == .finished ? (trainer.ergEnabled ? trainer.targetW : nil) : player.targetWatts
    }
    private var goalFraction: Double { goal.map { Double($0) / Double(max(settings.ftp, 1)) } ?? 0.5 }
    private var goalColor: Color { goal == nil ? Color(white: 0.45) : Theme.zoneColor(goalFraction) }

    var body: some View {
        VStack(spacing: 16) {
            header
            HStack(spacing: 16) {
                VStack(spacing: 16) {
                    HStack(spacing: 16) { goalPanel; youPanel }
                    TargetGauge(goal: goal, actual: ride.power3s, color: goalColor).frame(height: 40)
                    HStack(spacing: 12) {
                        stat("BLOCK LEFT", position.map { WorkoutPanel.clock(Int($0.segmentRemaining.rounded(.up))) } ?? "--:--")
                        stat("CADENCE", ride.cadence.map(String.init) ?? "--", "rpm", note: cadenceGoal)
                        stat("HEART RATE", ride.heartRate.map(String.init) ?? "--", "bpm")
                        stat("AVG POWER", ride.avgPower.map(String.init) ?? "--", "W")
                    }
                    .frame(height: 112)
                }
                blockList.frame(width: 300)
            }
            WorkoutChart(workout: workout, elapsed: player.elapsed, ftp: settings.ftp, bias: player.biasPercent)
                .frame(height: 210)
                .padding(12)
                .background(panel)
            footer
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.035, green: 0.06, blue: 0.10).ignoresSafeArea())
        .overlay { RideStatusBadge(ride: ride, hasWorkout: true, backing: 0.92) }
        .foregroundStyle(.white)
    }

    private var panel: some View { RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.07)) }

    // MARK: Top

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(workout.name).font(Theme.title(32)).lineLimit(1).minimumScaleFactor(0.6)
            Spacer()
            time("DONE", Int(player.state == .finished ? Double(workout.totalDuration) : player.elapsed))
            time("LEFT", player.state == .finished ? 0 : workout.totalDuration - Int(player.elapsed))
        }
    }

    private func time(_ label: String, _ seconds: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(label).font(Theme.label).foregroundStyle(Theme.subtext)
            Text(WorkoutPanel.clock(seconds)).font(Theme.number(32)).monospacedDigit()
        }
    }

    // MARK: Goal and live power

    private var goalPanel: some View {
        let ink = goal == nil ? Color.white : Zones.textColor(goalFraction)
        return bigNumber("GOAL", goal.map(String.init) ?? "FREE", unit: goal == nil ? "" : "W", detail: goalDetail)
            .foregroundStyle(ink)
            .background(goalColor, in: RoundedRectangle(cornerRadius: 14))
    }

    private var goalDetail: String {
        guard let p = position else { return "Workout done, riding on at Z2" }
        if case .ramp(_, let end) = workout.segments[p.index].kind {
            return "ramping to \(Workout.watts(fraction: end, ftp: settings.ftp, biasPercent: player.biasPercent)) W"
        }
        guard goal != nil else { return "free ride, no target" }
        let z = Zones.zone(goalFraction)
        return "\(Int((goalFraction * 100).rounded()))% FTP · Z\(z) \(Zones.names[z - 1])"
    }

    private var youPanel: some View {
        bigNumber("YOU", ride.power3s.map(String.init) ?? "--", unit: "W",
                  detail: String(format: "%.1f W/kg · 3 s average", Double(ride.power3s ?? 0) / max(settings.weightKg, 1)))
            .background(panel)
    }

    private func bigNumber(_ label: String, _ value: String, unit: String, detail: String) -> some View {
        VStack(spacing: 0) {
            Text(label).font(.system(size: 18, weight: .heavy).width(.expanded)).opacity(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(Theme.number(170)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.3)
                Text(unit).font(Theme.number(44)).opacity(0.8)
            }
            .frame(maxHeight: .infinity)
            Text(detail).font(.system(size: 18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7).opacity(0.9)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Small numbers

    private var cadenceGoal: String? {
        position.flatMap { workout.segments[$0.index].cadence }.map { "goal \($0)" }
    }

    private func stat(_ label: String, _ value: String, _ unit: String = "", note: String? = nil) -> some View {
        VStack(spacing: 2) {
            Text(note.map { "\(label) · \($0)" } ?? label).font(Theme.label).foregroundStyle(Theme.subtext).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(Theme.number(48)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                Text(unit).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.subtext)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(panel)
    }

    // MARK: Blocks

    /// The current block and what follows, with the last finished one above for context.
    private var blockList: some View {
        let n = workout.segments.count
        let cur = position?.index ?? n
        return GeometryReader { g in
            let rows = max(Int((g.size.height - 66) / 44), 3)
            let start = max(0, min(cur - 1, n - rows))
            VStack(spacing: 6) {
                HStack {
                    Text("BLOCKS").font(Theme.label).foregroundStyle(Theme.subtext)
                    Spacer()
                    Text(cur < n ? "\(cur + 1) of \(n)" : "all \(n) done").font(.system(size: 14, weight: .bold)).monospacedDigit()
                }
                .frame(height: 24)
                ForEach(start..<min(n, start + rows), id: \.self) { i in blockRow(workout.segments[i], done: i < cur, now: i == cur) }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .background(panel)
    }

    private func blockRow(_ s: WorkoutSegment, done: Bool, now: Bool) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.zoneColor(HUD.peak(s))).frame(width: 6)
            Text(HUD.duration(s.duration)).font(.system(size: 17, weight: .bold))
            Spacer(minLength: 4)
            Text(power(s)).font(Theme.number(19)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, 6).padding(.horizontal, 9)
        .frame(height: 38)
        .background(Color.white.opacity(now ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(now ? 0.9 : 0), lineWidth: 2))
        .opacity(done ? 0.4 : 1)
    }

    private func power(_ s: WorkoutSegment) -> String {
        func w(_ f: Double) -> Int { Workout.watts(fraction: f, ftp: settings.ftp, biasPercent: player.biasPercent) }
        switch s.kind {
        case .steady(let p): return "\(w(p)) W"
        case .ramp(let a, let b): return "\(w(a)) to \(w(b)) W"
        case .freeRide: return "Free ride"
        }
    }

    // MARK: Bottom

    private var footer: some View {
        HStack(spacing: 10) {
            RideControls(ride: ride, player: player, stop: stop)
            Spacer()
            if let m = player.message { Text(m).font(.callout.weight(.semibold)).lineLimit(2) }
            Spacer()
            Text(player.state == .finished ? "TARGET" : "INTENSITY").font(Theme.label).foregroundStyle(Theme.subtext)
            nudge("minus", up: false)
            Text(player.state == .finished ? "\(trainer.targetW) W" : "\(100 + player.biasPercent)%").font(Theme.number(24)).monospacedDigit().frame(minWidth: 70)
            nudge("plus", up: true)
        }
        .frame(height: 42)
    }

    private func nudge(_ icon: String, up: Bool) -> some View {
        Button { player.nudge(up: up) } label: { Image(systemName: icon).font(.title3.bold()).frame(width: 28, height: 22) }
            .buttonStyle(AccentButtonStyle(prominent: false))
            .help("Workout intensity (also the Click and +/- keys)")
    }
}

/// How far you are from the goal: the marker sits in the middle when you're on it, ±50% of the goal at the ends.
private struct TargetGauge: View {
    let goal: Int?
    let actual: Int?
    let color: Color

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, mid = w / 2
            let diff = goal.flatMap { t in actual.map { Double($0 - t) } }
            let x = mid + CGFloat(max(-1, min(1, (diff ?? 0) / (Double(max(goal ?? 1, 1)) * 0.5)))) * (mid - 10)
            ZStack(alignment: .topLeading) {
                Capsule().fill(.white.opacity(0.12)).frame(height: 14)
                // Within 5% of the goal.
                Capsule().fill(color.opacity(goal == nil ? 0 : 0.75)).frame(width: mid * 0.2, height: 14).offset(x: mid * 0.9)
                if diff != nil {
                    Capsule().fill(.white).frame(width: 7, height: 22).offset(x: x - 3.5, y: -4)
                        .animation(.easeOut(duration: 0.6), value: x)
                }
                Text(caption(diff)).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.subtext)
                    .frame(width: w).offset(y: 21)
            }
        }
    }

    private func caption(_ diff: Double?) -> String {
        guard let diff, let goal else { return " " }
        if abs(diff) <= Double(goal) * 0.05 { return "on target" }
        return diff > 0 ? "\(Int(diff)) W over" : "\(Int(-diff)) W under"
    }
}

/// The whole workout as zone-coloured blocks, with watt lines, an FTP line, minutes along the bottom and a cursor.
struct WorkoutChart: View {
    let workout: Workout
    let elapsed: Double
    let ftp: Int
    let bias: Int

    var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 46, bottom: CGFloat = 20, top: CGFloat = 8
            let rect = CGRect(x: left, y: top, width: size.width - left - 6, height: size.height - bottom - top)
            let peak = max(ProfilePainter.peak(workout.segments) * 1.05, 1.2)
            let total = Double(max(workout.totalDuration, 1))
            func x(_ t: Double) -> CGFloat { rect.minX + CGFloat(min(t / total, 1)) * rect.width }
            func label(_ s: String, _ p: CGPoint, _ anchor: UnitPoint) {
                ctx.draw(Text(s).font(.system(size: 12, weight: .bold)).foregroundColor(.white.opacity(0.7)), at: p, anchor: anchor)
            }
            // The +/- intensity scales every block, so scale the watt axis instead of redrawing the shapes.
            let scale = Double(ftp) * (1 + Double(bias) / 100)
            func y(watts w: Double) -> CGFloat { rect.maxY - CGFloat(w / scale / peak) * rect.height }

            for w in stride(from: 0, through: Int(peak * scale), by: 100) {
                let yy = y(watts: Double(w))
                ctx.fill(Path(CGRect(x: rect.minX, y: yy, width: rect.width, height: 1)), with: .color(.white.opacity(0.14)))
                label("\(w)", CGPoint(x: rect.minX - 7, y: yy), .trailing)
            }
            ProfilePainter.draw(workout.segments, in: rect, peak: peak, ctx: ctx)
            let done = x(elapsed)
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: done - rect.minX, height: rect.height)),
                     with: .color(Color(red: 0.035, green: 0.06, blue: 0.10).opacity(0.6)))
            let fy = y(watts: Double(ftp))
            ctx.stroke(Path { $0.move(to: CGPoint(x: rect.minX, y: fy)); $0.addLine(to: CGPoint(x: rect.maxX, y: fy)) },
                       with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
            label("FTP \(ftp)", CGPoint(x: rect.maxX - 2, y: fy - 3), .bottomTrailing)

            let step = [1, 2, 5, 10, 15, 30, 60].first { total / 60 / Double($0) <= 12 } ?? 60
            for m in stride(from: 0, through: Int(total / 60), by: step) {
                label(m == 0 ? "0 min" : "\(m)", CGPoint(x: x(Double(m) * 60), y: size.height), m == 0 ? .bottomLeading : Double(m) * 60 > total * 0.98 ? .bottomTrailing : .bottom)
            }
            ctx.fill(Path(CGRect(x: done - 1.5, y: 0, width: 3, height: rect.maxY)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: done - 6, y: 0, width: 12, height: 12)), with: .color(.white))
        }
        .accessibilityLabel("Workout structure")
    }
}
