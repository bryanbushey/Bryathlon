import SwiftUI
import TrainerCore

struct SettingsView: View {
    @ObservedObject var settings: UserSettings
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: "Settings", systemImage: "gearshape.fill", close: close)

            section("Rider") {
                row("FTP", "W", value: $settings.ftp)
                row("Weight", settings.weightUnit, value: $settings.weightDisplay)
                if settings.imperial {
                    HStack {
                        label("Height")
                        numberField(value: $settings.heightFeet).frame(width: 50)
                        Text("ft").foregroundStyle(Theme.subtext)
                        numberField(value: $settings.heightInches).frame(width: 50)
                        Text("in").foregroundStyle(Theme.subtext)
                    }
                } else {
                    row("Height", "cm", value: $settings.heightCm)
                }
                row("Bike weight", settings.weightUnit, value: $settings.bikeWeightDisplay)
                HStack {
                    label("Rider kit")
                    PillPicker(label: "Rider kit", selection: $settings.kitID,
                               options: RiderKit.all.map { PillOption(value: $0.id, title: $0.name) })
                }
                HStack {
                    label("Bike paint")
                    Picker("", selection: $settings.bikeID) {
                        ForEach(BikeStyle.all, id: \.id) { b in
                            Label { Text(b.name) } icon: { Image(systemName: "bicycle").foregroundStyle(Color(nsColor: b.frame)) }.tag(b.id)
                        }
                    }
                    .labelsHidden().frame(width: 220)
                }
                HStack {
                    label("Hill feel")
                    PillPicker(label: "Hill feel", selection: $settings.hillFeel,
                               options: [0.0, 0.25, 0.5, 0.75, 1.0].map {
                                   PillOption(value: $0, title: $0 == 0 ? "Off (flat)" : "\(Int($0 * 100))%")
                               })
                }
                HStack {
                    label("")
                    Text("Free rides: the trainer feels the map's climbs").font(.caption).foregroundStyle(Theme.subtext)
                }
                HStack {
                    label("Bike sounds")
                    PillPicker(label: "Bike sounds", selection: $settings.soundLevel,
                               options: [PillOption(value: 0, title: "Off"), PillOption(value: 0.3, title: "Quiet"),
                                         PillOption(value: UserSettings.mediumSound, title: "Medium"), PillOption(value: 1, title: "Loud")])
                    Text("M key while riding").font(.caption).foregroundStyle(Theme.subtext)
                }
                HStack {
                    label("Menu music")
                    PillPicker(label: "Menu music", selection: $settings.menuMusicLevel,
                               options: [PillOption(value: 0, title: "Off"), PillOption(value: 0.22, title: "Quiet"),
                                         PillOption(value: MenuMusic.mediumLevel, title: "Medium"), PillOption(value: 1, title: "Loud")])
                }
                HStack {
                    label("Name on workouts")
                    TextField("Author", text: $settings.author).textFieldStyle(.roundedBorder).frame(width: 200)
                }
            }

            section("Units") {
                PillPicker(label: "Units", selection: $settings.imperial,
                           options: [PillOption(value: true, title: "Imperial (mi, lb, mph)"),
                                     PillOption(value: false, title: "Metric (km, kg, km/h)")])
            }

            section("How speed and distance work") {
                Text(speedNote)
                    .font(.callout).foregroundStyle(Theme.subtext)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Set your own FTP, weight and height. Changes save straight away.")
                .font(.caption).foregroundStyle(Theme.subtext)
        }
        .padding(24)
        .frame(width: 600)
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    private var speedNote: String {
        let bike = VirtualBike(riderKg: settings.weightKg, heightCm: settings.heightCm, bikeKg: settings.bikeKg)
        let s = settings.speedText(bike.steadySpeed(watts: Double(settings.ftp) * 0.65))
        return "Like Zwift, speed is worked out from your power on a flat virtual road, using your weight, height " +
            "and bike weight (air drag and rolling resistance). At 65% FTP (\(Int(Double(settings.ftp) * 0.65)) W) " +
            "you'd hold about \(s.0) \(s.1)."
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(Theme.label).foregroundStyle(Theme.glow)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func label(_ s: String) -> some View {
        Text(s).frame(width: 150, alignment: .leading)
    }

    private func row(_ name: String, _ unit: String, value: Binding<Int>) -> some View {
        HStack { label(name); numberField(value: value).frame(width: 80); Text(unit).foregroundStyle(Theme.subtext) }
    }

    private func row(_ name: String, _ unit: String, value: Binding<Double>) -> some View {
        HStack {
            label(name)
            TextField("", value: value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 80)
            Text(unit).foregroundStyle(Theme.subtext)
        }
    }

    private func numberField(value: Binding<Int>) -> some View {
        TextField("", value: value, format: .number).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
    }
}

/// Title row with a close button, shared by the sheets.
struct SheetHeader: View {
    let title: String
    let systemImage: String
    let close: () -> Void

    var body: some View {
        HStack {
            Image(systemName: systemImage).font(.title2).foregroundStyle(Theme.accent)
            Text(title).font(Theme.title(34)).foregroundStyle(Theme.accent)
            Spacer()
            Button("Done", action: close).buttonStyle(AccentButtonStyle()).keyboardShortcut(.cancelAction)
        }
    }
}
