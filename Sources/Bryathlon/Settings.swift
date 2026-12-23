import Foundation
import SwiftUI
import TrainerCore

enum SensorSource: String, CaseIterable, Identifiable {
    case trainer, powerMeter
    var id: String { rawValue }
    var label: String { self == .trainer ? "Zwift Hub" : "Power meter" }
}

/// Rider settings, stored in UserDefaults. Defaults are generic; set your own in Settings.
@MainActor
final class UserSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var ftp: Int { didSet { save("ftp", ftp) } }
    @Published var weightKg: Double { didSet { save("weightKg", weightKg) } }
    @Published var heightCm: Double { didSet { save("heightCm", heightCm) } }
    @Published var bikeKg: Double { didSet { save("bikeKg", bikeKg) } }
    @Published var imperial: Bool { didSet { save("imperial", imperial) } }
    @Published var author: String { didSet { save("author", author) } }
    @Published var powerSource: SensorSource { didSet { save("powerSource", powerSource.rawValue) } }
    @Published var cadenceSource: SensorSource { didSet { save("cadenceSource", cadenceSource.rawValue) } }
    @Published var courseID: String { didSet { save("courseID", courseID) } }
    @Published var kitID: String { didSet { save("kitID", kitID) } }
    @Published var bikeID: String { didSet { save("bikeID", bikeID) } }
    /// How much of the road's grade the trainer feels when free riding (Zwift calls it trainer difficulty).
    @Published var hillFeel: Double { didSet { save("hillFeel", hillFeel) } }
    /// Workouts on the data-only screen (goal power and structure) instead of the 3D world.
    @Published var dataOnly: Bool { didSet { save("dataOnly", dataOnly) } }
    /// How loud the bikes are during a ride (see BikeSounds): 0 = off, 1 = loudest.
    @Published var soundLevel: Double { didSet { save("soundLevel", soundLevel) } }
    /// The tune on the launcher and home screen (see MenuMusic): 0 = off, 1 = loudest.
    @Published var menuMusicLevel: Double { didSet { save("menuMusicLevel", menuMusicLevel); MenuMusic.shared.refresh() } }
    var course: Course { Course.named(courseID) }

    init() {
        ftp = d.object(forKey: "ftp") as? Int ?? 200
        weightKg = d.object(forKey: "weightKg") as? Double ?? 75.0
        heightCm = d.object(forKey: "heightCm") as? Double ?? 175
        bikeKg = d.object(forKey: "bikeKg") as? Double ?? 8
        imperial = d.object(forKey: "imperial") as? Bool ?? true
        author = d.string(forKey: "author") ?? "Bryathlon"
        powerSource = SensorSource(rawValue: d.string(forKey: "powerSource") ?? "") ?? .trainer
        cadenceSource = SensorSource(rawValue: d.string(forKey: "cadenceSource") ?? "") ?? .trainer
        courseID = d.string(forKey: "courseID") ?? Course.sandline.id
        kitID = d.string(forKey: "kitID") ?? RiderKit.road.id
        bikeID = d.string(forKey: "bikeID") ?? BikeStyle.stealth.id
        hillFeel = d.object(forKey: "hillFeel") as? Double ?? 0.5
        dataOnly = d.bool(forKey: "dataOnly")
        soundLevel = d.object(forKey: "soundLevel") as? Double ?? Self.mediumSound
        menuMusicLevel = d.object(forKey: "menuMusicLevel") as? Double ?? MenuMusic.mediumLevel
    }

    private func save(_ key: String, _ value: Any) { d.set(value, forKey: key) }

    static let mediumSound = 0.6
    private var levelBeforeMute = UserSettings.mediumSound
    /// The M key during a ride: off, and back to what it was.
    func toggleSound() {
        if soundLevel > 0 { levelBeforeMute = soundLevel; soundLevel = 0 } else { soundLevel = levelBeforeMute }
    }

    // MARK: Unit helpers

    static let lbPerKg = 2.20462

    /// Weight in the user's units, for text fields.
    var weightDisplay: Double {
        get { imperial ? (weightKg * Self.lbPerKg * 10).rounded() / 10 : weightKg }
        set { weightKg = imperial ? newValue / Self.lbPerKg : newValue }
    }
    var bikeWeightDisplay: Double {
        get { imperial ? (bikeKg * Self.lbPerKg * 10).rounded() / 10 : bikeKg }
        set { bikeKg = imperial ? newValue / Self.lbPerKg : newValue }
    }
    var heightFeet: Int {
        get { Int(heightCm / 2.54) / 12 }
        set { heightCm = (Double(newValue * 12) + Double(heightInches)) * 2.54 }
    }
    var heightInches: Int {
        get { Int((heightCm / 2.54).rounded()) % 12 }
        set { heightCm = (Double(heightFeet * 12) + Double(newValue)) * 2.54 }
    }

    var weightUnit: String { imperial ? "lb" : "kg" }

    func speedText(_ mps: Double) -> (String, String) {
        imperial ? (String(format: "%.1f", mps * 2.23694), "mph") : (String(format: "%.1f", mps * 3.6), "km/h")
    }

    func distanceText(_ m: Double) -> (String, String) {
        imperial ? (String(format: "%.2f", m / 1609.344), "mi") : (String(format: "%.2f", m / 1000), "km")
    }
}

/// Which window is open.
@MainActor
final class AppUI: ObservableObject {
    @Published var showSettings = false
    @Published var showPairing = false
    @Published var showStrava = false
    @Published var showMapSelect = false
    @Published var showWorkouts = false
    var wentFullScreen = false
    @Published var showBuilder = false
    /// 3D world (true) or the big-number dashboard (false).
    @Published var showWorld = UserDefaults.standard.object(forKey: "showWorld") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showWorld, forKey: "showWorld") }
    }
}
