import AppKit
import SwiftUI
import TrainerCore

/// Search text for the workout picker (no @State macro with Command Line Tools).
@MainActor
final class WorkoutSearch: ObservableObject {
    @Published var text = ""
}

/// Home → Workout: ride type (solo or group pacer ride), then a searchable list of workouts.
/// Each workout has a ⋮ menu (edit, show in Finder, delete).
struct WorkoutSelectView: View {
    @ObservedObject var player: WorkoutPlayer
    @ObservedObject var group: GroupRide
    @ObservedObject var settings: UserSettings
    let onCreate: () -> Void
    let onEdit: (WorkoutFile) -> Void
    let close: () -> Void
    @StateObject private var search = WorkoutSearch()

    private var results: [WorkoutFile] {
        let q = search.text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return player.library }
        return player.library.filter { $0.workout.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Select workout", systemImage: "list.bullet.rectangle.portrait", close: close)
            HStack {
                rideType
                Spacer()
                if !group.enabled { screenChoice }
            }
            if group.enabled {
                groupSetup
            } else {
                searchBar
                list
                footer
            }
            if let m = player.message {
                Text(m).font(.callout).foregroundStyle(.orange)
            }
        }
        .padding(24)
        .frame(width: 760, height: group.enabled ? nil : 640)
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    // MARK: Ride type

    private var rideType: some View {
        PillPicker(label: "Ride type", selection: $group.enabled,
                   options: [PillOption(value: false, title: "Solo", systemImage: "person.fill"),
                             PillOption(value: true, title: "Group pacer ride", systemImage: "person.3.fill")])
    }

    /// What to look at during a workout. Free rides always use the 3D world: there is no structure to show.
    private var screenChoice: some View {
        HStack(spacing: 10) {
            Text("SCREEN").font(Theme.label).foregroundStyle(Theme.subtext)
            // A free ride is always the 3D world, so show that one lit whatever was chosen for workouts.
            PillPicker(label: "Screen", selection: Binding(get: { settings.dataOnly && player.selected != nil },
                                                           set: { settings.dataOnly = $0 }),
                       options: [PillOption(value: false, title: "3D world", systemImage: "mountain.2.fill"),
                                 PillOption(value: true, title: "Data only", systemImage: "chart.bar.fill")])
        }
        .disabled(player.selected == nil)
        .help(player.selected == nil ? "Pick a workout to use the data-only screen" : "Data only: goal power and workout structure, no 3D world")
    }

    private var groupSetup: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text("PACER").font(Theme.label).foregroundStyle(Theme.subtext)
                stepButton("minus") { group.changePace(faster: false) }
                Text(String(format: "%.1f", group.pacerWkg)).font(Theme.number(44)).monospacedDigit().frame(minWidth: 80)
                Text("W/kg").font(.title3.bold()).foregroundStyle(Theme.subtext)
                stepButton("plus") { group.changePace(faster: true) }
                Spacer()
                Text("≈ \(Int((group.pacerWkg * settings.weightKg).rounded())) W at your weight")
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.glow)
            }
            Text("Ride with 19 riders behind a bright blue pacer holding this W/kg. Sit in for the draft. Pogi is out there too, and he's hunting you. No workout or ERG target: Click +/− shifts the 24 gears of a Canyon Endurace.")
                .font(.callout).foregroundStyle(Theme.subtext).fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title2.bold()).frame(width: 44, height: 36)
        }
        .buttonStyle(AccentButtonStyle(prominent: false))
    }

    // MARK: Search + list

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.subtext)
            TextField("Search workouts", text: $search.text)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
            if !search.text.isEmpty {
                Button { search.text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.subtext)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.panelStroke, lineWidth: 1))
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if search.text.isEmpty { freeRideRow }
                ForEach(results) { f in row(f) }
                if results.isEmpty && !search.text.isEmpty {
                    Text("No workouts match “\(search.text)”.").foregroundStyle(Theme.subtext).padding(.top, 20)
                }
            }
            .padding(2)
        }
        .frame(maxHeight: .infinity)
    }

    private var freeRideRow: some View {
        let on = player.selected == nil
        return Button { player.select(nil) } label: {
            HStack(spacing: 12) {
                Image(systemName: "bicycle").font(.title3).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Free ride").font(.headline)
                    Text("No workout. The trainer feels the hills.").font(.caption).foregroundStyle(Theme.subtext)
                }
                Spacer()
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white).font(.title3) }
            }
            .rowStyle(selected: on)
        }
        .buttonStyle(.plain)
    }

    private func row(_ f: WorkoutFile) -> some View {
        let on = player.selected?.url == f.url
        let w = f.workout
        return HStack(spacing: 12) {
            Button { player.select(f) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(w.name).font(.headline).lineLimit(1)
                        Text("\(WorkoutPanel.clock(w.totalDuration)) · \(WorkoutPanel.stressPoints(w)) stress pts · \(w.segments.count) blocks")
                            .font(.caption).foregroundStyle(Theme.subtext)
                    }
                    .frame(width: 290, alignment: .leading)
                    WorkoutProfile(segments: w.segments, elapsed: 0, showMarker: false).frame(height: 34)
                    if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white).font(.title3) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button("Edit…") { onEdit(f) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete(f) }
            } label: {
                Image(systemName: "ellipsis").rotationEffect(.degrees(90))
                    .font(.system(size: 16, weight: .bold)).frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Edit, show in Finder or delete")
        }
        .rowStyle(selected: on)
    }

    private func confirmDelete(_ f: WorkoutFile) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(f.workout.name)”?"
        alert.informativeText = "The file \(f.url.lastPathComponent) moves to the Trash. You can put it back from there."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Move to Trash")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        player.delete(f)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(action: onCreate) { Label("Create workout", systemImage: "plus.square.on.square") }
                .buttonStyle(AccentButtonStyle())
            Button("Open .zwo file…") { player.openFile() }.buttonStyle(AccentButtonStyle(prominent: false))
            Button("Reload") { player.reloadLibrary() }.buttonStyle(AccentButtonStyle(prominent: false))
            Spacer()
            Text("\(player.library.count) workouts").font(.caption).foregroundStyle(Theme.subtext)
        }
    }
}

private extension View {
    func rowStyle(selected: Bool) -> some View {
        padding(.horizontal, 14).padding(.vertical, 10)
            .background(selected ? Theme.selected : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.glow : Color.clear, lineWidth: 1.5))
    }
}
