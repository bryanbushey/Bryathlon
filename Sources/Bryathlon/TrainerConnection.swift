import CoreBluetooth
import Foundation
import TrainerCore

/// A trainer seen during a scan.
struct DiscoveredTrainer: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
}

enum LinkState: Equatable {
    case bluetoothOff(String)
    case idle
    case scanning
    case connecting(String)
    case connected(String)

    var label: String {
        switch self {
        case .bluetoothOff(let why): return why
        case .idle: return "Not connected"
        case .scanning: return "Scanning…"
        case .connecting(let n): return "Connecting to \(n)…"
        case .connected(let n): return "Connected: \(n)"
        }
    }
}

/// Phase 1: find the Zwift Hub over FTMS, connect, and stream power / cadence / speed.
/// Remembers the trainer's CoreBluetooth identifier and reconnects to it on launch and after drops.
@MainActor
final class TrainerConnection: NSObject, ObservableObject {
    @Published private(set) var link: LinkState = .idle
    @Published private(set) var found: [DiscoveredTrainer] = []

    // Live data
    @Published private(set) var powerW: Int?
    @Published private(set) var power3sW: Int?
    @Published private(set) var cadenceRpm: Double?
    @Published private(set) var speedKmh: Double?
    @Published private(set) var heartRateBpm: Int? // only if the Hub relays HR in its bike data
    @Published private(set) var lastPacketAt: Date?
    @Published private(set) var lastRawHex = ""

    // What the trainer told us about itself
    @Published private(set) var featuresText = "—"
    @Published private(set) var powerRangeText = "—"
    @Published private(set) var servicesText: [String] = []
    @Published private(set) var machineStatus = "—"

    // ERG (Phase 2)
    @Published private(set) var ergEnabled = false
    @Published private(set) var targetW: Int = UserDefaults.standard.object(forKey: "targetW") as? Int ?? 150
    @Published var stepW: Int = UserDefaults.standard.object(forKey: "stepW") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(stepW, forKey: "stepW") }
    }
    @Published private(set) var ergStatus = "ERG off"
    /// Simulation mode (free riding a map): the trainer feels the road's grade. Mutually exclusive with ERG.
    @Published private(set) var simEnabled = false
    private var simGrade = 0 // 0.01 %
    /// Set when the trainer refuses slope simulation: hills and group ride gears then can't change the resistance.
    @Published private(set) var simRefused: String?

    private var central: CBCentralManager!
    private var trainer: CBPeripheral?
    private var userWantsConnection = false
    private var power3s = RollingAverage(window: 3)

    private var controlPoint: CBCharacteristic?
    private var controlReady = false // indications on 0x2AD9 are enabled
    private var queue = ControlQueue()
    private var writtenAt = Date()
    /// How long the trainer took to answer the last command (s), for the ride log.
    private(set) var replyS = 0.0
    private var writeToken = 0
    private var notPermittedRetries = 0
    private var powerRange: PowerRange?

    private static let savedIDKey = "trainerPeripheralID"
    private let ftms = CBUUID(string: BLEUUID.ftmsService)

    private var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: Self.savedIDKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.savedIDKey) }
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Actions from the UI

    func startScan() {
        guard central.state == .poweredOn else { return }
        found.removeAll()
        link = .scanning
        // No service filter: the Hub advertises FTMS in service data, which a filter can miss.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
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
        if let trainer { central.cancelPeripheralConnection(trainer) }
    }

    func forgetTrainer() {
        disconnect()
        savedID = nil
        trainer = nil
        link = .idle
    }

    var hasSavedTrainer: Bool { savedID != nil }

    // MARK: ERG

    func setERG(_ on: Bool) {
        ergEnabled = on
        notPermittedRetries = 0
        if on {
            simEnabled = false
            startControl()
        } else {
            ergStatus = "ERG off"
            send(.stop)
        }
    }

    // MARK: Simulation (hills)

    /// Free riding a map with ERG off: make the trainer feel this grade (0.01 % units). Small changes
    /// (under 0.1 %) aren't sent unless `resend`; the queue keeps only the newest grade if the trainer is busy.
    func simulate(gradeHundredths g: Int, resend: Bool = false) {
        guard !ergEnabled else { return }
        if !simEnabled {
            simEnabled = true
            simGrade = g
            notPermittedRetries = 0
            startControl()
            return
        }
        guard resend || abs(g - simGrade) >= 10 else { return }
        simGrade = g
        send(.setSimulation(gradeHundredths: g))
    }

    /// Ride over: flatten the road and release the trainer.
    func stopSimulation() {
        guard simEnabled else { return }
        simEnabled = false
        simGrade = 0
        send(.setSimulation(gradeHundredths: 0))
        send(.stop)
        ergStatus = "ERG off"
    }

    func adjustTarget(by delta: Int) { setTarget(targetW + delta) }

    func setTarget(_ watts: Int) {
        let lo = max(powerRange?.minW ?? 0, 0)
        let hi = powerRange?.maxW ?? 1500
        targetW = min(max(watts, lo), hi)
        UserDefaults.standard.set(targetW, forKey: "targetW")
        if ergEnabled { send(.setTargetPower(watts: targetW)) }
    }

    /// Request Control → Start/Resume → Set Target Power, each waiting for the trainer's reply.
    private func startControl() {
        guard controlReady else {
            ergStatus = "ERG on, waiting for the trainer…"
            return
        }
        ergStatus = "Taking control of the trainer…"
        send(.requestControl)
        send(.startOrResume)
        if simEnabled {
            send(.setSimulation(gradeHundredths: simGrade))
        } else {
            send(.setTargetPower(watts: targetW))
        }
    }

    private func send(_ command: ControlPointCommand) {
        guard controlReady else { return }
        if let next = queue.enqueue(command) { write(next) }
    }

    private func write(_ command: ControlPointCommand) {
        guard let trainer, let controlPoint else { queue.reset(); return }
        trainer.writeValue(command.bytes, for: controlPoint, type: .withResponse)
        writtenAt = Date()
        writeToken += 1
        let token = writeToken
        // If the trainer never answers, don't let the queue stall.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.writeToken == token, self.queue.inFlight != nil else { return }
            self.ergStatus = "Trainer did not answer \(Self.name(of: command))"
            self.writeNext()
        }
    }

    private func writeNext() {
        if let next = queue.complete() { write(next) }
    }

    private func handleControlResponse(_ data: Data) {
        guard let r = ControlPointResponse.parse(data) else { return }
        let sent = queue.inFlight
        replyS = Date().timeIntervalSince(writtenAt)
        switch r.result {
        case .success:
            notPermittedRetries = 0
            switch sent {
            case .setTargetPower(let w)?: ergStatus = "ERG holding \(w) W"
            case .setSimulation(let g)?:
                simRefused = nil
                if simEnabled { ergStatus = String(format: "Hills on: %.1f%% grade", Double(g) / 100) }
            case .stop?: if !simEnabled { ergStatus = "ERG off" }
            default: break
            }
        case .controlNotPermitted where r.requestOpcode != 0x00 && notPermittedRetries < 3 && (ergEnabled || simEnabled):
            // Trainer forgot we had control (e.g. after a reset): ask again and resend.
            notPermittedRetries += 1
            queue.reset()
            writeToken += 1
            startControl()
            return
        default:
            let why: String
            switch r.result {
            case .notSupported?: why = "not supported"
            case .invalidParameter?: why = "invalid value"
            case .failed?: why = "failed"
            case .controlNotPermitted?: why = "control not permitted"
            default: why = String(format: "code 0x%02X", r.rawResult)
            }
            if case .setSimulation? = sent { simRefused = why }
            ergStatus = "Trainer refused \(sent.map(Self.name(of:)) ?? "command"): \(why)"
        }
        writeNext()
    }

    private static func name(of c: ControlPointCommand) -> String {
        switch c {
        case .requestControl: return "Request Control"
        case .reset: return "Reset"
        case .setTargetPower(let w): return "target \(w) W"
        case .startOrResume: return "Start"
        case .stop: return "Stop"
        case .pause: return "Pause"
        case .setSimulation(let g): return String(format: "grade %.1f%%", Double(g) / 100)
        }
    }

    // MARK: Internals

    private func attach(_ p: CBPeripheral) {
        trainer = p
        p.delegate = self
        link = .connecting(p.name ?? "trainer")
        // A pending connect never times out in CoreBluetooth: it completes whenever the Hub wakes.
        central.connect(p, options: nil)
    }

    private func clearLiveData() {
        powerW = nil; power3sW = nil; cadenceRpm = nil; speedKmh = nil; heartRateBpm = nil
        power3s.reset()
        controlPoint = nil
        controlReady = false
        queue.reset()
        writeToken += 1
        if ergEnabled || simEnabled { ergStatus = "\(simEnabled ? "Hills" : "ERG") on, waiting for the trainer…" }
    }

    private func handleBikeData(_ data: Data) {
        lastRawHex = data.hex
        lastPacketAt = Date()
        guard let d = IndoorBikeData.parse(data) else { return }
        if let p = d.powerW {
            powerW = p
            power3sW = Int(power3s.add(Double(p), at: Date().timeIntervalSinceReferenceDate).rounded())
        }
        if let c = d.cadenceRpm { cadenceRpm = c }
        if let s = d.speedKmh { speedKmh = s }
        heartRateBpm = d.heartRateBpm.flatMap { $0 > 0 ? $0 : nil }
    }

    private static func looksLikeTrainer(name: String?, adv: [String: Any], ftms: CBUUID) -> Bool {
        let services = adv[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let serviceData = adv[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        return services.contains(ftms) || serviceData[ftms] != nil || (name?.hasPrefix("Zwift Hub") ?? false)
    }
}

extension TrainerConnection: CBCentralManagerDelegate {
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
                link = .bluetoothOff("Bluetooth permission denied. Allow BikeTrain in System Settings → Privacy & Security → Bluetooth.")
            case .poweredOff:
                link = .bluetoothOff("Bluetooth is off.")
            case .unsupported:
                link = .bluetoothOff("This Mac does not support Bluetooth LE.")
            default:
                link = .bluetoothOff("Waiting for Bluetooth…")
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            guard Self.looksLikeTrainer(name: name, adv: advertisementData, ftms: ftms) else { return }
            let entry = DiscoveredTrainer(id: peripheral.identifier, name: name ?? "Unnamed trainer", rssi: RSSI.intValue)
            if let i = found.firstIndex(where: { $0.id == entry.id }) { found[i] = entry } else { found.append(entry) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            savedID = peripheral.identifier
            link = .connected(peripheral.name ?? "trainer")
            servicesText = []
            peripheral.discoverServices(nil)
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
            clearLiveData()
            if userWantsConnection {
                attach(peripheral) // dropped: wait for it to come back
            } else {
                link = .idle
            }
        }
    }
}

extension TrainerConnection: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let chars = (service.characteristics ?? []).map { "\($0.uuid.uuidString)(\($0.properties.rawValue))" }
            servicesText.append("\(service.uuid.uuidString): \(chars.joined(separator: " "))")
            guard service.uuid == ftms else { return }
            for c in service.characteristics ?? [] {
                switch c.uuid.uuidString {
                case BLEUUID.indoorBikeData, BLEUUID.machineStatus:
                    peripheral.setNotifyValue(true, for: c)
                case BLEUUID.controlPoint:
                    controlPoint = c
                    peripheral.setNotifyValue(true, for: c) // indications must be on before any write
                case BLEUUID.ftmsFeature, BLEUUID.supportedPowerRange:
                    peripheral.readValue(for: c)
                default: break
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let data = characteristic.value else { return }
            switch characteristic.uuid.uuidString {
            case BLEUUID.indoorBikeData:
                handleBikeData(data)
            case BLEUUID.ftmsFeature:
                featuresText = MachineFeatures.parse(data)?.summary ?? data.hex
            case BLEUUID.supportedPowerRange:
                if let r = PowerRange.parse(data) {
                    powerRange = r
                    powerRangeText = "\(r.minW)–\(r.maxW) W, step \(r.stepW)"
                }
            case BLEUUID.controlPoint:
                handleControlResponse(data)
            case BLEUUID.machineStatus:
                machineStatus = MachineStatus.describe(data)
                if data.first == 0xFF, ergEnabled || simEnabled {
                    ergStatus = "Another app took control. Turn ERG off and on to take it back."
                }
            default:
                break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid.uuidString == BLEUUID.controlPoint else { return }
            if let error {
                ergStatus = "Could not open the trainer's control point: \(error.localizedDescription)"
                return
            }
            controlReady = characteristic.isNotifying
            if controlReady, ergEnabled || simEnabled { startControl() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard characteristic.uuid.uuidString == BLEUUID.controlPoint, let error else { return }
            ergStatus = "Write failed: \(error.localizedDescription)"
            writeToken += 1
            writeNext()
        }
    }
}
