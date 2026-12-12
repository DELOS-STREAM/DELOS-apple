import DelosCore
import Foundation

/// One RUDP frame or sub-message (9.10): its type and its data (after the 8-byte header).
struct PSRudpFrame: Sendable, Equatable {
    static let magic: UInt32 = 0x244F_244F
    static let initType = 0x8030
    static let initAck = 0xD000
    static let cookie = 0x9030
    static let cookieAck = 0xA030
    static let session = 0x2030
    static let data = 0x0230
    static let ack = 0x2430
    static let finish = 0xC000

    let type: Int
    let data: [UInt8]

    var subtype: Int { (type >> 8) & 0xFF }
    /// The 16-bit counter at the start of the data, or -1 when the data is shorter.
    var counter: Int { data.count >= 2 ? Self.u16(data, 0) : -1 }

    /// Header ‖ data, then [sub] (a whole frame) right after; the length counts this frame only.
    static func build(_ type: Int, _ data: [UInt8], sub: [UInt8]? = nil) -> [UInt8] {
        let length = 8 + data.count
        let first = 0xC000 | length
        return [UInt8(truncatingIfNeeded: first >> 8), UInt8(truncatingIfNeeded: first), 0x24, 0x4F, 0x24, 0x4F,
                UInt8(truncatingIfNeeded: type >> 8), UInt8(truncatingIfNeeded: type)] + data + (sub ?? [])
    }

    /// Every frame of a datagram, the sub-messages after their parent; a malformed tail ends the list.
    static func parse(_ datagram: [UInt8]) -> [PSRudpFrame] {
        var out: [PSRudpFrame] = []
        var at = 0
        while datagram.count - at >= 8 {
            let length = u16(datagram, at) & 0x0FFF
            if length < 8 || at + length > datagram.count { break }
            out.append(PSRudpFrame(type: u16(datagram, at + 6), data: Array(datagram[(at + 8)..<(at + length)])))
            at += length
        }
        return out
    }

    static func u16(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) << 8 | Int(b[at + 1]) }
    static func u32(_ b: [UInt8], _ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 << 8 | UInt32(b[at + $1]) } }
    static func be16(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
}

/// The reliable framing of internet play over the ctrl socket (9.10, clarifications 1-5; PsRudp of DELOS for Android). One
/// instance per connection: the tag and the counter are shared by registration, session init and ctrl, each of which runs its
/// own INIT/COOKIE/SESSION exchange (``exchange(_:finish:)``). After the ctrl exchange, ``startCtrl()`` turns the instance into
/// the ctrl channel: ``sendCtrl(_:)`` keeps each DATA frame until the console acknowledges it, ``receiveCtrl()`` returns the
/// console's ctrl messages. [socket] is already connected to the console.
final class PSRudp: @unchecked Sendable {
    private static let stepMs = 1000
    private static let responseMs = 2000
    private static let resendMs: UInt64 = 400
    private static let resendCheckMs = 100
    private static let maxTries = 25
    private static let maxInFlight = 16
    private static let traceLines = 40
    private static let inFlightWaitMs = 10_000
    private static let responseNibbles: Set<Int> = [2, 6]
    private static let releasing: Set<Int> = [0x12, 0x26, 0x36, 0x24]

    private let socket: PSDatagramSocket
    private let condition = NSCondition()
    /// The value the next INIT, COOKIE, SESSION or DATA carries (clarification 1).
    private var counter = Int.random(in: 0x01FF...0x5FFE)
    private let tag = UInt32.random(in: .min ... .max) &+ 0x8000
    /// The console's last counter + 1.
    private var ackCounter = 0
    /// The console's last ctrl frame counter, to drop its re-sends.
    private var lastConsoleCounter = -1
    private var closed = false
    private var finished = false

    private final class Kept {
        let counter: Int
        let bytes: [UInt8]
        var sentAtNs: UInt64
        var tries: Int
        init(counter: Int, bytes: [UInt8], sentAtNs: UInt64) { self.counter = counter; self.bytes = bytes; self.sentAtNs = sentAtNs; tries = 1 }
    }

    private var kept: [Kept] = []
    private var timer: DispatchSourceTimer?
    /// Set when a ctrl message was re-sent ``maxTries`` times without an acknowledgement: the channel is dead.
    private(set) var failure: String?
    private var traced = 0

    init(socket: PSDatagramSocket) { self.socket = socket }

    private func next() -> Int {
        condition.withLock {
            defer { counter = (counter + 1) & 0xFFFF }
            return counter
        }
    }

    private func initData(_ c: Int) -> [UInt8] {
        PSRudpFrame.be16(c) + [0x0B, 0x01, 0x01, 0x00, 0x01, 0x00]
            + [UInt8(truncatingIfNeeded: tag >> 24), UInt8(truncatingIfNeeded: tag >> 16), UInt8(truncatingIfNeeded: tag >> 8), UInt8(truncatingIfNeeded: tag)]
            + [0x05, 0x82]
    }

    private func ackFrame() -> [UInt8] {
        let (c, a) = condition.withLock { (counter, ackCounter) }
        return PSRudpFrame.build(PSRudpFrame.ack, PSRudpFrame.be16(c) + PSRudpFrame.be16(a) + [0x00, 0x92])
    }

    private func send(_ bytes: [UInt8]) throws { try socket.send(bytes) }

    /// Receives until [deadlineNs]; nil on time-out.
    private func receive(deadlineNs: UInt64) throws -> [PSRudpFrame]? {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadlineNs else { return nil }
            guard let p = try socket.receive(timeoutMs: max(1, Int((deadlineNs - now) / 1_000_000))) else { return nil }
            let frames = PSRudpFrame.parse(p.bytes)
            if !frames.isEmpty, p.bytes.count >= 6, PSRudpFrame.u32(p.bytes, 2) == PSRudpFrame.magic { return frames }
        }
    }

    /// Sends [frame] and waits [timeoutMs] for a frame [wanted] accepts; [tries] times.
    private func request(_ frame: [UInt8], timeoutMs: Int, tries: Int, what: String, wanted: (PSRudpFrame) -> Bool) throws -> PSRudpFrame {
        for _ in 0..<tries {
            try send(frame)
            let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
            while let frames = try receive(deadlineNs: deadline) {
                if let f = frames.first(where: wanted) { return f }
            }
        }
        throw PSRemoteError.failed("RUDP: no \(what) from the console")
    }

    /// One request/response exchange (9.10, steps 1-4): INIT, COOKIE, SESSION carrying [request]; the response DATA's payload
    /// is returned. [finish]: ACK and wait for the console's FINISH (registration, session init); otherwise ACK and keep the
    /// channel.
    func exchange(_ request: [UInt8], finish: Bool) throws -> [UInt8] {
        let initAck = try self.request(PSRudpFrame.build(PSRudpFrame.initType, initData(next())), timeoutMs: Self.stepMs, tries: 3,
                                       what: "INIT_ACK") { $0.subtype == 0xD0 && $0.data.count >= 8 }
        let cookie = Array(initAck.data[8...])
        let cookieAck = try self.request(PSRudpFrame.build(PSRudpFrame.cookie, initData(next()) + cookie), timeoutMs: Self.stepMs, tries: 3,
                                         what: "COOKIE_ACK") { $0.subtype == 0xA0 && $0.data.count >= 2 }
        let ack = (cookieAck.counter + 1) & 0xFFFF
        condition.withLock { ackCounter = ack }
        let c = next()
        let sub = PSRudpFrame.build(PSRudpFrame.data, PSRudpFrame.be16(c) + request)
        let session = PSRudpFrame.build(PSRudpFrame.session, PSRudpFrame.be16(c) + PSRudpFrame.be16(ack), sub: sub)
        let data = try self.request(session, timeoutMs: Self.responseMs, tries: 3, what: "response") {
            Self.responseNibbles.contains($0.subtype & 0x0F) && $0.data.count >= 2
        }
        DiagLog.i("PsRudp", String(format: "response frame 0x%02x, %d bytes, counter %d", data.subtype, data.data.count, data.counter))
        condition.withLock {
            ackCounter = (data.counter + 1) & 0xFFFF
            lastConsoleCounter = data.counter
        }
        try send(ackFrame())
        if finish {
            let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(Self.stepMs) * 1_000_000
            while true {
                guard let frames = try receive(deadlineNs: deadline) else { DiagLog.i("PsRudp", "no FINISH after the exchange"); break }
                if frames.contains(where: { $0.subtype == 0xC0 }) { break }
            }
        }
        return Array(data.data[2...])
    }

    /// After the ctrl exchange: starts re-sending unacknowledged ctrl messages.
    func startCtrl() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "ps-rudp-resend"))
        t.schedule(deadline: .now() + .milliseconds(Self.resendCheckMs), repeating: .milliseconds(Self.resendCheckMs))
        t.setEventHandler { [weak self] in self?.resendDue() }
        condition.withLock { timer = t }
        t.resume()
    }

    /// Sends one ctrl message (header ‖ body) as a DATA frame, kept until acknowledged; waits while ``maxInFlight`` are kept.
    func sendCtrl(_ message: [UInt8]) throws {
        let bytes: [UInt8] = try condition.withLock {
            let until = Date().addingTimeInterval(Double(Self.inFlightWaitMs) / 1000)
            while kept.count >= Self.maxInFlight, !closed {
                if Date() >= until { throw PSRemoteError.failed("RUDP: the console acknowledges nothing") }
                condition.wait(until: until)
            }
            if closed { throw PSRemoteError.io("RUDP closed") }
            let c = counter
            counter = (counter + 1) & 0xFFFF
            let frame = PSRudpFrame.build(PSRudpFrame.data, PSRudpFrame.be16(c) + message)
            kept.append(Kept(counter: c, bytes: frame, sentAtNs: DispatchTime.now().uptimeNanoseconds))
            return frame
        }
        try send(bytes)
    }

    private func resendDue() {
        let now = DispatchTime.now().uptimeNanoseconds
        let due = condition.withLock { () -> [Kept] in
            let due = kept.filter { now - $0.sentAtNs >= Self.resendMs * 1_000_000 }
            for k in due { k.sentAtNs = now; k.tries += 1 }
            return due
        }
        if due.contains(where: { $0.tries > Self.maxTries }) {
            let reason = "a ctrl message was not acknowledged after \(Self.maxTries) tries"
            condition.withLock { failure = reason }
            DiagLog.w("PsRudp", reason)
            close()
            return
        }
        for k in due { try? send(k.bytes) }
    }

    /// Releases every kept frame whose counter + 1 ≤ [value] (16-bit wraparound).
    private func acknowledged(_ value: Int) {
        condition.withLock {
            let before = kept.count
            kept.removeAll { ((value - ((($0.counter + 1) & 0xFFFF))) & 0xFFFF) < 0x8000 }
            if kept.count != before { condition.broadcast() }
        }
    }

    /// Whether [c] is a new console counter (not a re-send); remembers it.
    private func fresh(_ c: Int) -> Bool {
        condition.withLock {
            if lastConsoleCounter >= 0 {
                let d = (c - lastConsoleCounter) & 0xFFFF
                if d == 0 || d >= 0x8000 { return false }
            }
            lastConsoleCounter = c
            return true
        }
    }

    /// The next ctrl message from the console (header ‖ body), or nil when the channel ended (FINISH, closed, failure).
    /// Acknowledges and releases as 9.10 "Receiving during ctrl" says; messages of re-sent frames are dropped.
    func receiveCtrl() -> [UInt8]? {
        while !condition.withLock({ closed || finished }) {
            let frames: [PSRudpFrame]
            do {
                guard let f = try receive(deadlineNs: DispatchTime.now().uptimeNanoseconds + 1_000_000_000) else { continue }
                frames = f
            } catch { return nil }
            var ack = false
            var message: [UInt8]?
            for f in frames {
                let start: Int?
                switch f.subtype {
                case 0x12: start = 8
                case 0x26: start = 6
                case 0x36, 0x02: start = 2
                case 0x24:
                    trace(String(format: "ack frame, %d bytes, acks %d", f.data.count, f.data.count >= 4 ? PSRudpFrame.u16(f.data, 2) : -1))
                    start = nil
                case 0xC0:
                    trace("FINISH")
                    condition.withLock { finished = true }
                    start = nil
                default: start = 4
                }
                if Self.releasing.contains(f.subtype), f.data.count >= 4 { acknowledged(PSRudpFrame.u16(f.data, 2)) }
                guard let start else { continue }
                ack = true
                if f.data.count < 2 { continue }
                condition.withLock { ackCounter = (f.counter + 1) & 0xFFFF }
                if !fresh(f.counter) {
                    trace(String(format: "re-sent frame 0x%02x, counter %d, dropped (head %@)", f.subtype, f.counter, Self.hex(f.data, 16)))
                    continue
                }
                let m = Array(f.data[min(start, f.data.count)...])
                let valid = m.count >= 8 && UInt64(PSRudpFrame.u32(m, 0)) == UInt64(m.count - 8)
                trace(String(format: "ctrl frame 0x%02x, %d bytes, counter %d, message %@", f.subtype, f.data.count, f.counter,
                             valid ? String(format: "type 0x%04x", PSRudpFrame.u16(m, 4)) : "none (head \(Self.hex(f.data, 12)))"))
                if message == nil, valid { message = m }
            }
            if ack { try? send(ackFrame()) }
            if let message { return message }
        }
        return nil
    }

    /// The first ``traceLines`` ctrl events go to the log, for diagnosing internet play on a console (bounded, rule K5).
    private func trace(_ line: String) {
        let log = condition.withLock { defer { traced += 1 }; return traced < Self.traceLines }
        if log { DiagLog.i("PsRudp", line) }
    }

    func close() {
        let t = condition.withLock { () -> DispatchSourceTimer? in
            closed = true
            condition.broadcast()
            defer { timer = nil }
            return timer
        }
        t?.cancel()
        socket.close()
    }

    /// The first [n] bytes in hex: RUDP framing and encrypted ctrl bytes only, never keys or tokens.
    private static func hex(_ b: [UInt8], _ n: Int) -> String { b.prefix(n).map { String(format: "%02x", $0) }.joined() }
}
