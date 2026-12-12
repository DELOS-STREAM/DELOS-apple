import Foundation

/// The keys of the registration made at every internet connection (docs/research/ps-remote-play-internet.md of DELOS for
/// Android, 9.9; the request is ``PSRegistrationRequest/init(internet:accountID:customData1:data1:data2:clientAddress:ambassador:)``).
enum PSInternetRegistration {
    /// E (9.9): RP-crypt encryption of customData1 at counter 0, with bright = data1 and ambassador = data2.
    static func encryptedCustomData1(target: PSTarget, customData1: [UInt8], data1: [UInt8], data2: [UInt8]) -> [UInt8] {
        RPCrypt(target: target, bright: data1, ambassador: data2).encrypt(0, customData1)
    }

    /// bright[i] = KEYS_0[i·32 + key0Off] XOR E[i].
    static func bright(target: PSTarget, customData1: [UInt8], data1: [UInt8], data2: [UInt8], key0Off: Int) -> [UInt8] {
        let e = encryptedCustomData1(target: target, customData1: customData1, data1: data1, data2: data2)
        let table = target.isPS5 ? PsConstants.keys0Ps5 : PsConstants.keys0Ps4
        return (0..<16).map { table[$0 * 32 + key0Off] ^ e[$0] }
    }

    /// aeropause[i] = ((amb[i] − i + w) mod 256) XOR KEYS_1[i·32 + key1Off]; w = +0x2B (PS5), −0x29 (PS4).
    static func aeropause(target: PSTarget, ambassador: [UInt8], key1Off: Int) -> [UInt8] {
        let table = target.isPS5 ? PsConstants.keys1Ps5 : PsConstants.keys1Ps4
        let w = target.isPS5 ? 0x2B : -0x29
        return (0..<16).map { UInt8((Int(ambassador[$0]) - $0 + w) & 0xFF) ^ table[$0 * 32 + key1Off] }
    }
}
