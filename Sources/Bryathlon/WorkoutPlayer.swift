import AppKit
import Foundation
import TrainerCore

struct WorkoutFile: Identifiable, Equatable {
    let url: URL
    let workout: Workout
    var id: URL { url }
}

/// Phase 5: plays a .zwo workout by setting the ERG target every half second.
/// The timer only runs while you pedal, like Zwift. +/- adjust the bias (±1% per press).
@MainActor
final class WorkoutPlayer: ObservableObject {
    enum State: Equatable { case idle, running, finished }

    @Published private(set) var library: [WorkoutFile] = []
    @Published private(set) var selected: WorkoutFile?
    @Published private(set) var state: State = .idle
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var biasPercent = 0
    @Published private(set) var manuallyPaused = false
    @Published private(set) var waitingForPedalling = false
    @Published private(set) var message: String?

    private let trainer: TrainerConnection
    private let settings: UserSettings
    private var ftp: Int { settings.ftp }
    private var timer: Timer?
    private var lastTick: Date?
    private var lastSentW: Int?
    private var inFreeRide = false

    static let folders: [URL] = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return [docs.appendingPathComponent("BikeTrain/workouts"), docs.appendingPathComponent("Zwift/Workouts")]
    }()

    init(trainer: TrainerConnection, settings: UserSettings) {
        self.trainer = trainer
        self.settings = settings
    }

    private var loaded = false

    /// Reads the workout folders. Called once the window is up: the first read of Documents can
    /// trigger a macOS permission prompt, which would otherwise hold up the window.
    func loadLibraryIfNeeded() {
        guard !loaded else { return }
        loaded = true
        reloadLibrary()
        if let last = UserDefaults.standard.url(forKey: "lastWorkout") {
            selected = library.first { $0.url == last } ?? (try? ZWOParser.load(last)).map { WorkoutFile(url: last, workout: $0) }
        }
    }

    var workout: Workout? { selected?.workout }
    var isActive: Bool { state == .running }

    var position: Workout.Position? { workout?.position(at: elapsed) }

    /// Current target in watts, or nil in free ride / no workout.
    var targetWatts: Int? {
        guard let f = position?.ftpFraction else { return nil }
        return Workout.watts(fraction: f, ftp: ftp, biasPercent: biasPercent)
    }

    // MARK: Library

    func reloadLibrary() {
        var found: [WorkoutFile] = []
        var seen = Set<String>()
        for folder in Self.folders {
            guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension.lowercased() == "zwo" {
                guard let w = try? ZWOParser.load(url) else { continue }
                // Same workout in both folders: keep one.
                let key = "\(w.name)|\(w.totalDuration)|\(w.segments.count)"
                if seen.insert(key).inserted { found.append(WorkoutFile(url: url, workout: w)) }
            }
        }
        library = found.sorted { $0.workout.name.localizedStandardCompare($1.workout.name) == .orderedAscending }
    }

    /// nil = free ride (no workout).
    func select(_ file: WorkoutFile?) {
        guard state != .running else { return }
        selected = file
        state = .idle
        elapsed = 0
        UserDefaults.standard.set(file?.url, forKey: "lastWorkout")
    }

    /// After the builder saves a file: reload and pick it.
    func reloadAndSelect(_ url: URL) {
        reloadLibrary()
        let path = url.standardizedFileURL.path
        if let f = library.first(where: { $0.url.standardizedFileURL.path == path }) {
            select(f)
        } else if let w = try? ZWOParser.load(url) {
            select(WorkoutFile(url: url, workout: w))
        }
    }

    /// Moves the workout's file to the Trash (recoverable) and drops it from the list.
    func delete(_ file: WorkoutFile) {
        guard state != .running || selected?.url != file.url else { return }
        do {
            try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
            if selected?.url == file.url { select(nil) }
            reloadLibrary()
            message = nil
        } catch {
            message = "Could not delete \(file.url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "zwo") ?? .xml]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            select(WorkoutFile(url: url, workout: try ZWOParser.load(url)))
            message = nil
        } catch {
            message = "Could not read \(url.lastPathComponent): not a Zwift workout file."
        }
    }

    // MARK: Playback

    func start() {
        guard workout != nil else { return }
        elapsed = 0
        biasPercent = 0
        manuallyPaused = false
        lastSentW = nil
        inFreeRide = false
        state = .running
        message = nil
        if !trainer.ergEnabled { trainer.setERG(true) }
        lastTick = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        apply()
    }

    func togglePause() {
        guard state == .running else { return }
        manuallyPaused.toggle()
    }

    func skipSegment() {
        guard state == .running, let workout, let pos = position else { return }
        elapsed = Double(workout.segmentStarts[pos.index] + workout.segments[pos.index].duration)
        apply()
    }

    /// Ends the workout. `holdZ2: true` (ride still going) keeps ERG on at Z2 until STOP.
    func end(holdZ2: Bool = false) {
        stopTimer()
        state = .idle
        elapsed = 0
        biasPercent = 0
        if holdZ2 { holdZoneTwo("Workout ended") }
    }

    /// Z2 = 65% FTP, the same as the builder's Z2 block.
    static let zoneTwo = 0.65

    private func holdZoneTwo(_ why: String) {
        if !trainer.ergEnabled { trainer.setERG(true) } // e.g. the workout ended on a free-ride block
        let w = Workout.watts(fraction: Self.zoneTwo, ftp: ftp, biasPercent: 0)
        trainer.setTarget(w)
        message = "\(why). Riding on at Z2 (\(w) W) until you press STOP. +/− still adjust it."
    }

    /// Group rides: +/- shift gears instead (returns true when it handled the press).
    var gearShift: ((Bool) -> Bool)?
    /// Group rides: the current gear ("11/21") for the HUD; nil when riding without virtual gears.
    @Published var gearText: String?

    /// One press of +/- (keyboard, on-screen or Click).
    func nudge(up: Bool) {
        if gearShift?(up) == true { return }
        if state == .running {
            biasPercent = min(max(biasPercent + (up ? 1 : -1), -50), 50)
            apply()
        } else if trainer.simEnabled {
            // Free riding the hills: +/- change how much of the grade the trainer feels.
            settings.hillFeel = min(max(settings.hillFeel + (up ? 0.25 : -0.25), 0), 1)
        } else {
            trainer.adjustTarget(by: up ? trainer.stepW : -trainer.stepW)
        }
    }

    private var isPedalling: Bool {
        guard let t = trainer.lastPacketAt, Date().timeIntervalSince(t) < 3 else { return false }
        return (trainer.cadenceRpm ?? 0) >= 20 || (trainer.powerW ?? 0) >= 30
    }

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick ?? now)
        lastTick = now
        waitingForPedalling = !isPedalling
        if !manuallyPaused && !waitingForPedalling { elapsed += dt }
        apply()
    }

    private func apply() {
        guard state == .running, let workout else { return }
        guard let pos = workout.position(at: elapsed) else { finish(); return }
        if let f = pos.ftpFraction {
            if inFreeRide {
                inFreeRide = false
                trainer.setERG(true)
            }
            let w = Workout.watts(fraction: f, ftp: ftp, biasPercent: biasPercent)
            if w != lastSentW {
                trainer.setTarget(w)
                lastSentW = w
            }
        } else if !inFreeRide {
            inFreeRide = true
            lastSentW = nil
            trainer.setERG(false)
        }
    }

    private func finish() {
        stopTimer()
        state = .finished
        holdZoneTwo("Workout complete")
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
