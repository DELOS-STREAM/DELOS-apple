import Foundation
import Testing
@testable import DelosPlayStation

/// The cross-platform test vectors of DELOS for Android (Fixtures/ps-remote-play-test-vectors.json, a copy of its
/// docs/research file at 865db2ea2): the Apple port must produce the same bytes.
struct CryptVectorTests {
    nonisolated(unsafe) static let vectors: [String: Any] = {
        let url = Bundle.module.url(forResource: "ps-remote-play-test-vectors", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    private func o(_ name: String) -> [String: Any] { Self.vectors[name] as! [String: Any] }
    private func hex(_ o: [String: Any], _ k: String) -> [UInt8] { Hex.bytes(o[k] as! String) }

    @Test(arguments: [("session_ps4_9", PSTarget.ps4v9), ("session_ps4_10", .ps4v10), ("session_ps5_1", .ps5v1)])
    func sessionKeys(name: String, target: PSTarget) {
        let t = o(name)
        let c = RPCrypt.session(target: target, nonce: hex(t, "nonce"), morning: hex(t, "morning"))
        #expect(c.bright == hex(t, "bright"))
        #expect(c.ambassador == hex(t, "ambassador"))
        #expect(c.iv(0) == hex(t, "iv_counter0"))
        #expect(c.iv(1) == hex(t, "iv_counter1"))
        #expect(c.encrypt(0, hex(t, "plaintext")) == hex(t, "ciphertext_counter0"))
        #expect(c.encrypt(5, hex(t, "plaintext")) == hex(t, "ciphertext_counter5"))
        #expect(c.decrypt(5, hex(t, "ciphertext_counter5")) == hex(t, "plaintext"))
    }

    @Test(arguments: [("regist_ps4_9", PSTarget.ps4v9), ("regist_ps4_10", .ps4v10), ("regist_ps5_1", .ps5v1)])
    func registrationCrypt(name: String, target: PSTarget) {
        let t = o(name)
        let c = RPCrypt.registration(target: target, ambassador: hex(t, "ambassador"), pin: UInt32(t["pin"] as! Int),
                                     key0Off: t["key0_off"] as! Int)
        #expect(c.bright == hex(t, "bright"))
        #expect(c.iv(0) == hex(t, "iv_counter0"))
        #expect(c.encrypt(0, hex(t, "inner_plaintext")) == hex(t, "inner_ciphertext"))
    }

    @Test func ecdh() {
        let t = o("ecdh")
        let client = PSECDH(privateKey: hex(t, "client_private"))
        #expect(client.publicKey == hex(t, "client_public"))
        #expect(client.sharedSecret(hex(t, "console_public")) == hex(t, "shared_secret"))
        #expect(client.signature(handshakeKey: hex(t, "handshake_key")) == hex(t, "client_sig"))
        let console = PSECDH(privateKey: hex(t, "console_private"))
        #expect(console.sharedSecret(client.publicKey) == hex(t, "shared_secret"))
        #expect(PSECDH().publicKey.count == 65)
        #expect(client.sharedSecret([4, 1, 2]) == nil)
    }

    @Test(arguments: [("gk_index2", UInt8(2)), ("gk_index3", 3)])
    func streamCipher(name: String, index: UInt8) {
        let t = o(name)
        let gk = PSStreamCipher(index: index, handshakeKey: hex(t, "handshake_key"), secret: hex(t, "ecdh_secret"))
        #expect(gk.key == hex(t, "key"))
        #expect(gk.iv == hex(t, "iv"))
        #expect(gk.gmacKey(0) == hex(t, "gmac_key_index0"))
        #expect(gk.gmacKey(1) == hex(t, "gmac_key_index1"))
        #expect(gk.keystream(0, 32) == hex(t, "keystream_pos0_32"))
        #expect(gk.keystream(0x18, 20) == hex(t, "keystream_pos0x18_20"))
        let data = hex(t, "data")
        #expect(gk.gmac(data, position: 0) == hex(t, "gmac_pos0"))
        #expect(gk.gmac(data, position: 0x30) == hex(t, "gmac_pos0x30"))
        #expect(gk.gmac(data, position: 45001) == hex(t, "gmac_pos45001"))
        var copy = data
        gk.apply(&copy, range: 0..<copy.count, position: 0x18)
        gk.apply(&copy, range: 0..<copy.count, position: 0x18)
        #expect(copy == data)
    }

    @Test func targets() {
        #expect(PSTarget.fromDiscovery(protocolVersion: "00030010", systemVersion: nil) == .ps5v1)
        #expect(PSTarget.fromDiscovery(protocolVersion: nil, systemVersion: "8050001") == .ps4v10)
        #expect(PSTarget.fromDiscovery(protocolVersion: nil, systemVersion: "7020001") == .ps4v9)
        #expect(PSTarget.fromRpVersion("5.0", ps5: false) == .ps4v9)
        #expect(PSTarget.fromRpVersion("1.0", ps5: false) == nil)
    }
}
