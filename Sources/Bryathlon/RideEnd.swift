import SwiftUI
import TrainerCore

/// The name the rider gave each saved ride, kept in ride-names.json beside the .FIT files (a .FIT has no field Strava
/// reads a title from). Also remembers a ride whose end pop-up was still open, so it turns up again if the app closed.
@MainActor
enum RideNames {
    private struct Log: Codable {
        var names: [String: String] = [:]   // file name: title
        var unfinished: String?
    }

    static let standard = "Bryathlon Ride"
    private static var file: URL { RideRecorder.ridesFolder.appendingPathComponent("ride-names.json") }
    private static var log: Log = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Log.self, from: $0) } ?? Log()

    static func name(of ride: URL) -> String { log.names[ride.lastPathComponent] ?? standard }

    static func set(_ name: String, for ride: URL, unfinished: Bool) {
        log.names[ride.lastPathComponent] = name
        log.unfinished = unfinished ? ride.lastPathComponent : nil
        write()
    }

    static func clearUnfinished() {
        guard log.unfinished != nil else { return }
        log.unfinished = nil
        write()
    }

    /// The ride that was waiting in the pop-up when the app last closed, if its file is still there.
    static func takeUnfinished() -> URL? {
        guard let name = log.unfinished else { return nil }
        clearUnfinished()
        let url = RideRecorder.ridesFolder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func write() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(log).write(to: file, options: .atomic)
    }
}

/// Whether the pop-up is asking about Discard (no @State macro with Command Line Tools).
@MainActor
final class DiscardQuestion: ObservableObject {
    @Published var asking = false
}

/// The pop-up STOP opens over the paused ride: name it, then a big SAVE, or the small Discard / Keep riding.
struct RideEndPopup: View {
    @ObservedObject var ride: RideRecorder
    @ObservedObject var settings: UserSettings
    @ObservedObject var strava: StravaAccount
    let finish: (_ save: Bool) -> Void
    @StateObject private var question = DiscardQuestion()
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .contentShape(Rectangle()).onTapGesture {}      // clicks don't reach the ride behind
            Group {
                if question.asking { discardQuestion } else { main }
            }
            .padding(30)
            .frame(width: 560)
            .background(LinearGradient(colors: [Theme.blue, Theme.deepBlue], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.accent.opacity(0.6), lineWidth: 2))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
        }
        .foregroundStyle(Theme.text)
    }

    private var main: some View {
        VStack(spacing: 20) {
            Text("RIDE DONE").font(Theme.title(44))
                .foregroundStyle(LinearGradient(colors: [.white, Theme.accent, Theme.glow], startPoint: .top, endPoint: .bottom))
            stats
            VStack(alignment: .leading, spacing: 7) {
                Text("RIDE NAME").font(Theme.label).foregroundStyle(Theme.glow)
                HStack(spacing: 10) {
                    TextField(ride.defaultTitle(), text: $ride.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 21, weight: .bold))
                        .focused($typing)
                        .onSubmit { finish(true) }
                        .accessibilityLabel("Ride name")
                    Image(systemName: "pencil").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.glow)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(typing ? Theme.glow : Theme.panelStroke, lineWidth: typing ? 2 : 1))
                Text(note).font(.callout).foregroundStyle(Theme.subtext)
            }
            if let e = ride.saveError {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold)).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
            }
            bigButton("SAVE", "checkmark") { finish(true) }.keyboardShortcut(.defaultAction)
            HStack {
                smallButton("Keep riding") { ride.keepRiding() }.keyboardShortcut(.cancelAction)
                Spacer()
                smallButton("Discard") { question.asking = true }
            }
        }
        .onAppear { typing = true }
    }

    /// Discard asks once more. Its button sits on the other side, so a double press on Discard can't reach it.
    private var discardQuestion: some View {
        VStack(spacing: 20) {
            Text("DISCARD THIS RIDE?").font(Theme.title(36))
            stats
            Text("It won't be kept in Bryathlon or sent to Strava. The ride file goes to the Trash.")
                .font(.callout).foregroundStyle(Theme.subtext)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            bigButton("GO BACK", "arrow.uturn.backward") { question.asking = false }.keyboardShortcut(.cancelAction)
            HStack {
                smallButton("Yes, discard it", red: true) { finish(false) }
                Spacer()
            }
        }
    }

    private var note: String {
        guard strava.isConnected else { return "Saved on this Mac. Connect Strava to upload it." }
        return strava.autoUpload ? "This is also its name on Strava." : "Saved on this Mac. Upload it afterwards under this name."
    }

    private var stats: some View {
        let distance = settings.distanceText(ride.distanceM)
        return HStack(spacing: 0) {
            stat(WorkoutPanel.clock(Int(ride.elapsed)), "TIME")
            stat("\(distance.0) \(distance.1)", "DISTANCE")
            stat(ride.avgPower.map { "\($0) W" } ?? "–", "AVG POWER")
            stat(settings.imperial ? String(format: "%.0f ft", ride.climbedM * 3.281) : String(format: "%.0f m", ride.climbedM), "CLIMBED")
        }
        .padding(.vertical, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(Theme.number(23)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.subtext)
        }
        .frame(maxWidth: .infinity)
    }

    private func bigButton(_ text: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 26, weight: .black))
                Text(text)
            }
            .font(Theme.title(40))
            .frame(maxWidth: .infinity, minHeight: 78)
            .foregroundStyle(Theme.blue)
            .background(RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [.white, Theme.accent, Theme.glow], startPoint: .top, endPoint: .bottom)))
            .shadow(color: Theme.glow.opacity(0.6), radius: 10)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    private func smallButton(_ text: String, red: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(red ? .white : Theme.accent)
                .background(red ? Color.red.opacity(0.65) : Color.black.opacity(0.22), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
