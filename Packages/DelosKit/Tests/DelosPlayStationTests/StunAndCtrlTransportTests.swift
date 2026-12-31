import Foundation
import Testing
@testable import DelosPlayStation

/// STUN (spec 9.7) on loopback, and the ctrl channel over a transport other than TCP (9.10's counter quirk)
/// (PsStunAndCtrlTransportTest of DELOS for Android).
struct StunAndCtrlTransportTests {
    private func stunAnswer(_ request: [UInt8], mapped: PSEndpoint, xor: Bool) -> [UInt8] {
        let ip = mapped.bytes
        var value: [UInt8] = [0, 1]
        if xor {
            let cookie: [UInt8] = [0x21, 0x12, 0xA4, 0x42]
            value += .u16(mapped.port ^ 0x2112) + (0..<4).map { ip[$0] ^ cookie[$0] }
        } else {
            value += .u16(mapped.port) + ip
        }
        let attr: [UInt8] = .u16(0x8022) + .u16(4) + .u32(0) // SOFTWARE-like attribute, skipped
            + .u16(xor ? 0x0020 : 0x0001) + .u16(8) + value
        return .u16(0x0101) + .u16(attr.count) + .u32(0x2112_A442) + Array(request[8..<20]) + attr
    }

    @Test func stunParsesBothAttributesAndFindsTheIncrement() {
        let transaction = (0..<12).map { UInt8($0) }
        let request = PSStun.request(transaction)
        #expect(request.count == 20)
        let mapped = PSEndpoint(address: "203.0.113.7", port: 40000)
        for xor in [true, false] {
            let answer = stunAnswer(request, mapped: mapped, xor: xor)
            #expect(PSStun.parse(answer, transaction: transaction) == mapped)
            #expect(PSStun.parse(answer, transaction: [UInt8](repeating: 0, count: 12)) == nil)
        }
        #expect(PSStun.increment([5000, 5000, 5000]) == 0)
        #expect(PSStun.increment([5000, 5002, 5004, 5006]) == 2)
        #expect(PSStun.increment([5000, 5007, 5002]) == nil)
        // A server that did not answer leaves a gap in the order the servers were asked: the step is per server asked
        #expect(PSStun.increment([5000, 5004, 5006], order: [0, 2, 3]) == 2)
        #expect(PSStun.increment([5000, 5003], order: [0, 2]) == nil)
    }

    @Test func serversOnOneAddressCountOnce() {
        // A NAT maps one destination alike even when it is symmetric: the port step needs distinct addresses
        let servers = PSStun.resolve([("192.0.2.1", 3478), ("192.0.2.1", 19302), ("198.51.100.7", 3478)])
        #expect(servers.map(\.address) == ["192.0.2.1", "198.51.100.7"])
        // The public list asks no other project's server
        #expect(!PSStun.servers.contains { $0.host.contains("moonlight") })
    }

    @Test func aNetworkThatBlocksUdpFailsAfterOneShortWait() throws {
        // Servers that never answer (UDP blocked): nil after the total wait, not one wait per server
        let silent = try (0..<4).map { _ in try PSDatagramSocket(loopback: true) }
        let socket = try PSDatagramSocket(loopback: true)
        defer { socket.close(); silent.forEach { $0.close() } }
        let started = Date()
        #expect(PSStun.discover(socket, servers: silent.map { PSEndpoint(address: "127.0.0.1", port: $0.localPort) }, allocation: true,
                                timeoutMs: 300) == nil)
        #expect(Date().timeIntervalSince(started) < 1.5)
    }

    @Test func stunDiscoversFromTheHolesOwnSocket() throws {
        // Two fake servers that map with a step of 4
        let servers = try (0..<2).map { _ in try LoopbackPeer() }
        defer { servers.forEach { $0.close() } }
        let answering = servers.enumerated().map { i, s in
            PeerThread { [self] in
                let request = try s.receive()
                try s.reply(stunAnswer(request, mapped: PSEndpoint(address: "198.51.100.2", port: 7000 + 4 * i), xor: true))
            }
        }
        let socket = try PSDatagramSocket(loopback: true)
        defer { socket.close() }
        let found = try #require(PSStun.discover(socket, servers: servers.map(\.endpoint), allocation: true, timeoutMs: 2000))
        #expect(found.mapped.port == 7004)
        #expect(found.increment == 4)
        for a in answering { try a.join() }
    }

    /// A console behind any transport: answers session init and ctrl, records what the client writes.
    actor FakeTransport: PSControlTransport {
        nonisolated let hostHeader = "198.51.100.9:41000"
        nonisolated let ctrlCounterSkip: UInt64
        private let nonce: [UInt8]
        private(set) var requests: [String] = []
        private(set) var written: [[UInt8]] = []
        private var incoming: [[UInt8]] = []
        private var readers: [CheckedContinuation<[UInt8], Never>] = []

        init(nonce: [UInt8], ctrlCounterSkip: UInt64) {
            self.nonce = nonce
            self.ctrlCounterSkip = ctrlCounterSkip
        }

        private func response(_ text: String) throws -> PSHTTPResponse { try PSHTTPResponse.parse(Data(text.utf8))! }

        func sessionInit(_ request: [UInt8]) async throws -> PSHTTPResponse {
            requests.append(String(decoding: request, as: UTF8.self))
            return try response("HTTP/1.1 200 OK\r\nRP-Nonce: \(Data(nonce).base64EncodedString())\r\n\r\n")
        }

        func openCtrl(_ request: [UInt8]) async throws -> PSHTTPResponse {
            requests.append(String(decoding: request, as: UTF8.self))
            return try response("HTTP/1.1 200 OK\r\n\r\n")
        }

        func write(_ message: [UInt8]) async throws { written.append(message) }

        func put(_ message: [UInt8]) {
            if readers.isEmpty { incoming.append(message) } else { readers.removeFirst().resume(returning: message) }
        }

        func read() async throws -> [UInt8]? {
            let m: [UInt8]
            if incoming.isEmpty { m = await withCheckedContinuation { readers.append($0) } } else { m = incoming.removeFirst() }
            return m.isEmpty ? nil : m
        }

        func close() async {}
    }

    /// The console holds the microphone for muted from the session's start, so it is told that it is not once there is one (MIC_TOGGLE: 0 is not muted).
    @Test func aConnectedMicrophoneIsHeardUntilItIsMuted() async throws {
        let nonce = (0..<16).map { UInt8($0 * 3) }
        let console = PSRegisteredConsole(target: .ps5v1, registKey: Array("0a0b".utf8), morning: (0..<16).map { UInt8($0) }, mac: [0, 0, 0, 0, 0, 0])
        let crypt = RPCrypt.session(target: .ps5v1, nonce: nonce, morning: console.morning)
        let did = [UInt8](repeating: 1, count: 32)
        let first = PSControlSession.ctrlHeaders(crypt: crypt, registKey: console.registKey, did: did, codec: .hevc).nextCounter
        let transport = FakeTransport(nonce: nonce, ctrlCounterSkip: 0)
        let control = PSControlSession(transport: transport, console: console)
        try await control.open(did: did)
        try await control.connectMicrophone(muted: false)
        try await control.setMicrophoneMuted(true)
        try await control.connectMicrophone(muted: true)
        let sent = await transport.written.enumerated().map { index, message in [message[5]] + crypt.decrypt(first + UInt64(index), Array(message[8...])) }
        #expect(sent == [[0x30, 0, 0], [0x36, 0, 1, 0, 0x59], [0x36, 0, 1, 1, 0x59], [0x30, 0, 0], [0x36, 0, 1, 1, 0x59]])
    }

    @Test func ctrlOverAnotherTransportUsesItsHostAndSkipsACounterStep() async throws {
        let nonce = (0..<16).map { UInt8($0 * 3) }
        let console = PSRegisteredConsole(target: .ps5v1, registKey: Array("0a0b".utf8), morning: (0..<16).map { UInt8($0) }, mac: [0, 0, 0, 0, 0, 0])
        let crypt = RPCrypt.session(target: .ps5v1, nonce: nonce, morning: console.morning)
        let did = [UInt8](repeating: 1, count: 32)
        let next = PSControlSession.ctrlHeaders(crypt: crypt, registKey: console.registKey, did: did, codec: .hevc).nextCounter
        for skip: UInt64 in [0, 1] {
            let t = FakeTransport(nonce: nonce, ctrlCounterSkip: skip)
            let ctrl = PSControlSession(transport: t, console: console, codec: .hevc)
            try await ctrl.open(did: did)
            #expect(await t.requests.allSatisfy { $0.contains("Host: 198.51.100.9:41000\r\n") })
            try await ctrl.send(type: 0x0036, payload: [1, 2, 3, 4])
            let m = try #require(await t.written.last)
            #expect(Array(m[8..<12]) == crypt.encrypt(next + skip, [1, 2, 3, 4]))
            // Messages read from the transport are decrypted from the remote counter
            let body = crypt.encrypt(0, [0, UInt8(ascii: "X")])
            await t.put(.u32(body.count) + .u16(0x33) + .u16(0) + body)
            let got = try await ctrl.receiveMessage()
            #expect(got.type == PSControlSession.sessionID)
            #expect(PSControlSession.sessionID(payload: got.payload) == "X")
            await t.put([])
            await #expect(throws: (any Error).self) { try await ctrl.receiveMessage() }
        }
    }
}
