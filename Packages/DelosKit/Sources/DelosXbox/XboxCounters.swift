#if DELOS_XBOX
import DelosMedia
import Foundation
import Synchronization

/// What the renderer did with the stream's pictures. Its counters are read in the background: each ``read()`` gives the last reading and asks for
/// the next, so the stream's thread waits for nobody.
final class XboxCounters: Sendable {
    private struct State {
        var reading: (decoded: Int, shown: Int, decodeMs: Int)?
        var decodeSeconds = 0.0
        var asking = false
    }

    private let state = Mutex(State())
    private let source: @Sendable () async -> VideoPresentationCounters?

    init(_ source: @escaping @Sendable () async -> VideoPresentationCounters?) { self.source = source }

    /// The pictures decoded and shown since the start, and the decoder's average time between the last two readings; nil before the first.
    func read() -> (decoded: Int, shown: Int, decodeMs: Int)? {
        let (reading, ask) = state.withLock { state in
            defer { state.asking = true }
            return (state.reading, !state.asking)
        }
        if ask { Task(priority: .utility) { await refresh() } }
        return reading
    }

    func refresh() async {
        let counters = await source()
        state.withLock { state in
            state.asking = false
            guard let counters else { return }
            // A renderer without a decoder's count still tells the pictures it got
            let decoded = counters.decodedFrames ?? counters.totalFrames
            let seconds = counters.accumulatedDecodeSeconds ?? 0
            let new = decoded - (state.reading?.decoded ?? 0)
            let decodeMs = new > 0 ? Int(max(0, seconds - state.decodeSeconds) * 1000 / Double(new)) : state.reading?.decodeMs ?? 0
            state.reading = (decoded, counters.totalFrames - counters.droppedFrames, decodeMs)
            state.decodeSeconds = seconds
        }
    }
}
#endif
