import AppKit
import SceneKit
import SwiftUI
import TrainerCore

/// Everything behind the main window, made while the loading screen is up.
@MainActor
final class Engine {
    let ui = AppUI()
    let settings: UserSettings
    let trainer = TrainerConnection()
    let hr = HeartRateMonitor()
    let click = ClickConnection()
    let powerMeter = PowerMeterConnection()
    let player: WorkoutPlayer
    let ride: RideRecorder
    let draft = WorkoutDraft()
    let strava = StravaAccount()
    let group: GroupRide
    let groupWorld = GroupRideWorld()
    let sounds = BikeSounds()
    private(set) var world: WorldController!   // set by `addWorld`, before the main window opens

    init(settings: UserSettings) {
        self.settings = settings
        player = WorkoutPlayer(trainer: trainer, settings: settings)
        ride = RideRecorder(trainer: trainer, hr: hr, powerMeter: powerMeter, settings: settings)
        group = GroupRide(settings: settings, trainer: trainer)
        AppDelegate.ride = ride
    }

    /// Builds the 3D world around a finished rider and connects the parts to each other.
    func addWorld(rider: RiderModel) {
        let world = WorldController(rider: rider)
        self.world = world
        KeyboardControls.install(trainer: trainer, player: player, ride: ride, settings: settings)
        world.setCourse(settings.course)
        world.feed = { [ride] in (ride.liveCourseM, ride.speedMps, Double(ride.cadence ?? 0)) }
        // The workout begins when the rider sets off, not when START is pressed.
        ride.onSetOff = { [player] in if player.workout != nil { player.start() } }
        ride.defaultTitle = { [player] in player.workout.map { "Bryathlon: \($0.name)" } ?? RideNames.standard }
        ride.onEndingPause = { [ride, player] in
            if player.isActive, player.manuallyPaused != ride.manuallyPaused { player.togglePause() }
        }
        // Free ERG: one press = one step. During a workout: ±1% bias.
        click.onPress = { [player] button in player.nudge(up: button == .plus) }
        // Group ride: pacer + bunch in the world, drafting into the bike physics, +/- shift gears.
        group.attach(ride: ride, player: player)
        world.addOverlay(groupWorld.root)
        ride.draftFactor = { [group] in group.active ? group.draftFactor : 1 }
        ride.gearsActive = { [group] in group.active }
        player.gearShift = { [group] up in group.shift(harder: up) }
        groupWorld.pacerTagBeyondM = PacerMarker.rangeM
        world.onFrame = { [group, groupWorld, ride, sounds, weak world, settings] layout, m, dt in
            group.update(dt: dt, userM: m, course: settings.course)
            groupWorld.update(group.active ? group.riders : [], layout: layout, userM: m, userLateral: group.userLateral, dt: dt)
            world?.riderLateral = group.active ? group.userLateral : -1.4
            sounds.update(ride: ride, group: group, userM: m, level: settings.soundLevel)
        }
    }
}

/// Loads the app in steps and tells the loading screen how far along it is.
@MainActor
final class Launch: ObservableObject {
    /// Where the bar is heading (0...1) and how long that should take.
    struct Bar: Equatable {
        var to = 0.0
        var seconds = 0.0
    }

    @Published private(set) var isLoading = false
    @Published private(set) var step = ""
    @Published private(set) var bar = Bar()
    @Published private(set) var splash = Splash.next()
    private(set) var engine: Engine?

    func newSplash() { splash = Splash.next() }

    /// Builds everything the main window needs. Returns at once if that's already done.
    func load() async {
        guard engine == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        // The trainer, strap and Click start connecting now, while the rest loads.
        let e = Engine(settings: UserSettings())
        let kit = e.settings.kitID, bike = e.settings.bikeID, course = e.settings.course

        // The step lengths come from the last launch on this Mac, so the bar moves at a true pace.
        let riderKey = ModelCache.exists ? "rider" : "rider-first"   // the first launch of a new build sculpts it afresh
        let courseKey = "course-\(course.id)", graphicsKey = "graphics-\(course.id)"
        var times = UserDefaults.standard.dictionary(forKey: "launchTimes") as? [String: Double] ?? [:]
        let expected = [times[riderKey] ?? (riderKey == "rider" ? 1.2 : 4.2), times[courseKey] ?? 1.2, times[graphicsKey] ?? 0.8]
        let total = expected.reduce(0, +)
        var done = 0.0

        func run(_ index: Int, _ key: String, _ text: String, _ work: () async -> Void) async {
            step = text
            // Stop just short of the step's end: only finishing it gets the bar there.
            bar = Bar(to: (done + expected[index] * 0.94) / total, seconds: expected[index])
            try? await Task.sleep(for: .milliseconds(50))   // let the window draw this before the work starts
            let start = CACurrentMediaTime()
            await work()
            times[key] = max(CACurrentMediaTime() - start, 0.05)
            done += expected[index]
        }

        var rider: RiderModel!
        await run(0, riderKey, "Getting the rider dressed") {
            rider = await Self.buildRider(kit: kit, bike: bike)
        }
        await run(1, courseKey, "Building \(course.name)") {
            e.addWorld(rider: rider)
        }
        await run(2, graphicsKey, "Warming up the graphics") {
            await e.world.prepare()
        }
        UserDefaults.standard.set(times, forKey: "launchTimes")
        engine = e
        step = "Ready to ride"
        bar = Bar(to: 1, seconds: 0.2)
        try? await Task.sleep(for: .milliseconds(280))
    }

    /// The slowest step, off the main thread so the window stays responsive.
    private static func buildRider(kit: String, bike: String) async -> RiderModel {
        struct Box: @unchecked Sendable { let rider: RiderModel }   // handed over once, never shared
        let box: Box = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = RiderModel(kit: RiderKit.named(kit), bike: BikeStyle.named(bike))
                SCNTransaction.flush()   // this thread has no run loop to commit the new nodes
                done.resume(returning: Box(rider: r))
            }
        }
        return box.rider
    }
}

/// The yellow line on the launcher: a different one each time.
enum Splash {
    static let lines = [
        "Legs not included!", "Now with 100% more hills!", "It never rains indoors!", "Shut up, legs!",
        "Watts up!", "Zone 2, allegedly!", "Drafting is not cheating!", "One more lap!",
        "Also try going outside!", "The fan is your friend!", "Sweat-resistant pixels!", "No potholes!",
        "Beware of the Karussell!", "Chain lube sold separately!", "Your FTP called!", "100% headwind free!",
        "Coffee first!", "Powered by snacks!", "The trees are lidar accurate!", "Built from scratch!",
        "Saddle up!", "No red lights!", "Cadence is just a number!", "Attack on the climb!",
        "Hydrate!", "Even the pacer gets tired!", "Aero is everything!", "Socks: exactly the right height!",
        "20.8 km of regret!", "Technically a bike ride!",
        "Touch grass", "This isn't the pool...", "Don't try to catch Pogi", "I bet you can't catch Pogi",
        "Enjoy your Z2 vacation", "No days off!", "I hope you don't have to pee",
    ]

    /// A random line, never the same as last time.
    static func next() -> String {
        let last = UserDefaults.standard.string(forKey: "lastSplash")
        let pick = lines.filter { $0 != last }.randomElement()!
        UserDefaults.standard.set(pick, forKey: "lastSplash")
        return pick
    }
}

/// The small first window: the name, a splash line and Start Riding, which turns into the loading bar.
struct LauncherView: View {
    @ObservedObject var launch: Launch
    let start: () -> Void

    static let size = CGSize(width: 640, height: 372)   // plus the title bar

    var body: some View {
        ZStack {
            HomeBackdrop().ignoresSafeArea()     // under the title bar too
            Wordmark(size: 76)
                .foregroundStyle(LinearGradient(colors: [.white, Theme.accent, Theme.glow], startPoint: .top, endPoint: .bottom))
                .shadow(color: Theme.glow.opacity(0.9), radius: 10)
                .shadow(color: .black.opacity(0.35), radius: 1, x: 3, y: 3)
                .overlay(alignment: .bottomTrailing) { splash }
                .offset(y: -62)
            Group {
                if launch.isLoading { loading } else { startButton }
            }
            .frame(height: 90)
            .offset(y: 88)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(Theme.text)
    }

    /// Tilted yellow text on the corner of the name, gently pulsing.
    private var splash: some View {
        TimelineView(.animation(paused: launch.isLoading)) { t in
            let beat = launch.isLoading ? 0 : abs(sin(t.date.timeIntervalSinceReferenceDate * .pi * 1.1))
            Text(launch.splash)
                .font(.system(size: 19 * min(1, 22 / CGFloat(launch.splash.count)), weight: .heavy, design: .rounded))
                .foregroundStyle(Color(red: 1, green: 0.92, blue: 0.2))
                .shadow(color: .black.opacity(0.7), radius: 0, x: 1.5, y: 1.5)
                .fixedSize()
                .scaleEffect(1 + 0.05 * beat)
        }
        .frame(width: 0, height: 0)      // centred on this point, whatever its length
        .rotationEffect(.degrees(-14))
        .offset(x: -66, y: 8)
    }

    private var startButton: some View {
        Button(action: start) {
            HStack(spacing: 12) {
                Image(systemName: "play.fill").font(.system(size: 22, weight: .bold))
                Text("Start Riding")
            }
            .font(Theme.title(32))
            .frame(width: 300, height: 64)
            .foregroundStyle(Theme.blue)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(LinearGradient(colors: [.white, Theme.accent, Theme.glow], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.accent, lineWidth: 2))
            .shadow(color: Theme.glow.opacity(0.7), radius: 12)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }

    private var loading: some View {
        VStack(spacing: 12) {
            LoadingBar(bar: launch.bar).frame(width: 440, height: 44)
            Text(launch.step).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.accent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading. \(launch.step)")
    }
}

/// Progress bar with a little cyclist riding its front edge. Drawn with Core Animation, which keeps moving even while
/// the main thread is busy building the map (a SwiftUI animation would freeze).
private struct LoadingBar: NSViewRepresentable {
    let bar: Launch.Bar
    func makeNSView(context: Context) -> BarView { BarView() }
    func updateNSView(_ view: BarView, context: Context) { view.go(to: bar) }

    final class BarView: NSView {
        private let track = CALayer(), fill = CAGradientLayer(), cyclist = CALayer()
        private let barHeight: CGFloat = 14
        private var bar = Launch.Bar()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            track.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
            track.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
            track.borderWidth = 1
            track.cornerRadius = barHeight / 2
            fill.colors = [NSColor(Theme.glow).cgColor, NSColor.white.cgColor]
            fill.startPoint = CGPoint(x: 0, y: 0.5); fill.endPoint = CGPoint(x: 1, y: 0.5)
            fill.cornerRadius = barHeight / 2
            fill.anchorPoint = CGPoint(x: 0, y: 0)
            cyclist.contentsGravity = .resizeAspect
            cyclist.anchorPoint = CGPoint(x: 0.5, y: 0)
            let look = NSImage.SymbolConfiguration(pointSize: 48, weight: .bold).applying(.init(paletteColors: [.white]))
            cyclist.contents = NSImage(systemSymbolName: "figure.outdoor.cycle", accessibilityDescription: nil)?
                .withSymbolConfiguration(look)
            for l in [track, fill, cyclist] { layer!.addSublayer(l) }
        }
        required init?(coder: NSCoder) { fatalError() }

        private func width(_ p: Double) -> CGFloat { barHeight + (bounds.width - barHeight) * p }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            track.frame = CGRect(x: 0, y: 0, width: bounds.width, height: barHeight)
            fill.position = .zero
            fill.bounds = CGRect(x: 0, y: 0, width: width(bar.to), height: barHeight)
            cyclist.bounds = CGRect(x: 0, y: 0, width: 32, height: 26)
            cyclist.position = CGPoint(x: width(bar.to) - barHeight / 2, y: barHeight + 2)
            CATransaction.commit()
        }

        func go(to new: Launch.Bar) {
            guard new != bar else { return }
            // Carry on from wherever the bar is drawn right now.
            let old = bar
            bar = new
            if bounds.width == 0 { layoutSubtreeIfNeeded() }
            let fromWidth = fill.presentation()?.bounds.width ?? width(old.to)
            let fromX = cyclist.presentation()?.position.x ?? width(old.to) - barHeight / 2
            CATransaction.begin(); CATransaction.setDisableActions(true)
            fill.bounds.size.width = width(new.to)
            cyclist.position.x = width(new.to) - barHeight / 2
            for (layer, path, from) in [(fill as CALayer, "bounds.size.width", fromWidth), (cyclist, "position.x", fromX)] {
                let a = CABasicAnimation(keyPath: path)
                a.fromValue = from
                a.duration = new.seconds
                a.timingFunction = CAMediaTimingFunction(name: .linear)
                layer.add(a, forKey: path)
            }
            CATransaction.commit()
        }
    }
}
