import AppKit
import SwiftUI

/// Opens on the small launcher window (see Launcher.swift). Start Riding loads the app, then swaps it for the main window.
@main
struct BryathlonApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var launch = Launch()

    init() {
        // Needed when the binary runs outside a .app bundle (e.g. `swift run`).
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("Bryathlon Launcher", id: "launcher") {
            LauncherWindow(launch: launch).preferredColorScheme(.dark).tint(Theme.glow)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        // Not .commandsRemoved(): that takes the whole standard menu bar with it, Quit (⌘Q) included.
        // Only the Window menu's list goes, so the launcher can't be opened during a ride.
        .commands { CommandGroup(replacing: .singleWindowList) {} }

        Window("Bryathlon", id: "main") {
            MainWindow(launch: launch).preferredColorScheme(.dark).tint(Theme.glow)
        }
        .windowStyle(.hiddenTitleBar) // the blue runs to the top edge
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1440, height: 870)
    }
}

/// Asks before ⌘Q (or Quit in the menu or Dock) ends a ride: until it is saved, a ride only exists in memory.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var ride: RideRecorder?   // set by `Engine`

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let ride = Self.ride, ride.isRecording, Snapshots.folder == nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = ride.ending ? "Quit before saving?" : "Quit during a ride?"
        alert.informativeText = "This ends the ride. Save keeps it under its name; you can send it to Strava next time you open Bryathlon."
        alert.addButton(withTitle: ride.ending ? "Go back" : "Keep riding")       // default
        alert.addButton(withTitle: "Save and quit")
        alert.addButton(withTitle: "Quit without saving").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            ride.stop(save: true)
            // If the file couldn't be written, stay open: the end-of-ride pop-up says why.
            return ride.saveFailed ? .terminateCancel : .terminateNow
        case .alertThirdButtonReturn:
            ride.stop(save: false)
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}

private struct LauncherWindow: View {
    @ObservedObject var launch: Launch
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        LauncherView(launch: launch, start: start)
            .onAppear {
                MenuMusic.shared.start()
                if Snapshots.folder != nil { Snapshots.launcher(start: start) }
            }
            .onDisappear { launch.newSplash() }
    }

    private func start() {
        guard !launch.isLoading else { return }
        Task {
            await launch.load()
            openWindow(id: "main")
            dismissWindow(id: "launcher")
        }
    }
}

private struct MainWindow: View {
    @ObservedObject var launch: Launch
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        if let e = launch.engine {
            LoadedWindow(e: e, settings: e.settings)
        } else {
            // macOS can bring this window back by itself after a restart: go through the launcher instead.
            Color.clear.onAppear {
                openWindow(id: "launcher")
                dismissWindow(id: "main")
            }
        }
    }
}

private struct LoadedWindow: View {
    let e: Engine
    @ObservedObject var settings: UserSettings

    var body: some View {
        ContentView(ui: e.ui, settings: settings, ride: e.ride, trainer: e.trainer, hr: e.hr, click: e.click,
                    powerMeter: e.powerMeter, player: e.player, draft: e.draft, strava: e.strava, world: e.world, group: e.group)
            .onAppear {
                if !Snapshots.runIfRequested(ui: e.ui, player: e.player, draft: e.draft, settings: settings, world: e.world, ride: e.ride) {
                    DispatchQueue.main.async {
                        e.player.loadLibraryIfNeeded()
                        e.ride.showUnfinishedRide()
                    }
                }
            }
            .onChange(of: settings.courseID) { _, _ in e.world.setCourse(settings.course) }
            .onChange(of: settings.kitID) { _, id in e.world.setKit(id, bike: settings.bikeID) }
            .onChange(of: settings.bikeID) { _, id in e.world.setKit(settings.kitID, bike: id) }
    }
}
