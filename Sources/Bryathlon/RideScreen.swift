import SwiftUI
import TrainerCore

/// Full-window ride view: the 3D world with a game-style HUD around it.
///   top left:     workout card (name, progress, finish-in, W/kg) and the block ladder, then bias +/- and count
///   top centre:   number banner (speed, distance, elevation, time) over the big power cluster:
///                 "ride at" target panel, block progress bar, huge live watts, HR / cadence / avg
///   group rides:  the group's pace and its buttons under the card, a draft bar under the watts
///   top right:    GPS-style map (zoomed in, facing the way you ride), elevation profile, course name and length
///   bottom:       thin scrolling power trace and the workout profile strip; PAUSE and STOP in the lower-left corner
struct RideScreen: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var trainer: TrainerConnection
    @ObservedObject var settings: UserSettings
    let world: WorldController
    var group: GroupRide?
    let stop: () -> Void

    private let sideWidth: CGFloat = 330

    var body: some View {
        ZStack {
            WorldView(controller: world).ignoresSafeArea()
            if let group { PacerMarker(group: group, world: world, imperial: settings.imperial).ignoresSafeArea() }
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 3) {
                        WorkoutLadder(ride: ride, player: player, trainer: trainer, settings: settings)
                        if let group { GroupPacePanel(group: group, trainer: trainer) }
                    }
                    .frame(width: sideWidth)
                    Spacer(minLength: 0)
                    VStack(spacing: 8) {
                        NumberBanner(ride: ride, settings: settings)
                        PowerCluster(ride: ride, player: player, trainer: trainer, settings: settings)
                        if let group { DraftBar(group: group) }
                    }
                    .frame(maxWidth: 640)
                    Spacer(minLength: 0)
                    MiniMap(ride: ride, settings: settings, position: { [world] in world.displayM }, pacer: { [weak group] in
                        guard let group, group.active, let p = group.pacer else { return nil }
                        return (p.m, p.lateral)
                    }).frame(width: sideWidth)
                }
                Spacer(minLength: 0)
                RideStatusBadge(ride: ride, hasWorkout: player.workout != nil)
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 10) {
                    RideControls(ride: ride, player: player, stop: stop)
                    Spacer()
                    if let m = player.message, player.isActive || player.state == .finished {
                        Text(m).font(.callout.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.black.opacity(0.5), in: Capsule())
                    }
                    Spacer()
                }
                VStack(spacing: 0) {
                    PowerTrace(ride: ride, ftp: settings.ftp).frame(height: 54)
                    if let w = player.workout {
                        RideProfileStrip(workout: w, elapsed: player.elapsed, ftp: settings.ftp).frame(height: 30)
                    }
                }
                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(14)
        }
        .foregroundStyle(.white)
    }
}

/// "Start pedalling" / "paused" over the ride screens.
struct RideStatusBadge: View {
    @ObservedObject var ride: RideRecorder
    let hasWorkout: Bool
    var backing = 0.5   // opacity of the badge's background

    @ViewBuilder var body: some View {
        if ride.state == .waiting { waitingBadge }
        if ride.isPaused { pausedBadge }
    }

    private var waitingBadge: some View {
        VStack(spacing: 4) {
            Text("START PEDALLING").font(Theme.title(40))
            Text("The clock\(hasWorkout ? " and workout" : "") start when you set off.")
                .font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(.black.opacity(backing), in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: Theme.glow.opacity(0.6), radius: 12)
    }

    private var pausedBadge: some View {
        VStack(spacing: 4) {
            Text(ride.manuallyPaused ? "PAUSED" : "AUTO-PAUSED").font(Theme.title(40))
            Text(ride.manuallyPaused ? "Press RESUME (or Space) to carry on." : "Start pedalling to carry on.")
                .font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(.black.opacity(backing), in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: Theme.glow.opacity(0.6), radius: 12)
    }
}

/// PAUSE and STOP, shared by the 3D and data-only ride screens.
struct RideControls: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var player: WorkoutPlayer
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if ride.isRecording { pauseButton }
            stopButton
        }
    }

    /// PAUSE / RESUME: stops the ride clock, recording and the workout together.
    private var pauseButton: some View {
        Button(action: togglePause) {
            HStack(spacing: 8) {
                Image(systemName: ride.manuallyPaused ? "play.fill" : "pause.fill")
                Text(ride.manuallyPaused ? "RESUME" : "PAUSE")
            }
            .font(Theme.title(20))
            .padding(.horizontal, 18).padding(.vertical, 8)
            .foregroundStyle(ride.manuallyPaused ? Theme.blue : .white)
            .background(ride.manuallyPaused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.black.opacity(0.5)), in: Capsule())
            .overlay(Capsule().stroke(Theme.accent.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .help(ride.manuallyPaused ? "Resume the ride (Space)" : "Pause the ride (Space)")
    }

    private func togglePause() {
        ride.togglePause()
        if player.isActive, player.manuallyPaused != ride.manuallyPaused { player.togglePause() }
    }

    private var stopButton: some View {
        Button(action: stop) {
            HStack(spacing: 8) {
                Image(systemName: "stop.fill")
                Text(ride.state == .waiting ? "EXIT" : "STOP")
            }
            .font(Theme.title(20))
            .padding(.horizontal, 18).padding(.vertical, 8)
            .foregroundStyle(Theme.accent)
            .background(Color.red.opacity(0.55), in: Capsule())
            .overlay(Capsule().stroke(Theme.accent.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Stop the ride (asks first)")
    }
}

// MARK: - Zones

enum Zones {
    static let names = ["Recovery", "Endurance", "Tempo", "Threshold", "VO2 Max", "Anaerobic"]

    /// 1...6, same bands as the builder's colours.
    static func zone(_ fraction: Double) -> Int {
        switch fraction {
        case ..<0.60: return 1
        case ..<0.76: return 2
        case ..<0.90: return 3
        case ..<1.05: return 4
        case ..<1.19: return 5
        default: return 6
        }
    }

    /// Readable text on top of a zone colour (yellow and grey need dark text).
    static func textColor(_ fraction: Double) -> Color {
        let z = zone(fraction)
        return z == 1 || z == 4 ? Color.black.opacity(0.85) : .white
    }
}

/// Small text helpers shared by the HUD pieces.
enum HUD {
    /// "4min", "20sec", "1:30".
    static func duration(_ s: Int) -> String {
        if s < 60 { return "\(s)sec" }
        return s % 60 == 0 ? "\(s / 60)min" : WorkoutPanel.clock(s)
    }

    static func peak(_ s: WorkoutSegment) -> Double {
        switch s.kind {
        case .steady(let p): return p
        case .ramp(let a, let b): return max(a, b)
        case .freeRide: return 0.5
        }
    }

    /// "3min @ 88w", "40sec ramp 150→220w", "5min free ride".
    static func label(_ s: WorkoutSegment, ftp: Int, bias: Int = 0) -> String {
        let d = duration(s.duration)
        switch s.kind {
        case .steady(let p): return "\(d) @ \(Workout.watts(fraction: p, ftp: ftp, biasPercent: bias))w"
        case .ramp(let a, let b):
            return "\(d) \(Workout.watts(fraction: a, ftp: ftp, biasPercent: bias))→\(Workout.watts(fraction: b, ftp: ftp, biasPercent: bias))w"
        case .freeRide: return "\(d) free ride"
        }
    }

    static let panel = Color(red: 0.06, green: 0.10, blue: 0.17).opacity(0.78)
}

// MARK: - Top left: workout card and block ladder

struct WorkoutLadder: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var trainer: TrainerConnection
    @ObservedObject var settings: UserSettings

    private let maxRows = 13

    var body: some View {
        VStack(spacing: 3) {
            header
            if let w = player.workout {
                ladder(w)
                footer(w)
            } else {
                freeRideFooter
            }
        }
    }

    // Card tinted by the zone you are riding in right now, with W/kg always shown.
    private var header: some View {
        let watts = ride.power3s ?? 0
        let f = Double(watts) / Double(max(settings.ftp, 1))
        let ink = Zones.textColor(f)
        let w = player.workout
        let total = Double(max(w?.totalDuration ?? 1, 1))
        let progress = min(player.elapsed / total, 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(w?.name ?? (player.gearText == nil ? "Free ride" : "Group ride")).font(Theme.title(22)).lineLimit(1)
                Spacer()
                Text(String(format: "%.2f", Double(watts) / settings.weightKg)).font(Theme.number(22)).monospacedDigit()
                Text("W/kg").font(.system(size: 10, weight: .heavy))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.25))
                    Capsule().fill(ink).frame(width: max(g.size.width * progress, w == nil ? 0 : 6))
                }
            }
            .frame(height: 7)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Z\(Zones.zone(f)) \(Zones.names[Zones.zone(f) - 1])").font(.system(size: 12, weight: .heavy))
                Spacer()
                if let w {
                    Text("Finish in").font(.system(size: 13, weight: .heavy))
                    Text(WorkoutPanel.clock(max(w.totalDuration - Int(player.elapsed), 0)))
                        .font(Theme.number(26)).monospacedDigit()
                } else {
                    Text("Lap \(settings.course.lap(ride.courseM))").font(Theme.number(20))
                }
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Theme.zoneColor(f).opacity(0.9), in: RoundedRectangle(cornerRadius: 10))
        .animation(.easeInOut(duration: 0.6), value: Zones.zone(f))
    }

    private func currentIndex(_ w: Workout) -> Int {
        player.position?.index ?? (player.state == .finished ? w.segments.count : -1)
    }

    /// Finished blocks above (checked), the current one large, then the next few.
    private func ladder(_ w: Workout) -> some View {
        let cur = currentIndex(w)
        let n = w.segments.count
        let start = max(0, min(cur - (maxRows - 4), n - maxRows))
        let end = min(n, start + maxRows)
        return VStack(spacing: 3) {
            ForEach(start..<end, id: \.self) { i in
                if i == cur { currentRow(w.segments[i]) } else { row(w.segments[i], done: i < cur) }
            }
        }
        .animation(.easeInOut(duration: 0.35), value: cur)
    }

    private func row(_ s: WorkoutSegment, done: Bool) -> some View {
        let f = HUD.peak(s)
        return HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.seal.fill" : "circle")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(done ? Theme.accent : .white.opacity(0.55))
            Spacer(minLength: 0)
            Text(HUD.label(s, ftp: settings.ftp)).font(.system(size: 14, weight: .heavy)).monospacedDigit()
                .foregroundStyle(done ? .white.opacity(0.65) : .white)
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            LinearGradient(colors: [.black.opacity(0.55), Theme.zoneColor(f).opacity(done ? 0.45 : 0.75)],
                           startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: 5))
    }

    private func currentRow(_ s: WorkoutSegment) -> some View {
        let f = HUD.peak(s)
        return HStack(spacing: 6) {
            Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
            Spacer(minLength: 0)
            Text(HUD.label(s, ftp: settings.ftp, bias: player.biasPercent)).font(Theme.number(24)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Image(systemName: "chevron.left").font(.system(size: 18, weight: .black))
        }
        .foregroundStyle(Zones.textColor(f))
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background(Theme.zoneColor(f), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.9), lineWidth: 2))
        .shadow(color: Theme.zoneColor(f).opacity(0.7), radius: 8)
        .padding(.vertical, 2)
    }

    private func footer(_ w: Workout) -> some View {
        let done = min(max(currentIndex(w), 0), w.segments.count)
        return HStack(spacing: 8) {
            biasControl(text: "\(100 + player.biasPercent)%")
            Spacer()
            Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent)
            Text("\(done)/\(w.segments.count)").font(Theme.number(18)).monospacedDigit()
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(HUD.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private var freeRideFooter: some View {
        HStack(spacing: 8) {
            biasControl(text: player.gearText.map { "Gear \($0)" } ?? (trainer.ergEnabled ? "\(trainer.targetW) W"
                        : trainer.simEnabled ? "Hills \(Int(settings.hillFeel * 100))%" : "ERG off"))
            Spacer(minLength: 0)
            Text(String(format: "%+.1f%%", ride.grade * 100)).font(Theme.number(18)).monospacedDigit().lineLimit(1).fixedSize()
            Text("grade").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(HUD.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private func nudgeLabel(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 15, weight: .black)).frame(width: 30, height: 26)
            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
    }

    private func biasControl(text: String) -> some View {
        HStack(spacing: 8) {
            Button { player.nudge(up: false) } label: { nudgeLabel("minus") }
            Text(text).font(Theme.number(18)).monospacedDigit().lineLimit(1).frame(minWidth: 54).fixedSize()
            Button { player.nudge(up: true) } label: { nudgeLabel("plus") }
        }
        .buttonStyle(.plain)
        .help(player.gearText == nil ? "Workout intensity (also the Click and +/- keys)" : "Shift gears (also the Click and +/- keys)")
    }
}

// MARK: - Top centre: number banner

struct NumberBanner: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var settings: UserSettings

    var body: some View {
        let speed = settings.speedText(ride.speedMps)
        let dist = settings.distanceText(ride.distanceM)
        let elev = settings.imperial ? String(format: "%.0f", ride.elevationM * 3.28084) : String(format: "%.0f", ride.elevationM)
        let lap = settings.course.lapLengthM > 0 ? settings.course.lapPosition(ride.courseM) / settings.course.lapLengthM : 0
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                item(String(format: "%.0f", ride.speedMps * (settings.imperial ? 2.23694 : 3.6)), speed.1, "speedometer",
                     Color(red: 0.55, green: 0.85, blue: 1.0))
                item(String(format: "%.1f", Double(dist.0) ?? 0), dist.1, "point.topleft.down.to.point.bottomright.curvepath",
                     Color(red: 0.55, green: 0.95, blue: 0.55))
                item(elev, settings.imperial ? "ft" : "m", "mountain.2.fill", Color(red: 1.0, green: 0.72, blue: 0.40))
                item(WorkoutPanel.clock(Int(ride.elapsed)), "time", "stopwatch", Color(red: 1.0, green: 0.92, blue: 0.45))
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            // Lap progress line
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.15))
                    Rectangle().fill(Theme.glow).frame(width: g.size.width * lap)
                }
            }
            .frame(height: 4)
        }
        .background(HUD.panel, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func item(_ value: String, _ unit: String, _ icon: String, _ color: Color) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Text(value).font(Theme.number(40)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6)
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(unit.uppercased()).font(.system(size: 11, weight: .heavy))
            }
            .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Top centre: power cluster

struct PowerCluster: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var trainer: TrainerConnection
    @ObservedObject var settings: UserSettings

    var body: some View {
        let target = player.targetWatts ?? (trainer.ergEnabled && player.gearText == nil ? trainer.targetW : nil)
        let f = target.map { Double($0) / Double(max(settings.ftp, 1)) } ?? 0.5
        // A group ride has no target and no blocks, so the box holds only your own numbers. (The gear is by the +/− buttons.)
        let group = player.gearText != nil && player.workout == nil
        HStack(spacing: 0) {
            if !group { targetPanel(target, f) }
            VStack(spacing: 4) {
                if !group { blockBar(f) }
                HStack(alignment: .center, spacing: 10) {
                    HStack(alignment: .lastTextBaseline, spacing: 2) {
                        Text(ride.power3s.map(String.init) ?? "--").font(Theme.number(92)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text("W").font(Theme.number(30))
                    }
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        stat(ride.heartRate.map(String.init) ?? "--", "heart.fill", Color(red: 1, green: 0.45, blue: 0.5))
                        stat(ride.cadence.map(String.init) ?? "--", "arrow.triangle.2.circlepath", Theme.glow)
                        stat(ride.avgPower.map(String.init) ?? "--", "a.circle.fill", Theme.accent)
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, group ? 0 : 6)
        }
        .frame(height: group ? 116 : 150)
        .frame(maxWidth: group ? 400 : .infinity)
        .background(HUD.panel, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// "ride at / 113W / for 11 min", in the colour of the target zone.
    private func targetPanel(_ target: Int?, _ f: Double) -> some View {
        let seg = player.position.flatMap { p in player.workout.map { $0.segments[p.index] } }
        let top: String
        let bottom: String
        if let seg {
            top = "ride at"
            if case .ramp(_, let end) = seg.kind {
                bottom = "ramping to \(Workout.watts(fraction: end, ftp: settings.ftp, biasPercent: player.biasPercent))"
            } else {
                bottom = "for \(HUD.duration(seg.duration).replacingOccurrences(of: "min", with: " min").replacingOccurrences(of: "sec", with: " sec"))"
            }
        } else if trainer.ergEnabled {
            top = "ERG"
            bottom = player.state == .finished ? "Z2 cool-down" : "free ride"
        } else {
            top = "free ride"
            bottom = "Z\(Zones.zone(Double(ride.power3s ?? 0) / Double(max(settings.ftp, 1))))"
        }
        return VStack(spacing: 0) {
            Text(top).font(Theme.title(22))
            HStack(alignment: .lastTextBaseline, spacing: 1) {
                Text(target.map(String.init) ?? "--").font(Theme.number(46)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("W").font(Theme.number(22))
            }
            Text(bottom).font(Theme.title(20)).lineLimit(1).minimumScaleFactor(0.7)
            Text("Z\(Zones.zone(f)) \(Zones.names[Zones.zone(f) - 1])")
                .font(.system(size: 10, weight: .heavy)).opacity(0.85)
                .padding(.top, 2)
        }
        .foregroundStyle(Zones.textColor(f))
        .frame(width: 170)
        .frame(maxHeight: .infinity)
        .background(Theme.zoneColor(f))
    }

    /// How far into the current block, with the time left at the right.
    private func blockBar(_ f: Double) -> some View {
        let pos = player.position
        let seg = pos.flatMap { p in player.workout.map { $0.segments[p.index] } }
        let done = seg.map { s in min(max((pos?.intoSegment ?? 0) / Double(max(s.duration, 1)), 0), 1) } ?? 0
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.4))
                Rectangle().fill(Theme.zoneColor(f).opacity(0.85)).frame(width: g.size.width * done)
                HStack {
                    Text(seg == nil ? "" : "block").font(.system(size: 10, weight: .heavy)).opacity(0.7)
                    Spacer()
                    Text(pos.map { WorkoutPanel.clock(Int($0.segmentRemaining.rounded(.up))) } ?? "--:--")
                        .font(Theme.number(22)).monospacedDigit()
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(height: 30)
    }

    private func stat(_ v: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Text(v).font(Theme.number(28)).monospacedDigit()
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundStyle(color).frame(width: 20)
        }
    }
}

// MARK: - Top right: mini map with rider, elevation and course name

struct MiniMap: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var settings: UserSettings
    /// Where the 3D world draws the rider (course metres).
    let position: () -> Double
    var pacer: () -> (m: Double, lateral: Double)? = { nil }

    var body: some View {
        let c = settings.course
        let total = settings.distanceText(c.lapLengthM)
        return VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                GPSMap(course: c, position: position, pacer: pacer, imperial: settings.imperial)
                Text(String(format: "%+.0f%%", ride.grade * 100))
                    .font(Theme.number(22)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
            .frame(height: 190)
            MapElevation(course: c, positionM: ride.courseM, imperial: settings.imperial)
                .frame(height: 58)
                .padding(.horizontal, 8).padding(.top, 6)
            HStack {
                Text(c.name).font(Theme.title(20)).lineLimit(1)
                Spacer()
                Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.glow)
                Text("\(String(format: "%.1f", Double(total.0) ?? 0))").font(Theme.number(20)).monospacedDigit()
                Text(total.1.uppercased()).font(.system(size: 11, weight: .heavy))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
        }
        .background(HUD.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Bottom: the whole workout as blocks, with a cursor

struct RideProfileStrip: View {
    let workout: Workout
    let elapsed: Double
    let ftp: Int

    var body: some View {
        Canvas { ctx, size in
            let total = Double(max(workout.totalDuration, 1))
            let top = max(workout.segments.map(HUD.peak).max() ?? 1, 1.2)
            var t = 0.0
            for s in workout.segments {
                let x0 = t / total * size.width
                let x1 = (t + Double(s.duration)) / total * size.width
                let color = Theme.zoneColor(HUD.peak(s)).opacity(t + Double(s.duration) <= elapsed ? 0.45 : 0.95)
                var p = Path()
                switch s.kind {
                case .ramp(let a, let b):
                    p.move(to: CGPoint(x: x0, y: size.height))
                    p.addLine(to: CGPoint(x: x0, y: size.height * (1 - a / top)))
                    p.addLine(to: CGPoint(x: x1, y: size.height * (1 - b / top)))
                    p.addLine(to: CGPoint(x: x1, y: size.height))
                    p.closeSubpath()
                default:
                    let h = size.height * HUD.peak(s) / top
                    p.addRect(CGRect(x: x0, y: size.height - h, width: max(x1 - x0 - 0.5, 0.5), height: h))
                }
                ctx.fill(p, with: .color(color))
                t += Double(s.duration)
            }
            let cx = min(elapsed / total, 1) * size.width
            ctx.fill(Path(CGRect(x: cx - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: cx - 4, y: -1, width: 8, height: 8)), with: .color(.white))
        }
        .padding(.horizontal, 6).padding(.bottom, 4)
    }
}

// MARK: - Elevation of the whole map, with distance ticks and a cursor

struct MapElevation: View {
    let course: Course
    let positionM: Double
    let imperial: Bool

    var body: some View {
        Canvas { ctx, size in
            let axisH: CGFloat = 14
            let h = size.height - axisH
            let lo = course.minElevation - 2, hi = max(course.maxElevation + 2, lo + 10)
            let L = max(course.lapLengthM, 1)
            func pt(_ d: Double, _ e: Double) -> CGPoint { CGPoint(x: d / L * size.width, y: h - (e - lo) / (hi - lo) * h) }
            var fill = Path()
            fill.move(to: CGPoint(x: 0, y: h))
            for p in course.points { fill.addLine(to: pt(p.distanceM, p.elevationM)) }
            fill.addLine(to: CGPoint(x: size.width, y: h))
            fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.72, blue: 0.4).opacity(0.8),
                                                                   Color(red: 0.72, green: 0.45, blue: 0.3).opacity(0.35)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            // distance ticks every mile (or 2 km)
            let unit = imperial ? 1609.344 : 2000
            var d = 0.0
            while d <= L + 1 {
                let x = d / L * size.width
                ctx.fill(Path(CGRect(x: x - 0.5, y: h, width: 1, height: 4)), with: .color(Theme.accent))
                let n = Int((d / unit).rounded()) * (imperial ? 1 : 2)
                if n % (imperial ? 2 : 4) == 0 {
                    ctx.draw(Text("\(n)").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.accent),
                             at: CGPoint(x: min(max(x, 6), size.width - 6), y: h + 9))
                }
                d += unit
            }
            // cursor
            let c = pt(course.lapPosition(positionM), course.elevation(at: positionM))
            ctx.fill(Path(CGRect(x: c.x - 1, y: 0, width: 2, height: h)), with: .color(.white.opacity(0.8)))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(Theme.blue))
        }
    }
}

// MARK: - Bottom: power trace scrolling right → left, coloured by zone

struct PowerTrace: View {
    @ObservedObject var ride: RideRecorder
    let ftp: Int
    private let seconds = 150

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let data = ride.powerTrace
                let w = size.width / CGFloat(seconds)
                let top = max(Double(ftp) * 1.6, Double(data.max() ?? 0) * 1.05, 1)
                // Slide smoothly between the once-a-second samples.
                let frac = CGFloat(tl.date.timeIntervalSince(ride.traceUpdatedAt).truncatingRemainder(dividingBy: 1))
                let shift = ride.isRecording ? min(frac, 1) * w : 0
                for (i, p) in data.suffix(seconds + 1).reversed().enumerated() {
                    let x = size.width - CGFloat(i + 1) * w - shift
                    guard x > -w else { break }
                    let bh = CGFloat(Double(p) / top) * size.height
                    ctx.fill(Path(CGRect(x: x, y: size.height - bh, width: w + 0.6, height: bh)),
                             with: .color(Theme.zoneColor(Double(p) / Double(max(ftp, 1))).opacity(0.9)))
                }
                // FTP line
                let fy = size.height - CGFloat(Double(ftp) / top) * size.height
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: fy)); $0.addLine(to: CGPoint(x: size.width, y: fy)) },
                           with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ctx.draw(Text("FTP \(ftp)").font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.7)),
                         at: CGPoint(x: 4, y: fy - 2), anchor: .bottomLeading)
            }
        }
        .padding(.horizontal, 6).padding(.top, 6)
    }
}
