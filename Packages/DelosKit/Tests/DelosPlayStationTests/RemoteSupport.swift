import Foundation
@testable import DelosPlayStation

/// A scripted peer on loopback for the internet play tests (the console of DELOS for Android's ps/remote tests).
final class LoopbackPeer: @unchecked Sendable {
    let socket: PSDatagramSocket
    private(set) var last: PSEndpoint?
    var timeoutMs = 3000

    init() throws { socket = try PSDatagramSocket(loopback: true) }

    var endpoint: PSEndpoint { PSEndpoint(address: "127.0.0.1", port: socket.localPort) }

    struct Timeout: Error {}

    /// The next datagram; throws ``Timeout`` after ``timeoutMs``.
    func receive() throws -> [UInt8] {
        guard let p = try socket.receive(timeoutMs: timeoutMs) else { throw Timeout() }
        last = p.from
        return p.bytes
    }

    func reply(_ bytes: [UInt8]) throws { try socket.send(bytes, to: last!) }

    func close() { socket.close() }
}

/// Runs [body] on its own thread; ``join()`` waits for it and returns its result.
final class PeerThread<T>: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<T, Error>?

    init(_ body: @escaping @Sendable () throws -> T) {
        Thread.detachNewThread { [self] in
            result = Result { try body() }
            done.signal()
        }
    }

    func join(seconds: Double = 5) throws -> T {
        guard done.wait(timeout: .now() + seconds) == .success, let result else { throw LoopbackPeer.Timeout() }
        return try result.get()
    }
}

extension Array where Element == UInt8 {
    static func u16(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
    static func u32(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v >> 24), UInt8(truncatingIfNeeded: v >> 16)] + u16(v) }
}
