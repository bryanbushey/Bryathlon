import CoreBluetooth
import Foundation
import TrainerCore

/// Zwift Click. Connect, subscribe, send "RideOn", then turn button messages into presses.
/// The hello is tried plain first and then encrypted, because firmware differs in which one it answers. Every message is
/// kept in `log` and in ~/Library/Logs/Bryathlon/click.log, because the format is not yet confirmed on your Click.
@MainActor
final class ClickConnection: NSObject, ObservableObject {
    @Published private(set) var link: LinkState = .idle
    @Published private(set) var found: [DiscoveredTrainer] = []
    @Published private(set) var handshakeDone = false
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var lastPress: (button: ClickButton, at: Date)?
    @Published private(set) var log: [String] = []

    /// Set by the app: what a press does.
    var onPress: ((ClickButton) -> Void)?

    private var central: CBCentralManager!
    private var click: CBPeripheral?
    private var userWantsConnection = false
    private var writeChar: CBCharacteristic?
    private var presses = ClickPressDetector()
    private var handshakeAttempts = 0
    private var crypto = ZwiftCrypto()
    private var subscribed: Set<String> = []
    private let file = DebugLog("click")

    private static let savedIDKey = "clickPeripheralID"
    private let service = CBUUID(string: ZwiftUUID.service)

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: Self.savedIDKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.savedIDKey) }
    }

    var hasSavedClick: Bool { savedID != nil }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        guard central.state == .poweredOn else { return }
        found.removeAll()
        link = .scanning
        central.scanForPeripherals(withServices: nil, options: nil)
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
        if let click { central.cancelPeripheralConnection(click) }
    }

    func forgetClick() {
        disconnect()
        savedID = nil
        click = nil
        link = .idle
    }

    func clearLog() { log.removeAll() }

    private func attach(_ p: CBPeripheral) {
        click = p
        p.delegate = self
        link = .connecting(p.name ?? "Click")
        // The Click sleeps after a few idle minutes. A pending connect completes when you press a button.
        central.connect(p, options: nil)
    }

    private func record(_ line: String) {
        let t = Date().formatted(date: .omitted, time: .standard)
        log.append("\(t)  \(line)")
        file.write(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    /// Tries 1 and 2 are the plain hello (as BikeControl sends it), 3 and 4 ask for encryption, then once more round. Then it rests,
    /// so a sleepy Click isn't kept awake; it starts over on the next connection.
    private func sendRideOn() {
        guard let click, let writeChar, !handshakeDone else { return }
        handshakeAttempts += 1
        let attempt = handshakeAttempts, encrypted = (attempt - 1) % 4 >= 2
        let hello = encrypted ? crypto.hello : ZwiftUUID.rideOn
        let quick = attempt % 2 == 1 && writeChar.properties.contains(.writeWithoutResponse)
        record("→ 0003: RideOn, try \(attempt)\(encrypted ? ", encrypted" : "")\(quick ? "" : ", confirmed write")")
        click.writeValue(hello, for: writeChar, type: quick ? .withoutResponse : .withResponse)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.handshakeDone, self.handshakeAttempts == attempt else { return }
            if attempt < 8 { self.sendRideOn() } else { self.record("No reply to RideOn after 8 tries") }
        }
    }

    private func handle(_ raw: Data, from uuid: CBUUID) {
        let short = String(uuid.uuidString.prefix(8).suffix(4))
        let data = crypto.open(raw) ?? raw
        guard let msg = ClickMessage.parse(data) else { return }
        switch msg {
        case .rideOn(let extra):
            handshakeDone = true
            let locked = crypto.accept(reply: raw)   // it sent a key: everything after this may be encrypted
            record("← \(short): RideOn \(extra.hex)  (handshake OK\(locked ? ", got its key" : ""))")
        case .buttons(let plus, let minus):
            handshakeDone = true   // it is talking, whatever it said to the hello
            let fired = presses.update(plus: plus, minus: minus)
            record("← \(short): \(data.hex)  plus \(plus ? "down" : "up"), minus \(minus ? "down" : "up")")
            for b in fired {
                lastPress = (b, Date())
                onPress?(b)
            }
        case .battery(let pct):
            batteryPercent = pct
            record("← \(short): \(data.hex)  battery \(pct)%")
        case .keepAlive:
            break // frequent; not worth logging
        case .unknown(let type):
            record("← \(short): \(data.hex)  (unknown type 0x\(String(format: "%02X", type)))")
        }
    }

    private static func looksLikeClick(name: String?, adv: [String: Any]) -> Bool {
        if let name { return name.contains("Click") }
        let mfr = adv[CBAdvertisementDataManufacturerDataKey] as? Data
        return mfr.map { [UInt8]($0.prefix(2)) == ZwiftUUID.companyID } ?? false
    }
}

extension ClickConnection: CBCentralManagerDelegate {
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
            guard Self.looksLikeClick(name: name, adv: advertisementData) else { return }
            let entry = DiscoveredTrainer(id: peripheral.identifier, name: name ?? "Zwift device", rssi: RSSI.intValue)
            if let i = found.firstIndex(where: { $0.id == entry.id }) { found[i] = entry } else { found.append(entry) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            savedID = peripheral.identifier
            link = .connected(peripheral.name ?? "Click")
            handshakeDone = false
            handshakeAttempts = 0
            crypto = ZwiftCrypto()
            subscribed = []
            presses = ClickPressDetector()
            record("Connected")
            peripheral.discoverServices([service, CBUUID(string: "180F")])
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
            writeChar = nil
            handshakeDone = false
            record("Disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")")
            if userWantsConnection { attach(peripheral) } else { link = .idle }
        }
    }
}

extension ClickConnection: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                if c.uuid.uuidString == ZwiftUUID.syncWrite { writeChar = c }
                if c.uuid.uuidString == "2A19" { peripheral.readValue(for: c) } // battery level
                // Only the two channels buttons and replies use (0005 and 0006 are for something else), plus the battery.
                if [ZwiftUUID.asyncNotify, ZwiftUUID.syncIndicate, "2A19"].contains(c.uuid.uuidString) {
                    peripheral.setNotifyValue(true, for: c)
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            let id = characteristic.uuid.uuidString
            if let error {
                record("Subscribe to \(id.prefix(8)) failed: \(error.localizedDescription)")
                return
            }
            // Presses arrive on 0002 and replies on 0004: say hello once both are open.
            guard characteristic.isNotifying, id != "2A19", subscribed.insert(id).inserted else { return }
            if subscribed.count == 2 { sendRideOn() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error { record("Write failed: \(error.localizedDescription)") }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let data = characteristic.value else { return }
            if characteristic.uuid.uuidString == "2A19", let b = data.first {
                batteryPercent = Int(b)
            } else if characteristic.service?.uuid == service {
                handle(data, from: characteristic.uuid)
            }
        }
    }
}
