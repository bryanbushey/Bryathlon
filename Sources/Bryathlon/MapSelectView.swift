import SwiftUI
import TrainerCore

/// Holds the map picked in the pop-up (no @State macro with Command Line Tools).
@MainActor
final class MapChoice: ObservableObject {
    @Published var selectedID: String?
}

/// Pick a map (from the home screen's Map button). The action button confirms the choice.
struct MapSelectView: View {
    @ObservedObject var settings: UserSettings
    let workoutName: String?
    var actionTitle = "START"
    var actionIcon = "play.fill"
    let start: (Course) -> Void
    let close: () -> Void
    @StateObject private var choice = MapChoice()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: "Select map", systemImage: "map.fill", close: close)
            Text(workoutName.map { "Workout: \($0)" } ?? "Free ride (no workout selected)")
                .font(.callout).foregroundStyle(Theme.subtext)

            // Only the cards scroll sideways; the row runs to the window's edges so a cut-off card shows there is more.
            ScrollViewReader { row in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(Course.maps) { c in card(c).id(c.id) }
                    }
                    .fixedSize(horizontal: false, vertical: true)   // all as tall as the tallest
                    .padding(.horizontal, 24).padding(.top, 3).padding(.bottom, 16)   // room for the outline and scroll bar
                }
                .scrollIndicators(.visible)
                .onAppear { row.scrollTo(choice.selectedID ?? settings.courseID, anchor: .center) }
                .onChange(of: choice.selectedID) { _, id in
                    withAnimation { row.scrollTo(id, anchor: .center) }   // picking a cut-off card brings it into view
                }
            }
            .padding(.horizontal, -24)

            HStack {
                Spacer()
                if let id = choice.selectedID {
                    Button { start(Course.named(id)) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: actionIcon)
                            Text(actionTitle)
                        }
                        .font(Theme.title(30))
                        .padding(.horizontal, 34).padding(.vertical, 10)
                        .foregroundStyle(Theme.blue)
                        .background(Capsule().fill(LinearGradient(colors: [.white, Theme.accent, Theme.glow],
                                                                  startPoint: .top, endPoint: .bottom)))
                        .shadow(color: Theme.glow.opacity(0.7), radius: 10)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .transition(.scale.combined(with: .opacity))
                }
                Spacer()
            }
            .frame(height: 64)
            .animation(.spring(duration: 0.35), value: choice.selectedID)
        }
        .padding(24)
        .frame(width: 860)
        .onAppear { if choice.selectedID == nil { choice.selectedID = settings.courseID } }
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    private func card(_ c: Course) -> some View {
        let picked = choice.selectedID == c.id
        let len = settings.distanceText(c.lapLengthM)
        let gain = settings.imperial ? String(format: "%.0f ft", c.gainM * 3.281) : String(format: "%.0f m", c.gainM)
        return Button { choice.selectedID = c.id } label: {
            VStack(alignment: .leading, spacing: 10) {
                LoopShape(layout: CourseLayout(course: c, spacing: 25))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                    .frame(height: 120)
                    .padding(8)
                    .background((c.scenery == .parkland ? Color(red: 0.36, green: 0.58, blue: 0.3)
                                                        : Color(red: 0.86, green: 0.76, blue: 0.58)).opacity(0.35),
                                in: RoundedRectangle(cornerRadius: 10))
                Text(c.name).font(Theme.title(24)).lineLimit(1)
                Text("\(len.0) \(len.1) loop · \(gain) climbing").font(.callout).foregroundStyle(Theme.subtext)
                ElevationStrip(course: c, positionM: 0, imperial: settings.imperial).frame(height: 44)
                if let credit = c.credit {
                    Text(credit).font(.system(size: 9)).foregroundStyle(Theme.subtext.opacity(0.8)).lineLimit(2)
                }
            }
            .frame(width: 290, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(14)
            .background(picked ? Theme.selected : Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(picked ? Theme.accent : Theme.panelStroke, lineWidth: picked ? 3 : 1))
        }
        .buttonStyle(.plain)
    }
}

/// The course's loop drawn from above, fitted to the frame.
struct LoopShape: Shape {
    let layout: CourseLayout
    func path(in rect: CGRect) -> Path {
        let b = layout.bounds
        let w = b.maxX - b.minX, h = b.maxZ - b.minZ
        guard w > 0, h > 0 else { return Path() }
        let s = min(rect.width / w, rect.height / h)
        let ox = rect.midX - (b.minX + w / 2) * s, oy = rect.midY - (b.minZ + h / 2) * s
        var p = Path()
        for i in 0..<layout.count {
            let pt = CGPoint(x: layout.xs[i] * s + ox, y: layout.zs[i] * s + oy)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }
}
