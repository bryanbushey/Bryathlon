import SwiftUI

/// One choice in a `PillPicker`.
struct PillOption<Value: Hashable> {
    let value: Value
    let title: String
    var systemImage: String? = nil
}

/// Pick one of a few options: a dark rounded bar with the chosen option in a bright filled pill.
/// Used instead of the system segmented control, whose selection was hard to see on the blue sheets.
struct PillPicker<Value: Hashable>: View {
    let label: String                   // read by VoiceOver
    @Binding var selection: Value
    let options: [PillOption<Value>]
    var fill = false                    // stretch the options to share the full width
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { pill($0) }
        }
        .padding(4)
        .background(Color(red: 0.07, green: 0.11, blue: 0.20).opacity(0.75), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .opacity(isEnabled ? 1 : 0.45)
        .animation(.easeOut(duration: 0.15), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func pill(_ o: PillOption<Value>) -> some View {
        let on = selection == o.value
        return Button { selection = o.value } label: {
            HStack(spacing: 6) {
                if let icon = o.systemImage { Image(systemName: icon) }
                Text(o.title)
            }
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1).fixedSize()
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.75))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: fill ? .infinity : nil)
            .background(on ? Theme.selected : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
