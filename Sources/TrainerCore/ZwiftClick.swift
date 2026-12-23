import Foundation

/// Zwift Click protocol, from open-source projects (zwiftplay, BikeControl/SwiftControl).
/// Service and characteristic UUIDs are confirmed from your Mac Zwift logs; the message
/// formats below are NOT yet confirmed on your Click. The app logs raw messages to check them.
public enum ZwiftUUID {
    public static let service = "00000001-19CA-4651-86E5-FA29DCDD09D1"
    public static let asyncNotify = "00000002-19CA-4651-86E5-FA29DCDD09D1"  // button events
    public static let syncWrite = "00000003-19CA-4651-86E5-FA29DCDD09D1"    // commands to the Click
    public static let syncIndicate = "00000004-19CA-4651-86E5-FA29DCDD09D1" // replies
    public static let unknown6 = "00000006-19CA-4651-86E5-FA29DCDD09D1"     // seen on your Click; purpose unknown

    /// Zwift's Bluetooth company ID in manufacturer data (0x094A, little-endian).
    public static let companyID: [UInt8] = [0x4A, 0x09]
    public static let rideOn = Data("RideOn".utf8)
}

public enum ClickButton: String, Sendable { case plus, minus }

public enum ClickMessage: Equatable, Sendable {
    case rideOn(extra: Data)
    /// true = held down. On the Click, the protobuf value 0 means pressed.
    case buttons(plus: Bool, minus: Bool)
    case battery(percent: Int)
    case keepAlive
    case unknown(type: UInt8)

    public static let clickStatusType: UInt8 = 0x37
    public static let batteryType: UInt8 = 0x19
    public static let emptyType: UInt8 = 0x15

    public static func parse(_ data: Data) -> ClickMessage? {
        guard let type = data.first else { return nil }
        if data.starts(with: ZwiftUUID.rideOn) {
            return .rideOn(extra: data.dropFirst(ZwiftUUID.rideOn.count))
        }
        let body = data.dropFirst()
        switch type {
        case clickStatusType:
            // ClickKeyPadStatus { 1: plus, 2: minus } with 0 = pressed, 1 = released.
            let f = Protobuf.varintFields(Data(body))
            return .buttons(plus: f[1] == 0, minus: f[2] == 0)
        case batteryType:
            guard let level = Protobuf.varintFields(Data(body))[1] else { return .unknown(type: type) }
            return .battery(percent: Int(level))
        case emptyType:
            return .keepAlive
        default:
            return .unknown(type: type)
        }
    }
}

/// Turns held/released states into single presses (fires on the press edge only).
public struct ClickPressDetector: Sendable {
    private var plusDown = false
    private var minusDown = false
    public init() {}

    public mutating func update(plus: Bool, minus: Bool) -> [ClickButton] {
        var out: [ClickButton] = []
        if plus && !plusDown { out.append(.plus) }
        if minus && !minusDown { out.append(.minus) }
        plusDown = plus
        minusDown = minus
        return out
    }
}

/// Just enough protobuf to read varint fields. Other wire types are skipped.
public enum Protobuf {
    public static func varintFields(_ data: Data) -> [Int: UInt64] {
        let b = [UInt8](data)
        var i = 0
        var out: [Int: UInt64] = [:]
        func varint() -> UInt64? {
            var v: UInt64 = 0, shift: UInt64 = 0
            while i < b.count, shift < 64 {
                let byte = b[i]; i += 1
                v |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return v }
                shift += 7
            }
            return nil
        }
        while i < b.count {
            guard let key = varint() else { break }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0: guard let v = varint() else { return out }; out[field] = v
            case 1: i += 8
            case 2: guard let len = varint() else { return out }; i += Int(len)
            case 5: i += 4
            default: return out
            }
        }
        return out
    }
}
