import Foundation

/// What the pairing window needs from any Bluetooth device connection.
@MainActor
protocol PairableDevice: ObservableObject {
    var link: LinkState { get }
    var found: [DiscoveredTrainer] { get }
    var hasSaved: Bool { get }
    func startScan()
    func stopScan()
    func connect(_ id: UUID)
    func disconnect()
    func forget()
}

extension TrainerConnection: PairableDevice {
    var hasSaved: Bool { hasSavedTrainer }
    func forget() { forgetTrainer() }
}

extension HeartRateMonitor: PairableDevice {
    var hasSaved: Bool { hasSavedStrap }
    func forget() { forgetStrap() }
}

extension ClickConnection: PairableDevice {
    var hasSaved: Bool { hasSavedClick }
    func forget() { forgetClick() }
}

extension PowerMeterConnection: PairableDevice {}

extension LinkState {
    var isConnected: Bool { if case .connected = self { return true } else { return false } }
}
