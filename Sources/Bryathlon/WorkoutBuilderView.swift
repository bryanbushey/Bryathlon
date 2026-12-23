import SwiftUI
import TrainerCore

/// Zwift-style workout editor: drag zone blocks from the right onto the graph, click a block to edit
/// its watts and time, drag blocks to reorder or onto the bin to delete.
struct WorkoutBuilderView: View {
    @ObservedObject var draft: WorkoutDraft
    @ObservedObject var settings: UserSettings
    let onSaved: (URL) -> Void
    let close: () -> Void

    /// Height scale of the graph, as a fraction of FTP.
    private let peak = 1.6

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) {
                    infoRow
                    graph
                    footerStats
                    editor
                }
                palette
            }
            .padding(18)
        }
        .frame(width: 1120, height: 780)
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    // MARK: Header (name)

    private var header: some View {
        HStack(spacing: 14) {
            Button(action: close) {
                Image(systemName: "arrow.left").font(.title2.bold()).frame(width: 40, height: 34)
            }
            .buttonStyle(AccentButtonStyle())
            .keyboardShortcut(.cancelAction)
            Spacer()
            TextField("Workout name", text: $draft.name)
                .textFieldStyle(.plain)
                .font(Theme.title(34))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
                .overlay(alignment: .trailing) {
                    Image(systemName: "square.and.pencil").font(.title3).foregroundStyle(Theme.glow).offset(x: 30)
                }
                .help("Click to edit the workout name")
            Spacer()
            Button {
                if let url = draft.save() { onSaved(url) }
            } label: {
                Text("Save").font(Theme.title(24)).padding(.horizontal, 22)
            }
            .buttonStyle(AccentButtonStyle())
            .keyboardShortcut("s", modifiers: [.command])
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.black.opacity(0.25))
    }

    private var infoRow: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("DESCRIPTION").font(Theme.label).foregroundStyle(Theme.glow)
                TextEditor(text: $draft.description)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                    .frame(height: 64)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("AUTHOR").font(Theme.label).foregroundStyle(Theme.glow)
                TextField("Author", text: $draft.author).textFieldStyle(.roundedBorder)
                if let e = draft.error { Text(e).foregroundStyle(.orange).font(.callout) }
            }
            .frame(width: 260)
        }
        .card(padding: 12)
    }

    // MARK: Graph

    private var timelineSeconds: Int { max(draft.totalDuration, 1800) }

    private var graph: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let plotW = geo.size.width - 34
                let h = geo.size.height
                ZStack(alignment: .bottomLeading) {
                    zoneGrid(height: h)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(draft.blocks) { block in
                            blockView(block, width: width(of: block, plotW: plotW), height: h)
                        }
                        if draft.blocks.isEmpty {
                            Text("Drag blocks from the right onto the graph (or click them) to build your workout")
                                .font(Theme.title(20)).foregroundStyle(Theme.glow.opacity(0.8))
                                .frame(width: plotW, height: h)
                        }
                    }
                    .padding(.leading, 34)
                }
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { items, location in
                    guard let payload = items.first else { return false }
                    draft.drop(payload, at: insertIndex(atX: location.x - 34, plotW: plotW))
                    return true
                }
            }
            .frame(height: 250)
            timeAxis
        }
        .card(padding: 12)
    }

    private func width(of b: BuilderBlock, plotW: CGFloat) -> CGFloat {
        max(CGFloat(b.duration) / CGFloat(timelineSeconds) * plotW - 2, 10)
    }

    private func insertIndex(atX x: CGFloat, plotW: CGFloat) -> Int {
        var edge: CGFloat = 0
        for (i, b) in draft.blocks.enumerated() {
            let w = width(of: b, plotW: plotW) + 2
            if x < edge + w / 2 { return i }
            edge += w
        }
        return draft.blocks.count
    }

    private func zoneGrid(height h: CGFloat) -> some View {
        let lines: [(String, Double)] = [("Z1", 0.30), ("Z2", 0.68), ("Z3", 0.83), ("Z4", 0.97), ("Z5", 1.12), ("Z6", 1.38)]
        return ZStack(alignment: .topLeading) {
            ForEach(lines, id: \.0) { name, p in
                let y = h - CGFloat(p / peak) * h
                Text(name).font(.caption.bold()).foregroundStyle(Theme.subtext).offset(x: 2, y: y - 8)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1).offset(x: 34, y: y)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func blockView(_ b: BuilderBlock, width w: CGFloat, height h: CGFloat) -> some View {
        let selected = draft.selectedID == b.id
        return ZStack(alignment: .top) {
            Canvas { ctx, size in
                ProfilePainter.draw(b.segments, in: CGRect(origin: .zero, size: size), peak: peak, ctx: ctx)
            }
            if w > 46 {
                Text(blockLabel(b))
                    .font(.system(size: 10, weight: .bold)).multilineTextAlignment(.center)
                    .foregroundStyle(.white).shadow(radius: 2)
                    .padding(.top, 4)
            }
        }
        .frame(width: w, height: h)
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Theme.accent : .clear, lineWidth: 3))
        .contentShape(Rectangle())
        .onTapGesture { draft.selectedID = b.id }
        .draggable("block:\(b.id.uuidString)") {
            Text(blockLabel(b)).padding(6).background(Theme.blue, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func blockLabel(_ b: BuilderBlock) -> String {
        let t = WorkoutPanel.clock(b.duration)
        switch b.kind {
        case .steady(_, let p): return "\(powerText(p))\n\(t)"
        case .ramp(_, let a, let z): return "\(powerText(a))→\(powerText(z))\n\(t)"
        case .intervals(let r, _, _, let on, let off): return "\(r)× \(powerText(on))/\(powerText(off))\n\(t)"
        case .freeRide: return "Free\n\(t)"
        }
    }

    private func powerText(_ p: Double) -> String {
        draft.showWatts ? "\(watts(p))W" : "\(Int((p * 100).rounded()))%"
    }

    private func watts(_ p: Double) -> Int { Int((p * Double(settings.ftp)).rounded()) }

    private var timeAxis: some View {
        HStack {
            ForEach(0..<5) { i in
                Text(WorkoutPanel.clock(timelineSeconds * i / 4)).font(.caption).foregroundStyle(Theme.subtext)
                if i < 4 { Spacer() }
            }
        }
        .padding(.leading, 34)
    }

    private var footerStats: some View {
        HStack(spacing: 24) {
            PillPicker(label: "Show power as", selection: $draft.showWatts,
                       options: [PillOption(value: true, title: "Watts"), PillOption(value: false, title: "% FTP")])
            Text("Stress Points: \(WorkoutPanel.stressPoints(draft.segments))").font(.headline)
            Spacer()
            Text("WORKOUT DURATION \(WorkoutPanel.clock(draft.totalDuration))").font(Theme.title(20))
            trash
        }
    }

    private var trash: some View {
        Image(systemName: "trash.fill")
            .font(.title2)
            .frame(width: 46, height: 40)
            .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            .help("Drag a block here to delete it")
            .dropDestination(for: String.self) { items, _ in
                guard let p = items.first, p.hasPrefix("block:"), let id = UUID(uuidString: String(p.dropFirst(6))) else { return false }
                draft.remove(id)
                return true
            }
    }

    // MARK: Editor for the selected block

    @ViewBuilder
    private var editor: some View {
        if let i = draft.selectedIndex {
            let b = draft.blocks[i]
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("BLOCK \(i + 1) · \(kindName(b.kind))").font(Theme.label).foregroundStyle(Theme.glow)
                    Spacer()
                    Button("◀ Move left") { draft.move(b.id, to: i - 1) }.disabled(i == 0)
                        .buttonStyle(AccentButtonStyle(prominent: false))
                    Button("Move right ▶") { draft.move(b.id, to: i + 2) }.disabled(i == draft.blocks.count - 1)
                        .buttonStyle(AccentButtonStyle(prominent: false))
                    Button("Duplicate") { draft.duplicateSelected() }.buttonStyle(AccentButtonStyle(prominent: false))
                    Button("Delete") { draft.remove(b.id) }.buttonStyle(AccentButtonStyle(prominent: false))
                }
                HStack(spacing: 22) { fields(for: b) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 12)
        } else {
            Text("Click a block to change its watts and time.")
                .foregroundStyle(Theme.subtext)
                .frame(maxWidth: .infinity, minHeight: 60)
                .card(padding: 12)
        }
    }

    private func kindName(_ k: BuilderBlock.Kind) -> String {
        switch k {
        case .steady: return "STEADY"
        case .ramp(_, let a, let b): return b >= a ? "WARM UP / RAMP" : "COOL DOWN"
        case .intervals: return "INTERVALS"
        case .freeRide: return "FREE RIDE"
        }
    }

    @ViewBuilder
    private func fields(for b: BuilderBlock) -> some View {
        let id = b.id
        switch b.kind {
        case .steady:
            durationField("Time", id: id, get: { if case .steady(let d, _) = $0 { d } else { 0 } },
                          set: { k, v in if case .steady(_, let p) = k { k = .steady(duration: v, power: p) } })
            powerField("Power", id: id, get: { if case .steady(_, let p) = $0 { p } else { 0 } },
                       set: { k, v in if case .steady(let d, _) = k { k = .steady(duration: d, power: v) } })
        case .ramp:
            durationField("Time", id: id, get: { if case .ramp(let d, _, _) = $0 { d } else { 0 } },
                          set: { k, v in if case .ramp(_, let a, let z) = k { k = .ramp(duration: v, from: a, to: z) } })
            powerField("Start", id: id, get: { if case .ramp(_, let a, _) = $0 { a } else { 0 } },
                       set: { k, v in if case .ramp(let d, _, let z) = k { k = .ramp(duration: d, from: v, to: z) } })
            powerField("End", id: id, get: { if case .ramp(_, _, let z) = $0 { z } else { 0 } },
                       set: { k, v in if case .ramp(let d, let a, _) = k { k = .ramp(duration: d, from: a, to: v) } })
        case .intervals:
            intField("Repeats", id: id, get: { if case .intervals(let r, _, _, _, _) = $0 { r } else { 1 } },
                     set: { k, v in if case .intervals(_, let on, let off, let onP, let offP) = k {
                         k = .intervals(repeats: max(v, 1), onDuration: on, offDuration: off, onPower: onP, offPower: offP) } })
            durationField("On time", id: id, get: { if case .intervals(_, let on, _, _, _) = $0 { on } else { 0 } },
                          set: { k, v in if case .intervals(let r, _, let off, let onP, let offP) = k {
                              k = .intervals(repeats: r, onDuration: v, offDuration: off, onPower: onP, offPower: offP) } })
            powerField("On power", id: id, get: { if case .intervals(_, _, _, let onP, _) = $0 { onP } else { 0 } },
                       set: { k, v in if case .intervals(let r, let on, let off, _, let offP) = k {
                           k = .intervals(repeats: r, onDuration: on, offDuration: off, onPower: v, offPower: offP) } })
            durationField("Off time", id: id, get: { if case .intervals(_, _, let off, _, _) = $0 { off } else { 0 } },
                          set: { k, v in if case .intervals(let r, let on, _, let onP, let offP) = k {
                              k = .intervals(repeats: r, onDuration: on, offDuration: v, onPower: onP, offPower: offP) } })
            powerField("Off power", id: id, get: { if case .intervals(_, _, _, _, let offP) = $0 { offP } else { 0 } },
                       set: { k, v in if case .intervals(let r, let on, let off, let onP, _) = k {
                           k = .intervals(repeats: r, onDuration: on, offDuration: off, onPower: onP, offPower: v) } })
        case .freeRide:
            durationField("Time", id: id, get: { if case .freeRide(let d) = $0 { d } else { 0 } },
                          set: { k, v in k = .freeRide(duration: v) })
            Text("ERG is off during free ride.").foregroundStyle(Theme.subtext)
        }
    }

    private func kind(_ id: UUID) -> BuilderBlock.Kind? { draft.blocks.first { $0.id == id }?.kind }

    /// mm:ss as two number fields.
    private func durationField(_ label: String, id: UUID, get: @escaping (BuilderBlock.Kind) -> Int,
                               set: @escaping (inout BuilderBlock.Kind, Int) -> Void) -> some View {
        let total = Binding<Int>(get: { kind(id).map(get) ?? 0 },
                                 set: { v in draft.update(id) { set(&$0, max(v, 5)) } })
        let minutes = Binding<Int>(get: { total.wrappedValue / 60 }, set: { total.wrappedValue = $0 * 60 + total.wrappedValue % 60 })
        let seconds = Binding<Int>(get: { total.wrappedValue % 60 },
                                   set: { total.wrappedValue = total.wrappedValue / 60 * 60 + min(max($0, 0), 59) })
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.bold()).foregroundStyle(Theme.subtext)
            HStack(spacing: 4) {
                TextField("", value: minutes, format: .number).frame(width: 44).multilineTextAlignment(.trailing)
                Text("min")
                TextField("", value: seconds, format: .number).frame(width: 36).multilineTextAlignment(.trailing)
                Text("s")
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    /// Watts and % FTP side by side; editing either updates the other.
    private func powerField(_ label: String, id: UUID, get: @escaping (BuilderBlock.Kind) -> Double,
                            set: @escaping (inout BuilderBlock.Kind, Double) -> Void) -> some View {
        let ftp = Double(settings.ftp)
        let w = Binding<Int>(get: { Int(((kind(id).map(get) ?? 0) * ftp).rounded()) },
                             set: { v in draft.update(id) { set(&$0, min(max(Double(v), 0), 2000) / ftp) } })
        let pct = Binding<Int>(get: { Int(((kind(id).map(get) ?? 0) * 100).rounded()) },
                               set: { v in draft.update(id) { set(&$0, Double(min(max(v, 0), 400)) / 100) } })
        let current = kind(id).map(get) ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(Theme.zoneColor(current)).frame(width: 9, height: 9)
                Text(label).font(.caption.bold()).foregroundStyle(Theme.subtext)
            }
            HStack(spacing: 4) {
                TextField("", value: w, format: .number).frame(width: 56).multilineTextAlignment(.trailing)
                Text("W")
                TextField("", value: pct, format: .number).frame(width: 46).multilineTextAlignment(.trailing)
                Text("%")
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    private func intField(_ label: String, id: UUID, get: @escaping (BuilderBlock.Kind) -> Int,
                          set: @escaping (inout BuilderBlock.Kind, Int) -> Void) -> some View {
        let b = Binding<Int>(get: { kind(id).map(get) ?? 1 }, set: { v in draft.update(id) { set(&$0, v) } })
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.bold()).foregroundStyle(Theme.subtext)
            Stepper(value: b, in: 1...50) { Text("\(b.wrappedValue)×").font(.headline) }
        }
    }

    // MARK: Palette

    private var palette: some View {
        VStack(spacing: 6) {
            ForEach(Array(zip(["z1", "z2", "z3", "z4", "z5", "z6"], [0.5, 0.65, 0.81, 0.95, 1.1, 1.25])), id: \.0) { key, p in
                let h = 16 + CGFloat(p) * 34
                paletteItem(key) {
                    RoundedRectangle(cornerRadius: 6).fill(Theme.zoneColor(p))
                        .frame(width: 84, height: h)
                        .overlay(alignment: .bottomTrailing) {
                            Text(key.uppercased()).font(.caption2.bold()).foregroundStyle(.white).padding(4)
                        }
                }
            }
            paletteTile("warmup", "Warm up", "chart.line.uptrend.xyaxis")
            paletteTile("cooldown", "Cool down", "chart.line.downtrend.xyaxis")
            paletteTile("intervals", "Intervals", "chart.bar.fill")
            paletteTile("freeRide", "Free Ride", "bicycle")
        }
        .frame(width: 96)
    }

    private func paletteItem<V: View>(_ key: String, @ViewBuilder _ content: () -> V) -> some View {
        content()
            .contentShape(Rectangle())
            .onTapGesture { if let p = BuilderBlock.Preset(rawValue: key) { draft.insert(p) } }
            .draggable("preset:\(key)")
            .help("Drag onto the graph, or click to add at the end")
    }

    private func paletteTile(_ key: String, _ title: String, _ icon: String) -> some View {
        paletteItem(key) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title2)
                Text(title).font(.caption2.bold())
            }
            .foregroundStyle(.white)
            .frame(width: 84, height: 62)
            .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
