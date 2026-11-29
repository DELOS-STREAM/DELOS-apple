import Darwin
import Foundation
import Testing
@testable import DelosPlayStation

struct UDPSocketTests {
    private final class Packets: @unchecked Sendable {
        let lock = NSLock()
        var values: [[UInt8]] = []
        func append(_ packet: [UInt8]) { lock.withLock { values.append(packet) } }
        var snapshot: [[UInt8]] { lock.withLock { values } }
    }

    @Test func drainsWhileProcessingQueueIsBlockedAndPreservesDatagrams() throws {
        let peer = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        #expect(peer >= 0)
        defer { Darwin.close(peer) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(peer, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(bound == 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(peer, $0, &length) }
        }
        #expect(named == 0)
        let socket = try PSUDPSocket(host: "127.0.0.1", port: UInt16(bigEndian: address.sin_port))
        defer { socket.stop() }
        #expect(socket.receiveBuffer >= PSUDPSocket.requestedReceiveBuffer)
        let queue = DispatchQueue(label: "udp-test.processing")
        let gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        defer { gate.signal() }
        let received = DispatchSemaphore(value: 0)
        let packets = Packets()
        socket.start(on: queue, receivedAt: { _ in received.signal() }, receive: { packets.append($0) },
                     failed: { _ in Issue.record("Unexpected socket failure") })
        // Discover the client's ephemeral source port using the same connected socket used for feedback/acks.
        socket.send([0x42])
        var source = sockaddr_storage()
        var sourceLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        var probe: UInt8 = 0
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        #expect(setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0)
        let count = withUnsafeMutablePointer(to: &source) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                recvfrom(peer, &probe, 1, 0, $0, &sourceLength)
            }
        }
        #expect(count == 1)
        #expect(probe == 0x42)
        let expected = (0..<128).map { [UInt8($0), 0xA5, UInt8($0)] }
        for packet in expected {
            let sent = withUnsafePointer(to: &source) { source in
                source.withMemoryRebound(to: sockaddr.self, capacity: 1) { destination in
                    packet.withUnsafeBytes { sendto(peer, $0.baseAddress, $0.count, 0, destination, sourceLength) }
                }
            }
            #expect(sent == packet.count)
            // Acknowledge receipt on the reader, never the deliberately blocked processing queue.
            #expect(received.wait(timeout: .now() + 2) == .success)
        }
        let queued = socket.takeStatistics()
        #expect(queued.received == 128)
        #expect(queued.pending == 128)
        #expect(queued.peakPending == 128)
        #expect(packets.snapshot.isEmpty)
        gate.signal()
        queue.sync {}
        #expect(packets.snapshot == expected)
        let drained = socket.takeStatistics()
        #expect(drained.received == 0)
        #expect(drained.pending == 0)
        #expect(drained.maxProcessingNs > 0)
        // Cancellation while work is queued must discard it, without reporting a receive error.
        queue.async { gate.wait() }
        let extra: [UInt8] = [0xEF]
        let extraSent = withUnsafePointer(to: &source) { source in
            source.withMemoryRebound(to: sockaddr.self, capacity: 1) { destination in
                extra.withUnsafeBytes { sendto(peer, $0.baseAddress, $0.count, 0, destination, sourceLength) }
            }
        }
        #expect(extraSent == 1)
        #expect(received.wait(timeout: .now() + 2) == .success)
        socket.stop()
        gate.signal()
        queue.sync {}
        #expect(packets.snapshot == expected)
        socket.stop()
        socket.stop()
        socket.send([0xFF])
    }

    @Test func stopBeforeStartIsIdempotent() throws {
        let socket = try PSUDPSocket(host: "127.0.0.1")
        socket.stop()
        socket.stop()
        socket.start(on: DispatchQueue(label: "udp-test.stopped"), receivedAt: { _ in
            Issue.record("Stopped socket received a datagram")
        }, receive: { _ in Issue.record("Stopped socket delivered a datagram") },
                     failed: { _ in Issue.record("Stopped socket reported a failure") })
        #expect(socket.takeStatistics().pending == 0)
    }
}
