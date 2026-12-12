import Foundation
import Testing
@testable import DelosPlayStation

/// RUDP (spec 9.10 and its clarifications) against a scripted console on loopback (PsRudpTest of DELOS for Android).
@Suite(.serialized)
final class RudpTests: @unchecked Sendable {
    private let console: LoopbackPeer
    private let rudp: PSRudp

    init() throws {
        console = try LoopbackPeer()
        let client = try PSDatagramSocket(loopback: true)
        try client.connect(console.endpoint)
        rudp = PSRudp(socket: client)
    }

    deinit { rudp.close(); console.close() }

    private func receive() throws -> [PSRudpFrame] { PSRudpFrame.parse(try console.receive()) }

    private func u16(_ v: Int) -> [UInt8] { .u16(v) }

    @Test func framesNestAndParse() {
        let sub = PSRudpFrame.build(PSRudpFrame.data, [0, 5, 9, 9])
        let frame = PSRudpFrame.build(PSRudpFrame.session, [0, 5, 0, 7], sub: sub)
        #expect(frame[0] & 0xF0 == 0xC0)
        #expect(Int(frame[0] & 0x0F) << 8 | Int(frame[1]) == 12)
        #expect(PSRudpFrame.u32(frame, 2) == 0x244F_244F)
        let parsed = PSRudpFrame.parse(frame)
        #expect(parsed.count == 2)
        #expect(parsed[0].subtype == 0x20)
        #expect(parsed[1].subtype == 0x02)
        #expect(parsed[1].counter == 5)
        #expect(parsed[1].data == [0, 5, 9, 9])
    }

    struct Exchange { let request: [UInt8]; let counters: [Int]; let ackCounter: Int }

    struct Mismatch: Error { let what: String }

    private func check(_ ok: Bool, _ what: String) throws { if !ok { throw Mismatch(what: what) } }

    /// Plays the console's side of one exchange; returns the request it carried and the counters it saw.
    private func consoleExchange(_ response: [UInt8], consoleCounter: Int, finish: Bool) throws -> Exchange {
        var counters: [Int] = []
        let initFrames = try receive()
        try check(initFrames.count == 1, "one INIT")
        let initF = initFrames[0]
        try check(initF.type == PSRudpFrame.initType, "INIT type")
        try check(initF.data.count == 14, "INIT size")
        try check(Array(initF.data[2..<8]) == [0x0B, 0x01, 0x01, 0x00, 0x01, 0x00], "INIT fields")
        try check(Array(initF.data[12..<14]) == [0x05, 0x82], "INIT tail")
        counters.append(initF.counter)
        try console.reply(PSRudpFrame.build(PSRudpFrame.initAck, [UInt8](repeating: 0, count: 8) + Array("COOKIE".utf8)))
        let cookie = try receive()[0]
        try check(cookie.type == PSRudpFrame.cookie, "COOKIE type")
        try check(Array(initF.data[2..<14]) == Array(cookie.data[2..<14]), "COOKIE repeats INIT")
        try check(Array(cookie.data[14...]) == Array("COOKIE".utf8), "COOKIE echoes the cookie")
        counters.append(cookie.counter)
        try console.reply(PSRudpFrame.build(PSRudpFrame.cookieAck, u16(consoleCounter - 1) + [0, 0]))
        let session = try receive()
        try check(session[0].type == PSRudpFrame.session && session[1].type == PSRudpFrame.data, "SESSION ‖ DATA")
        try check(session[0].counter == session[1].counter, "SESSION and DATA share the counter")
        try check(PSRudpFrame.u16(session[0].data, 2) == consoleCounter, "ack counter = COOKIE_ACK's + 1")
        counters.append(session[0].counter)
        try console.reply(PSRudpFrame.build(PSRudpFrame.data, u16(consoleCounter) + response))
        let ack = try receive()[0]
        try check(ack.type == PSRudpFrame.ack, "ACK type")
        try check(PSRudpFrame.u16(ack.data, 2) == consoleCounter + 1, "ACK acknowledges the response")
        try check(Array(ack.data[4..<6]) == [0x00, 0x92], "ACK tail")
        if finish { try console.reply(PSRudpFrame.build(PSRudpFrame.finish, [])) }
        return Exchange(request: Array(session[1].data[2...]), counters: counters, ackCounter: ack.counter)
    }

    @Test func exchangesShareOneCounterAndReturnTheResponse() throws {
        let peer = PeerThread { [self] in
            (try consoleExchange(Array("HTTP/1.1 200 OK\r\n\r\nfirst".utf8), consoleCounter: 0x100, finish: true),
             try consoleExchange(Array("HTTP/1.1 200 OK\r\n\r\nsecond".utf8), consoleCounter: 0x200, finish: false))
        }
        #expect(String(decoding: try rudp.exchange(Array("one".utf8), finish: true), as: UTF8.self) == "HTTP/1.1 200 OK\r\n\r\nfirst")
        #expect(String(decoding: try rudp.exchange(Array("two".utf8), finish: false), as: UTF8.self) == "HTTP/1.1 200 OK\r\n\r\nsecond")
        let (first, second) = try peer.join()
        #expect(first.request == Array("one".utf8))
        #expect(second.request == Array("two".utf8))
        let c = first.counters[0]
        #expect((0x01FF...0x5FFE).contains(c))
        // INIT carries the initial value, then each frame the next one; ACK carries the next unused value (clarifications 1-3)
        #expect(first.counters == [c, c + 1, c + 2])
        #expect(first.ackCounter == c + 3)
        #expect(second.counters == [c + 3, c + 4, c + 5])
        #expect(second.ackCounter == c + 6)
    }

    private func openCtrl() throws {
        let peer = PeerThread { [self] in try consoleExchange(Array("HTTP/1.1 200 OK\r\n\r\n".utf8), consoleCounter: 0x10, finish: false) }
        _ = try rudp.exchange(Array("ctrl".utf8), finish: false)
        _ = try peer.join()
        rudp.startCtrl()
    }

    @Test func ctrlMessagesAreKeptUntilAcknowledgedAndReceivedOnce() throws {
        try openCtrl()
        let message: [UInt8] = .u32(4) + .u16(0x30) + .u16(0) + .u32(0x0102_0304)
        try rudp.sendCtrl(message)
        let first = try receive()[0]
        #expect(first.type == PSRudpFrame.data)
        #expect(Array(first.data[2...]) == message)
        // Not acknowledged: sent again after 400 ms
        let again = try receive()[0]
        #expect(again.counter == first.counter)
        // A console frame of subtype 0x12 acknowledges it and carries a ctrl message at offset 8
        let ctrl: [UInt8] = .u32(0) + .u16(0x0033) + .u16(0)
        let frame = PSRudpFrame.build(0x1230, u16(0x11) + u16(first.counter + 1) + [0, 0, 0, 0] + ctrl)
        try console.reply(frame)
        #expect(rudp.receiveCtrl() == ctrl)
        // Re-sends of the first message may still be on their way before the ACK
        var ack = try receive()[0]
        while ack.type == PSRudpFrame.data { ack = try receive()[0] }
        #expect(ack.type == PSRudpFrame.ack)
        #expect(PSRudpFrame.u16(ack.data, 2) == 0x12)
        // The same frame again (a re-send) is acknowledged but not delivered twice; a 0x02 frame is delivered at offset 2
        try console.reply(frame)
        let next: [UInt8] = .u32(1) + .u16(0x0034) + .u16(0) + [7]
        try console.reply(PSRudpFrame.build(PSRudpFrame.data, u16(0x12) + next))
        #expect(rudp.receiveCtrl() == next)
        // Released: no more re-sends of the first message
        console.timeoutMs = 700
        var seen: [PSRudpFrame] = []
        while let bytes = try? console.receive() { seen += PSRudpFrame.parse(bytes) }
        #expect(!seen.contains { $0.type == PSRudpFrame.data })
        // FINISH ends the channel
        try console.reply(PSRudpFrame.build(PSRudpFrame.finish, []))
        #expect(rudp.receiveCtrl() == nil)
    }

    @Test func ctrlMessagesWithAWrongLengthAreDropped() throws {
        try openCtrl()
        try console.reply(PSRudpFrame.build(PSRudpFrame.data, u16(0x11) + .u32(5) + .u16(1) + .u16(0) + [1]))
        let good: [UInt8] = .u32(0) + .u16(0x00FE) + .u16(0)
        try console.reply(PSRudpFrame.build(PSRudpFrame.data, u16(0x12) + good))
        #expect(rudp.receiveCtrl() == good)
    }
}
