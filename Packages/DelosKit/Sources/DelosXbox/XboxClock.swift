#if DELOS_XBOX
import Foundation

/// Something that runs until it is closed.
protocol XboxCloseable: Sendable {
    func close()
}

/// Time as the XBOX code sees it, so tests run a minute's session in no time. The waits end with ``XboxFailure/cancelled`` when the thread is
/// stopped (``XboxStop``).
protocol XboxClock: Sendable {
    /// Milliseconds that only go forward.
    func now() -> Int64

    /// The next item of `queue`, waiting at most `ms`; nil when none came.
    func take<T: Sendable>(_ queue: BlockingQueue<T>, _ ms: Int64) throws(XboxException) -> T?

    func sleep(_ ms: Int64) throws(XboxException)

    /// Runs `action` once in `ms` on another thread, unless it was closed before.
    func later(_ ms: Int64, _ action: @escaping @Sendable () -> Void) -> any XboxCloseable

    /// Runs `action` every `ms` on a thread of its own until closed.
    func every(_ ms: Int64, _ action: @escaping @Sendable () -> Void) -> any XboxCloseable
}

struct SystemXboxClock: XboxClock {
    /// Runs on while the device sleeps: a token or a session ages in that time too.
    func now() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000) }

    func take<T: Sendable>(_ queue: BlockingQueue<T>, _ ms: Int64) throws(XboxException) -> T? {
        let item = queue.poll(ms: ms)
        if item == nil, XboxStop.isStopped { throw XboxException(.cancelled, "wait") }
        return item
    }

    func sleep(_ ms: Int64) throws(XboxException) { _ = try take(BlockingQueue<Never>(), ms) }

    private struct Planned: XboxCloseable, @unchecked Sendable {
        let work: DispatchWorkItem
        func close() { work.cancel() }
    }

    func later(_ ms: Int64, _ action: @escaping @Sendable () -> Void) -> any XboxCloseable {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(Int(ms)), execute: work)
        return Planned(work: work)
    }

    private struct Timer: XboxCloseable {
        let thread: XboxThread
        func close() { thread.stop.stop() }
    }

    func every(_ ms: Int64, _ action: @escaping @Sendable () -> Void) -> any XboxCloseable {
        Timer(thread: XboxThread("XboxTimer") {
            while (try? sleep(ms)) != nil { action() }
        })
    }
}

/// Items handed from thread to thread, without a limit (Java's `LinkedBlockingQueue`).
final class BlockingQueue<T: Sendable>: @unchecked Sendable {
    private let condition = NSCondition()
    private var items: [T] = []

    func put(_ item: T) {
        condition.withLock {
            items.append(item)
            condition.signal()
        }
    }

    func poll() -> T? { condition.withLock { items.isEmpty ? nil : items.removeFirst() } }

    /// The next item, waiting at most `ms`; nil when none came or the thread was stopped.
    func poll(ms: Int64) -> T? {
        let stop = XboxStop.current
        let forget = stop?.onStop { [self] in condition.withLock { condition.broadcast() } }
        defer { forget?() }
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, ms)) * 1_000_000
        return condition.withLock {
            while items.isEmpty {
                let now = DispatchTime.now().uptimeNanoseconds
                if now >= until || stop?.isStopped == true { return nil }
                condition.wait(until: Date(timeIntervalSinceNow: Double(until - now) / 1e9))
            }
            return items.removeFirst()
        }
    }
}
#endif
