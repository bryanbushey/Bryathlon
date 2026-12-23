import AppKit
import SwiftUI
import TrainerCore

/// Debug aid: `BRYATHLON_SNAPSHOTS=/some/dir` makes the app save PNGs of its own windows
/// (launcher, loading, main, pairing, settings, builder) and quit. Uses the app's own views, so no screen-recording permission.
@MainActor
enum Snapshots {
    static let folder: URL? = {
        guard let dir = ProcessInfo.processInfo.environment["BRYATHLON_SNAPSHOTS"] else { return nil }
        let url = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func save(_ name: String, sheet: Bool) {
        let window = sheet ? NSApp.windows.first { $0.isSheet && $0.isVisible } : NSApp.windows.first { !$0.isSheet && $0.isVisible }
        guard let folder, let view = window?.contentView?.superview ?? window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { print("no window for \(name)"); return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        print("saved \(name).png")
    }

    /// Saves the launcher, presses Start Riding, and saves the loading screen (its bar drawn at the current step's end).
    static func launcher(start: @escaping () -> Void) {
        schedule([(1.0, { save("0-launcher", sheet: false); start() }), (0.3, { save("0-loading", sheet: false) })])
    }

    /// Returns true if snapshot mode is on (the caller then skips reading Documents).
    @discardableResult
    static func runIfRequested(ui: AppUI, player: WorkoutPlayer, draft: WorkoutDraft, settings: UserSettings,
                               world: WorldController, ride: RideRecorder) -> Bool {
        guard let folder else { return false }
        let previousWorkout = UserDefaults.standard.url(forKey: "lastWorkout") // restored before quitting

        world.demo = true
        world.targetM = 1_900 // near the first roller
        let steps: [(Double, () -> Void)] = [
            (2.5, {
                // In-memory sample so snapshot mode never touches Documents.
                let blocks = [BuilderBlock.Preset.warmup.block,
                              BuilderBlock(.intervals(repeats: 6, onDuration: 340, offDuration: 120, onPower: 0.54, offPower: 1.03)),
                              BuilderBlock(.steady(duration: 240, power: 0.54)), BuilderBlock.Preset.cooldown.block]
                let w = Workout(name: "50 Min w/ Intervals", author: "Bryathlon", segments: blocks.flatMap(\.segments))
                player.select(WorkoutFile(url: URL(fileURLWithPath: "/tmp/sample.zwo"), workout: w))
            }),
            (1.0, {
                save("1-main", sheet: false)
                try? world.snapshot().tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?
                    .write(to: folder.appendingPathComponent("6-world.png"))
                print("saved 6-world.png")
                ui.showPairing = true
            }),
            (1.5, { save("2-pairing", sheet: true); ui.showPairing = false }),
            (1.0, { ui.showSettings = true }),
            (1.5, { save("3-settings", sheet: true); ui.showSettings = false }),
            (1.0, { if let f = player.selected { draft.load(f.workout, url: f.url) }; draft.selectedID = draft.blocks.first?.id; ui.showBuilder = true }),
            (1.5, { save("4-builder", sheet: true); ui.showBuilder = false }),
            (1.0, { ui.showStrava = true }),
            (1.5, { save("5-strava", sheet: true); ui.showStrava = false }),
            (1.0, { ui.showMapSelect = true }),
            (1.5, { save("7-mapselect", sheet: true); ui.showMapSelect = false }),
            (1.0, { ui.showWorkouts = true }),
            (1.5, { save("9-workouts", sheet: true); ui.showWorkouts = false }),
            (1.0, { world.demo = false; ride.simulate = true; ride.start() }),
            (14.0, {
                save("8-ride", sheet: false)
                try? world.snapshot().tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?
                    .write(to: folder.appendingPathComponent("8-ride-world.png"))
                print("saved 8-ride-world.png")
                ride.beginEnding()
            }),
            (1.5, { save("10-ride-end", sheet: false); ride.stop(save: false) }),
            (1.0, {
                UserDefaults.standard.set(previousWorkout, forKey: "lastWorkout")
                NSApp.terminate(nil)
            }),
        ]
        defer { schedule(steps) }
        return true
    }

    private static func schedule(_ steps: [(Double, () -> Void)]) {
        var t = 0.0
        for (delay, action) in steps {
            t += delay
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { action() }
        }
    }
}
