import AppKit
import Foundation
import TrainerCore

/// The live ride: picks power/cadence/HR from the chosen sensors, runs the virtual bike for
/// speed and distance, and (after START) records one sample a second for the .FIT file.
@MainActor
final class RideRecorder: ObservableObject {
    /// waiting = loaded into the ride, clock not running until the rider sets off.
    enum State: Equatable { case idle, waiting, recording }

    @Published private(set) var state: State = .idle
    @Published private(set) var power3s: Int?
    @Published private(set) var powerNow: Int?
    @Published private(set) var cadence: Int?
    @Published private(set) var heartRate: Int?
    @Published private(set) var speedMps: Double = 0
    @Published private(set) var distanceM: Double = 0
    /// Where the rider is on the course (keeps going between rides; not reset by START).
    @Published private(set) var courseM: Double = 0
    /// courseM carried forward to this instant. The recorder ticks once a second, so courseM moves in 8-10 m jumps;
    /// the 3D world draws from this instead, or the rider surges and stalls every second.
    var liveCourseM: Double {
        guard !manuallyPaused else { return courseM }
        return courseM + speedMps * min(max(Date().timeIntervalSince(lastTick), 0), 1.5)
    }
    /// Cadence straight from the sensor (`cadence` is the once-a-second copy).
    var cadenceNow: Int? { currentCadence() }
    @Published private(set) var elevationM: Double = 0
    @Published private(set) var grade: Double = 0
    @Published private(set) var climbedM: Double = 0
    private var lastElevation: Double?
    /// Ride clock: counts only while riding (stops during pauses).
    @Published private(set) var elapsed: TimeInterval = 0
    /// PAUSE button: everything stops until RESUME.
    @Published private(set) var manuallyPaused = false
    /// The rider stopped pedalling and the bike rolled to a stop: paused until they pedal again.
    @Published private(set) var autoPaused = false
    var isPaused: Bool { manuallyPaused || autoPaused }
    @Published private(set) var avgPower: Int?
    @Published private(set) var lastSaved: URL?
    @Published private(set) var message: String?
    /// The last stop(save: true) couldn't write its file.
    private(set) var saveFailed = false

    let trainer: TrainerConnection
    let hr: HeartRateMonitor
    let powerMeter: PowerMeterConnection
    let settings: UserSettings

    private var bike: VirtualBike
    /// Share of solo air drag (group rides lower it when you sit in a draft).
    var draftFactor: () -> Double = { 1 }
    /// True while a group ride's gears are driving the trainer.
    var gearsActive: () -> Bool = { false }
    private var avg3s = RollingAverage(window: 3)
    private var samples: [RideSample] = []
    /// The course's shape, for each sample's position on the real-world map (the route map on Strava).
    private var layout: CourseLayout?
    private var movingSeconds = 0
    private var startDate: Date?
    private var timer: Timer?
    private var lastTick = Date()
    private var awake: NSObjectProtocol?

    static let ridesFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BikeTrain/rides")

    /// The newest saved ride, so one that didn't reach Strava can still be sent after the app was closed.
    static var latestRide: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: ridesFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "fit" }.max { $0.lastPathComponent < $1.lastPathComponent }
    }

    init(trainer: TrainerConnection, hr: HeartRateMonitor, powerMeter: PowerMeterConnection, settings: UserSettings) {
        self.trainer = trainer; self.hr = hr; self.powerMeter = powerMeter; self.settings = settings
        bike = VirtualBike(riderKg: settings.weightKg, heightCm: settings.heightCm, bikeKg: settings.bikeKg)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    var isRecording: Bool { state == .recording }
    /// In the ride screen (waiting or recording).
    var inRide: Bool { state != .idle }
    /// Called once when the rider first pedals after start(); the workout starts then.
    var onSetOff: (() -> Void)?
    /// Last ~3 minutes of power, one value a second, for the scrolling trace.
    @Published private(set) var powerTrace: [Int] = []
    private(set) var traceUpdatedAt = Date()
    /// Snapshot/debug mode only: fake a rider at ~180 W, 88 rpm.
    var simulate = false

    // MARK: Sensor choice

    private var trainerFresh: Bool { trainer.lastPacketAt.map { Date().timeIntervalSince($0) < 3 } ?? false }

    private func currentPower() -> Int? {
        if simulate { return 175 + Int(40 * sin(Date().timeIntervalSince1970 / 9)) }
        if settings.powerSource == .powerMeter, let p = powerMeter.currentPower { return p }
        return trainerFresh ? trainer.powerW : nil // falls back to the Hub if the meter is silent
    }

    private func currentCadence() -> Int? {
        if simulate { return 88 }
        if settings.cadenceSource == .powerMeter, let c = powerMeter.currentCadence { return Int(c.rounded()) }
        return trainerFresh ? trainer.cadenceRpm.map { Int($0.rounded()) } : nil
    }

    private func currentHeartRate() -> Int? { simulate ? 142 : (hr.currentBpm ?? trainer.heartRateBpm) }

    // MARK: Recording

    func start() {
        guard state == .idle else { return }
        samples.removeAll()
        movingSeconds = 0
        distanceM = 0   // the bike keeps its speed: a rolling start
        climbedM = 0
        lastElevation = nil
        elapsed = 0
        avgPower = nil
        startDate = nil
        powerTrace = []
        lastSaved = nil
        message = nil
        manuallyPaused = false
        autoPaused = false
        state = .waiting
        // Bluetooth drops if the Mac sleeps, so keep it awake for the whole ride.
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated],
                                                      reason: "Recording a ride")
    }

    /// Stops recording. `save: true` writes the .FIT file to Documents/BikeTrain/rides.
    /// PAUSE / RESUME (lower-left button or Space).
    func togglePause() {
        guard state == .recording else { return }
        manuallyPaused.toggle()
        if manuallyPaused {
            // Keep the ground covered since the last tick, so the rider stops where they're drawn.
            let now = Date()
            let part = speedMps * min(max(now.timeIntervalSince(lastTick), 0), 1.5)
            lastTick = now
            courseM += part
            distanceM += part
            bike.reset()    // stand still; distance so far is kept in distanceM / courseM
            speedMps = 0
        } else {
            autoPaused = false
        }
    }

    func stop(save: Bool) {
        manuallyPaused = false
        autoPaused = false
        saveFailed = false
        trainer.stopSimulation()
        if state == .waiting { // never set off: nothing to save
            state = .idle
            if let a = awake { ProcessInfo.processInfo.endActivity(a) }
            awake = nil
            return
        }
        guard state == .recording else { return }
        state = .idle
        if let a = awake { ProcessInfo.processInfo.endActivity(a) }
        awake = nil
        guard save else { message = "Ride discarded."; return }
        guard samples.count >= 10 else { message = "Ride too short to save."; return }
        do {
            try FileManager.default.createDirectory(at: Self.ridesFolder, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd_HHmm"
            let url = Self.ridesFolder.appendingPathComponent("Bryathlon_\(f.string(from: startDate ?? Date())).fit")
            try FITWriter.encode(samples: samples, movingSeconds: movingSeconds).write(to: url)
            lastSaved = url
            message = "Saved \(url.lastPathComponent)"
        } catch {
            saveFailed = true
            message = "Could not save the ride: \(error.localizedDescription)"
        }
    }

    // MARK: Ticking

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 5)
        lastTick = now

        // Settings can change mid-ride.
        bike.riderKg = settings.weightKg
        bike.heightCm = settings.heightCm
        bike.bikeKg = settings.bikeKg

        let p = currentPower()
        powerNow = p
        power3s = p.map { Int(avg3s.add(Double($0), at: now.timeIntervalSinceReferenceDate).rounded()) }
        if p == nil { avg3s.reset() }
        cadence = currentCadence()
        heartRate = currentHeartRate()

        // Free spin before START: the rider moves along the course too, so the world isn't frozen.
        let course = settings.course
        grade = course.grade(at: courseM)
        // Free riding with ERG off (no workout, or a free-ride block): let the trainer feel the hills.
        if gearsActive() {
            // Group ride: the virtual gears set the trainer's slope.
        } else if inRide, !simulate, !trainer.ergEnabled {
            trainer.simulate(gradeHundredths: SimulationGrade.hundredths(roadGrade: grade, feel: settings.hillFeel))
        } else if !inRide, trainer.simEnabled {
            trainer.stopSimulation()
        }
        let pedalling = (p ?? 0) > 0 || (cadence ?? 0) > 0
        let before = bike.distanceM
        if !manuallyPaused {
            bike.draftFactor = draftFactor()
            speedMps = bike.step(watts: Double(p ?? 0), dt: dt, grade: grade)
            courseM += bike.distanceM - before
        }
        elevationM = course.elevation(at: courseM)
        if state == .waiting {
            // Set off = real pedalling: power or cadence from the sensors.
            guard (p ?? 0) > 0 || (cadence ?? 0) > 0 else { return }
            state = .recording
            startDate = now
            onSetOff?()
        }
        guard state == .recording else { return }
        if manuallyPaused { return }
        // Auto-pause once the bike has rolled to a stop with no pedalling; resume as soon as they pedal.
        if autoPaused {
            if pedalling { autoPaused = false } else { return }
        } else if !pedalling && speedMps < 0.5 {
            autoPaused = true
            return
        }
        powerTrace.append(p ?? 0)
        traceUpdatedAt = now
        if powerTrace.count > 180 { powerTrace.removeFirst(powerTrace.count - 180) }

        distanceM += bike.distanceM - before
        if let last = lastElevation, elevationM > last { climbedM += elevationM - last }
        lastElevation = elevationM
        elapsed += dt
        if (p ?? 0) > 0 || speedMps > 0.5 { movingSeconds += 1 }
        if layout?.course.id != course.id { layout = CourseLayout(course: course) }
        samples.append(RideSample(time: now, powerW: p, cadenceRpm: cadence, heartRateBpm: heartRate,
                                  speedMps: speedMps, distanceM: distanceM, altitudeM: elevationM,
                                  position: layout?.coordinate(at: courseM)))
        let powers = samples.compactMap(\.powerW)
        avgPower = powers.isEmpty ? nil : powers.reduce(0, +) / powers.count
    }

    func showLastInFinder() {
        if let url = lastSaved { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

}
