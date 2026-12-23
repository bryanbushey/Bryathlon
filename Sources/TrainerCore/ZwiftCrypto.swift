import CommonCrypto
import CryptoKit
import Foundation

/// Some Zwift controller firmware only talks after an encrypted hello. Scheme from github.com/ajchellew/zwiftplay:
/// swap P-256 public keys, HKDF-SHA256 the shared secret into a 32-byte AES key + 4-byte IV, then every message is
/// a 4-byte counter + AES-CCM payload with a 4-byte tag, nonce = IV + counter.
public struct ZwiftCrypto: Sendable {
    private let privateKey = P256.KeyAgreement.PrivateKey()
    private var key: Data?, iv: Data?

    public init() {}

    public var isReady: Bool { key != nil }
    /// 64 bytes: x then y.
    public var publicKey: Data { privateKey.publicKey.rawRepresentation }
    /// The hello that asks for encryption.
    public var hello: Data { ZwiftUUID.rideOn + Data([0x01, 0x02]) + publicKey }

    /// `reply` is the controller's whole answer: RideOn, two bytes, its 64-byte public key. False if it holds no key.
    public mutating func accept(reply: Data) -> Bool {
        let head = ZwiftUUID.rideOn.count + 2
        guard reply.starts(with: ZwiftUUID.rideOn), reply.count >= head + 64 else { return false }
        return agree(devicePublicKey: Data(reply.dropFirst(head).prefix(64)))
    }

    /// Salt = the controller's key then the app's. `appIsDevice` swaps them (only for checking both ends).
    public mutating func agree(devicePublicKey raw: Data, appIsDevice: Bool = false) -> Bool {
        guard let theirs = try? P256.KeyAgreement.PublicKey(rawRepresentation: raw),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: theirs) else { return false }
        let salt = appIsDevice ? publicKey + raw : raw + publicKey
        let k = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(), outputByteCount: 36)
        let bytes = k.withUnsafeBytes { Data($0) }
        key = Data(bytes.prefix(32)); iv = Data(bytes.suffix(4))
        return true
    }

    public func open(_ message: Data) -> Data? {
        guard let key, let iv, message.count > 8 else { return nil }
        let m = Data(message)
        return AESCCM.open(Data(m.dropFirst(4)), key: key, nonce: iv + m.prefix(4), tagLength: 4)
    }

    public func seal(_ plain: Data, counter: UInt32) -> Data? {
        guard let key, let iv else { return nil }
        let c = withUnsafeBytes(of: counter.littleEndian) { Data($0) }
        return AESCCM.seal(plain, key: key, nonce: iv + c, tagLength: 4).map { c + $0 }
    }
}

/// AES-CCM (RFC 3610), which CryptoKit doesn't have. Output is ciphertext followed by the tag.
public enum AESCCM {
    public static func seal(_ plain: Data, key: Data, nonce: Data, aad: Data = Data(), tagLength: Int) -> Data? {
        guard let tag = mac(plain, key: key, nonce: nonce, aad: aad, tagLength: tagLength),
              let body = stream(plain, key: key, nonce: nonce), let s0 = counterBlock(0, key: key, nonce: nonce) else { return nil }
        return body + Data(zip(tag, s0).map { $0 ^ $1 })
    }

    public static func open(_ sealed: Data, key: Data, nonce: Data, aad: Data = Data(), tagLength: Int) -> Data? {
        guard sealed.count >= tagLength,
              let plain = stream(Data(sealed.dropLast(tagLength)), key: key, nonce: nonce),
              let tag = mac(plain, key: key, nonce: nonce, aad: aad, tagLength: tagLength),
              let s0 = counterBlock(0, key: key, nonce: nonce) else { return nil }
        return Data(zip(tag, s0).map { $0 ^ $1 }) == Data(sealed.suffix(tagLength)) ? plain : nil
    }

    private static func bigEndian(_ n: Int, _ count: Int) -> [UInt8] {
        (0..<count).reversed().map { $0 < 8 ? UInt8((n >> (8 * $0)) & 0xFF) : 0 }
    }

    private static func counterBlock(_ i: Int, key: Data, nonce: Data) -> [UInt8]? {
        let l = 15 - nonce.count
        return aes([UInt8(l - 1)] + nonce + bigEndian(i, l), key: key)
    }

    private static func stream(_ data: Data, key: Data, nonce: Data) -> Data? {
        let input = [UInt8](data)
        var out = Data(capacity: input.count)
        for start in stride(from: 0, to: input.count, by: 16) {
            guard let s = counterBlock(start / 16 + 1, key: key, nonce: nonce) else { return nil }
            out.append(contentsOf: zip(input[start..<min(start + 16, input.count)], s).map { $0 ^ $1 })
        }
        return out
    }

    private static func mac(_ plain: Data, key: Data, nonce: Data, aad: Data, tagLength: Int) -> [UInt8]? {
        let l = 15 - nonce.count
        guard (2...8).contains(l), aad.count < 0xFF00 else { return nil }
        func padded(_ b: [UInt8]) -> [UInt8] { b + [UInt8](repeating: 0, count: (16 - b.count % 16) % 16) }
        var blocks = [UInt8((aad.isEmpty ? 0 : 64) + (tagLength - 2) / 2 * 8 + l - 1)] + [UInt8](nonce) + bigEndian(plain.count, l)
        if !aad.isEmpty { blocks += padded(bigEndian(aad.count, 2) + [UInt8](aad)) }
        blocks += padded([UInt8](plain))
        var x = [UInt8](repeating: 0, count: 16)
        for start in stride(from: 0, to: blocks.count, by: 16) {
            guard let next = aes(zip(x, blocks[start..<start + 16]).map { $0 ^ $1 }, key: key) else { return nil }
            x = next
        }
        return Array(x.prefix(tagLength))
    }

    /// One AES block.
    private static func aes(_ block: [UInt8], key: Data) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: 16), moved = 0
        let status = key.withUnsafeBytes {
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                    $0.baseAddress, key.count, nil, block, 16, &out, 16, &moved)
        }
        return status == kCCSuccess ? out : nil
    }
}
