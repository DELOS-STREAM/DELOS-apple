import Foundation
import Testing
@testable import DelosPlayStation

/// A scripted Takion console on loopback (PsStreamReliabilityLoopbackTest of DELOS for Android): the handshake with its keys, then what a
/// test sends and reads.
private final class FakeConsole: @unchecked Sendable {
    let peer: LoopbackPeer
    private(set) var stream: PSStream!
    private var ownTag: UInt32 = 0
    private let consoleTag: UInt32 = 0x1234_5678
    private lazy var tsn = consoleTag
    private var crypt: PSStreamCipher!
    private var position: UInt64 = 0

    init(listener: any PSStreamListener) throws {
        peer = try LoopbackPeer()
        peer.timeoutMs = 15_000
        let own = try PSDatagramSocket(loopback: true)
        try own.connect(peer.endpoint)
        let key = [UInt8](repeating: 0, count: 16)
        stream = PSStream(host: "127.0.0.1", target: .ps5v1, sessionKey: "test-session", rpCrypt: RPCrypt.session(target: .ps5v1, nonce: key, morning: key),
                          request: PSStreamRequest(codec: .h264), listener: listener, connected: try own.detach())
    }

    private func own<T>(_ name: String) -> T { Mirror(reflecting: stream!).children.first { $0.label == name }!.value as! T }

    func control() throws -> PSTakionPacket.Control {
        while true { if let c = PSTakionPacket.parseControl(try peer.receive()) { return c } }
    }

    static func word(_ bytes: [UInt8]) -> UInt32 { bytes.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    /// The next reliable message that matches; its TSN is the payload's first word, its body follows after nine bytes.
    func data(_ matches: (PSTakionPacket.Control) -> Bool) throws -> PSTakionPacket.Control {
        while true {
            let c = try control()
            if c.chunkType == PSTakionPacket.chunkData, matches(c) { return c }
        }
    }

    private func signed(_ bytes: [UInt8]) -> [UInt8] {
        var d = bytes
        for (i, b) in crypt.gmac(bytes, position: 0).prefix(4).enumerated() { d[5 + i] = b }
        return d
    }

    func send(_ body: [UInt8]) throws {
        let payload = PSTakionPacket.dataPayload(tsn: tsn, channel: 1, dataType: 0, data: body)
        tsn &+= 1
        let d = PSTakionPacket.control(tag: ownTag, keyPosition: 0, chunkType: PSTakionPacket.chunkData, flags: 1, payload: payload)
        try peer.reply(crypt == nil ? d : signed(d))
    }

    func acknowledge(_ tsn: UInt32) throws { try peer.reply(signed(PSTakionPacket.dataAck(consoleTag: ownTag, keyPosition: 0, cumulativeTsn: tsn))) }

    /// A frame of one unit, encrypted and signed.
    func video(frame: Int, profile: Int, picture: [UInt8]) throws {
        position += 0x1000
        var d = [UInt8](repeating: 0, count: 0x15)
        d[0] = 2
        d[3] = UInt8(frame >> 8); d[4] = UInt8(frame & 0xFF)
        for i in 0..<4 { d[0x0E + i] = UInt8(truncatingIfNeeded: position >> UInt64(24 - 8 * i)) }
        d[0x14] = UInt8(profile << 5)
        var body = [0, 0] + picture
        crypt.apply(&body, range: 0..<body.count, position: position + 16)
        d += body
        for (i, b) in crypt.gmac(d, position: position).prefix(4).enumerated() { d[0x0A + i] = b }
        try peer.reply(d)
    }

    /// The start up to BANG; the stream's own start goes on meanwhile.
    func connect() throws {
        let stream = stream!
        Task { try? await stream.start() }
        let begin = try control()
        #expect(begin.chunkType == PSTakionPacket.chunkInit)
        ownTag = Self.word(begin.payload)
        try peer.reply(PSTakionPacket.control(tag: ownTag, keyPosition: 0, chunkType: PSTakionPacket.chunkInitAck, flags: 0,
                                              payload: .u32(Int(consoleTag)) + [UInt8](repeating: 0, count: 44)))
        #expect(try control().chunkType == PSTakionPacket.chunkCookie)
        try peer.reply(PSTakionPacket.control(tag: ownTag, keyPosition: 0, chunkType: PSTakionPacket.chunkCookieAck, flags: 0, payload: []))
        let big = try data { $0.flags & 1 != 0 }
        try peer.reply(PSTakionPacket.dataAck(consoleTag: ownTag, keyPosition: 0, cumulativeTsn: Self.word(big.payload)))
        let keys = PSECDH(), theirs: PSECDH = own("ecdh")
        try send(PSProtoWriter().uint(1, PSMsg.bang).message(3, PSProtoWriter().bool(3, true).bool(4, true).bytes(8, keys.publicKey)).toByteArray())
        crypt = PSStreamCipher(index: 3, handshakeKey: own("handshakeKey"), secret: keys.sharedSecret(theirs.publicKey)!)
        _ = try data(Self.isHeartbeat)
    }

    /// STREAMINFO with two profiles.
    func describe() throws {
        let profiles = [(1280, 720), (640, 360)].map { PSProtoWriter().uint(1, $0.0).uint(2, $0.1).bytes(3, [0, 0, 1, 0x67, 1, 0, 0, 1, 0x68, 2]) }
        try send(PSProtoWriter().uint(1, PSMsg.streamInfo).message(15, PSProtoWriter().message(1, profiles[0]).message(1, profiles[1])).toByteArray())
    }

    func disconnect(_ reason: String) throws {
        try send(PSProtoWriter().uint(1, PSMsg.disconnect).message(10, PSProtoWriter().string(1, reason)).toByteArray())
    }

    static func isHeartbeat(_ c: PSTakionPacket.Control) -> Bool {
        c.payload.count > 9 && (try? PSProtoMessage(Array(c.payload[9...])))?.uint(1) == PSMsg.heartbeat
    }
}

private final class Told: PSStreamListener, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var all: [String] { lock.withLock { values } }
    private func tell(_ text: String) { lock.withLock { values.append(text) } }

    func until(_ text: String) -> Bool {
        for _ in 0..<1_500 { if all.contains(text) { return true }; usleep(10_000) }
        return false
    }

    func psStreamStatus(_ text: String) {}
    func psStreamInfo(width: Int, height: Int, videoHeader: [UInt8], audioHeader: [UInt8]?) { tell("info \(width)") }
    func psStreamProfile(width: Int, height: Int, videoHeader: [UInt8]) { tell("profile \(width)") }
    func psStreamVideo(_ unit: PSVideoAccessUnit) { tell("frame \(unit.frameNumber)") }
    func psStreamVideoLost() { tell("lost") }
    func psStreamAudio(opus: [UInt8], frameIndex: Int) {}
    func psStreamRumble(left: Int, right: Int) {}
    func psStreamTriggerEffects(leftMode: Int, rightMode: Int, left: [UInt8], right: [UInt8]) {}
    func psStreamPadInfo(red: Int, green: Int, blue: Int, motionReset: Bool) {}
    func psStreamRtt(ms: Int, varianceMs: Int) {}
    func psStreamEnded(reason: String, byConsole: Bool) { tell(byConsole ? "ended by the console" : "ended: \(reason)") }
}

private extension PSSession {
    func run(_ stream: PSStream) { self.stream = stream }
}

@Suite(.serialized) struct StreamLoopbackTests {
    /// Runs the console's side off the test's executor.
    private func played(_ body: @escaping @Sendable (FakeConsole, Told) throws -> Void) async throws {
        let told = Told(), console = try FakeConsole(listener: told)
        defer { console.peer.close() }
        do { try await psBlocking("test-console") { try console.connect(); try body(console, told) } } catch { await console.stream.close(); throw error }
        await console.stream.close()
    }

    @Test func theConsolesOwnEndIsNoFailure() async throws {
        try await played { console, told in
            try console.describe()
            #expect(told.until("info 1280"))
            try console.disconnect("Console ended session")
            #expect(told.until("ended by the console"))
        }
    }

    @Test func aConsoleThatEndsBeforeItDescribesTheStreamIsAFailure() async throws {
        try await played { console, told in
            try console.disconnect("Server shutting down")
            #expect(told.until("ended: Server shutting down"))
        }
    }

    /// The network's break reaches the stream as silence; only what the console asks for on ctrl ends it at once.
    @Test func aRunningStreamOutlivesItsControlConnection() async throws {
        let told = Told(), fake = try FakeConsole(listener: told)
        defer { fake.peer.close() }
        try await psBlocking("test-console") { try fake.connect() }
        let nonce = [UInt8](repeating: 3, count: 16)
        let console = PSRegisteredConsole(target: .ps5v1, registKey: Array("0a0b".utf8), morning: nonce, mac: [0, 0, 0, 0, 0, 0])
        for asksForPIN in [false, true] {
            let transport = StunAndCtrlTransportTests.FakeTransport(nonce: nonce, ctrlCounterSkip: 0)
            let control = PSControlSession(transport: transport, console: console)
            try await control.open()
            let session = PSSession(host: "127.0.0.1", console: console), ids = PSSessionIDWait(internet: false)
            await session.run(fake.stream)
            await session.read(control, ids: ids, remote: nil, token: 0)
            await transport.put(asksForPIN ? .u32(0) + .u16(Int(PSControlSession.loginPINRequest)) + .u16(0) : [])
            // The reader lets the wait go when it ends
            #expect(try await psBlocking("test-ids") { ids.wait(ms: 10_000, shortenOnLogin: false) } == nil)
            await fake.stream.settled()
            #expect(told.all.contains { $0.hasPrefix("ended:") } == asksForPIN)
        }
        await fake.stream.close()
    }

    /// The console delivers in order: a message given up before the silence of 10 s opens a new session would hold back every later one.
    @Test func anOutageShorterThanTheReconnectLeavesNoHoleInTheMessages() async throws {
        try await played { console, _ in
            let sequence = FakeConsole.word(try console.data(FakeConsole.isHeartbeat).payload)
            let until = Date().addingTimeInterval(7)
            while Date() < until { _ = try console.control() }
            // What came before it is there; then the datagrams that still wait are skipped
            try console.acknowledge(sequence &- 1)
            console.peer.timeoutMs = 50
            while (try? console.peer.receive()) != nil {}
            console.peer.timeoutMs = 3_000
            _ = try console.data { FakeConsole.word($0.payload) == sequence }
        }
    }

    /// A frame of the old profile that comes late changes nothing: not the decoder's parameter sets, not the count, not the picture.
    @Test func aLateFrameOfAnotherProfileIsDropped() async throws {
        try await played { console, told in
            try console.describe()
            #expect(told.until("info 1280"))
            let keyframe: [UInt8] = [0, 0, 1, 0x65, 0x88, 1]
            try console.video(frame: 9, profile: 0, picture: keyframe)
            try console.video(frame: 10, profile: 1, picture: keyframe)
            try console.video(frame: 9, profile: 0, picture: keyframe)
            try console.video(frame: 11, profile: 1, picture: [0, 0, 1, 0x41, 0xC0, 1])
            #expect(told.until("frame 11"))
            #expect(told.all == ["info 1280", "frame 9", "profile 640", "frame 10", "frame 11"])
        }
    }
}

private extension PSStream {
    /// Everything asked of the stream so far is done.
    func settled() async { _ = await counters() }
}
