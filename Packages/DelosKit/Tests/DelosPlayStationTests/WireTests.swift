import Foundation
import Testing
@testable import DelosPlayStation

struct WireTests {
    private func vector(_ name: String) -> [UInt8] { Hex.bytes(CryptVectorTests.vectors[name] as! String) }

    @Test func fecVectorsAndAllTwoErasures() {
        let t = CryptVectorTests.vectors["fec_k3_m2"] as! [String: Any]
        let sources = (t["sources"] as! [String]).map(Hex.bytes)
        let parity = (t["parity"] as! [String]).map(Hex.bytes)
        #expect(PSFEC.matrix(sources: 3, parities: 2) == t["matrix"] as! [[Int]])
        #expect(PSFEC.encode(sources, parities: 2) == parity)
        for a in 0..<5 { for b in (a + 1)..<5 {
            var units: [[UInt8]?] = (sources + parity).map { $0 }
            units[a] = nil; units[b] = nil
            #expect(PSFEC.decode(&units, sources: 3, parities: 2))
            #expect(Array(units.prefix(3)) == sources.map { Optional($0) })
        } }
        var tooMany: [[UInt8]?] = [nil, nil, nil, parity[0], parity[1]]
        #expect(!PSFEC.decode(&tooMany, sources: 3, parities: 2))
        for a in 1..<256 { #expect(PSFEC.mul(a, PSFEC.inv(a)) == 1) }
        #expect(PSFEC.mul(0, 127) == 0)
        #expect(PSFEC.encode([[1], [2, 3]], parities: 1) == PSFEC.encode([[1, 0], [2, 3]], parities: 1))
    }

    @Test func feedbackVectors() {
        #expect(PSFeedback.state(PSControllerState(), v12: true) == vector("feedback_state_idle_v12"))
        #expect(PSButton.cross.event(true) == vector("history_cross_down"))
        #expect(PSFeedback.touchEvent(down: true, id: 3, x: 1000, y: 500) == vector("history_touch_down"))
        var sample = PSControllerState()
        sample.gyroX = 0.5; sample.gyroY = -1.25; sample.gyroZ = 2
        sample.accelX = 0.1; sample.accelY = 0.98; sample.accelZ = -0.2
        sample.orientX = 0.1; sample.orientY = 0.2; sample.orientZ = 0.3; sample.orientW = 0.9
        sample.lx = 1000; sample.ly = -2000; sample.rx = .max; sample.ry = .min
        #expect(PSFeedback.state(sample, v12: false) == vector("feedback_state_sample_v9"))
        #expect(PSButton.options.event(true) == [0x80, 0xAC])
        #expect(PSButton.options.event(false) == [0x80, 0x8C])
        #expect(PSButton.cross.event(false) == [0x80, 0x88, 0])
        #expect(PSFeedback.touchEvent(down: false, id: 255, x: -1, y: 5000) == [0xC0, 0x7F, 0, 0x0F, 0xFF])
        #expect(PSFeedback.orientation(0, 0, 0, -1) == PSFeedback.orientation(0, 0, 0, 1) | 1)
    }

    @Test func feedbackEventOrder() {
        var old = PSControllerState(), new = PSControllerState()
        old.buttons = PSButton.cross.mask; new.buttons = PSButton.options.mask
        old.touches = [PSTouch(id: 2, x: 3, y: 4)]
        new.touches = [PSTouch(id: 3, x: 1000, y: 500)]
        new.l2 = 999; new.r2 = -4
        #expect(PSFeedback.events(old: old, new: new) == [
            PSButton.cross.event(false), PSFeedback.touchEvent(down: false, id: 2, x: 3, y: 4),
            vector("history_touch_down"), PSButton.options.event(true), [0x80, 0x86, 255], [0x80, 0x87, 0]
        ])
        #expect(PSFeedback.events(old: new, new: new).isEmpty)
    }

    @Test func protobufRoundTripAndRepeatedFields() throws {
        let bytes = PSProtoWriter().uint(1, 1).message(3, PSProtoWriter().bool(3, true).bool(4, true).bytes(8, [4, 5]))
            .uint(1, .max).string(7, "Příliš").message(3, PSProtoWriter().bool(4, false)).toByteArray()
        let m = try PSProtoMessage(bytes)
        #expect(m.uint(1) == .max)
        #expect(m.string(7) == "Příliš")
        let nested = try m.messages(3)
        #expect(nested.count == 2)
        #expect(nested[0].bool(4) == true)
        #expect(nested[0].bytes(8) == [4, 5])
        #expect(try m.message(3)?.bool(4) == false)
        #expect(m.uint(99) == nil)
        #expect(try m.message(99) == nil)
        #expect(try m.messages(99).isEmpty)
        let fixed = try PSProtoMessage([9, 0, 0, 0, 0, 0, 0, 0xF0, 0x3F, 0x15, 0x78, 0x56, 0x34, 0x12])
        #expect(fixed.double(1) == 1)
        #expect(fixed.uint(2) == 0x12345678)
        #expect(PSMsg.simple(PSMsg.heartbeat) == [8, 3])
        let senkusha = try PSProtoMessage(PSMsg.senkusha(command: 2, field: 4, payload: PSProtoWriter().bool(1, true)))
        #expect(senkusha.uint(1) == PSMsg.senkusha)
        #expect(try senkusha.message(14)?.message(4)?.bool(1) == true)
    }

    @Test(arguments: [[UInt8](arrayLiteral: 0), [8, 0x80], [10, 4, 1], [11], [8] + [UInt8](repeating: 0xFF, count: 10), [9, 1], [13, 1]])
    func malformedProtobuf(_ bytes: [UInt8]) {
        #expect(throws: PSProtoMessage.ParseError.self) { try PSProtoMessage(bytes) }
    }

    @Test func takionPackets() throws {
        #expect(PSTakionPacket.initialize(ownTag: 0x11223344) == vector("takion_init_packet"))
        let packet = PSTakionPacket.control(tag: 0xFEDCBA98, keyPosition: 1234, chunkType: 10, flags: 7, payload: [1, 2, 3])
        let parsed = try #require(PSTakionPacket.parseControl(packet))
        #expect(parsed.tag == 0xFEDCBA98 && parsed.gmac == 0 && parsed.keyPosition == 1234)
        #expect(parsed.chunkType == 10 && parsed.flags == 7 && parsed.payload == [1, 2, 3])
        #expect(PSTakionPacket.cookie(consoleTag: 0xFEDCBA98, cookie: [1]) == PSTakionPacket.control(tag: 0xFEDCBA98, keyPosition: 0, chunkType: 10, flags: 0, payload: [1]))
        #expect(PSTakionPacket.dataPayload(tsn: 0x11223344, channel: 0x5566, dataType: 7, data: [8]) == [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0, 0, 7, 8])
        #expect(PSTakionPacket.dataPayload(tsn: 0, channel: 0, dataType: nil, data: []).count == 8)
        #expect(PSTakionPacket.parseControl(PSTakionPacket.dataAck(consoleTag: 1, keyPosition: 2, cumulativeTsn: 3))?.payload == [0, 0, 0, 3, 0, 1, 0x90, 0, 0, 0, 0, 0])
        #expect(PSTakionPacket.parseControl(packet, length: -1) == nil)
        #expect(PSTakionPacket.parseControl(packet, length: packet.count + 1) == nil)
        #expect(PSTakionPacket.parseControl(Array(packet.dropLast())) == nil)
        var wrong = packet; wrong[0] = 1
        #expect(PSTakionPacket.parseControl(wrong) == nil)
        wrong = packet; wrong[15] = 0; wrong[16] = 3
        #expect(PSTakionPacket.parseControl(wrong) == nil)
    }

    @Test func fragmentationMtuRule() {
        let data = (0..<3000).map { UInt8(truncatingIfNeeded: $0) }
        let parts = PSTakionPacket.fragments(data, mtu: 1454)
        #expect(parts[0].data.count == 1454 - 50 - 26)
        #expect(parts.dropLast().allSatisfy { $0.flags == 0 } && parts.last?.flags == 1)
        #expect(parts.flatMap(\.data) == data)
        #expect(PSTakionPacket.fragments([], mtu: 1454).first?.flags == 1)
        #expect(PSTakionPacket.fragments([1], mtu: 1454).first?.data == [1])
    }
}
