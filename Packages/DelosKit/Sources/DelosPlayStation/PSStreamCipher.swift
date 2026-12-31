import CommonCrypto
import CryptoKit
import CSecp256k1
import DelosCore
import Foundation
import Security

/// The stream encryption of one direction (5.5): index 2 is what the client sends, index 3 what the console sends.
/// key ‖ iv = HMAC-SHA256(secret, 01 ‖ index ‖ 00 ‖ handshake_key ‖ 01 00). The keystream is AES-ECB of iv + n (iv a 128-bit
/// little-endian integer); the 4-byte MAC is AES-GCM over the datagram with a per-45000-bytes key and the IV iv + ⌊p/16⌋.
/// Not Sendable: one owner (the stream actor of its direction) uses it.
final class PSStreamCipher {
    let key: [UInt8]
    let iv: [UInt8]
    /// `iv` as the two little-endian words of its 128-bit integer, for the keystream's counters.
    private let ivLow: UInt64, ivHigh: UInt64
    /// The MAC key of the first 45000 bytes, from which every later one is made.
    private let gmacBase: [UInt8]
    /// The newest MAC keys. A stream of 50 Mbit/s goes through 139 of them a second and never needs one of them again; a packet
    /// later than these has its key made once more.
    private var gmacKeys: [(index: UInt64, key: SymmetricKey)] = []
    private static let keptGmacKeys = 8
    private let ecb: CCCryptorRef
    private var counters = [UInt8](repeating: 0, count: 2048)
    private var stream = [UInt8](repeating: 0, count: 2048)

    init(index: UInt8, handshakeKey: [UInt8], secret: [UInt8]) {
        var mac = HMAC<SHA256>(key: SymmetricKey(data: secret))
        mac.update(data: [1, index, 0])
        mac.update(data: handshakeKey)
        mac.update(data: [1, 0])
        let h = Array(mac.finalize())
        key = Array(h[0..<16])
        iv = Array(h[16..<32])
        gmacBase = Self.fold(SHA256.hash(data: key + iv))
        ivLow = iv.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 0, as: UInt64.self)) }
        ivHigh = iv.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
        var ref: CCCryptorRef?
        let status = CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                                     key, key.count, nil, &ref)
        precondition(status == kCCSuccess && ref != nil, "AES-ECB setup")
        ecb = ref!
    }

    deinit { CCCryptorRelease(ecb) }

    /// The keystream covering `length` bytes from `position`, in `stream` from offset `position` mod 16. Runs for every
    /// datagram: the counters are written a word at a time, which stays quick in an unoptimized (debug) build too.
    private func fill(_ position: UInt64, _ length: Int) {
        let first = position / 16
        let blocks = (Int(position % 16) + length + 15) / 16
        let bytes = blocks * 16
        if counters.count < bytes { counters = [UInt8](repeating: 0, count: bytes); stream = [UInt8](repeating: 0, count: bytes) }
        let low = ivLow, high = ivHigh
        counters.withUnsafeMutableBytes { out in
            for b in 0..<blocks {
                let (sum, carry) = low.addingReportingOverflow(first &+ UInt64(b))
                out.storeBytes(of: sum.littleEndian, toByteOffset: b * 16, as: UInt64.self)
                out.storeBytes(of: (carry ? high &+ 1 : high).littleEndian, toByteOffset: b * 16 + 8, as: UInt64.self)
            }
        }
        var moved = 0
        let status = CCCryptorUpdate(ecb, counters, bytes, &stream, bytes, &moved)
        precondition(status == kCCSuccess && moved == bytes, "AES-ECB")
    }

    /// `length` keystream bytes starting at byte position `position`.
    func keystream(_ position: UInt64, _ length: Int) -> [UInt8] {
        fill(position, length)
        let from = Int(position % 16)
        return Array(stream[from..<(from + length)])
    }

    /// XOR in place with the keystream at `position` (encrypt and decrypt are the same), eight bytes at a time: every video
    /// datagram goes through here, and a byte loop held the stream queue behind the console's bitrate in a debug build.
    func apply(_ data: inout [UInt8], range: Range<Int>, position: UInt64) {
        precondition(range.lowerBound >= 0 && range.upperBound <= data.count, "keystream range")
        fill(position, range.count)
        let from = Int(position % 16)
        let count = range.count, start = range.lowerBound
        stream.withUnsafeBytes { key in
            data.withUnsafeMutableBytes { bytes in
                var i = 0
                while i + 8 <= count {
                    let word = bytes.loadUnaligned(fromByteOffset: start + i, as: UInt64.self)
                        ^ key.loadUnaligned(fromByteOffset: from + i, as: UInt64.self)
                    bytes.storeBytes(of: word, toByteOffset: start + i, as: UInt64.self)
                    i += 8
                }
                while i < count {
                    bytes[start + i] ^= key[from + i]
                    i += 1
                }
            }
        }
    }

    func gmacKey(_ index: UInt64) -> [UInt8] {
        index == 0 ? gmacBase : Self.fold(SHA256.hash(data: gmacBase + Self.addLE(iv, index * 44910)))
    }

    private static func fold(_ digest: SHA256.Digest) -> [UInt8] {
        let d = Array(digest)
        return (0..<16).map { d[$0] ^ d[$0 + 16] }
    }

    private func newGmacKey(_ index: UInt64) -> SymmetricKey {
        let key = SymmetricKey(data: gmacKey(index))
        if gmacKeys.count == Self.keptGmacKeys { gmacKeys.removeFirst() }
        gmacKeys.append((index, key))
        return key
    }

    /// The 4-byte MAC of `datagram` (its MAC and, for CONTROL/CONGESTION, key-position fields already zeroed) at `position`.
    func gmac(_ datagram: [UInt8], position: UInt64) -> [UInt8] {
        let keyIndex = (max(position, 1) - 1) / 45000
        let symmetric = gmacKeys.last { $0.index == keyIndex }?.key ?? newGmacKey(keyIndex)
        // A 16-byte GCM nonce: CryptoKit derives J0 with GHASH as the GCM standard does for nonces other than 12 bytes
        let nonce = try! AES.GCM.Nonce(data: Self.addLE(iv, position / 16))
        let box = try! AES.GCM.seal(Data(), using: symmetric, nonce: nonce, authenticating: datagram)
        return Array(box.tag.prefix(4))
    }

    /// `base` as a 128-bit little-endian integer plus `n`, modulo 2^128.
    static func addLE(_ base: [UInt8], _ n: UInt64) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        out.withUnsafeMutableBufferPointer { addLE(base, n, into: $0, at: 0) }
        return out
    }

    private static func addLE(_ base: [UInt8], _ n: UInt64, into out: UnsafeMutableBufferPointer<UInt8>, at: Int) {
        var carry = n
        var c: UInt64 = 0
        for i in 0..<16 {
            let sum = UInt64(base[i]) + (carry & 0xFF) + c
            out[at + i] = UInt8(truncatingIfNeeded: sum)
            c = sum >> 8
            carry >>= 8
        }
    }
}

/// ECDH on secp256k1 (6.1) through bitcoin-core/secp256k1: no Apple API has this curve.
struct PSECDH: Sendable {
    /// The uncompressed public point, 65 bytes (04 ‖ X ‖ Y).
    let publicKey: [UInt8]
    private let privateKey: [UInt8]

    /// A fresh key pair, or the one of `privateKey` (32 big-endian bytes; tests).
    init(privateKey given: [UInt8]? = nil) {
        let ctx = Self.context
        var d = given ?? []
        if given == nil {
            repeat {
                d = SecureRandom.bytes(32)
            } while secp256k1_ec_seckey_verify(ctx, d) != 1
        }
        precondition(secp256k1_ec_seckey_verify(ctx, d) == 1, "secp256k1 private key")
        var point = secp256k1_pubkey()
        precondition(secp256k1_ec_pubkey_create(ctx, &point, d) == 1)
        var out = [UInt8](repeating: 0, count: 65)
        var length = 65
        precondition(secp256k1_ec_pubkey_serialize(ctx, &out, &length, &point, UInt32(SECP256K1_EC_UNCOMPRESSED)) == 1)
        publicKey = out
        privateKey = d
    }

    /// HMAC-SHA256(handshake_key, public key): the signature BIG carries.
    func signature(handshakeKey: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: publicKey, using: SymmetricKey(data: handshakeKey)))
    }

    /// The 32-byte X coordinate of d · peer; nil when `peerPublic` is not a point of the curve.
    func sharedSecret(_ peerPublic: [UInt8]) -> [UInt8]? {
        let ctx = Self.context
        var peer = secp256k1_pubkey()
        guard secp256k1_ec_pubkey_parse(ctx, &peer, peerPublic, peerPublic.count) == 1 else { return nil }
        var out = [UInt8](repeating: 0, count: 32)
        // The raw X coordinate (the library's default hashes it): copy x, ignore y
        let rawX: secp256k1_ecdh_hash_function = { output, x, _, _ in
            guard let output, let x else { return 0 }
            output.update(from: x, count: 32)
            return 1
        }
        guard secp256k1_ecdh(ctx, &out, &peer, privateKey, rawX, nil) == 1 else { return nil }
        return out
    }

    /// One context for the process (the static one refuses public key creation); never mutated after creation.
    nonisolated(unsafe) private static let context: OpaquePointer = {
        let context = secp256k1_context_create(UInt32(SECP256K1_CONTEXT_NONE))!
        var seed = SecureRandom.bytes(32)
        precondition(secp256k1_context_randomize(context, &seed) == 1)
        return context
    }()
}
