import AVFoundation
import TrainerCore

/// Plays the bikes you'd hear during a ride (see BikeSynth): yours, and in a group ride the riders around you, quieter with
/// distance and from their own side. Runs only during a ride with the sound on. macOS mixes it with whatever else is playing.
@MainActor
final class BikeSounds {
    private let output = SoundOutput(bikes: GroupRide.riderCount + 2)   // you, the group, the guest star
    private var on = false

    /// Called every frame by the 3D world's loop (it keeps running on the data-only screen).
    func update(ride: RideRecorder, group: GroupRide, userM: Double, level: Double) {
        let wanted = ride.inRide && level > 0 && Snapshots.folder == nil
        if wanted != on {
            on = wanted
            output.run(wanted)
        }
        guard on else { return }
        guard !ride.isPaused else { return output.set([], volume: level) }

        // Some set-ups send power but no cadence: then assume a normal one, or the freewheel would click all ride.
        let cadence = ride.cadenceNow.map(Double.init) ?? ((ride.powerNow ?? 0) > 0 ? 85 : 0)
        var bikes = [BikeSynth.Bike(cadence: cadence, speed: ride.speedMps, gain: 1)]
        for (i, r) in group.riders.enumerated() where group.active {
            let ahead = r.m - userM
            var b = BikeSynth.heard(cadence: r.cadence, speed: r.speed, ahead: ahead, left: r.lateral - group.userLateral)
            // The guest star hunts you, so hearing him come up from behind would give him away: silent until his wheel is by yours.
            if i == GroupRide.riderCount { b.gain *= min(max((ahead + 2.5) / 1.5, 0), 1) }
            bikes.append(b)
        }
        output.set(bikes, volume: level)
    }
}

/// The audio engine. Starting it can take a second with Bluetooth headphones, so that happens on its own queue, not the main thread.
private final class SoundOutput: @unchecked Sendable {
    private let queue = DispatchQueue(label: "bike-sounds")
    private let bikes: Int
    // Only touched on `queue`:
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var running = false
    // Shared with `set`:
    private let lock = NSLock()
    private var synth: BikeSynth?

    init(bikes: Int) { self.bikes = bikes }

    func set(_ list: [BikeSynth.Bike], volume: Double) {
        lock.lock(); let s = synth; lock.unlock()
        s?.set(list, volume: volume)
    }

    func run(_ on: Bool) {
        if !on { set([], volume: 0) }       // fade out, then stop
        queue.async { self.running = on }
        queue.asyncAfter(deadline: .now() + (on ? 0 : 0.8)) {
            if self.running { if self.engine == nil { self.open() } } else { self.close() }
        }
    }

    private func open() {
        let e = AVAudioEngine()
        let rate = e.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }   // no speakers
        let s = BikeSynth(sampleRate: rate, bikes: bikes)
        let node = AVAudioSourceNode(format: format) { _, _, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count == 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
            s.render(left: l.assumingMemoryBound(to: Float.self), right: r.assumingMemoryBound(to: Float.self), frames: Int(frames))
            return noErr
        }
        e.attach(node)
        e.connect(node, to: e.mainMixerNode, format: format)
        // Headphones plugged in or out: the engine stops itself, so build it again for the new device.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self] _ in
            self?.queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.running, self.engine === e else { return }
                self.close()
                self.open()
            }
        }
        engine = e
        do { try e.start() } catch { close(); return }      // a ride without sound beats no ride
        lock.lock(); synth = s; lock.unlock()
    }

    private func close() {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
        lock.lock(); synth = nil; lock.unlock()
        engine?.stop()
        engine = nil
    }
}
