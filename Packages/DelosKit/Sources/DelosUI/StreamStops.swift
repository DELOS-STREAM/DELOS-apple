import Foundation

/// The stops of ended streams that still run: the connection's stop and Quit game's request, which run after the stream left
/// the screen. A new stream connects only once they are over, so a late Quit game of the old stream cannot quit the game just
/// launched and the old connection has let go of the core (`StreamStops`, StreamStops.kt:13-53 of DELOS for Android; the rule
/// that admission stays held until the old stream is fully stopped comes from Lee's (@waspsoton) DELOS for Linux backend).
/// The app's streams share ``shared``.
@MainActor
final class StreamStops {
    static let shared = StreamStops()

    /// How often a waiting stream asks whether it should still wait (the player can cancel its loader meanwhile), `POLL_MS`.
    static let pollMs = 100
    /// How long a new stream waits for the old one before it gives up with words (``StreamText/previousStream()``): longer
    /// than Quit game asks the PC (``QuitRequest``). Android waits without an end; there the player can only cancel.
    nonisolated static let patience: Duration = .seconds(30)
    /// A wait this long is told in the loader; most stops are over sooner.
    nonisolated static let toldAfter: Duration = .seconds(1)

    enum Wait { case idle, unwanted, tooLong }

    private var running = 0

    /// Whether a stop still runs.
    var busy: Bool { running > 0 }

    /// A stop starts; whoever runs it ends it with ``Stop/end()``, whatever happens.
    func begin() -> Stop {
        running += 1
        return Stop(owner: self)
    }

    /// Waits until no stop runs, at most `limit`; ends with `unwanted` once `keepWaiting` says the new stream is no longer
    /// wanted. A stream calls it before it contacts the PC.
    func awaitIdle(atMost limit: Duration, keepWaiting: @MainActor () -> Bool = { true }) async -> Wait {
        let end = ContinuousClock.now.advanced(by: limit)
        while running > 0 {
            if !keepWaiting() { return .unwanted }
            if ContinuousClock.now >= end { return .tooLong }
            try? await Task.sleep(for: .milliseconds(Self.pollMs))
        }
        return .idle
    }

    fileprivate func ended() {
        running -= 1
    }

    /// One running stop; ending it again does nothing.
    @MainActor
    final class Stop {
        private let owner: StreamStops
        private var isEnded = false

        fileprivate init(owner: StreamStops) {
            self.owner = owner
        }

        func end() {
            guard !isEnded else { return }
            isEnded = true
            owner.ended()
        }
    }
}
