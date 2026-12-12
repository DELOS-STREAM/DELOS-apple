import Foundation
import Testing
@testable import DelosPlayStation

/// Candidates, check packets and a whole hole (spec 9.7, 9.8) against a scripted console on loopback (PsHolePunchTest of
/// DELOS for Android).
struct HolePunchTests {
    @Test func candidatesFollowTheTable() {
        let upnp = PSOurCandidates.build(port: 5000, lanAddress: "192.168.1.2", upnpExternal: "203.0.113.9").offer
        #expect(upnp.map(\.type) == [.STATIC, .LOCAL])
        #expect(upnp[0].addr == "203.0.113.9")
        #expect(upnp[0].port == 5000)
        let same = PSOurCandidates.build(port: 5000, lanAddress: "192.168.1.2", mapped: PSEndpoint(address: "203.0.113.9", port: 5000)).offer
        #expect(same.map(\.type) == [.STATIC, .LOCAL])
        let other = PSOurCandidates.build(port: 5000, lanAddress: "192.168.1.2", mapped: PSEndpoint(address: "203.0.113.9", port: 6000)).offer
        #expect(other.map(\.type) == [.STUN, .STATIC, .LOCAL])
        #expect(other[0].port == 6000)
        #expect(other[1].port == 5000)
        let sequential = PSOurCandidates.build(port: 5000, lanAddress: "192.168.1.2",
                                               mapped: PSEndpoint(address: "203.0.113.9", port: 65530), increment: 2).offer
        #expect(sequential.count == 10)
        #expect(sequential.prefix(4).map(\.port) == [65532, 65534, 1024, 1026])
        #expect(sequential.allSatisfy { $0.mappedAddr == "0.0.0.0" && $0.mappedPort == 0 })
        let none = PSOurCandidates.build(port: 5000, lanAddress: "192.168.1.2")
        #expect(none.offer.map(\.type) == [.LOCAL])
        #expect(none.local == none.staticCandidate)
    }

    @Test func checkPacketsHaveTheLayout() {
        let ours = [UInt8](repeating: 1, count: 20)
        let theirs = [UInt8](repeating: 2, count: 20)
        let id: [UInt8] = [9, 8, 7, 6, 5]
        let req = PSCheckPacket.request(sender: ours, peer: theirs, senderSid: 0x1234, peerSid: 0xABCD, requestID: id)
        #expect(req.count == 88)
        #expect(PSCheckPacket.kind(req) == PSCheckPacket.requestKind)
        #expect(Array(req[0x04..<0x18]) == ours)
        #expect(Array(req[0x24..<0x38]) == theirs)
        #expect(PSRudpFrame.u16(req, 0x44) == 0x1234)
        #expect(PSRudpFrame.u16(req, 0x46) == 0xABCD)
        #expect(PSCheckPacket.requestID(req) == id)
        #expect(req[0x50..<0x58].allSatisfy { $0 == 0 })
        let resp = PSCheckPacket.response(sender: ours, peer: theirs, senderSid: 0x1234, peerSid: 0xABCD, requestID: id,
                                          from: PSEndpoint(address: "10.1.2.3", port: 0x5000))
        #expect(PSCheckPacket.kind(resp) == PSCheckPacket.responseKind)
        let xored: [UInt8] = [0x12 ^ 10, 0x34 ^ 1, 0xAB ^ 2, 0xCD ^ 3]
        #expect(Array(resp[0x50..<0x54]) == xored)
        #expect(PSRudpFrame.u16(resp, 0x54) == 0x1234 ^ 0x5000)
    }

    /// Signalling in memory: what we send is recorded; the console's messages are queued by the test.
    final class FakeSignal: PSNSignal, @unchecked Sendable {
        private let condition = NSCondition()
        private var sentQueue: [PSNSessionMessage] = []
        private var incomingQueue: [PSNSessionMessage] = []

        func send(_ message: PSNSessionMessage) throws { condition.withLock { sentQueue.append(message); condition.broadcast() } }

        func put(_ message: PSNSessionMessage) { condition.withLock { incomingQueue.append(message); condition.broadcast() } }

        /// The next message we sent, waiting up to [seconds].
        func sent(seconds: Double) -> PSNSessionMessage? {
            condition.withLock {
                let until = Date().addingTimeInterval(seconds)
                while sentQueue.isEmpty, condition.wait(until: until) {}
                return sentQueue.isEmpty ? nil : sentQueue.removeFirst()
            }
        }

        func message(timeoutMs: Int, what: String, wanted: (PSNSessionMessage) -> Bool) throws -> PSNSessionMessage {
            try condition.withLock {
                let until = Date().addingTimeInterval(Double(timeoutMs) / 1000)
                while true {
                    while !incomingQueue.isEmpty {
                        let m = incomingQueue.removeFirst()
                        if wanted(m) { return m }
                    }
                    if !condition.wait(until: until) { throw PSRemoteError.failed("no \(what)") }
                }
            }
        }
    }

    @Test func aHoleIsPunchedToTheAnsweringCandidate() throws {
        let console = try LoopbackPeer()
        console.timeoutMs = 5000
        let ours = try PSDatagramSocket(loopback: true)
        let dead = try PSDatagramSocket(loopback: true) // a candidate nobody answers on
        defer { ours.close(); console.close(); dead.close() }
        let ids = PSPunchIDs()
        let consoleHashed = [UInt8](repeating: 7, count: 20)
        let signal = FakeSignal()
        signal.put(PSNSessionMessage(action: PSNSessionMessage.offer, reqID: 1, sid: 0x4242, candidates: [
            PSCandidate(type: .STATIC, addr: "127.0.0.1", port: dead.localPort),
            PSCandidate(type: .LOCAL, addr: "127.0.0.1", port: console.socket.localPort),
        ], localHashedID: Data(consoleHashed).base64EncodedString()))
        let candidates = PSOurCandidates.build(port: ours.localPort, lanAddress: "127.0.0.1", mapped: PSEndpoint(address: "198.51.100.1", port: 7000))
        let peer = PeerThread { () throws -> (PSNSessionMessage, PSNSessionMessage) in
            guard let offer = signal.sent(seconds: 5) else { throw LoopbackPeer.Timeout() }
            signal.put(PSNSessionMessage(action: PSNSessionMessage.result, reqID: offer.reqID))
            // The console checks us too, and answers our check
            let request = try console.receive()
            guard PSCheckPacket.kind(request) == PSCheckPacket.requestKind, Array(request[0x04..<0x18]) == ids.hashedID,
                  Array(request[0x24..<0x38]) == consoleHashed else { throw LoopbackPeer.Timeout() }
            try console.reply(PSCheckPacket.request(sender: consoleHashed, peer: ids.hashedID, senderSid: 0x4242, peerSid: ids.sid,
                                                    requestID: [1, 1, 1, 1, 1]))
            try console.reply(PSCheckPacket.response(sender: consoleHashed, peer: ids.hashedID, senderSid: 0x4242, peerSid: ids.sid,
                                                     requestID: PSCheckPacket.requestID(request), from: console.last!))
            // Our answer to its check
            while true {
                let p = try console.receive()
                if PSCheckPacket.kind(p) == PSCheckPacket.responseKind {
                    guard PSCheckPacket.requestID(p) == [1, 1, 1, 1, 1] else { throw LoopbackPeer.Timeout() }
                    break
                }
            }
            guard let accept = signal.sent(seconds: 10) else { throw LoopbackPeer.Timeout() }
            signal.put(PSNSessionMessage(action: PSNSessionMessage.accept, reqID: 2, sid: 0x4242))
            return (offer, accept)
        }
        let address = try PSHolePunch(socket: ours, ids: ids, ours: candidates, signal: signal, accountID: "123").run(signalTimeoutMs: 10_000)
        let (offer, accept) = try peer.join()
        #expect(address.port == console.socket.localPort)
        #expect(ours.connected?.port == console.socket.localPort)
        #expect(offer.action == PSNSessionMessage.offer)
        #expect(offer.reqID == 1)
        #expect(offer.peerSid == 0x4242)
        #expect(offer.natType == 2)
        #expect(offer.candidates == candidates.offer)
        // ACCEPT names the chosen LOCAL candidate with our LOCAL address as mapped
        #expect(accept.action == PSNSessionMessage.accept)
        #expect(accept.reqID == 2)
        #expect(accept.natType == 0)
        #expect(accept.candidates.count == 1)
        let chosen = accept.candidates[0]
        #expect(chosen.type == .LOCAL)
        #expect(chosen.port == console.socket.localPort)
        #expect(chosen.mappedAddr == "127.0.0.1")
        #expect(chosen.mappedPort == ours.localPort)
    }

    @Test func nobodyAnsweringFailsAfterTheRounds() throws {
        let ours = try PSDatagramSocket(loopback: true)
        let dead = try PSDatagramSocket(loopback: true)
        defer { ours.close(); dead.close() }
        let signal = FakeSignal()
        signal.put(PSNSessionMessage(action: PSNSessionMessage.offer, reqID: 1, sid: 1,
                                     candidates: [PSCandidate(type: .STATIC, addr: "127.0.0.1", port: dead.localPort)]))
        let replier = PeerThread { if let m = signal.sent(seconds: 5) { signal.put(PSNSessionMessage(action: PSNSessionMessage.result, reqID: m.reqID)) } }
        let started = Date()
        do {
            _ = try PSHolePunch(socket: ours, ids: PSPunchIDs(), ours: PSOurCandidates.build(port: ours.localPort, lanAddress: "127.0.0.1"),
                                signal: signal, accountID: "1").run(signalTimeoutMs: 5000)
            Issue.record("no candidate answers")
        } catch {
            #expect("\(error)".contains("answered"))
        }
        #expect(Date().timeIntervalSince(started) >= 9)
        try replier.join()
    }

    @Test func aQuietWaitEndsWhenTheLineIsQuietOrAtItsLimit() {
        // Quiet already: no wait
        var started = DispatchTime.now().uptimeNanoseconds
        #expect(PSQuiet.wait(quietMs: 100, maxMs: 5000, stepMs: 10) { DispatchTime.now().uptimeNanoseconds - 1_000_000_000 })
        #expect((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000 < 1000)
        // A peer that never stops checking cannot hold the hole: the wait ends at its limit
        started = DispatchTime.now().uptimeNanoseconds
        #expect(!PSQuiet.wait(quietMs: 100, maxMs: 200, stepMs: 10) { DispatchTime.now().uptimeNanoseconds })
        let ms = (DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        #expect((150...2000).contains(ms))
    }
}
