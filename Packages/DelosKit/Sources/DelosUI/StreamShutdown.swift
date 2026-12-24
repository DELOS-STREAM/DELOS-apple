import Foundation

/// Lets the app leave a running stream before it quits (the Mac: Command-Q, or closing the window, which quits the
/// app). A stream screen registers how it leaves while it is shown; the app's termination handler calls ``leaveAll``
/// and quits once the streams are closed, or after a time-out, so a stuck connection cannot keep the app open. A stream
/// that left the screen may still be stopping (``StreamStops``): it is waited for too.
@MainActor
public final class StreamShutdown {
    public static let shared = StreamShutdown(stops: .shared)

    private var leavers: [UUID: @MainActor () async -> Void] = [:]
    private let stops: StreamStops

    init(stops: StreamStops = StreamStops()) {
        self.stops = stops
    }

    /// Whether a stream is shown or still stops, which the app has to close before it quits.
    public var hasStream: Bool { !leavers.isEmpty || stops.busy }

    /// Registers how the stream screen leaves; returns the token to give back to ``unregister(_:)``.
    func register(_ leave: @escaping @MainActor () async -> Void) -> UUID {
        let id = UUID()
        leavers[id] = leave
        return id
    }

    func unregister(_ id: UUID) {
        leavers[id] = nil
    }

    /// Leaves every registered stream (Disconnect: the game keeps running on the PC); returns when they and the streams left
    /// before have stopped, or after `timeout`.
    public func leaveAll(timeout: Duration = .seconds(5)) async {
        guard hasStream else { return }
        let all = Array(leavers.values)
        let leaving = Task { @MainActor [stops] in
            for leave in all { await leave() }
            _ = await stops.awaitIdle(atMost: timeout)
        }
        _ = await finishes(leaving, within: timeout)
    }
}

/// Waits for `work`, at most `limit`; whether it finished in time. The work goes on either way: a step that hangs cannot be
/// cancelled, only no longer be waited for.
@MainActor
func finishes(_ work: Task<Void, Never>, within limit: Duration) async -> Bool {
    await withCheckedContinuation { continuation in
        let gate = Gate(continuation)
        let deadline = Task { @MainActor in
            try? await Task.sleep(for: limit)
            gate.open(false)
        }
        Task { @MainActor in
            await work.value
            gate.open(true)
            deadline.cancel()
        }
    }
}

/// Resumes its continuation once, for whichever of the work and the deadline ends first.
@MainActor
private final class Gate {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func open(_ finished: Bool) {
        continuation?.resume(returning: finished)
        continuation = nil
    }
}
