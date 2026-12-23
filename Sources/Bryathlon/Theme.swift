import SwiftUI

/// Bryathlon look: the blue from your sample (#4390C7) with bright blue-white accents.
enum Theme {
    static let blue = Color(red: 67 / 255, green: 144 / 255, blue: 199 / 255)          // #4390C7
    static let deepBlue = Color(red: 40 / 255, green: 98 / 255, blue: 145 / 255)       // panels, sheets
    static let accent = Color(red: 222 / 255, green: 242 / 255, blue: 255 / 255)       // bright blue-white
    static let glow = Color(red: 150 / 255, green: 215 / 255, blue: 255 / 255)         // highlights
    static let selected = Color(red: 72 / 255, green: 98 / 255, blue: 245 / 255)       // the option you picked (white text on it)
    static let panel = Color.white.opacity(0.13)
    static let panelStroke = Color.white.opacity(0.22)
    static let text = Color.white
    static let subtext = Color.white.opacity(0.72)

    static func title(_ size: CGFloat) -> Font { .custom("Futura-CondensedExtraBold", size: size) }
    static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .rounded) }
    static let label = Font.system(size: 12, weight: .bold).width(.expanded)

    /// Zwift-style zone colours (fraction of FTP).
    static func zoneColor(_ p: Double) -> Color {
        switch p {
        case ..<0.60: return Color(white: 0.62)
        case ..<0.76: return Color(red: 0.16, green: 0.55, blue: 0.95)
        case ..<0.90: return Color(red: 0.22, green: 0.78, blue: 0.35)
        case ..<1.05: return Color(red: 0.98, green: 0.80, blue: 0.10)
        case ..<1.19: return Color(red: 0.98, green: 0.45, blue: 0.12)
        default: return Color(red: 0.90, green: 0.18, blue: 0.15)
        }
    }
}

/// The Bryathlon name in the bike's lettering: upright spaced capitals, a little wider than the font's own
/// (same spacing and proportions as `RiderModel.wordmark` on the wheels, frame and helmet).
struct Wordmark: View {
    var size: CGFloat
    var body: some View {
        Text("BRYATHLON").font(Theme.title(size)).kerning(size * 0.175)
            .padding(.trailing, -size * 0.175)      // no gap after the last letter
            .lineLimit(1).fixedSize()
            .scaleEffect(x: 1, y: 1 / 1.18)
            .accessibilityLabel("Bryathlon")
    }
}

/// Rounded translucent card used everywhere.
struct Card: ViewModifier {
    var padding: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.panelStroke, lineWidth: 1))
    }
}

extension View {
    func card(padding: CGFloat = 14) -> some View { modifier(Card(padding: padding)) }
}

/// Big number with a small caption above and unit beside.
struct StatTile: View {
    let title: String
    let value: String
    let unit: String
    var detail: String? = nil
    var size: CGFloat = 64

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(Theme.label).foregroundStyle(Theme.subtext)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(Theme.number(size)).monospacedDigit().foregroundStyle(Theme.text)
                    .minimumScaleFactor(0.5).lineLimit(1)
                Text(unit).font(.system(size: size * 0.3, weight: .semibold)).foregroundStyle(Theme.subtext)
            }
            if let detail { Text(detail).font(.callout.weight(.semibold)).foregroundStyle(Theme.glow) }
        }
        .frame(maxWidth: .infinity)
        .card(padding: 12)
    }
}

/// Round icon button for the top bar.
struct IconButton: View {
    let systemName: String
    let help: String
    var badge: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.blue)
                .frame(width: 44, height: 44)
                .background(Theme.accent, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if let badge { Circle().fill(badge).frame(width: 12, height: 12).overlay(Circle().stroke(Theme.blue, lineWidth: 2)) }
                }
                .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Filled pill button in the accent colour.
struct AccentButtonStyle: ButtonStyle {
    var prominent = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .bold))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(prominent ? Theme.blue : Theme.accent)
            .background(prominent ? Theme.accent : Color.white.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(Theme.accent.opacity(prominent ? 0 : 0.6), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
