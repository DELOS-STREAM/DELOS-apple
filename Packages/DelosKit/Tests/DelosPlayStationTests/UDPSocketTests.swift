import Darwin
import Foundation
import Testing
@testable import DelosPlayStation

struct UDPSocketTests {
    private final class Packets: @unchecked Sendable {
        let lock = NSLock()
        var values: [[UInt8]] = []
        var arrivals: [UInt64] = []
        func append(_ packet: [UInt8], arrivedNs: UInt64) { lock.withLock { values.append(packet); arrivals.append(arrivedNs) } }
        var snapshot: [[UInt8]] { lock.withLock { values } }
        var arrivalSnapshot: [UInt64] { lock.withLock { arrivals } }
    }

    @Test func drainsWhileProcessingQueueIsBlockedAndAudioAndControlOvertakeVideo() throws {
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
        socket.start(on: queue, receivedAt: { _ in received.signal() }, receive: { packets.append($0, arrivedNs: $1) })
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
        // The queue stays blocked a while longer: each datagram must keep the time the reader took it, and the wait shows
        Thread.sleep(forTimeInterval: 0.02)
        let released = DispatchTime.now().uptimeNanoseconds
        gate.signal()
        queue.sync {}
        // Control, audio and other types (first byte's low nibble not 2) come first, then the video, each in arrival order
        let delivered = expected.filter { !PSUDPSocket.isVideo($0[0]) } + expected.filter { PSUDPSocket.isVideo($0[0]) }
        #expect(expected.contains { PSUDPSocket.isVideo($0[0]) })
        #expect(packets.snapshot == delivered)
        #expect(packets.arrivalSnapshot.allSatisfy { $0 < released })
        let drained = socket.takeStatistics()
        #expect(drained.received == 0)
        #expect(drained.pending == 0)
        #expect(drained.maxProcessingNs > 0)
        #expect(drained.maxWaitNs >= 20_000_000)
        #expect(drained.maxPriorityWaitNs >= 20_000_000)

        // Feed both lanes from this test thread while the processing queue catches up to a mixed backlog.
        // Vary packet sizes reproducibly, without overflowing the UDP buffer or relying on the global RNG.
        queue.async { gate.wait() }
        var seed: UInt32 = 0xD3105
        let burst = (0..<512).map { index -> [UInt8] in
            seed = 1_664_525 &* seed &+ 1_013_904_223
            let size = 4 + Int((seed >> 16) % 1_197)
            var packet = [UInt8](repeating: 0xA7, count: size)
            packet[0] = [2, 0, 2, 3][index % 4]
            packet[1] = UInt8(truncatingIfNeeded: index)
            packet[2] = UInt8(index >> 8)
            return packet
        }
        for (index, packet) in burst.enumerated() {
            if index == 64 { gate.signal() }
            let sent = withUnsafePointer(to: &source) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { destination in
                    packet.withUnsafeBytes { sendto(peer, $0.baseAddress, $0.count, 0, destination, sourceLength) }
                }
            }
            #expect(sent == packet.count)
            #expect(received.wait(timeout: .now() + 2) == .success)
        }
        queue.sync {}
        let afterBurst = packets.snapshot
        let mixed = afterBurst.dropFirst(delivered.count)
        for video in [false, true] {
            #expect(mixed.filter { PSUDPSocket.isVideo($0[0]) == video }
                    == burst.filter { PSUDPSocket.isVideo($0[0]) == video })
        }
        #expect(socket.takeStatistics().pending == 0)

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
        #expect(packets.snapshot == afterBurst)
        socket.stop()
        socket.stop()
        socket.send([0xFF])
    }

    /// A port that answers "unreachable" for a moment (the console's network starting over) does not end the reader.
    @Test func anUnreachablePeerThatComesBackIsHeardAgain() throws {
        func peer(port: in_port_t) throws -> (fd: Int32, port: in_port_t) {
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = port
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0 }
            }
            try #require(named)
            return (fd, address.sin_port)
        }
        let first = try peer(port: 0)
        let socket = try PSUDPSocket(host: "127.0.0.1", port: UInt16(bigEndian: first.port))
        defer { socket.stop() }
        let received = DispatchSemaphore(value: 0)
        socket.start(on: DispatchQueue(label: "udp-test.unreachable"), receivedAt: { _ in received.signal() }, receive: { _, _ in })
        Darwin.close(first.fd)
        for _ in 0..<5 { socket.send([1]); usleep(20_000) }
        let second = try peer(port: first.port)
        defer { Darwin.close(second.fd) }
        socket.send([2])
        var source = sockaddr_storage(), length = socklen_t(MemoryLayout<sockaddr_storage>.size), byte: UInt8 = 0
        let answered = withUnsafeMutablePointer(to: &source) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                recvfrom(second.fd, &byte, 1, 0, address, &length) == 1 && sendto(second.fd, &byte, 1, 0, address, length) == 1
            }
        }
        #expect(answered)
        #expect(received.wait(timeout: .now() + 2) == .success)
    }

    @Test func stopBeforeStartIsIdempotent() throws {
        let socket = try PSUDPSocket(host: "127.0.0.1")
        socket.stop()
        socket.stop()
        socket.start(on: DispatchQueue(label: "udp-test.stopped"), receivedAt: { _ in
            Issue.record("Stopped socket received a datagram")
        }, receive: { _, _ in Issue.record("Stopped socket delivered a datagram") })
        #expect(socket.takeStatistics().pending == 0)
    }
}
