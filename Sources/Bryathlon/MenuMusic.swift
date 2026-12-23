import AppKit
import AVFoundation

/// The tune on the launcher and the home screen. Made in code by scripts/menu-music.swift, so there is nothing to license.
/// It fades out when a ride starts, when you switch to another app and when no window is open, and comes back afterwards.
/// macOS mixes it with whatever else is playing.
@MainActor
final class MenuMusic {
    static let shared = MenuMusic()

    static let mediumLevel = 0.5

    private let output = MusicOutput()
    private var started = false

    var riding = false { didSet { if riding != oldValue { refresh() } } }

    /// Called when the launcher opens, before `UserSettings` exists: hence the direct look at UserDefaults in `refresh`.
    func start() {
        guard !started, Snapshots.folder == nil else { return }
        started = true
        let names = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification]
        for n in names {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in
                // A moment later: the launcher closes just as the main window opens, and that should not be heard.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MenuMusic.shared.refresh() }
            }
        }
        refresh()
    }

    /// Plays or fades out the tune to match the settings and what is on screen.
    func refresh() {
        guard started else { return }
        let d = UserDefaults.standard
        let level = d.object(forKey: "menuMusicLevel") as? Double ?? Self.mediumLevel
        let window = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        let play = !riding && NSApp.isActive && window
        output.play(volume: play ? level : 0)
    }
}

/// The audio player. Opening the speakers can take a second with Bluetooth headphones, so it lives on its own queue.
private final class MusicOutput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "menu-music")
    // Only touched on `queue`:
    private var player: AVAudioPlayer?
    private var volume = 0.0

    func play(volume new: Double) {
        queue.async { [self] in
            guard new != volume else { return }
            volume = new
            guard new > 0 else {
                player?.setVolume(0, fadeDuration: 1.2)
                queue.asyncAfter(deadline: .now() + 1.3) { [self] in if volume == 0 { player?.pause() } }
                return
            }
            if player == nil {
                player = Bundle.main.url(forResource: "MenuMusic", withExtension: "m4a")
                    .flatMap { try? AVAudioPlayer(contentsOf: $0) }     // no file, no music
                player?.numberOfLoops = -1
                player?.volume = 0
            }
            guard let player else { return }
            if !player.isPlaying { player.play() }
            player.setVolume(Float(new), fadeDuration: 0.8)
        }
    }
}
