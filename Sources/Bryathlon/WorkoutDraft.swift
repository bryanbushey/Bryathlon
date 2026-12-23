import AppKit
import Foundation
import TrainerCore

/// The workout being built or edited in the builder.
@MainActor
final class WorkoutDraft: ObservableObject {
    @Published var name = "New Workout"
    @Published var description = ""
    @Published var author = ""
    @Published private(set) var blocks: [BuilderBlock] = []
    @Published var selectedID: UUID?
    @Published var showWatts = true
    @Published var error: String?
    private(set) var sourceURL: URL?

    static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BikeTrain/workouts")

    var segments: [WorkoutSegment] { blocks.flatMap(\.segments) }
    var totalDuration: Int { blocks.reduce(0) { $0 + $1.duration } }
    var selectedIndex: Int? { blocks.firstIndex { $0.id == selectedID } }

    func reset(author: String) {
        name = "New Workout"; description = ""; self.author = author
        blocks = []; selectedID = nil; sourceURL = nil; error = nil
    }

    /// Edit an existing workout. Repeating on/off pairs become one Intervals block again.
    func load(_ w: Workout, url: URL? = nil) {
        name = w.name; description = w.description; author = w.author
        sourceURL = url; selectedID = nil; error = nil
        var out: [BuilderBlock] = []
        let s = w.segments
        var i = 0
        while i < s.count {
            if i + 3 < s.count, case .steady(let onP) = s[i].kind, case .steady(let offP) = s[i + 1].kind {
                var reps = 1
                while i + 2 * reps + 1 < s.count, s[i + 2 * reps] == s[i], s[i + 2 * reps + 1] == s[i + 1] { reps += 1 }
                if reps >= 2 {
                    out.append(.init(.intervals(repeats: reps, onDuration: s[i].duration, offDuration: s[i + 1].duration,
                                                onPower: onP, offPower: offP)))
                    i += 2 * reps
                    continue
                }
            }
            switch s[i].kind {
            case .steady(let p): out.append(.init(.steady(duration: s[i].duration, power: p)))
            case .ramp(let a, let b): out.append(.init(.ramp(duration: s[i].duration, from: a, to: b)))
            case .freeRide: out.append(.init(.freeRide(duration: s[i].duration)))
            }
            i += 1
        }
        blocks = out
    }

    // MARK: Editing

    func insert(_ preset: BuilderBlock.Preset, at index: Int? = nil) {
        let b = preset.block
        blocks.insert(b, at: min(index ?? blocks.count, blocks.count))
        selectedID = b.id
    }

    func move(_ id: UUID, to index: Int) {
        guard let from = blocks.firstIndex(where: { $0.id == id }) else { return }
        let b = blocks.remove(at: from)
        let target = index > from ? index - 1 : index
        blocks.insert(b, at: min(max(target, 0), blocks.count))
    }

    func remove(_ id: UUID) {
        blocks.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }

    func duplicateSelected() {
        guard let i = selectedIndex else { return }
        let copy = BuilderBlock(blocks[i].kind)
        blocks.insert(copy, at: i + 1)
        selectedID = copy.id
    }

    func update(_ id: UUID, _ change: (inout BuilderBlock.Kind) -> Void) {
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        var k = blocks[i].kind
        change(&k)
        blocks[i].kind = k
    }

    /// Handles a drop payload: "preset:z3" (new block) or "block:<uuid>" (move).
    func drop(_ payload: String, at index: Int) {
        if payload.hasPrefix("preset:"), let p = BuilderBlock.Preset(rawValue: String(payload.dropFirst(7))) {
            insert(p, at: index)
        } else if payload.hasPrefix("block:"), let id = UUID(uuidString: String(payload.dropFirst(6))) {
            move(id, to: index)
        }
    }

    // MARK: Saving

    /// Writes the .zwo into Documents/BikeTrain/workouts. Returns the file URL, or nil if cancelled/failed.
    func save() -> URL? {
        error = nil
        guard !blocks.isEmpty else { error = "Add at least one block."; return nil }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { error = "Give the workout a name."; return nil }
        let url = Self.folder.appendingPathComponent(ZWOWriter.fileName(for: trimmed))
        if FileManager.default.fileExists(atPath: url.path), url.standardizedFileURL != sourceURL?.standardizedFileURL {
            let a = NSAlert()
            a.messageText = "Replace “\(url.lastPathComponent)”?"
            a.informativeText = "A workout file with this name already exists."
            a.addButton(withTitle: "Replace")
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
        }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let xml = ZWOWriter.xml(name: trimmed, description: description, author: author, blocks: blocks)
            try xml.write(to: url, atomically: true, encoding: .utf8)
            sourceURL = url
            return url
        } catch {
            self.error = "Could not save: \(error.localizedDescription)"
            return nil
        }
    }
}
