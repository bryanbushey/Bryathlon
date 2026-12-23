import AppKit
import Combine
import Foundation
import TrainerCore

/// Group ride: a bright blue pacer holding a set W/kg, 19 riders in a bunch around it (see Peloton), drafting that
/// lowers your air drag when you sit in, and 21 virtual gears shifted with the Click (the Zwift Cog has no real gears).
///
/// Resistance follows the gear you're in: it matches what the road needs at the speed your gear
/// and cadence drive the bike (see Gearing.targetPower). You start in the gear that holds the pacer's speed at 85 rpm.
/// Spin faster or shift harder and it gets heavier; ease off and it gets lighter, like a real bike. This is not ERG:
/// the trainer runs in slope simulation, so the gear sets how heavy the pedals are and you set the watts.
///
/// It runs inside the 3D world's frame loop (60 Hz) so the riders move smoothly, and starts/ends on its own when a
/// ride starts/ends with group mode on.
@MainActor
final class GroupRide: ObservableObject {
    static let riderCount = 20 // pacer + 19, and then the guest star (always last)

    typealias Rider = GroupRider

    // Setup (saved)
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "groupRide") } }
    @Published var pacerWkg: Double { didSet { UserDefaults.standard.set(pacerWkg, forKey: "pacerWkg") } }

    // Live (published at ~4 Hz for the HUD)
    @Published private(set) var active = false
    @Published private(set) var gearing = Gearing(index: 10)
    @Published private(set) var draftPercent = 0          // drag saved, 0–50
    @Published private(set) var pacerGapM = 0.0            // pacer ahead of you (+) or behind (−)
    @Published private(set) var inGroup = 0                // riders within 15 m of you (the guest star is left out: no clues)

    /// Smoothed share of solo drag you feel; the ride recorder reads it every tick.
    private(set) var draftFactor = 1.0
    /// Your line on the road (the game steers: on a wheel, or in your place in the bunch), for the 3D world.
    private(set) var userLateral = Peloton.line
    private(set) var riders: [Rider] = []
    var pacer: Rider? { riders.first }

    private let settings: UserSettings
    private let trainer: TrainerConnection
    private weak var ride: RideRecorder?
    private weak var player: WorkoutPlayer?
    private var pacerBike: VirtualBike
    private var star = StarRider()
    private var peloton = Peloton(you: -9, star: -44, seed: 1)
    private var userBike: VirtualBike
    private var feltGrade = 0.0   // the road's grade × hill feel, eased: a trainer can't jump to a climb at once
    private var gearSim = GearSimulation()
    private let file = DebugLog("gears")
    private var lastLog = 0.0
    private var clock = 0.0
    private var lastPublish = 0.0, lastSend = 0.0, lastResend = 0.0
    private var rng = SeededRNG(seed: 0x6E0_0B1E)
    private var cancel: AnyCancellable?
    private var savedERG = false

    init(settings: UserSettings, trainer: TrainerConnection) {
        self.settings = settings
        self.trainer = trainer
        enabled = UserDefaults.standard.bool(forKey: "groupRide")
        pacerWkg = UserDefaults.standard.object(forKey: "pacerWkg") as? Double ?? 2.0
        pacerBike = VirtualBike(riderKg: settings.weightKg, heightCm: settings.heightCm, bikeKg: settings.bikeKg)
        userBike = pacerBike
    }

    /// Watch the ride: group mode on + ride starts = group starts; ride ends = group ends.
    func attach(ride: RideRecorder, player: WorkoutPlayer) {
        self.ride = ride
        self.player = player
        cancel = ride.$state.removeDuplicates().sink { [weak self] state in
            guard let self else { return }
            if state == .waiting, self.enabled, !self.active { self.begin(at: ride.courseM) }
            if state == .idle, self.active { self.end() }
        }
    }

    // MARK: Start / end

    func begin(at m: Double) {
        if player?.workout != nil { player?.select(nil) } // group rides are free rides: your gears, not a workout
        pacerBike = VirtualBike(riderKg: settings.weightKg, heightCm: settings.heightCm, bikeKg: settings.bikeKg)
        pacerBike.draftFactor = 0.82   // sits in the front of the bunch
        userBike = pacerBike
        riders = []
        // Pacer a few bike lengths up the road, the bunch formed up around it and you.
        star = StarRider()
        peloton = Peloton(you: -9, star: StarRider.lair - 9, seed: rng.next())
        riders.append(Rider(m: m + 9, lateral: peloton.pacer.lateral, speed: 0, cadence: 0, isPacer: true))
        for r in peloton.bunch { riders.append(Rider(m: m + 9 + r.along, lateral: r.lateral, speed: 0, cadence: 0)) }
        riders.append(Rider(m: m + StarRider.lair, lateral: peloton.star.lateral, speed: 0, cadence: 0))
        userLateral = peloton.you.lateral
        clock = 0; lastSend = -1; lastPublish = -1; lastResend = 0   // or a second group ride would send nothing until the clock caught up
        gearing = .closest(to: pacerBike.steadySpeed(watts: pacerWkg * settings.weightKg), cadence: 85)
        feltGrade = (ride?.grade ?? 0) * settings.hillFeel
        draftFactor = 1
        active = true
        lastLog = 0
        player?.gearText = gearText
        savedERG = trainer.ergEnabled
        // Resistance on before the first pedal stroke. What it learned about the trainer carries over between rides.
        if savedERG { trainer.setERG(false) }
        trainer.simulate(gradeHundredths: gearSim.slope(forWatts: gearWatts(roadSpeed: 0, cadence: 0), cadence: 0), resend: true)
    }

    func end() {
        active = false
        riders = []
        draftFactor = 1
        draftPercent = 0
        player?.gearText = nil
        trainer.stopSimulation()
        if savedERG { trainer.setERG(true) }   // back how it was before the group ride
        savedERG = false
    }

    /// The group's pace in W/kg, one 0.1 step at a time. Works before and during a ride; mid-ride the bunch speeds up or
    /// slows down gradually, because the pacer's bike has real momentum. Your gear stays where it is.
    static let paceRange = 0.5...5.0
    func changePace(faster: Bool) {
        let next = ((pacerWkg * 10).rounded() + (faster ? 1 : -1)) / 10
        pacerWkg = min(max(next, Self.paceRange.lowerBound), Self.paceRange.upperBound)
    }
    var pacerWatts: Int { Int((pacerWkg * settings.weightKg).rounded()) }

    private var gearText: String { "\(gearing.number)/\(gearing.count)" }

    /// Click / keyboard / on-screen +/−. Returns true if handled (group ride running).
    func shift(harder: Bool) -> Bool {
        guard active else { return false }
        gearing.shift(harder: harder)
        player?.gearText = gearText
        lastSend = -1 // send the new resistance right away
        return true
    }

    // MARK: Simulation (called every frame by the 3D world)

    func update(dt: Double, userM: Double, course: Course) {
        guard active, let ride, dt > 0 else { return }
        clock += dt
        // Paused (button, or you rolled to a stop): the whole group waits for you.
        let moving = ride.state == .recording && !ride.isPaused

        // Pacer: steady W/kg, real physics on the course's grade.
        pacerBike.riderKg = settings.weightKg; pacerBike.bikeKg = settings.bikeKg; pacerBike.heightCm = settings.heightCm
        let pacerW = moving ? pacerWkg * settings.weightKg * (1 + 0.03 * sin(clock / 7)) : 0
        let before = pacerBike.distanceM
        let v = pacerBike.step(watts: pacerW, dt: dt, grade: course.grade(at: riders[0].m))
        riders[0].m += pacerBike.distanceM - before
        riders[0].speed = v
        riders[0].cadence = v > 0.5 ? 88 : 0

        // The guest star rides on his own watts, and he is after you, not the pacer. Nothing on screen says where he is.
        let s = riders.count - 1
        riders[s].m += star.step(dt: dt, gap: riders[s].m - userM, preySpeed: ride.speedMps, preyWatts: Double(ride.powerNow ?? 0),
                                 grade: course.grade(at: riders[s].m), moving: moving)
        riders[s].speed = star.speedMps
        riders[s].wkg = star.wkg
        riders[s].cadence = star.watts < 5 || star.speedMps < 0.5 ? 0 : star.phase == .attacking ? 114 : star.phase == .striking ? 104 : 86

        // Side to side the game steers for everyone, you included: on the wheel in front, or in a place in the bunch.
        peloton.step(dt: dt, pacerSpeed: v, you: userM - riders[0].m, youSpeed: ride.speedMps,
                     star: riders[s].m - riders[0].m, starSpeed: star.speedMps, moving: moving)
        riders[0].lateral = peloton.pacer.lateral
        for (k, p) in peloton.bunch.enumerated() {
            let i = k + 1
            riders[i].m = riders[0].m + p.along
            riders[i].lateral = p.lateral
            riders[i].speed = p.speed
            riders[i].cadence = p.speed > 0.5 ? 80 + Double(i % 7) * 2.5 + (p.speed - v) * 6 : 0
        }
        riders[s].lateral = peloton.star.lateral
        userLateral = peloton.you.lateral
        let f = Drafting.factor(riders.map { .init(ahead: $0.m - userM, lateral: $0.lateral - userLateral) })
        draftFactor += (f - draftFactor) * min(1, dt * 1.5)

        // Gear resistance (with the draft and the hill). Sent as it changes, and every few seconds anyway in case
        // the trainer missed one.
        feltGrade += (ride.grade * settings.hillFeel - feltGrade) * min(1, dt * 0.6)
        let cadence = Double(ride.cadenceNow ?? 0)
        gearSim.observe(speedMps: trainer.speedKmh.map { $0 / 3.6 }, cadence: cadence, watts: trainer.powerW.map(Double.init), dt: dt)
        if trainer.ergEnabled { trainer.setERG(false) }
        if clock - lastSend > 0.25 {
            let slope = gearSim.slope(forWatts: gearWatts(roadSpeed: ride.speedMps, cadence: cadence), cadence: cadence)
            let resend = clock - lastResend > 5 || lastSend < 0
            trainer.simulate(gradeHundredths: slope, resend: resend)
            lastSend = clock
            if resend { lastResend = clock }
            if clock - lastLog > 2 {
                lastLog = clock
                file.write(String(format: "gear %d, %.0f rpm, %d W, wants %.0f W, slope %.2f%%, strength %.2f, road %.1f m/s, trainer %.1f km/h",
                                  gearing.number, cadence, trainer.powerW ?? 0, gearWatts(roadSpeed: ride.speedMps, cadence: cadence),
                                  Double(slope) / 100, gearSim.strength, ride.speedMps, trainer.speedKmh ?? 0))
            }
        }

        if clock - lastPublish > 0.25 {
            lastPublish = clock
            draftPercent = Int(((1 - draftFactor) * 100).rounded())
            pacerGapM = riders[0].m - userM
            inGroup = riders.dropLast().filter { abs($0.m - userM) < 15 }.count
        }
    }

    /// Watts this gear takes at this cadence.
    private func gearWatts(roadSpeed: Double, cadence: Double) -> Double {
        userBike.riderKg = settings.weightKg; userBike.bikeKg = settings.bikeKg; userBike.heightCm = settings.heightCm
        userBike.draftFactor = draftFactor
        return gearing.targetPower(bike: userBike, roadSpeed: roadSpeed, grade: feltGrade, cadence: cadence)
    }
}
