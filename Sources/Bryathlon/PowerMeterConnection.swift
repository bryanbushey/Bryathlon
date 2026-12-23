import CoreBluetooth
import Foundation
import TrainerCore

/// A Bluetooth power meter (Cycling Power Service 0x1818), e.g. Garmin Rally pedals.
/// Gives power and, from crank revolutions, cadence.
@MainActor
final class PowerMeterConnection: NSObject, ObservableObject {
    @Published private(set) var link: LinkState = .idle
    @Published private(set) var found: [DiscoveredTrainer] = []
    @Published private(set) var powerW: Int?
    @Published private(set) var cadenceRpm: Double?
    @Published private(set) var lastPacketAt: Date?
    @Published private(set) var batteryPercent: Int?

    private var central: CBCentralManager!
    private var meter: CBPeripheral?
    private var userWantsConnection = false
    private var crank = CrankCadence()

    private static let savedIDKey = "powerMeterPeripheralID"
    private let cps = CBUUID(string: CyclingPowerMeasurement.service)

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: Self.savedIDKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.savedIDKey) }
    }
    var hasSaved: Bool { savedID != nil }

    /// Fresh readings only (the meter sleeps when you stop pedalling).
    var currentPower: Int? { isFresh ? powerW : nil }
    var currentCadence: Double? { isFresh ? cadenceRpm : nil }
    private var isFresh: Bool { lastPacketAt.map { Date().timeIntervalSince($0) < 3 } ?? false }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        guard central.state == .poweredOn else { return }
        found.removeAll()
        link = .scanning
        central.scanForPeripherals(withServices: [cps], options: nil)
    }

    func stopScan() {
        central.stopScan()
        if link == .scanning { link = .idle }
    }

    func connect(_ id: UUID) {
        guard let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        central.stopScan()
        userWantsConnection = true
        attach(p)
    }

    func disconnect() {
        userWantsConnection = false
        if let meter { central.cancelPeripheralConnection(meter) }
    }

    func forget() {
        disconnect()
        savedID = nil
        meter = nil
        link = .idle
    }

    private func attach(_ p: CBPeripheral) {
        meter = p
        p.delegate = self
        link = .connecting(p.name ?? "power meter")
        central.connect(p, options: nil)
    }
}

extension PowerMeterConnection: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                link = .idle
                // Only reconnect automatically; don't scan on launch (the Hub is the usual source).
                if let id = savedID, let p = central.retrievePeripherals(withIdentifiers: [id]).first {
                    userWantsConnection = true
                    attach(p)
                }
            case .unauthorized: link = .bluetoothOff("Bluetooth permission denied.")
            case .poweredOff: link = .bluetoothOff("Bluetooth is off.")
            default: link = .bluetoothOff("Waiting for Bluetooth…")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            if name?.hasPrefix("Zwift") == true { return } // the Hub also offers 0x1818; it's paired as the trainer
            let entry = DiscoveredTrainer(id: peripheral.identifier, name: name ?? "Power meter", rssi: RSSI.intValue)
            if let i = found.firstIndex(where: { $0.id == entry.id }) { found[i] = entry } else { found.append(entry) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            savedID = peripheral.identifier
            link = .connected(peripheral.name ?? "power meter")
            crank = CrankCadence()
            peripheral.discoverServices([cps, CBUUID(string: "180F")])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            link = .idle
            if userWantsConnection { attach(peripheral) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            powerW = nil; cadenceRpm = nil
            if userWantsConnection { attach(peripheral) } else { link = .idle }
        }
    }
}

extension PowerMeterConnection: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                if c.uuid.uuidString == CyclingPowerMeasurement.characteristic { peripheral.setNotifyValue(true, for: c) }
                if c.uuid.uuidString == "2A19" { peripheral.readValue(for: c) }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let data = characteristic.value else { return }
            if characteristic.uuid.uuidString == "2A19", let b = data.first {
                batteryPercent = Int(b)
                return
            }
            guard let m = CyclingPowerMeasurement.parse(data) else { return }
            powerW = m.powerW
            lastPacketAt = Date()
            if let revs = m.crankRevolutions, let t = m.lastCrankEventTime {
                cadenceRpm = crank.update(revs: revs, eventTime: t, now: Date().timeIntervalSinceReferenceDate)
            }
        }
    }
}
