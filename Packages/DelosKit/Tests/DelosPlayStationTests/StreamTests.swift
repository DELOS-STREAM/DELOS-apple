import Testing
@testable import DelosPlayStation

/// The AV datagram layout and its MAC check (5.6), with the stream cipher of the vectors' handshake.
struct StreamTests {
    private func cipher() -> PSStreamCipher {
        PSStreamCipher(index: 3, handshakeKey: Hex.bytes("202122232425262728292a2b2c2d2e2f"),
                       secret: Hex.bytes("303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f"))
    }

    /// A video datagram as the console sends it: header, then the payload encrypted at key position + 16, then the GMAC.
    private func videoDatagram(position: UInt64, payload: [UInt8], crypt: PSStreamCipher) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 0x15)
        d[0] = 2
        d[1] = 0; d[2] = 7          // packet index
        d[3] = 0x01; d[4] = 0x02    // frame index 258
        // unit 3 of 6 units (5 + 1), 1 FEC unit
        let unit: UInt32 = 3 << 21 | 5 << 10 | 1
        d[5] = UInt8(unit >> 24); d[6] = UInt8(truncatingIfNeeded: unit >> 16); d[7] = UInt8(truncatingIfNeeded: unit >> 8); d[8] = UInt8(truncatingIfNeeded: unit)
        d[9] = 3
        let p = UInt32(truncatingIfNeeded: position)
        d[0x0E] = UInt8(p >> 24); d[0x0F] = UInt8(truncatingIfNeeded: p >> 16); d[0x10] = UInt8(truncatingIfNeeded: p >> 8); d[0x11] = UInt8(truncatingIfNeeded: p)
        d[0x14] = 2 << 5            // adaptive profile 2
        var body = payload
        crypt.apply(&body, range: 0..<body.count, position: position + 16)
        d += body
        let mac = crypt.gmac(d, position: position)
        for i in 0..<4 { d[0x0A + i] = mac[i] }
        return d
    }

    @Test func videoPacketRoundTrip() {
        let payload: [UInt8] = Array(0..<40)
        var d = videoDatagram(position: 0x40, payload: payload, crypt: cipher())
        let packet = PSAVPacket.parse(&d, v12: true, crypt: cipher(), keyPosition: 0x40)
        #expect(packet?.video == true)
        #expect(packet?.frameIndex == 258)
        #expect(packet?.unitIndex == 3)
        #expect(packet?.unitsInFrame == 6)
        #expect(packet?.fecOrAudioDesc == 1)
        #expect(packet?.adaptiveIndex == 2)
        #expect(packet?.payload == payload)
    }

    @Test func badMacIsDropped() {
        var d = videoDatagram(position: 0x40, payload: Array(0..<40), crypt: cipher())
        d[d.count - 1] ^= 1
        #expect(PSAVPacket.parse(&d, v12: true, crypt: cipher(), keyPosition: 0x40) == nil)
    }

    /// A stream of 50 Mbit/s uses 139 MAC keys a second: kept for ever they fill the memory within a few hours.
    @Test func aLongStreamDoesNotKeepTheMacKeysItIsDoneWith() {
        let crypt = cipher(), packet = [UInt8](repeating: 0, count: 20)
        let first = crypt.gmac(packet, position: 1)
        for span in UInt64(0)...2_000 { _ = crypt.gmac(packet, position: span * 45_000 + 1) }
        let kept = Mirror(reflecting: crypt).children.filter { $0.label?.hasPrefix("gmac") == true }.map { Mirror(reflecting: $0.value).children.count }.reduce(0, +)
        #expect(kept < 50)
        #expect(crypt.gmac(packet, position: 1) == first, "a packet from long ago still has its own key")
    }

    @Test func payloadOffsets() {
        #expect(PSAVPacket.payloadOffset([0x02], v12: true) == 0x15)
        #expect(PSAVPacket.payloadOffset([0x12], v12: true) == 0x18)
        #expect(PSAVPacket.payloadOffset([0x03], v12: false) == 0x13)
        #expect(PSAVPacket.payloadOffset([0x03], v12: true) == 0x14)
        #expect(PSAVPacket.payloadOffset([0x13], v12: true) == 0x17)
    }

    /// Decryption touches exactly the payload's bytes with the keystream of its position, whatever the payload's start,
    /// length and position in the keystream (whole words and a remainder).
    @Test(arguments: [0, 5, 0x18, 45_001, 1 << 40 + 7] as [UInt64])
    func applyXorsTheKeystreamOverTheRange(position: UInt64) {
        let crypt = cipher()
        for start in [0, 3, 0x15] {
            for length in [0, 1, 7, 8, 9, 31, 1400] {
                let data = (0..<(start + length + 5)).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }
                var expected = data
                for (k, byte) in crypt.keystream(position, length).enumerated() { expected[start + k] ^= byte }
                var applied = data
                crypt.apply(&applied, range: start..<(start + length), position: position)
                #expect(applied == expected)
            }
        }
    }
}
