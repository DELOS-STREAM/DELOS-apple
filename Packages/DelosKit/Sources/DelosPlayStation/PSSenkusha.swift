import Darwin
import Dispatch
import Foundation
import Synchronization

/// The pre-stream network measurement (6.4). Failed tests keep fragmentation enabled.
public struct PSNetworkMeasurement: Sendable, Equatable {
    public let mtuIn: Int
    public let mtuOut: Int
    public let rttMs: Int
    public let measured: Bool
    public let dontFragment: Bool

    public static let fallback = Self(mtuIn: 1454, mtuOut: 1454, rttMs: 1, measured: false, dontFragment: false)

    public func applying(to request: PSStreamRequest) -> PSStreamRequest {
        var request = request
        request.mtuIn = mtuIn
        request.mtuOut = mtuOut
        request.rttMs = rttMs
        request.dontFragment = dontFragment
        return request
    }
}

/// Unencrypted Takion v7 on UDP 9297, before the encrypted stream starts.
public enum PSSenkusha {
    /// `address` is an already-resolved IPv4/IPv6 address, as returned by console discovery. Internet play passes the
    /// punched data socket [connected], already connected to the console; it stays open after the test (PsSenkusha of DELOS
    /// for Android).
    /// BSD sockets expose EMSGSIZE synchronously for don't-fragment probes. Blocking waits run off the concurrency executor.
    public static func measure(address: String) async -> PSNetworkMeasurement { await measure(address: address, connected: nil) }

    static func measure(address: String, connected: Int32?) async -> PSNetworkMeasurement {
        let cancelled = PSSenkushaCancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let worker = PSSenkushaWorker(cancelled: cancelled, connected: connected)
                    defer { worker.close() }
                    continuation.resume(returning: (try? worker.measure(address: address)) ?? .fallback)
                }
            }
        } onCancel: {
            cancelled.value.withLock { $0 = true }
        }
    }

    /// Inclusive upper-midpoint search, matching the console's minimum-MTU assumption.
    static func bisect(works: (Int) throws -> Bool) rethrows -> Int {
        var low = 576, high = 1454
        while low < high {
            let candidate = (low + high + 1) / 2
            if try works(candidate) { low = candidate } else { high = candidate - 1 }
        }
        return low
    }

    static func ping(unit: Int, tag: UInt32, size: Int, filler: [UInt8] = []) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: max(size, 0x1A))
        bytes[0] = 3
        put(UInt32(truncatingIfNeeded: unit) << 21 | 0x7FF << 10, into: &bytes, at: 5)
        bytes[9] = 0xFF
        put(tag, into: &bytes, at: 0x16)
        if !filler.isEmpty {
            for i in 0x1A..<bytes.count { bytes[i] = filler[(i - 0x1A) % filler.count] }
        }
        return bytes
    }

    static func isPong(_ bytes: [UInt8], unit: Int, tag: UInt32) -> Bool {
        guard bytes.count >= 0x1A, bytes[0] & 0x0F == 3, frameIndex(bytes) == 0 else { return false }
        return word(bytes, at: 5) >> 21 == UInt32(unit) && word(bytes, at: 0x16) == tag
    }

    static func frameIndex(_ bytes: [UInt8]) -> Int {
        bytes.count >= 5 ? Int(bytes[3]) << 8 | Int(bytes[4]) : -1
    }

    static func isClientMTUAnswer(_ message: PSProtoMessage) -> Bool {
        guard message.uint(1) == PSMsg.senkusha,
              let payload = try? message.message(14), payload.uint(1) == 4,
              let answer = try? payload.message(5) else { return false }
        return answer.uint(1) == 1
    }

    static func word(_ bytes: [UInt8], at: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 << 8 | UInt32(bytes[at + $1]) }
    }

    private static func put(_ word: UInt32, into bytes: inout [UInt8], at: Int) {
        for i in 0..<4 { bytes[at + i] = UInt8(truncatingIfNeeded: word >> ((3 - i) * 8)) }
    }
}

private final class PSSenkushaCancellation: Sendable {
    let value = Mutex(false)
}

/// Confined to one dispatch work item; neither the socket nor mutable protocol state crosses threads.
private final class PSSenkushaWorker {
    private enum Failure: Error { case socket, oversized, timeout, cancelled, protocolError }
    private let cancelled: PSSenkushaCancellation
    private let filler = Array("CHIAKI".utf8)
    private let deadline = DispatchTime.now().uptimeNanoseconds + 8_000_000_000
    private var fd: Int32 = -1
    /// The data hole of internet play: used, never closed here.
    private let external: Int32?
    private let ownTag = UInt32.random(in: 1...UInt32.max)
    private var consoleTag: UInt32 = 0
    private var sendTSN: UInt32 = 0
    private var expectedTSN: UInt32 = 0
    private var ackedTSN: UInt32 = 0
    private var unacked: [(tsn: UInt32, bytes: [UInt8])] = []
    private var resendAt: UInt64 = 0
    private var messages: [PSProtoMessage] = []
    private var av: [[UInt8]] = []
    private var buffer = [UInt8](repeating: 0, count: 0x19000)

    init(cancelled: PSSenkushaCancellation, connected: Int32? = nil) {
        self.cancelled = cancelled
        external = connected
    }

    func close() {
        if fd >= 0, external == nil { Darwin.close(fd) }
        fd = -1
    }

    func measure(address: String) throws -> PSNetworkMeasurement {
        let dontFragment = try connect(address)
        sendTSN = ownTag
        ackedTSN = ownTag &- 1
        try handshake()
        try sendMessage(channel: 1, PSProtoWriter().uint(1, PSMsg.takionProtocolRequest)
            .message(31, PSProtoWriter().uint(1, 9)).toByteArray())
        guard try awaitMessage(ms: 3000, { $0.uint(1) == PSMsg.takionProtocolRequestAck }) else { throw Failure.protocolError }
        try sendMessage(channel: 1, PSProtoWriter().uint(1, PSMsg.big)
            .message(2, PSProtoWriter().uint(1, 9).string(2, "").string(3, "").bytes(4, [])).toByteArray())
        guard try awaitMessage(ms: 3000, { $0.uint(1) == PSMsg.bang }) else { throw Failure.protocolError }
        let echo = try sendMessage(channel: 8, PSMsg.senkusha(command: 0, field: 2, payload: PSProtoWriter().bool(1, true)))
        guard try awaitAck(echo, ms: 3000) else { throw Failure.protocolError }
        var total: UInt64 = 0, samples: UInt64 = 0
        for unit in 0..<10 {
            let tag = UInt32.random(in: .min ... .max)
            let start = DispatchTime.now().uptimeNanoseconds
            try send(PSSenkusha.ping(unit: unit, tag: tag, size: 0x224))
            if try awaitAV(ms: 1000, { PSSenkusha.isPong($0, unit: unit, tag: tag) }) {
                total += DispatchTime.now().uptimeNanoseconds - start
                samples += 1
            } else if samples == 0 { throw Failure.protocolError }
        }
        try sendMessage(channel: 8, PSMsg.senkusha(command: 0, field: 2, payload: PSProtoWriter().bool(1, false)))
        let rtt = max(1, Int(total / samples / 1_000_000))
        let probeMS = min(500, max(5, 5 * rtt))
        var probe = 1
        let mtuIn = try PSSenkusha.bisect { candidate in
            for _ in 0..<3 {
                let id = probe; probe += 1
                try sendMessage(channel: 8, PSMsg.senkusha(command: 1, field: 3,
                    payload: PSProtoWriter().uint(1, UInt64(id)).uint(2, UInt64(candidate)).uint(4, 1)))
                if try awaitAV(ms: probeMS, { $0.first.map { $0 & 0x0F == 2 } == true && PSSenkusha.frameIndex($0) == id & 0xFFFF }) { return true }
            }
            return false
        }
        try sendMessage(channel: 8, clientMTU(id: 1, mtuOut: mtuIn, mtuIn: mtuIn, enabled: true))
        guard try awaitMessage(ms: 3000, PSSenkusha.isClientMTUAnswer) else { throw Failure.protocolError }
        var unit = 10
        let mtuOut = try dontFragment ? PSSenkusha.bisect { candidate in
            for _ in 0..<3 {
                let tag = UInt32.random(in: .min ... .max)
                let index = unit; unit += 1
                do {
                    try send(PSSenkusha.ping(unit: index, tag: tag, size: candidate - 28, filler: filler))
                } catch {
                    // Only an oversized DF datagram is a failed candidate; transport errors fail the whole test.
                    if case Failure.oversized = error { continue }
                    throw error
                }
                if try awaitAV(ms: probeMS, { PSSenkusha.isPong($0, unit: index, tag: tag) }) { return true }
            }
            return false
        } : mtuIn
        let end = try sendMessage(channel: 8, clientMTU(id: 2, mtuOut: mtuOut, mtuIn: mtuIn, enabled: false))
        _ = try awaitAck(end, ms: 1000)
        try sendMessage(channel: 1, PSProtoWriter().uint(1, PSMsg.disconnect)
            .message(10, PSProtoWriter().string(1, "Client Disconnecting")).toByteArray())
        return PSNetworkMeasurement(mtuIn: mtuIn, mtuOut: mtuOut, rttMs: rtt, measured: true, dontFragment: dontFragment)
    }

    private func clientMTU(id: UInt64, mtuOut: Int, mtuIn: Int, enabled: Bool) -> [UInt8] {
        PSMsg.senkusha(command: 4, field: 5, payload: PSProtoWriter().uint(1, id)
            .uint(2, UInt64(mtuOut)).bool(3, enabled).uint(4, UInt64(mtuIn)))
    }

    private func connect(_ address: String) throws -> Bool {
        if let external {
            fd = external
            guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else { throw Failure.socket }
            var size: Int32 = 0x19000
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout.size(ofValue: size)))
            var enabled: Int32 = 1
            return setsockopt(fd, IPPROTO_IP, IP_DONTFRAG, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0
        }
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address, "9297", &hints, &result) == 0, let result else { throw Failure.socket }
        defer { freeaddrinfo(result) }
        fd = Darwin.socket(result.pointee.ai_family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw Failure.socket }
        guard Darwin.connect(fd, result.pointee.ai_addr, result.pointee.ai_addrlen) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.socket }
        var size: Int32 = 0x19000
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout.size(ofValue: size)))
        // Darwin exposes IP_DONTFRAG publicly for IPv4, but no public IPv6 equivalent.
        var enabled: Int32 = 1
        return result.pointee.ai_family == AF_INET && setsockopt(fd, IPPROTO_IP, IP_DONTFRAG, &enabled,
            socklen_t(MemoryLayout.size(ofValue: enabled))) == 0
    }

    private func checkBudget() throws {
        if cancelled.value.withLock({ $0 }) { throw Failure.cancelled }
        if DispatchTime.now().uptimeNanoseconds >= deadline { throw Failure.timeout }
    }

    private func send(_ bytes: [UInt8]) throws {
        try checkBudget()
        let sent = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        guard sent == bytes.count else {
            if sent < 0, errno == EMSGSIZE { throw Failure.oversized }
            throw Failure.socket
        }
    }

    private func receive(until end: UInt64) throws -> [UInt8]? {
        try checkBudget()
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < end else { return nil }
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let timeout = Int32(min(200, max(1, (min(end, deadline) - now) / 1_000_000)))
        let ready = Darwin.poll(&descriptor, 1, timeout)
        if ready < 0 { if errno == EINTR { return nil }; throw Failure.socket }
        guard ready > 0 else { return nil }
        let count = buffer.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, $0.count, 0) }
        guard count >= 0 else {
            if errno == EAGAIN || errno == EINTR { return nil }
            throw Failure.socket
        }
        return Array(buffer.prefix(count))
    }

    private func handshake() throws {
        var cookie: [UInt8]?
        for _ in 0..<2 {
            try send(PSTakionPacket.initialize(ownTag: ownTag))
            if let ack = try receiveControl(type: PSTakionPacket.chunkInitAck), ack.payload.count >= 48 {
                consoleTag = PSSenkusha.word(ack.payload, at: 0)
                expectedTSN = consoleTag
                cookie = Array(ack.payload[16..<48])
                break
            }
        }
        guard let cookie, consoleTag != 0 else { throw Failure.protocolError }
        for _ in 0..<2 {
            try send(PSTakionPacket.cookie(consoleTag: consoleTag, cookie: cookie))
            if try receiveControl(type: PSTakionPacket.chunkCookieAck) != nil { return }
        }
        throw Failure.protocolError
    }

    private func receiveControl(type: UInt8) throws -> PSTakionPacket.Control? {
        let end = min(deadline, DispatchTime.now().uptimeNanoseconds + 1_500_000_000)
        while DispatchTime.now().uptimeNanoseconds < end {
            if let bytes = try receive(until: end), let control = PSTakionPacket.parseControl(bytes),
               control.tag == ownTag, control.chunkType == type { return control }
        }
        try checkBudget()
        return nil
    }

    @discardableResult private func sendMessage(channel: UInt16, _ message: [UInt8]) throws -> UInt32 {
        let tsn = sendTSN; sendTSN &+= 1
        let bytes = PSTakionPacket.control(tag: consoleTag, keyPosition: 0, chunkType: PSTakionPacket.chunkData,
            flags: 1, payload: PSTakionPacket.dataPayload(tsn: tsn, channel: channel, dataType: 0, data: message))
        unacked.append((tsn, bytes))
        try send(bytes)
        return tsn
    }

    private func pump(ms: Int, done: () -> Bool) throws -> Bool {
        let end = min(deadline, DispatchTime.now().uptimeNanoseconds + UInt64(ms) * 1_000_000)
        while true {
            try checkBudget()
            if done() { return true }
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= end { return false }
            if now >= resendAt {
                resendAt = now + 200_000_000
                // Preserve transmission order even when the random TSN wraps.
                for packet in unacked { try send(packet.bytes) }
            }
            if let bytes = try receive(until: end) { try handle(bytes) }
        }
    }

    private func awaitMessage(ms: Int, _ match: (PSProtoMessage) -> Bool) throws -> Bool {
        try pump(ms: ms) {
            guard let index = messages.firstIndex(where: match) else { return false }
            messages.remove(at: index)
            return true
        }
    }

    private func awaitAck(_ tsn: UInt32, ms: Int) throws -> Bool {
        try pump(ms: ms) { Int32(bitPattern: ackedTSN &- tsn) >= 0 }
    }

    private func awaitAV(ms: Int, _ match: ([UInt8]) -> Bool) throws -> Bool {
        try pump(ms: ms) {
            let found = av.contains(where: match)
            av.removeAll(keepingCapacity: true)
            return found
        }
    }

    private func handle(_ bytes: [UInt8]) throws {
        guard let first = bytes.first else { return }
        switch first & 0x0F {
        case 0:
            guard let control = PSTakionPacket.parseControl(bytes), control.tag == ownTag, control.payload.count >= 4 else { return }
            let tsn = PSSenkusha.word(control.payload, at: 0)
            switch control.chunkType {
            case PSTakionPacket.chunkData:
                if tsn == expectedTSN {
                    expectedTSN &+= 1
                    if control.flags & 1 != 0, control.payload.count > 9, control.payload[8] == 0,
                       let message = try? PSProtoMessage(Array(control.payload.dropFirst(9))), messages.count < 64 {
                        messages.append(message)
                    }
                }
                try send(PSTakionPacket.dataAck(consoleTag: consoleTag, keyPosition: 0, cumulativeTsn: expectedTSN &- 1))
            case PSTakionPacket.chunkDataAck:
                if Int32(bitPattern: tsn &- ackedTSN) > 0 { ackedTSN = tsn }
                unacked.removeAll { Int32(bitPattern: tsn &- $0.tsn) >= 0 }
            default: break
            }
        case 2, 3:
            if av.count < 64 { av.append(bytes) }
        default: break
        }
    }
}
