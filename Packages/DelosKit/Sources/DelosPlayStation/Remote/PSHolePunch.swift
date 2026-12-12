import DelosCore
import Foundation

/// What one connection keeps for both holes (9.8, clarification 7): our sid, our hashed id, and the OFFER/ACCEPT request ids.
final class PSPunchIDs: @unchecked Sendable {
    let sid: Int
    let hashedID: [UInt8]
    private let lock = NSLock()
    private var reqID = 0

    init(sid: Int = Int(UInt16.random(in: .min ... .max)), hashedID: [UInt8] = SecureRandom.bytes(20)) {
        self.sid = sid
        self.hashedID = hashedID
    }

    /// 1, 2, 3, … for each OFFER or ACCEPT we send (9.6).
    func nextReqID() -> Int { lock.withLock { reqID += 1; return reqID } }
}

/// Our candidates for one hole (9.7) and the two addresses ACCEPT may name.
struct PSOurCandidates: Sendable {
    private static let predicted = 8
    let offer: [PSCandidate]

    var local: PSCandidate { offer.first { $0.type == .LOCAL }! }
    var staticCandidate: PSCandidate { offer.first { $0.type == .STATIC } ?? local }

    /// The OFFER list for a socket bound to [port] on [lanAddress] (9.7 table): with UPnP's external address, or with STUN's
    /// [mapped] address and the NAT's [increment] (0: endpoint-independent; nil: unknown, treated as 0).
    static func build(port: Int, lanAddress: String, upnpExternal: String? = nil, mapped: PSEndpoint? = nil, increment: Int? = 0) -> PSOurCandidates {
        let local = PSCandidate(type: .LOCAL, addr: lanAddress, port: port)
        if let upnpExternal { return PSOurCandidates(offer: [PSCandidate(type: .STATIC, addr: upnpExternal, port: port), local]) }
        guard let mapped else { return PSOurCandidates(offer: [local]) }
        let staticCandidate = PSCandidate(type: .STATIC, addr: mapped.address, port: port)
        let inc = increment ?? 0
        if mapped.port == port, inc == 0 { return PSOurCandidates(offer: [staticCandidate, local]) }
        if inc == 0 { return PSOurCandidates(offer: [PSCandidate(type: .STUN, addr: mapped.address, port: mapped.port), staticCandidate, local]) }
        return PSOurCandidates(offer: (1...predicted).map { PSCandidate(type: .STUN, addr: mapped.address, port: wrap(mapped.port + $0 * inc)) }
            + [staticCandidate, local])
    }

    /// A predicted port past 65535 wraps to just above 1024 (9.7).
    static func wrap(_ port: Int) -> Int {
        if port > 65535 { return 1024 + (port - 65536) }
        if port <= 1024 { return 65536 - (1024 - port) - 1 }
        return port
    }
}

/// The 88-byte connectivity check packets (9.8 table).
enum PSCheckPacket {
    static let size = 88
    static let requestKind: UInt32 = 0x0600_0000
    static let responseKind: UInt32 = 0x0700_0000

    static func request(sender: [UInt8], peer: [UInt8], senderSid: Int, peerSid: Int, requestID: [UInt8]) -> [UInt8] {
        base(requestKind, sender: sender, peer: peer, senderSid: senderSid, peerSid: peerSid, requestID: requestID)
    }

    /// The answer to a REQUEST from [from]: its request id, and the XOR-mapped address the request came from.
    static func response(sender: [UInt8], peer: [UInt8], senderSid: Int, peerSid: Int, requestID: [UInt8], from: PSEndpoint) -> [UInt8] {
        var b = base(responseKind, sender: sender, peer: peer, senderSid: senderSid, peerSid: peerSid, requestID: requestID)
        let ip = from.bytes
        let sids = [UInt8(truncatingIfNeeded: senderSid >> 8), UInt8(truncatingIfNeeded: senderSid),
                    UInt8(truncatingIfNeeded: peerSid >> 8), UInt8(truncatingIfNeeded: peerSid)]
        for i in 0..<4 { b[0x50 + i] = sids[i] ^ ip[i] }
        let port = (senderSid ^ from.port) & 0xFFFF
        b[0x54] = UInt8(port >> 8)
        b[0x55] = UInt8(port & 0xFF)
        return b
    }

    private static func base(_ kind: UInt32, sender: [UInt8], peer: [UInt8], senderSid: Int, peerSid: Int, requestID: [UInt8]) -> [UInt8] {
        precondition(sender.count == 20 && peer.count == 20 && requestID.count == 5)
        var b = [UInt8](repeating: 0, count: size)
        b.replaceSubrange(0..<4, with: [UInt8(kind >> 24), UInt8(truncatingIfNeeded: kind >> 16), UInt8(truncatingIfNeeded: kind >> 8), UInt8(truncatingIfNeeded: kind)])
        b.replaceSubrange(0x04..<0x18, with: sender)
        b.replaceSubrange(0x24..<0x38, with: peer)
        b[0x44] = UInt8(truncatingIfNeeded: senderSid >> 8); b[0x45] = UInt8(truncatingIfNeeded: senderSid)
        b[0x46] = UInt8(truncatingIfNeeded: peerSid >> 8); b[0x47] = UInt8(truncatingIfNeeded: peerSid)
        b.replaceSubrange(0x4B..<0x50, with: requestID)
        return b
    }

    static func kind(_ packet: [UInt8]) -> UInt32? {
        packet.count == size ? (0..<4).reduce(0) { $0 << 8 | UInt32(packet[$1]) } : nil
    }

    static func requestID(_ packet: [UInt8]) -> [UInt8] { Array(packet[0x4B..<0x50]) }
}

/// The wait for a quiet line (9.8 steps 6 and 9), apart from the socket for its test.
enum PSQuiet {
    /// Sleeps until [lastNs] (uptime nanoseconds of the last request) is at least [quietMs] old, or [maxMs] passed in total;
    /// true when it went quiet.
    static func wait(quietMs: Int, maxMs: Int, stepMs: Int = 50, lastNs: () -> UInt64) -> Bool {
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(maxMs) * 1_000_000
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            let last = lastNs()
            // Signed, as Android's nanoTime arithmetic: a request stamped after [now] is not quiet
            if (Int64(bitPattern: now &- last)) / 1_000_000 >= Int64(quietMs) { return true }
            if now >= until { return false }
            Thread.sleep(forTimeInterval: Double(stepMs) / 1000)
        }
    }
}

/// One hole (9.8, run for ctrl and for data; PsHolePunch of DELOS for Android): the OFFER/RESULT exchange, the connectivity
/// checks on [socket] (bound, not connected), the choice, ACCEPT, and the answers to the console's checks around it. On
/// return [socket] is connected to the console.
final class PSHolePunch: @unchecked Sendable {
    private static let signalMs = 30_000
    private static let rounds = 20
    private static let roundMs = 500
    private static let quietMs = 1000
    /// The most a quiet wait lasts: the console, or anyone on that address, may keep checking.
    static let quietMaxMs = 3000
    private static let maxDerived = 3

    private let socket: PSDatagramSocket
    private let ids: PSPunchIDs
    private let ours: PSOurCandidates
    private let signal: any PSNSignal
    private let accountID: String
    private var consoleSid = 0
    private var consoleHashedID = [UInt8](repeating: 0, count: 20)

    init(socket: PSDatagramSocket, ids: PSPunchIDs, ours: PSOurCandidates, signal: any PSNSignal, accountID: String) {
        self.socket = socket
        self.ids = ids
        self.ours = ours
        self.signal = signal
        self.accountID = accountID
    }

    /// Runs the whole hole; returns the console's address the socket is connected to.
    func run(signalTimeoutMs: Int = signalMs) throws -> PSEndpoint {
        // 2-3: the console's OFFER (acknowledged by the signal), then ours and its RESULT
        let offer = try signal.message(timeoutMs: signalTimeoutMs, what: "console OFFER") { $0.action == PSNSessionMessage.offer }
        consoleSid = offer.sid
        consoleHashedID = offer.hashedID ?? [UInt8](repeating: 0, count: 20)
        let ourOffer = PSNSessionMessage(action: PSNSessionMessage.offer, reqID: ids.nextReqID(), sid: ids.sid, peerSid: consoleSid, natType: 2,
                                         candidates: ours.offer, localHashedID: Data(ids.hashedID).base64EncodedString(), accountID: accountID)
        try signal.send(ourOffer)
        _ = try signal.message(timeoutMs: signalTimeoutMs, what: "RESULT for our OFFER") {
            $0.action == PSNSessionMessage.result && $0.reqID == ourOffer.reqID
        }
        // 4-5: checks
        let (chosen, address) = try check(offer.candidates)
        DiagLog.i("PsHolePunch", "hole: \(chosen.type.rawValue) candidate answered")
        try socket.connect(address)
        let responder = Responder(socket: socket, answer: answer)
        responder.start()
        defer { responder.stop() }
        _ = responder.awaitQuiet(quietMs: Self.quietMs, maxMs: Self.quietMaxMs) // 6
        // 7-8: ACCEPT with our mapped address
        let privateDerived = chosen.type == .DERIVED && (PSEndpoint.numeric(chosen.addr, 1)?.isPrivate ?? false)
        let mine = chosen.type == .LOCAL || privateDerived ? ours.local : ours.staticCandidate
        var accepted = chosen
        accepted.mappedAddr = mine.addr
        accepted.mappedPort = mine.port
        try signal.send(PSNSessionMessage(action: PSNSessionMessage.accept, reqID: ids.nextReqID(), sid: ids.sid, peerSid: consoleSid,
                                          natType: 0, candidates: [accepted], accountID: accountID))
        _ = try signal.message(timeoutMs: signalTimeoutMs, what: "console ACCEPT") { $0.action == PSNSessionMessage.accept }
        _ = responder.awaitQuiet(quietMs: Self.quietMs, maxMs: Self.quietMaxMs) // 9
        return address
    }

    private func check(_ consoleCandidates: [PSCandidate]) throws -> (PSCandidate, PSEndpoint) {
        var targets = consoleCandidates.compactMap { c in PSEndpoint.numeric(c.addr, c.port).map { (c, $0) } }
        if targets.isEmpty { throw PSRemoteError.remote(.nat, "the console offered no usable address") }
        var sent: [[UInt8]: Int] = [:] // request id → index in targets
        var derived = 0
        func sendRequest(_ index: Int) {
            let id = SecureRandom.bytes(5)
            sent[id] = index
            let p = PSCheckPacket.request(sender: ids.hashedID, peer: consoleHashedID, senderSid: ids.sid, peerSid: consoleSid, requestID: id)
            try? socket.send(p, to: targets[index].1)
        }
        for _ in 0..<Self.rounds {
            targets.indices.forEach(sendRequest)
            let roundEnd = DispatchTime.now().uptimeNanoseconds + UInt64(Self.roundMs) * 1_000_000
            while true {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < roundEnd, let p = try socket.receive(timeoutMs: max(1, Int((roundEnd - now) / 1_000_000)), capacity: 1500) else { break }
                let known = targets.firstIndex { $0.1 == p.from }
                switch PSCheckPacket.kind(p.bytes) {
                case PSCheckPacket.requestKind:
                    answer(p.bytes, p.from)
                    if known == nil, derived < Self.maxDerived {
                        derived += 1
                        targets.append((PSCandidate(type: .DERIVED, addr: p.from.address, port: p.from.port), p.from))
                        sendRequest(targets.count - 1)
                    }
                case PSCheckPacket.responseKind:
                    if let i = sent[PSCheckPacket.requestID(p.bytes)] { return targets[i] }
                default: break
                }
            }
        }
        throw PSRemoteError.remote(.nat, "no address of the console answered (NAT)")
    }

    private func answer(_ request: [UInt8], _ from: PSEndpoint) {
        let r = PSCheckPacket.response(sender: ids.hashedID, peer: consoleHashedID, senderSid: ids.sid, peerSid: consoleSid,
                                       requestID: PSCheckPacket.requestID(request), from: from)
        try? socket.send(r, to: from)
    }

    /// Answers the console's checks on the connected socket in the background (9.8 steps 6 and 9).
    private final class Responder: @unchecked Sendable {
        private let socket: PSDatagramSocket
        private let answer: ([UInt8], PSEndpoint) -> Void
        private let lock = NSLock()
        private var running = true
        private var lastRequestNs = DispatchTime.now().uptimeNanoseconds
        private let finished = DispatchSemaphore(value: 0)

        init(socket: PSDatagramSocket, answer: @escaping ([UInt8], PSEndpoint) -> Void) {
            self.socket = socket
            self.answer = answer
        }

        func start() {
            let thread = Thread { [self] in
                defer { finished.signal() }
                while lock.withLock({ running }) {
                    guard let p = try? socket.receive(timeoutMs: 100, capacity: 1500) else {
                        if socket.isClosed { break }
                        continue
                    }
                    if PSCheckPacket.kind(p.bytes) == PSCheckPacket.requestKind {
                        lock.withLock { lastRequestNs = DispatchTime.now().uptimeNanoseconds }
                        answer(p.bytes, p.from)
                    }
                }
            }
            thread.name = "ps-punch-answer"
            thread.start()
        }

        /// Until no check request came for [quietMs], or [maxMs] passed: a peer that never stops checking cannot hold the hole.
        func awaitQuiet(quietMs: Int, maxMs: Int) -> Bool {
            PSQuiet.wait(quietMs: quietMs, maxMs: maxMs) { lock.withLock { lastRequestNs } }
        }

        func stop() {
            lock.withLock { running = false }
            _ = finished.wait(timeout: .now() + .milliseconds(500))
        }
    }
}
