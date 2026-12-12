import Foundation

/// Stopping the connection takes a few hundred ms; longer than this is logged (`STOP_WARN_MS` of DELOS for Android's
/// StreamStops.kt; Lee's (@waspsoton) 2 s stop deadline).
public let stopWarnMs = 2_000

/// Runs `stop` and tells `warn` when it is slow: once when it has run `limitMs` and still runs (a stop that hangs is seen while
/// it hangs), and its whole time when it ends after that. Nothing can be forced in-process, so this is a diagnostic only
/// (`slowStopWarning`, StreamStops.kt of DELOS for Android).
public func slowStopWarning(
    isolation: isolated (any Actor)? = #isolation, limitMs: Int, warn: @escaping @Sendable (String) -> Void, stop: () async -> Void
) async {
    let started = ContinuousClock.now
    let watch = Task {
        try await Task.sleep(for: .milliseconds(limitMs))
        warn("Stopping the connection takes longer than \(limitMs) ms")
    }
    await stop()
    watch.cancel()
    let ms = Int((ContinuousClock.now - started) / .milliseconds(1))
    if ms >= limitMs { warn("Stopping the connection took \(ms) ms") }
}
