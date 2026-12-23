import AppKit

/// App-wide keys for the ride screen. Works whichever control has focus.
/// ↑ / + / = raise the target, ↓ / - lower it, E toggles ERG, M the bike sounds. Shift multiplies the step by 5.
@MainActor
enum KeyboardControls {
    private static var monitor: Any?

    static func install(trainer: TrainerConnection, player: WorkoutPlayer, ride: RideRecorder, settings: UserSettings) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            guard mods.isEmpty else { return event } // leave ⌘Q etc. alone
            // Ignore keys while typing in a text field, or while a window (settings, builder) is open on top.
            if NSApp.keyWindow?.firstResponder is NSTextView { return event }
            if NSApp.keyWindow?.isSheet == true || NSApp.keyWindow?.attachedSheet != nil { return event }
            if ride.ending { return event } // the end-of-ride pop-up is open
            let times = event.modifierFlags.contains(.shift) ? 5 : 1
            switch (event.keyCode, event.charactersIgnoringModifiers?.lowercased()) {
            case (126, _), (_, "+"), (_, "="):
                for _ in 0..<times { player.nudge(up: true) }
            case (125, _), (_, "-"), (_, "_"):
                for _ in 0..<times { player.nudge(up: false) }
            case (_, "e"):
                if player.gearText == nil { trainer.setERG(!trainer.ergEnabled) } // group rides run on gears, not ERG
            case (_, "m"):
                settings.toggleSound()
            default:
                return event
            }
            return nil
        }
    }
}
