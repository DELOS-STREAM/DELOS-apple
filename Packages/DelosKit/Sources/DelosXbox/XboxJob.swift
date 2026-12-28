#if DELOS_XBOX
/// Work on the main actor that can be ended and waited for (a coroutine's `Job`).
@MainActor
final class XboxJob {
    private var task: Task<Void, Never>?
    /// Not over, and nobody ended it.
    private(set) var isActive = true

    init(_ work: @escaping @MainActor () async throws -> Void) {
        task = Task {
            try? await work()
            isActive = false
        }
    }

    func cancel() {
        isActive = false
        task?.cancel()
    }

    func join() async { await task?.value }

    func end() async {
        cancel()
        await join()
    }
}

/// The value of `task`; the caller's own end is waited for no longer than it takes, and the task goes on for whoever else waits.
func value<T: Sendable>(of task: Task<T, Never>) async throws -> T {
    let (stream, feed) = AsyncStream.makeStream(of: T.self)
    let hand = Task {
        feed.yield(await task.value)
        feed.finish()
    }
    defer { hand.cancel() }
    // The stream of a cancelled caller ends without a value
    for await value in stream { return value }
    throw CancellationError()
}
#endif
