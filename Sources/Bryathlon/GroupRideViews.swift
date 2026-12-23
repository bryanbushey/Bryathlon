import SwiftUI
import TrainerCore

/// Live group panel on the ride screen: the group's pace and its buttons, pacer, draft, gear.
struct GroupRidePanel: View {
    @ObservedObject var group: GroupRide
    @ObservedObject var settings: UserSettings
    @ObservedObject var trainer: TrainerConnection

    var body: some View {
        if group.active {
            HStack(spacing: 14) {
                paceControl
                divider
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(Self.pacerBlue).frame(width: 10, height: 10)
                        Text("PACER").font(.system(size: 12, weight: .heavy))
                    }
                    Text(gapText).font(Theme.number(16)).monospacedDigit()
                }
                divider
                stat("\(group.draftPercent)%", "draft")
                divider
                stat("\(group.inGroup)", "riders near")
                divider
                VStack(spacing: 1) {
                    Text("\(group.gearing.number)/\(group.gearing.count)").font(Theme.number(20)).monospacedDigit()
                    Text(group.gearing.gear.label).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
                }
                gearBar
                if let why = trainer.simRefused {
                    Text("Trainer refused gear resistance: \(why)").font(.system(size: 13, weight: .bold)).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.white)
        }
    }

    private var gapText: String {
        let g = group.pacerGapM
        if abs(g) < 4 { return "on the pacer" }
        let d = settings.imperial ? String(format: "%.0f ft", abs(g) * 3.281) : String(format: "%.0f m", abs(g))
        return g > 0 ? "\(d) up the road" : "\(d) behind you"
    }

    private static let pacerBlue = Color(red: 0, green: 0.56, blue: 1)

    /// How hard the group rides. Blue and worded, so it can't be mistaken for the gear +/−, which the Click also works.
    private var paceControl: some View {
        HStack(spacing: 10) {
            paceButton("SLOWER", "chevron.down", faster: false)
            VStack(spacing: 1) {
                Text("\(String(format: "%.1f", group.pacerWkg)) W/kg").font(Theme.number(20)).monospacedDigit()
                Text("group pace · \(group.pacerWatts) W").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
            }
            .fixedSize()
            paceButton("FASTER", "chevron.up", faster: true)
        }
    }

    private func paceButton(_ title: String, _ icon: String, faster: Bool) -> some View {
        let atLimit = group.pacerWkg == (faster ? GroupRide.paceRange.upperBound : GroupRide.paceRange.lowerBound)
        return Button { group.changePace(faster: faster) } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 13, weight: .black))
                Text(title).font(.system(size: 10, weight: .heavy))
            }
            .frame(width: 58, height: 38)
            .background(Self.pacerBlue, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(atLimit ? 0.35 : 1)
        .disabled(atLimit)
        .help(faster ? "Group rides 0.1 W/kg harder" : "Group rides 0.1 W/kg easier")
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 30) }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(Theme.number(20)).monospacedDigit()
            Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
        }
    }

    /// 21 ticks, the current gear lit.
    private var gearBar: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<group.gearing.count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i == group.gearing.index ? Theme.glow : .white.opacity(0.25))
                    .frame(width: 4, height: 8 + CGFloat(i) * 1.1)
            }
        }
    }
}
