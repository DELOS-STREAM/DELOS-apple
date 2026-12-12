import Foundation
import Testing
@testable import DelosPlayStation

/// The internet registration (spec 9.9) against Fixtures/ps-remote-play-internet-test-vectors.json, a copy of DELOS for
/// Android's docs/research file at 8517e6582 (PsInternetRegistrationTest of DELOS for Android).
struct InternetRegistrationTests {
    nonisolated(unsafe) static let vectors: [String: Any] = {
        let url = Bundle.module.url(forResource: "ps-remote-play-internet-test-vectors", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    private func hex(_ o: [String: Any], _ k: String) -> [UInt8] { Hex.bytes(o[k] as! String) }

    @Test(arguments: [("psn_regist_ps5", PSTarget.ps5v1), ("psn_regist_ps4", .ps4v10)])
    func vectors(name: String, target: PSTarget) {
        let t = Self.vectors[name] as! [String: Any]
        let custom = hex(t, "custom_data1"), data1 = hex(t, "data1"), data2 = hex(t, "data2")
        #expect(PSInternetRegistration.encryptedCustomData1(target: target, customData1: custom, data1: data1, data2: data2)
            == hex(t, "encrypted_custom_data1"))
        #expect(PSInternetRegistration.bright(target: target, customData1: custom, data1: data1, data2: data2, key0Off: t["key0_off"] as! Int)
            == hex(t, "bright"))
        #expect(PSInternetRegistration.aeropause(target: target, ambassador: hex(t, "ambassador"), key1Off: t["key1_off"] as! Int)
            == hex(t, "aeropause"))
    }

    @Test func requestCarriesTheClientAddressAndTheInternetKeys() throws {
        let amb = (0..<16).map { UInt8($0) }
        let one = [UInt8](repeating: 1, count: 16), two = [UInt8](repeating: 2, count: 16), three = [UInt8](repeating: 3, count: 16)
        let r = PSRegistrationRequest(internet: .ps5v1, accountID: Hex.bytes("0102030405060708"), customData1: one, data1: two, data2: three,
                                      clientAddress: "192.168.1.20", ambassador: amb)
        let text = PSHTTPResponse.latin1(r.bytes())
        #expect(text.contains("HOST: 192.168.1.20\r\n"))
        #expect(text.hasPrefix("POST /sie/ps5/rp/sess/rgst HTTP/1.1\r\n"))
        // The crypt is the internet one: bright from customData1, the ambassador as given
        #expect(r.crypt.bright == PSInternetRegistration.bright(target: .ps5v1, customData1: one, data1: two, data2: three, key0Off: r.key0Off))
        #expect(r.crypt.ambassador == amb)
        // The aeropause is in the filler at the PS5 places (3.4)
        let payload = r.payload()
        let aero = r.aeropause()
        #expect(Array(payload[0xC7..<0xCF]) == Array(aero[8..<16]))
        #expect(Array(payload[0x191..<0x199]) == Array(aero[0..<8]))
        // The console's answer decrypts with the same crypt
        let answer = "PS5-RegistKey: 0a0b0c0d\r\nRP-Key: 000102030405060708090a0b0c0d0e0f\r\nPS5-Mac: 112233445566\r\nPS5-Nickname: PS5-123\r\n"
        let parsed = try #require(r.parseBody(r.crypt.encrypt(0, Array(answer.utf8))))
        #expect(parsed.nickname == "PS5-123")
        #expect(parsed.morning == Hex.bytes("000102030405060708090a0b0c0d0e0f"))
    }
}
