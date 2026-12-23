import SwiftUI
import TrainerCore

/// The group's pace and its buttons, at the top left of the ride screen under the gear.
/// Blue and worded, so it can't be mistaken for the gear +/−, which the Click also works.
struct GroupPacePanel: View {
    @ObservedObject var group: GroupRide
    @ObservedObject var trainer: TrainerConnection

    static let pacerBlue = Color(red: 0, green: 0.56, blue: 1)

    var body: some View {
        if group.active {
            VStack(spacing: 3) {
                HStack(spacing: 10) {
                    paceButton("SLOWER", "chevron.down", faster: false)
                    VStack(spacing: 1) {
                        Text("\(String(format: "%.1f", group.pacerWkg)) W/kg").font(Theme.number(24)).monospacedDigit()
                        Text("group pace · \(group.pacerWatts) W").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                    }
                    .frame(maxWidth: .infinity)
                    paceButton("FASTER", "chevron.up", faster: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(HUD.panel, in: RoundedRectangle(cornerRadius: 8))
                if let why = trainer.simRefused {
                    Text("Trainer refused gear resistance: \(why)").font(.system(size: 13, weight: .bold)).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(HUD.panel, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .foregroundStyle(.white)
        }
    }

    private func paceButton(_ title: String, _ icon: String, faster: Bool) -> some View {
        let atLimit = group.pacerWkg == (faster ? GroupRide.paceRange.upperBound : GroupRide.paceRange.lowerBound)
        return Button { group.changePace(faster: faster) } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 13, weight: .black))
                Text(title).font(.system(size: 11, weight: .heavy))
            }
            .frame(width: 76, height: 42)
            .background(Self.pacerBlue, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(atLimit ? 0.35 : 1)
        .disabled(atLimit)
        .help(faster ? "Group rides 0.1 W/kg harder" : "Group rides 0.1 W/kg easier")
    }
}

/// How much shelter you're getting, right under the watts: just a slim bar. Empty = none, full = the most there is. Green
/// once you're properly in a draft, grey before that.
struct DraftBar: View {
    @ObservedObject var group: GroupRide

    var body: some View {
        if group.active {
            let saved = Double(group.draftPercent) / 100
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.5))
                    Capsule().fill(saved >= Drafting.noticeable ? Color(red: 0.25, green: 0.88, blue: 0.40) : .white.opacity(0.6))
                        .frame(width: g.size.width * min(saved / Drafting.maxSaving, 1))
                }
            }
            .frame(height: 8)
            .frame(maxWidth: 400)   // as wide as the group ride's watts box
            .animation(.easeOut(duration: 0.25), value: group.draftPercent)
            .help("How much of the wind the riders ahead take for you. A full bar is a \(Int(Drafting.maxSaving * 100))% cut in drag.")
            .accessibilityElement()
            .accessibilityLabel("Draft")
            .accessibilityValue("\(group.draftPercent)% less drag")
        }
    }
}
