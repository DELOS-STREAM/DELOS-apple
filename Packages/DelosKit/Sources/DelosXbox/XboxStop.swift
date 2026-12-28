#if DELOS_XBOX
import Foundation

/// Ends the blocking work of a thread: what `Thread.interrupt` is to DELOS for Android, whose blocking calls this module keeps. A thread runs
/// under one (``run(_:)``); from ``stop()`` on every wait of ``XboxClock`` and every call of ``XboxHttp`` on it ends as
/// ``XboxFailure/cancelled``.
package final class XboxStop: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var next = 0
    private var hooks: [Int: @Sendable () -> Void] = [:]

    package init() {}

    package var isStopped: Bool { lock.withLock { stopped } }

    package func stop() {
        let ending = lock.withLock { () -> [@Sendable () -> Void] in
            stopped = true
            defer { hooks = [:] }
            return Array(hooks.values)
        }
        ending.forEach { $0() }
    }

    /// Runs `hook` once at the stop, at once when that was before; nothing more after the returned function was called.
    func onStop(_ hook: @escaping @Sendable () -> Void) -> () -> Void {
        let id = lock.withLock { () -> Int? in
            guard !stopped else { return nil }
            next += 1
            hooks[next] = hook
            return next
        }
        guard let id else { hook(); return {} }
        return { self.lock.withLock { _ = self.hooks.removeValue(forKey: id) } }
    }

    // MARK: - The thread's own

    private static let key = "io.github.meitoncz.delos.stop"

    /// The one this thread runs under; nil when nothing can stop it.
    static var current: XboxStop? { Thread.current.threadDictionary[key] as? XboxStop }

    static var isStopped: Bool { current?.isStopped == true }

    /// Runs `body` on this thread so that this ends it.
    func run<T, E: Error>(_ body: () throws(E) -> T) throws(E) -> T { try Self.with(self, body) }

    /// Runs `body` on this thread to its end, whatever stops the thread: what has to be told to the service on every way out.
    static func uncancelled<T, E: Error>(_ body: () throws(E) -> T) throws(E) -> T { try with(nil, body) }

    private static func with<T, E: Error>(_ stop: XboxStop?, _ body: () throws(E) -> T) throws(E) -> T {
        let thread = Thread.current.threadDictionary
        let before = thread[key]
        thread[key] = stop
        defer { thread[key] = before }
        return try body()
    }
}

/// A thread with its ``XboxStop``.
final class XboxThread: @unchecked Sendable {
    let stop = XboxStop()
    private let ended = DispatchGroup()

    init(_ name: String, qos: QualityOfService = .userInitiated, _ body: @escaping @Sendable () -> Void) {
        ended.enter()
        let thread = Thread { [stop, ended] in
            stop.run(body)
            ended.leave()
        }
        thread.name = name
        thread.qualityOfService = qos
        thread.start()
    }

    /// Waits for its end, whatever stops the waiting thread; false when `ms` passed first.
    @discardableResult
    func join(ms: Int = .max) -> Bool { ended.wait(timeout: ms == .max ? .distantFuture : .now() + .milliseconds(ms)) == .success }
}

/// Runs the blocking `call` on a thread of its own; cancelling the task stops it, which ends this as a `CancellationError`.
func blocking<T: Sendable>(name: String = "XboxCall", _ call: @escaping @Sendable () throws(XboxException) -> T) async throws -> T {
    let stop = XboxStop()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<T, any Error>) in
            let thread = Thread {
                do throws(XboxException) {
                    done.resume(returning: try stop.run(call))
                } catch {
                    done.resume(throwing: error.failure == .cancelled ? CancellationError() : error)
                }
            }
            thread.name = name
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    } onCancel: {
        stop.stop()
    }
}

extension NSLocking {
    /// `withLock` that keeps the type of what `body` throws.
    func locked<T, E: Error>(_ body: () throws(E) -> T) throws(E) -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
#endif
