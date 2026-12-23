import Foundation

/// How far away another rider is: feet up to 300 ft and miles beyond (metres up to 100 m and km beyond).
public enum GapText {
    public static func text(metres: Double, imperial: Bool) -> String {
        let m = abs(metres)
        if imperial {
            let feet = (m * 3.28084).rounded()
            return feet <= 300 ? String(format: "%.0f ft", feet) : String(format: "%.2f mi", m / 1609.344)
        }
        return m.rounded() <= 100 ? String(format: "%.0f m", m) : String(format: "%.2f km", m / 1000)
    }
}
