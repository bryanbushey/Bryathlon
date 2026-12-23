import AppKit
import SwiftUI
import TrainerCore

struct ContentView: View {
    @ObservedObject var ui: AppUI
    @ObservedObject var settings: UserSettings
    @ObservedObject var ride: RideRecorder
    @ObservedObject var trainer: TrainerConnection
    @ObservedObject var hr: HeartRateMonitor
    @ObservedObject var click: ClickConnection
    @ObservedObject var powerMeter: PowerMeterConnection
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var draft: WorkoutDraft
    @ObservedObject var strava: StravaAccount
    let world: WorldController
    @ObservedObject var group: GroupRide

    var body: some View {
        Group {
            if ride.inRide, settings.dataOnly, !group.enabled, let w = player.workout {
                DataRideScreen(ride: ride, player: player, trainer: trainer, settings: settings, workout: w, stop: confirmStop)
            } else if ride.inRide {
                RideScreen(ride: ride, player: player, trainer: trainer, settings: settings, world: world, group: group, stop: confirmStop)
            } else {
                home
            }
        }
        .frame(minWidth: 1000, minHeight: 820)
        .onChange(of: ride.inRide) { _, riding in setFullScreen(riding) }
        .sheet(isPresented: $ui.showMapSelect) {
            MapSelectView(settings: settings, workoutName: group.enabled ? "Group pacer ride" : player.workout?.name,
                          actionTitle: "RIDE THIS MAP", actionIcon: "checkmark",
                          start: { course in
                              settings.courseID = course.id
                              ui.showMapSelect = false
                          },
                          close: { ui.showMapSelect = false })
        }
    }

    /// Full screen while riding; back to the window afterwards (only if we were the ones who went full screen).
    private func setFullScreen(_ on: Bool) {
        guard ProcessInfo.processInfo.environment["BRYATHLON_SNAPSHOTS"] == nil,
              let w = NSApp.windows.first(where: { !$0.isSheet && $0.isVisible }) else { return }
        let isFull = w.styleMask.contains(.fullScreen)
        if on && !isFull { ui.wentFullScreen = true; w.toggleFullScreen(nil) }
        if !on && isFull && ui.wentFullScreen { ui.wentFullScreen = false; w.toggleFullScreen(nil) }
    }

    /// Home: three big buttons (workout, map, equipment) and START. Live numbers are on the ride screen.
    private var home: some View {
        ZStack {
            HomeBackdrop().ignoresSafeArea()
            VStack(spacing: 22) {
                topBar
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 18) {
                    workoutTile
                    mapTile
                    equipmentTile
                }
                .frame(height: 340)
                Spacer(minLength: 0)
                startButton
                if let m = ride.message { savedBar(m) }
            }
            .padding(28)
        }
        .foregroundStyle(Theme.text)
        .sheet(isPresented: $ui.showSettings) { SettingsView(settings: settings, close: { ui.showSettings = false }) }
        .sheet(isPresented: $ui.showPairing) { equipmentSheet }
        .sheet(isPresented: $ui.showWorkouts) { workoutSheet }
        .sheet(isPresented: $ui.showStrava) { StravaView(strava: strava, close: { ui.showStrava = false }) }
        .sheet(isPresented: $ui.showBuilder) {
            WorkoutBuilderView(draft: draft, settings: settings,
                               onSaved: { url in player.reloadAndSelect(url); ui.showBuilder = false },
                               close: { ui.showBuilder = false })
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(alignment: .center, spacing: 14) {
            Wordmark(size: 58)
                .foregroundStyle(LinearGradient(colors: [.white, Theme.accent, Theme.glow], startPoint: .top, endPoint: .bottom))
                .shadow(color: Theme.glow.opacity(0.9), radius: 10)
                .shadow(color: .black.opacity(0.35), radius: 1, x: 3, y: 3)
            Spacer()
            IconButton(systemName: "arrow.up.forward.circle.fill",
                       help: strava.isConnected ? "Strava: connected" : "Connect Strava",
                       badge: strava.isConnected ? .green : .orange) { ui.showStrava = true }
            IconButton(systemName: "gearshape.fill", help: "Settings") { ui.showSettings = true }
        }
    }

    // MARK: Home tiles

    private func tile<Content: View>(_ title: String, _ icon: String, action: String, onTap: @escaping () -> Void,
                                     @ViewBuilder content: () -> Content) -> some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.glow)
                    Text(title).font(Theme.label).foregroundStyle(Theme.subtext)
                    Spacer()
                }
                content()
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Spacer()
                    Text(action).font(.system(size: 14, weight: .bold))
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(Theme.accent)
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.panelStroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private var workoutTile: some View {
        tile("WORKOUT", "list.bullet.rectangle.portrait.fill", action: "Choose workout", onTap: { ui.showWorkouts = true }) {
            if group.enabled {
                Text("Group pacer ride").font(Theme.title(32))
                Text(String(format: "Pacer %.1f W/kg (≈ %d W) · 20 riders + Pogačar · Click shifts gears",
                            group.pacerWkg, Int((group.pacerWkg * settings.weightKg).rounded())))
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.subtext)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(0..<20, id: \.self) { i in
                        Image(systemName: "figure.outdoor.cycle")
                            .foregroundStyle(i == 0 ? Color(red: 0, green: 0.56, blue: 1) : Theme.subtext.opacity(0.6))
                    }
                }
                .font(.system(size: 13)).padding(.top, 6)
            } else if let w = player.workout {
                Text(w.name).font(Theme.title(32)).lineLimit(2).minimumScaleFactor(0.7)
                Text("\(Int((Double(w.totalDuration) / 60).rounded())) min · \(w.segments.count) blocks · \(settings.dataOnly ? "Data only" : "3D world")")
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.subtext)
                WorkoutProfile(segments: w.segments, elapsed: 0, showMarker: false).frame(height: 96)
            } else {
                Text("Free ride").font(Theme.title(32))
                Text("No workout. Ride the map; the trainer feels the hills (\(Int(settings.hillFeel * 100))%).")
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.subtext)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var mapTile: some View {
        let c = settings.course
        let len = settings.distanceText(c.lapLengthM)
        let gain = settings.imperial ? String(format: "%.0f ft", c.gainM * 3.281) : String(format: "%.0f m", c.gainM)
        return tile("MAP", "map.fill", action: "Choose map", onTap: { ui.showMapSelect = true }) {
            Text(c.name).font(Theme.title(32)).lineLimit(1).minimumScaleFactor(0.7)
            Text("\(len.0) \(len.1) loop · \(gain) climbing").font(.callout.weight(.semibold)).foregroundStyle(Theme.subtext)
            LoopShape(layout: CourseLayout(course: c, spacing: 25))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                .frame(maxWidth: .infinity).frame(height: 110)
                .padding(8)
                .background((c.scenery == .parkland ? Color(red: 0.36, green: 0.58, blue: 0.3)
                                                    : Color(red: 0.86, green: 0.76, blue: 0.58)).opacity(0.3),
                            in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var equipmentTile: some View {
        let usesPedals = settings.powerSource == .powerMeter || settings.cadenceSource == .powerMeter
        return tile("EQUIPMENT", "powerplug.fill", action: "Pair devices", onTap: { ui.showPairing = true }) {
            VStack(alignment: .leading, spacing: 12) {
                deviceRow("Zwift Hub", trainer.link)
                deviceRow("Heart rate", hr.link)
                deviceRow("Zwift Click", click.link)
                if usesPedals { deviceRow("Power pedals", powerMeter.link) }
            }
            if !trainer.link.isConnected {
                Text("Quit Zwift and pedal to wake the Hub.").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func deviceRow(_ name: String, _ link: LinkState) -> some View {
        let connecting = link == .scanning || isConnecting(link)
        let color: Color = link.isConnected ? .green : (connecting ? .yellow : .white.opacity(0.35))
        let status = link.isConnected ? "Connected" : (isConnecting(link) ? "Connecting…" : link == .scanning ? "Searching…" : "Not connected")
        return HStack(spacing: 10) {
            Circle().fill(color).frame(width: 11, height: 11)
                .shadow(color: link.isConnected ? .green.opacity(0.8) : .clear, radius: 4)
            Text(name).font(.system(size: 17, weight: .bold))
            Spacer()
            Text(status).font(.callout).foregroundStyle(link.isConnected ? Theme.text : Theme.subtext)
        }
    }

    private func isConnecting(_ l: LinkState) -> Bool { if case .connecting = l { return true } else { return false } }

    // MARK: Sheets

    private var workoutSheet: some View {
        WorkoutSelectView(player: player, group: group, settings: settings,
                          onCreate: { openBuilder { draft.reset(author: settings.author) } },
                          onEdit: { f in openBuilder { draft.load(f.workout, url: f.url) } },
                          close: { ui.showWorkouts = false })
    }

    /// The builder is its own sheet: close the workout sheet first, then open it.
    private func openBuilder(_ prepare: @escaping () -> Void) {
        ui.showWorkouts = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            prepare()
            ui.showBuilder = true
        }
    }

    /// Pairing plus manual ERG (for testing the trainer without a workout).
    private var equipmentSheet: some View {
        VStack(spacing: 0) {
            PairingView(settings: settings, trainer: trainer, hr: hr, click: click, powerMeter: powerMeter,
                        close: { ui.showPairing = false })
            ergPanel.padding(.horizontal, 24).padding(.bottom, 24)
        }
        .frame(width: 860)
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
    }

    // MARK: ERG

    private var ergPanel: some View {
        HStack(spacing: 18) {
            Toggle(isOn: Binding(get: { trainer.ergEnabled }, set: { trainer.setERG($0) })) {
                Text("ERG").font(Theme.title(26))
            }
            .toggleStyle(.switch)
            .tint(Theme.glow)
            Divider().frame(height: 40).overlay(Theme.panelStroke)
            Button { player.nudge(up: false) } label: {
                Image(systemName: "minus").font(.title.bold()).frame(width: 48, height: 40)
            }
            .buttonStyle(AccentButtonStyle(prominent: false))
            VStack(spacing: 0) {
                Text("TARGET").font(Theme.label).foregroundStyle(Theme.subtext)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(trainer.targetW)").font(Theme.number(44)).monospacedDigit()
                    Text("W").foregroundStyle(Theme.subtext)
                }
                .foregroundStyle(trainer.ergEnabled ? Theme.accent : Theme.subtext)
            }
            .frame(minWidth: 130)
            Button { player.nudge(up: true) } label: {
                Image(systemName: "plus").font(.title.bold()).frame(width: 48, height: 40)
            }
            .buttonStyle(AccentButtonStyle(prominent: false))
            VStack(alignment: .leading, spacing: 4) {
                Text(trainer.ergStatus).foregroundStyle(Theme.subtext).lineLimit(2)
                Text(player.isActive ? "+/− (keys, buttons, Click) change the workout by 1%"
                                     : "↑/↓ or +/− keys, Click buttons · E toggles ERG")
                    .font(.caption).foregroundStyle(Theme.subtext.opacity(0.8))
            }
            Spacer()
            VStack(spacing: 5) {
                Text("STEP (W)").font(Theme.label).foregroundStyle(Theme.subtext)
                PillPicker(label: "Step in watts", selection: $trainer.stepW,
                           options: [1, 5, 10, 25].map { PillOption(value: $0, title: "\($0)") })
            }
            .fixedSize()
            .disabled(player.isActive)
        }
        .card()
    }

    // MARK: START / STOP

    /// Big START before a ride. During a ride it becomes a small STOP in the lower-left corner,
    /// so it can't be hit by accident, and it always asks first.
    @ViewBuilder
    private var startButton: some View {
        if ride.isRecording {
            HStack {
                Button(action: confirmStop) {
                    HStack(spacing: 8) {
                        Image(systemName: "stop.fill")
                        Text("STOP")
                    }
                    .font(Theme.title(20))
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .foregroundStyle(Theme.accent)
                    .background(Color.red.opacity(0.5), in: Capsule())
                    .overlay(Capsule().stroke(Theme.accent.opacity(0.7), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Stop the ride (asks first)")
                Spacer()
            }
            .transition(.scale(scale: 0.3, anchor: .bottomLeading).combined(with: .opacity))
        } else {
            Button(action: start) {
                HStack(spacing: 14) {
                    Image(systemName: "play.fill")
                    Text("START")
                }
                .font(Theme.title(46))
                .frame(maxWidth: .infinity, minHeight: 84)
                .foregroundStyle(Theme.blue)
                .background(
                    RoundedRectangle(cornerRadius: 22)
                        .fill(LinearGradient(colors: [.white, Theme.accent, Theme.glow], startPoint: .top, endPoint: .bottom))
                )
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.accent, lineWidth: 2))
                .shadow(color: Theme.glow.opacity(0.7), radius: 12)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [.command])
            .help("Start recording (and the selected workout)")
            .transition(.scale(scale: 0.3, anchor: .bottomLeading).combined(with: .opacity))
        }
    }

    /// START rides the chosen map (and workout); the clock waits for the rider to set off.
    private func start() { ride.start() }

    private func confirmStop() {
        if ride.state == .waiting { // never set off: just leave the ride screen
            ride.stop(save: false)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Are you sure?"
        alert.informativeText = "This ends the ride. Save writes a .FIT file you can upload to Strava."
        alert.addButton(withTitle: "Keep riding")       // default: Return / Space won't end the ride
        alert.addButton(withTitle: "Stop and save")
        alert.addButton(withTitle: "Stop and discard")
        let choice = alert.runModal()
        guard choice != .alertFirstButtonReturn else { return }
        if choice == .alertThirdButtonReturn {
            // Discarding throws the ride away, so double-check.
            let sure = NSAlert()
            sure.messageText = "Discard this ride?"
            sure.informativeText = "It will not be saved and cannot be recovered."
            sure.addButton(withTitle: "Keep it")
            sure.addButton(withTitle: "Discard")
            guard sure.runModal() == .alertSecondButtonReturn else { return }
        }
        let save = choice == .alertSecondButtonReturn
        let name = player.workout.map { "Bryathlon: \($0.name)" } ?? "Bryathlon Ride"
        ui.lastRideName = name
        player.end()
        withAnimation(.spring(duration: 0.45)) { ride.stop(save: save) }
        if save, let file = ride.lastSaved, strava.isConnected, strava.autoUpload {
            strava.upload(file, name: name)
        }
    }

    /// Strava part of the saved-ride bar: progress, a link to the new activity, retry, or connect.
    @ViewBuilder
    private func stravaStatus(_ file: URL) -> some View {
        let name = ui.lastRideName
        if !strava.isConnected {
            if let why = strava.message {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(why).lineLimit(3).frame(maxWidth: 360, alignment: .leading)
            }
            Button("Connect Strava…") { ui.showStrava = true }.buttonStyle(AccentButtonStyle())
        } else if strava.uploadedFile != file {
            Button("Upload to Strava") { strava.upload(file, name: name) }.buttonStyle(AccentButtonStyle())
        } else {
            switch strava.upload {
            case .idle:
                Button("Upload to Strava") { strava.upload(file, name: name) }.buttonStyle(AccentButtonStyle())
            case .uploading(let text):
                ProgressView().controlSize(.small)
                Text(text).foregroundStyle(Theme.subtext)
            case .done(let url):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("On Strava")
                Button("View activity") { NSWorkspace.shared.open(url) }.buttonStyle(AccentButtonStyle())
            case .failed(let why):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(why).lineLimit(3).frame(maxWidth: 360, alignment: .leading).help(why)
                Button("Retry") { strava.upload(file, name: name) }.buttonStyle(AccentButtonStyle())
            }
        }
    }

    private func savedBar(_ message: String) -> some View {
        HStack {
            Image(systemName: ride.lastSaved == nil ? "info.circle" : "checkmark.circle.fill")
                .foregroundStyle(ride.lastSaved == nil ? Theme.subtext : .green)
            Text(message)
            Spacer()
            if let file = ride.lastSaved {
                stravaStatus(file)
                Button("Show in Finder") { ride.showLastInFinder() }.buttonStyle(AccentButtonStyle(prominent: false))
            }
        }
        .card(padding: 10)
    }
}

/// Home-screen background: a photo (Contents/Resources/HomeBackground.jpg, from assets/home-background.jpg)
/// under a blue-to-dark tint so text and panels stay readable. Falls back to the plain theme gradient.
struct HomeBackdrop: View {
    private static let image: NSImage? = {
        if let url = Bundle.main.url(forResource: "HomeBackground", withExtension: "jpg") { return NSImage(contentsOf: url) }
        // Debug runs from the source tree.
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/home-background.jpg")
        return NSImage(contentsOf: dev.standardizedFileURL)
    }()

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.blue, Theme.blue.opacity(0.92), Theme.deepBlue], startPoint: .top, endPoint: .bottom)
            if let img = Self.image {
                GeometryReader { g in
                    Image(nsImage: img).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height).clipped()
                }
                // Tint: brand blue at the top, darker toward the bottom where the stats and buttons sit.
                LinearGradient(colors: [Theme.deepBlue.opacity(0.55), Theme.deepBlue.opacity(0.62), Color.black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
                // CC BY-SA 4.0 asks for credit; see assets/CREDITS.md.
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text("Mirror Lake, Lake Placid · photo by Fergo22, CC BY-SA 4.0")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                            .padding(6)
                    }
                }
            }
        }
    }
}
