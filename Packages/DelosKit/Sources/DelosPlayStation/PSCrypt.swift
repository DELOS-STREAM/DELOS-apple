import CommonCrypto
import CryptoKit
import Foundation

/// Hex text and bytes.
enum Hex {
    static func bytes(_ hex: String) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(hex.utf8.count / 2)
        var high: UInt8?
        for c in hex.utf8 {
            let v: UInt8 = switch c {
            case 48...57: c - 48
            case 97...102: c - 87
            case 65...70: c - 55
            default: 0
            }
            if let h = high { out.append(h << 4 | v); high = nil } else { high = v }
        }
        return out
    }

    static func string(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}

/// Which console and which RP-Version it speaks (docs/research/ps-remote-play-protocol.md, 1.3). The HMAC key of the RP crypt
/// follows the target: PS5 1.0 its own, PS4 8.0/9.0 the old one, everything else the PS4 one.
public enum PSTarget: String, Sendable, CaseIterable, Codable {
    case ps4v8 = "8.0", ps4v9 = "9.0", ps4v10 = "10.0", ps5v1 = "1.0"

    public var rpVersion: String { rawValue }
    public var isPS5: Bool { self == .ps5v1 }
    var isPre10: Bool { self == .ps4v8 || self == .ps4v9 }
    var registPath: String {
        switch self {
        case .ps4v8, .ps4v9: "/sce/rp/regist"
        case .ps4v10: "/sie/ps4/rp/sess/rgst"
        case .ps5v1: "/sie/ps5/rp/sess/rgst"
        }
    }
    var sessionPrefix: String {
        switch self {
        case .ps4v8, .ps4v9: "/sce/rp/session"
        case .ps4v10: "/sie/ps4/rp/sess/"
        case .ps5v1: "/sie/ps5/rp/sess/"
        }
    }
    var takionVersion: Int { isPS5 ? 12 : 9 }

    var hmacKey: [UInt8] {
        switch self {
        case .ps5v1: PsConstants.hmacKeyPs5
        case .ps4v8, .ps4v9: PsConstants.hmacKeyPs4Pre10
        case .ps4v10: PsConstants.hmacKeyPs4
        }
    }

    /// The protocol version a PS5 announces in its discovery answer.
    static let ps5Protocol = "00030010"

    /// The target for a discovery answer: PS5 by its protocol version, PS4 by its firmware code (1.3).
    public static func fromDiscovery(protocolVersion: String?, systemVersion: String?) -> PSTarget {
        let firmware = Int64(systemVersion ?? "") ?? 0
        if protocolVersion == ps5Protocol { return .ps5v1 }
        if firmware >= 8_000_000 { return .ps4v10 }
        if firmware >= 7_000_000 { return .ps4v9 }
        return .ps4v8
    }

    /// The target for an RP-Version string the console sent back; "5.0" counts as 9.0 (1.3).
    public static func fromRpVersion(_ version: String, ps5: Bool) -> PSTarget? {
        switch version.trimmingCharacters(in: .whitespaces) {
        case "1.0": ps5 ? .ps5v1 : nil
        case "8.0": .ps4v8
        case "9.0", "5.0": .ps4v9
        case "10.0": .ps4v10
        default: nil
        }
    }
}

/// The "RP crypt" of registration, session and ctrl (3.2): AES-128-CFB with key `bright`; the IV of counter n is the first 16
/// bytes of HMAC-SHA256(target key, ambassador ‖ n as 8 bytes BE). Every call starts a fresh stream at its counter.
struct RPCrypt: Sendable {
    let target: PSTarget
    let bright: [UInt8]
    let ambassador: [UInt8]

    func iv(_ counter: UInt64) -> [UInt8] {
        var mac = HMAC<SHA256>(key: SymmetricKey(data: target.hmacKey))
        mac.update(data: ambassador)
        mac.update(data: withUnsafeBytes(of: counter.bigEndian) { Array($0) })
        return Array(Array(mac.finalize()).prefix(16))
    }

    func encrypt(_ counter: UInt64, _ data: [UInt8]) -> [UInt8] { cfb(CCOperation(kCCEncrypt), counter, data) }
    func decrypt(_ counter: UInt64, _ data: [UInt8]) -> [UInt8] { cfb(CCOperation(kCCDecrypt), counter, data) }

    private func cfb(_ op: CCOperation, _ counter: UInt64, _ data: [UInt8]) -> [UInt8] {
        let iv = iv(counter)
        var ref: CCCryptorRef?
        let created = CCCryptorCreateWithMode(op, CCMode(kCCModeCFB), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
                                              iv, bright, bright.count, nil, 0, 0, 0, &ref)
        precondition(created == kCCSuccess, "AES-CFB setup")
        defer { CCCryptorRelease(ref) }
        var out = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        let status = CCCryptorUpdate(ref, data, data.count, &out, out.count, &moved)
        precondition(status == kCCSuccess && moved == data.count, "AES-CFB")
        return out
    }

    /// The session crypt from the console's nonce and the stored morning (4.2).
    static func session(target: PSTarget, nonce: [UInt8], morning: [UInt8]) -> RPCrypt {
        precondition(nonce.count == 16 && morning.count == 16)
        var amb = [UInt8](repeating: 0, count: 16)
        var bright = [UInt8](repeating: 0, count: 16)
        func b(_ x: Int) -> UInt8 { UInt8(truncatingIfNeeded: x) }
        switch target {
        case .ps4v8, .ps4v9:
            let echoA = PsConstants.echoA, echoB = PsConstants.echoB
            for i in 0..<16 {
                amb[i] = b(Int(nonce[i]) - i - 0x27) ^ echoA[i]
                bright[i] = (b(Int(morning[i]) - i + 0x34) ^ echoB[i]) ^ nonce[i]
            }
        case .ps4v10:
            let a = row(PsConstants.keysAPs4, Int(nonce[0]) >> 3), bb = row(PsConstants.keysBPs4, Int(nonce[7]) >> 3)
            for i in 0..<16 {
                amb[i] = b(Int(nonce[i]) + 0x36 + i) ^ a[i]
                bright[i] = b(Int(bb[i] ^ morning[i]) + 0x21 + i) ^ nonce[i]
            }
        case .ps5v1:
            let a = row(PsConstants.keysAPs5, Int(nonce[0]) >> 3), bb = row(PsConstants.keysBPs5, Int(nonce[7]) >> 3)
            for i in 0..<16 {
                amb[i] = b(Int(nonce[i]) - 0x2D - i) ^ a[i]
                bright[i] = (b(Int(morning[i]) + 0x18 + i) ^ nonce[i]) ^ bb[i]
            }
        }
        return RPCrypt(target: target, bright: bright, ambassador: amb)
    }

    /// The registration crypt (3.4): `pin` is the 8-digit number; `key0Off` comes from the payload filler.
    static func registration(target: PSTarget, ambassador: [UInt8], pin: UInt32, key0Off: Int) -> RPCrypt {
        var bright: [UInt8]
        if target.isPre10 {
            bright = PsConstants.registAesKeyPs4Pre10
        } else {
            let table = target.isPS5 ? PsConstants.keys0Ps5 : PsConstants.keys0Ps4
            bright = (0..<16).map { table[$0 * 32 + key0Off] }
        }
        let pinBytes = withUnsafeBytes(of: pin.bigEndian) { Array($0) }
        let at = target.isPre10 ? 0 : 12
        for i in 0..<4 { bright[at + i] ^= pinBytes[i] }
        return RPCrypt(target: target, bright: bright, ambassador: ambassador)
    }

    private static func row(_ table: [UInt8], _ index: Int) -> [UInt8] { Array(table[(index * 16)..<(index * 16 + 16)]) }
}
