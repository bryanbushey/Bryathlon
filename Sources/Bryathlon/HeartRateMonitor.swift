import CoreBluetooth
import Foundation
import TrainerCore

/// Phase 3: connect to a BLE heart rate strap (your Garmin HRM-Dual) and stream bpm.
/// Same pattern as TrainerConnection: remembers the strap and reconnects to it on its own.
@MainActor
final class HeartRateMonitor: NSObject, ObservableObject {
    @Published private(set) var link: LinkState = .idle
    @Published private(set) var found: [DiscoveredTrainer] = []
    @Published private(set) var bpm: Int?
    @Published private(set) var lastPacketAt: Date?
    @Published private(set) var batteryPercent: Int?

    private var central: CBCentralManager!
    private var strap: CBPeripheral?
    private var userWantsConnection = false

    private static let savedIDKey = "hrPeripheralID"
    private let hrService = CBUUID(string: BLEUUID.heartRateService)
    private let batteryService = CBUUID(string: "180F")
    private let batteryLevel = CBUUID(string: "2A19")

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: Self.savedIDKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.savedIDKey) }
    }

    var hasSavedStrap: Bool { savedID != nil }

    /// Heart rate, or nil if the strap has gone quiet for 5 s (taken off, out of range).
    var currentBpm: Int? {
        guard let t = lastPacketAt, Date().timeIntervalSince(t) < 5 else { return nil }
        return bpm
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        guard central.state == .poweredOn else { return }
        found.removeAll()
        link = .scanning
        // Straps put 0x180D in their advert, so a filtered scan is reliable here.
        central.scanForPeripherals(withServices: [hrService], options: nil)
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
        if let strap { central.cancelPeripheralConnection(strap) }
    }

    func forgetStrap() {
        disconnect()
        savedID = nil
        strap = nil
        link = .idle
    }

    private func attach(_ p: CBPeripheral) {
        strap = p
        p.delegate = self
        link = .connecting(p.name ?? "strap")
        central.connect(p, options: nil)
    }
}

extension HeartRateMonitor: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                link = .idle
                if let id = savedID, let p = central.retrievePeripherals(withIdentifiers: [id]).first {
                    userWantsConnection = true
                    attach(p)
                } else {
                    startScan()
                }
            case .unauthorized:
                link = .bluetoothOff("Bluetooth permission denied.")
            case .poweredOff:
                link = .bluetoothOff("Bluetooth is off.")
            default:
                link = .bluetoothOff("Waiting for Bluetooth…")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            // The Hub can relay HR too; keep the list to real straps.
            if name?.hasPrefix("Zwift") == true { return }
            let entry = DiscoveredTrainer(id: peripheral.identifier, name: name ?? "Heart rate strap", rssi: RSSI.intValue)
            if let i = found.firstIndex(where: { $0.id == entry.id }) { found[i] = entry } else { found.append(entry) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            savedID = peripheral.identifier
            link = .connected(peripheral.name ?? "strap")
            peripheral.discoverServices([hrService, batteryService])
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
            bpm = nil
            if userWantsConnection { attach(peripheral) } else { link = .idle }
        }
    }
}

extension HeartRateMonitor: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                if c.uuid.uuidString == BLEUUID.heartRateMeasurement { peripheral.setNotifyValue(true, for: c) }
                if c.uuid == batteryLevel { peripheral.readValue(for: c) }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let data = characteristic.value else { return }
            if characteristic.uuid.uuidString == BLEUUID.heartRateMeasurement {
                // 0 bpm means no skin contact; treat it as no reading.
                if let v = HeartRateMeasurement.parse(data), v > 0 {
                    bpm = v
                    lastPacketAt = Date()
                }
            } else if characteristic.uuid == batteryLevel, let b = data.first {
                batteryPercent = Int(b)
            }
        }
    }
}
