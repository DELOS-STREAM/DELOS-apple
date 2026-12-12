import Darwin
import Foundation

/// An IPv4 address and port, as text (`hostAddress` of DELOS for Android's `InetSocketAddress`).
struct PSEndpoint: Hashable, Sendable, CustomStringConvertible {
    let address: String
    let port: Int

    init(address: String, port: Int) {
        self.address = address
        self.port = port
    }

    var description: String { "\(address):\(port)" }

    /// A numeric IPv4 endpoint; nil for a name, IPv6, the wildcard address or a port out of range (PsHolePunch.resolve).
    static func numeric(_ address: String, _ port: Int) -> PSEndpoint? {
        var raw = in_addr()
        guard (1...65535).contains(port), inet_pton(AF_INET, address, &raw) == 1, raw.s_addr != 0 else { return nil }
        return PSEndpoint(address: address, port: port)
    }

    /// The four bytes of the address (zeros when it is not IPv4).
    var bytes: [UInt8] {
        var raw = in_addr()
        guard inet_pton(AF_INET, address, &raw) == 1 else { return [0, 0, 0, 0] }
        return withUnsafeBytes(of: raw.s_addr) { Array($0) }
    }

    /// 10/8, 172.16/12, 192.168/16 (Java's `isSiteLocalAddress`).
    var isPrivate: Bool {
        let b = bytes
        return b[0] == 10 || (b[0] == 172 && b[1] & 0xF0 == 16) || (b[0] == 192 && b[1] == 168)
    }

    fileprivate func sockaddr() -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(UInt16(truncatingIfNeeded: port)).bigEndian
        _ = inet_pton(AF_INET, address, &a.sin_addr)
        return a
    }

    fileprivate init(_ a: sockaddr_in) {
        var addr = a.sin_addr
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &addr, &text, socklen_t(INET_ADDRSTRLEN))
        address = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        port = Int(UInt16(bigEndian: a.sin_port))
    }
}

/// A blocking IPv4 UDP socket for the steps of internet play (java.net.DatagramSocket of DELOS for Android): STUN and the
/// hole checks send from it unconnected, then it is connected to the console for RUDP, Senkusha and the stream. Every
/// receive waits at most its time-out; ``close()`` from another thread ends a receive within ``closeCheckMs``.
final class PSDatagramSocket: @unchecked Sendable {
    /// How often a waiting receive looks whether the socket was closed.
    static let closeCheckMs = 100

    private let lock = NSLock()
    private var fd: Int32
    private var closed = false
    private var detached = false
    private(set) var connected: PSEndpoint?

    /// A socket bound to [port] (0: any) on [loopback] or on every interface; [reuseAddress] as DELOS for Android's hole sockets.
    init(port: UInt16 = 0, loopback: Bool = false, reuseAddress: Bool = false) throws {
        let descriptor = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { throw PSRemoteError.io("UDP socket: \(errno)") }
        var one: Int32 = 1
        if reuseAddress { _ = setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size)) }
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(port).bigEndian
        a.sin_addr.s_addr = loopback ? in_addr_t(0x7F00_0001).bigEndian : INADDR_ANY
        let bound = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            let error = errno
            Darwin.close(descriptor)
            throw PSRemoteError.io("UDP bind: \(error)")
        }
        fd = descriptor
    }

    deinit { close() }

    /// The port this socket is bound to.
    var localPort: Int {
        lock.withLock {
            var a = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            return ok == 0 ? Int(UInt16(bigEndian: a.sin_port)) : 0
        }
    }

    var isClosed: Bool { lock.withLock { closed } }

    private func descriptor() throws -> Int32 {
        try lock.withLock {
            guard !closed else { throw PSRemoteError.io("UDP socket closed") }
            return fd
        }
    }

    /// Sends [bytes] to [to] (unconnected) or to the connected console ([to] nil, or its own address: Darwin refuses an
    /// address on a connected socket, Java's DatagramSocket takes it).
    func send(_ bytes: [UInt8], to: PSEndpoint? = nil) throws {
        let fd = try descriptor()
        let peer = lock.withLock { connected }
        if let to, let peer, to != peer { throw PSRemoteError.io("UDP send: not the connected address") }
        let sent: Int
        if let to, peer == nil {
            var a = to.sockaddr()
            sent = withUnsafePointer(to: &a) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    bytes.withUnsafeBytes { Darwin.sendto(fd, $0.baseAddress, $0.count, 0, address, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            }
        } else {
            sent = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        }
        guard sent == bytes.count else { throw PSRemoteError.io("UDP send: \(errno)") }
    }

    /// Connects the socket to [endpoint]: from now on only its datagrams arrive.
    func connect(_ endpoint: PSEndpoint) throws {
        let fd = try descriptor()
        var a = endpoint.sockaddr()
        let result = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard result == 0 else { throw PSRemoteError.io("UDP connect: \(errno)") }
        lock.withLock { connected = endpoint }
    }

    /// The next datagram within [timeoutMs], with its sender; nil on time-out. Throws once the socket is closed.
    func receive(timeoutMs: Int, capacity: Int = 0x10000) throws -> (bytes: [UInt8], from: PSEndpoint)? {
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeoutMs)) * 1_000_000
        var buffer = [UInt8](repeating: 0, count: capacity)
        while true {
            let fd = try descriptor()
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < until else { return nil }
            let slice = Int32(min(UInt64(Self.closeCheckMs), max(1, (until - now) / 1_000_000)))
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&p, 1, slice)
            if ready < 0 {
                if errno == EINTR { continue }
                throw PSRemoteError.io("UDP poll: \(errno)")
            }
            guard ready > 0 else { continue }
            var a = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &a) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    buffer.withUnsafeMutableBytes { Darwin.recvfrom(fd, $0.baseAddress, $0.count, 0, address, &length) }
                }
            }
            if count < 0 {
                // A connected UDP socket reports an earlier ICMP unreachable here: no datagram, keep waiting
                if errno == EINTR || errno == ECONNREFUSED || errno == EAGAIN { continue }
                throw PSRemoteError.io("UDP receive: \(errno)")
            }
            return (Array(buffer.prefix(count)), PSEndpoint(a))
        }
    }

    /// Hands the descriptor to the stream's socket (``PSUDPSocket``), which closes it; this one no longer does.
    func detach() throws -> Int32 {
        try lock.withLock {
            guard !closed else { throw PSRemoteError.io("UDP socket closed") }
            closed = true
            detached = true
            return fd
        }
    }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            if !detached { Darwin.close(fd) }
            fd = -1
        }
    }
}
