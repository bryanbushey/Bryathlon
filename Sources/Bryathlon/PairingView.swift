import AppKit
import SwiftUI

/// Five sensor boxes: Power, Resistance, Cadence on top; Heart Rate, Control centred below.
struct PairingView: View {
    @ObservedObject var settings: UserSettings
    @ObservedObject var trainer: TrainerConnection
    @ObservedObject var hr: HeartRateMonitor
    @ObservedObject var click: ClickConnection
    @ObservedObject var powerMeter: PowerMeterConnection
    let close: () -> Void

    private let boxWidth: CGFloat = 224 // + 28 card padding = 252 per box; 3 boxes fit an 860 pt sheet

    var body: some View {
        VStack(spacing: 12) {
            SheetHeader(title: "Pair devices", systemImage: "powerplug.fill", close: close)
            Text("Quit Zwift and Zwift Companion first: only one app can hold each device.")
                .font(.callout).foregroundStyle(Theme.subtext)

            HStack(alignment: .top, spacing: 12) {
                powerBox
                resistanceBox
                cadenceBox
            }
            HStack(alignment: .top, spacing: 12) {
                heartRateBox
                controlBox
            }
            .frame(maxWidth: .infinity) // centred under the top row

            diagnostics
        }
        .padding(20)
        .frame(width: 860)
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    // MARK: Boxes

    private var powerBox: some View {
        SensorBox(title: "Power", systemImage: "bolt.fill", width: boxWidth,
                  live: live(settings.powerSource == .powerMeter ? powerMeter.currentPower : trainer.powerW, "W")) {
            SourcePicker(selection: $settings.powerSource)
            if settings.powerSource == .powerMeter {
                DeviceControls(device: powerMeter, emptyHint: "Pedal to wake the pedals, then scan.")
            } else {
                hubNote
            }
        }
    }

    private var resistanceBox: some View {
        SensorBox(title: "Resistance", systemImage: "dial.medium.fill", width: boxWidth,
                  live: trainer.link.isConnected ? (trainer.ergEnabled ? "ERG \(trainer.targetW) W" : "ERG off") : nil) {
            Text("Controllable trainer (ERG)").font(.caption).foregroundStyle(Theme.subtext)
            DeviceControls(device: trainer, emptyHint: "Pedal to wake the Hub.")
        }
    }

    private var cadenceBox: some View {
        SensorBox(title: "Cadence", systemImage: "arrow.triangle.2.circlepath", width: boxWidth,
                  live: live((settings.cadenceSource == .powerMeter ? powerMeter.currentCadence : trainer.cadenceRpm)
                                .map { Int($0.rounded()) }, "rpm")) {
            SourcePicker(selection: $settings.cadenceSource)
            if settings.cadenceSource == .powerMeter {
                Text(powerMeter.link.isConnected ? "From \(powerMeter.link.label.replacingOccurrences(of: "Connected: ", with: ""))"
                                                 : "Pair the power meter in the Power box.")
                    .font(.caption).foregroundStyle(Theme.subtext)
            } else {
                hubNote
            }
        }
    }

    private var heartRateBox: some View {
        SensorBox(title: "Heart Rate", systemImage: "heart.fill", width: boxWidth,
                  live: live(hr.currentBpm ?? trainer.heartRateBpm, "bpm")) {
            DeviceControls(device: hr, emptyHint: "Put the strap on (wet the contacts).")
            if let b = hr.batteryPercent, hr.link.isConnected {
                Text("Strap battery \(b)%").font(.caption).foregroundStyle(Theme.subtext)
            }
        }
    }

    private var controlBox: some View {
        SensorBox(title: "Control", systemImage: "plusminus.circle.fill", width: boxWidth,
                  live: click.link.isConnected ? (click.handshakeDone ? "Ready" : "Handshaking…") : nil) {
            Text("Zwift Click: +/− buttons").font(.caption).foregroundStyle(Theme.subtext)
            DeviceControls(device: click, emptyHint: "Press a button to wake the Click.")
            if let b = click.batteryPercent, click.link.isConnected {
                Text("Click battery \(b)%").font(.caption).foregroundStyle(Theme.subtext)
            }
            if let p = click.lastPress {
                Text("Last press: \(p.button == .plus ? "+" : "−") at \(p.at.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(Theme.glow)
            }
        }
    }

    private var hubNote: some View {
        Text(trainer.link.isConnected ? "Using the Zwift Hub (paired under Resistance)."
                                      : "Pair the Zwift Hub under Resistance.")
            .font(.caption).foregroundStyle(Theme.subtext)
    }

    private func live(_ v: Int?, _ unit: String) -> String? { v.map { "\($0) \(unit)" } }

    // MARK: Diagnostics

    private var diagnostics: some View {
        DisclosureGroup("Diagnostics") {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    LabeledContent("Trainer features", value: trainer.featuresText)
                    LabeledContent("Power range", value: trainer.powerRangeText)
                    LabeledContent("Machine status", value: trainer.machineStatus)
                    LabeledContent("Last trainer packet", value: trainer.lastRawHex.isEmpty ? "—" : trainer.lastRawHex)
                }
                .font(.caption)
                HStack {
                    Text("Click log (\(click.log.count))").font(.caption.bold())
                    Button("Copy log") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(click.log.joined(separator: "\n"), forType: .string)
                    }
                    Button("Clear") { click.clearLog() }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(click.log.enumerated().reversed()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 110)
                .background(.black.opacity(0.15))
            }
            .padding(.top, 6)
        }
        .card(padding: 10)
    }
}

/// One sensor tile.
struct SensorBox<Content: View>: View {
    let title: String
    let systemImage: String
    let width: CGFloat
    let live: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: systemImage).font(.title3).foregroundStyle(Theme.accent)
                Text(title).font(Theme.title(20)).lineLimit(1).fixedSize()
                Spacer()
                if let live {
                    Text(live).font(Theme.number(14)).lineLimit(1).foregroundStyle(Theme.glow)
                }
            }
            content()
            Spacer(minLength: 0)
        }
        .frame(width: width, alignment: .leading)
        .frame(minHeight: 128, alignment: .top)
        .card()
    }
}

struct SourcePicker: View {
    @Binding var selection: SensorSource
    var body: some View {
        PillPicker(label: "Source", selection: $selection,
                   options: SensorSource.allCases.map { PillOption(value: $0, title: $0.label) }, fill: true)
    }
}

/// Scan / connect / disconnect / forget for any device.
struct DeviceControls<D: PairableDevice>: View {
    @ObservedObject var device: D
    let emptyHint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(device.link.label).font(.callout).lineLimit(2)
            }
            if case .scanning = device.link {
                if device.found.isEmpty {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(emptyHint).font(.caption) }
                        .foregroundStyle(Theme.subtext)
                }
                ForEach(device.found) { d in
                    Button { device.connect(d.id) } label: {
                        HStack {
                            Text(d.name).lineLimit(1)
                            Spacer()
                            Text("\(d.rssi) dBm").font(.caption).foregroundStyle(Theme.blue.opacity(0.7))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AccentButtonStyle())
                }
            }
            HStack {
                switch device.link {
                case .connected, .connecting:
                    Button("Disconnect") { device.disconnect() }.buttonStyle(AccentButtonStyle(prominent: false))
                case .scanning:
                    Button("Stop scan") { device.stopScan() }.buttonStyle(AccentButtonStyle(prominent: false))
                case .idle:
                    Button("Scan") { device.startScan() }.buttonStyle(AccentButtonStyle())
                case .bluetoothOff:
                    EmptyView()
                }
                if device.hasSaved {
                    Button("Forget") { device.forget() }.buttonStyle(AccentButtonStyle(prominent: false))
                }
            }
        }
    }

    private var color: Color {
        switch device.link {
        case .connected: return .green
        case .connecting, .scanning: return .yellow
        case .idle: return .white.opacity(0.4)
        case .bluetoothOff: return .red
        }
    }
}
