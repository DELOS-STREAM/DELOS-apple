import Foundation
import Synchronization

/// The per-frame figures of the A/B measurement (DELOS-android #173, Android `AbFrames.java`), the same for every pacing
/// mode and for PC and PlayStation streams, so two runs can be compared:
///
/// - decode: Moonlight's definition, from the decode unit's hand-over to the decoder (``VideoDecoder/decode(_:)``, the
///   frame complete) until VideoToolbox returned the picture;
/// - frame wait: the picture came back until it was handed to the display: the display link's callback that took it
///   (Moonlight Qt's frame queue delay);
/// - hand-off: from that callback until the drawing was committed with its drawable;
/// - present: from the hand-over until the display presented the picture, and the whole way from the decoder to the
///   display (the drawable's presented time; none in the simulator). A presented time less than 1 ms after the hand-over
///   is no presentation, and the present figures stay unavailable rather than 0.
///
/// The statistics overlay (#162) reads the same figures and, per presented picture, the frame complete to its presentation,
/// the callback that took it to its presentation (render and sync) and the last 42 presentation intervals (Android
/// `AbFrames.recordShown`). Apple's drawables report the display's real presented time, so no compositor estimate is
/// needed here (Android `presentEstimate`).
///
/// Pictures dropped before they were drawn are skipped; drawn pictures the display never presented are unshown. Every
/// method takes one short lock; only ``drain(now:)`` and ``presentIntervals`` allocate (once a second). All times are
/// seconds on the renderer's clock (the host clock).
public final class AbFrames: Sendable {
    /// Released pictures waiting for their presentation that are remembered (Android `PENDING`).
    static let pendingCapacity = 64
    /// A decode time beyond this is a clock mix-up or a stall, not a decode (Android `MAX_DECODE_NS`).
    static let maximumDecode = 1.0
    /// A real presentation comes at least a latch and a scan-out after the hand-over (Android `MIN_PRESENT_NS`).
    static let minimumPresent = 0.001
    /// The presentation intervals the overlay's trace shows (Android `AbFrames.intervals`, 42).
    public static let traceLength = 42

    /// One statistics window's figures; a stage nobody measured is nil (unavailable, never 0).
    public struct Window: Sendable, Equatable {
        public var seconds: Double
        public var decoded: Int
        public var released: Int
        public var skipped: Int
        public var presented: Int
        public var unshown: Int
        public var decode: StageSummary?
        public var handOff: StageSummary?
        public var frameWait: StageSummary?
        public var present: StageSummary?
        public var toPresent: StageSummary?
        /// The statistics overlay's stages (Android `AbFrames.Window.completeToPresent/queue/renderSync`): the frame
        /// complete until the display presented it, the picture came back until the callback that took it, and that
        /// callback until the display presented it.
        public var completeToPresent: StageSummary? = nil
        public var queue: StageSummary? = nil
        public var renderSync: StageSummary? = nil
    }

    private struct Pending {
        var sequence: Int
        var decodedAt: Double
        var handedAt: Double
        /// When the frame was complete (its decode unit handed to the decoder); nil when unknown.
        var completeAt: Double?
    }

    private struct State {
        var decode = StageWindow(), handOff = StageWindow(), frameWait = StageWindow()
        var present = StageWindow(), toPresent = StageWindow()
        var completeToPresent = StageWindow(), queue = StageWindow(), renderSync = StageWindow()
        var decoded = 0, released = 0, skipped = 0, presented = 0, unshown = 0
        var skippedTotal = 0, unshownTotal = 0
        var windowStart: Double?
        var pending: [Pending] = []
        /// Presentation times, for the 1 % low of what the display really showed; hand-over times when it reports none.
        var presentTimes = FrameTimes()
        var releaseTimes = FrameTimes()
        /// The last ``traceLength`` presentation intervals in milliseconds, a ring (Android `AbFrames.intervals`).
        var intervals = [Double](repeating: 0, count: AbFrames.traceLength)
        var intervalHead = 0, intervalCount = 0
        var previousPresent = 0.0
        var refreshSeconds: Double?
        var streamFPS: Int
    }

    private let state: Mutex<State>
    /// What the stream measures, for the run line.
    public let pacing: FramePacing
    public let legacyPacing: Bool

    init(pacing: FramePacing, legacyPacing: Bool, fps: Int) {
        self.pacing = pacing
        self.legacyPacing = legacyPacing
        var state = State(streamFPS: fps)
        state.pending.reserveCapacity(Self.pendingCapacity)
        self.state = Mutex(state)
    }

    /// The stream's frame rate changed (the host was told the display's rate, Balanced with FPS limit).
    func setStreamFPS(_ fps: Int) {
        state.withLock { $0.streamFPS = fps }
    }

    /// The stream's frame rate: a window that drew under half of it is a stall.
    public var streamFPS: Int { state.withLock { $0.streamFPS } }

    /// A picture came back from the decoder; `decodeSeconds` is Moonlight's decode time, nil when unknown.
    func onDecoded(decodeSeconds: Double?) {
        state.withLock { s in
            s.decoded += 1
            if let decodeSeconds, decodeSeconds >= 0, decodeSeconds < Self.maximumDecode { s.decode.record(decodeSeconds) }
        }
    }

    /// `count` decoded pictures were dropped before they were drawn (a newer one replaced them, or the queue was full).
    func onSkipped(_ count: Int = 1) {
        guard count > 0 else { return }
        state.withLock { s in
            s.skipped += count
            s.skippedTotal += count
        }
    }

    /// Picture `sequence`, complete at `completeAt` (nil: unknown) and decoded at `decodedAt`, was taken at the callback at
    /// `releaseStart` and committed for the display at `releaseEnd`.
    func onReleased(sequence: Int, decodedAt: Double, releaseStart: Double, releaseEnd: Double, completeAt: Double? = nil) {
        state.withLock { s in
            s.released += 1
            s.frameWait.record(max(0, releaseStart - decodedAt))
            s.handOff.record(max(0, releaseEnd - releaseStart))
            // Android `AbFrames.onReleased`: the frame queue is the release's start less the time the frame left the decoder
            if releaseStart >= decodedAt { s.queue.record(releaseStart - decodedAt) }
            s.releaseTimes.add(releaseStart)
            if s.pending.count == Self.pendingCapacity { s.pending.removeFirst() }
            s.pending.append(Pending(sequence: sequence, decodedAt: decodedAt, handedAt: releaseStart, completeAt: completeAt))
        }
    }

    /// The display presented picture `sequence` at `time`. Drawn pictures before it that were never presented count as
    /// unshown.
    func onPresented(sequence: Int, at time: Double) {
        state.withLock { s in
            guard let index = s.pending.firstIndex(where: { $0.sequence == sequence }) else { return }
            let frame = s.pending[index]
            s.presented += 1
            s.unshown += index
            s.unshownTotal += index
            if time - frame.handedAt >= Self.minimumPresent {
                s.present.record(time - frame.handedAt)
                s.toPresent.record(time - frame.decodedAt)
                Self.recordShown(&s, frame, at: time)
            }
            s.pending.removeSubrange(0...index)
        }
    }

    /// The overlay's figures of one presented picture (Android `AbFrames.recordShown`): complete to present, render and
    /// sync, the present cadence.
    private static func recordShown(_ s: inout State, _ frame: Pending, at time: Double) {
        if let complete = frame.completeAt, complete > 0, complete <= frame.decodedAt, time >= complete {
            s.completeToPresent.record(time - complete)
        }
        if time >= frame.handedAt { s.renderSync.record(time - frame.handedAt) }
        let interval = time - s.previousPresent
        if s.previousPresent > 0, interval > 0, interval < maximumDecode {
            s.intervals[s.intervalHead] = interval * 1000
            s.intervalHead = (s.intervalHead + 1) % traceLength
            s.intervalCount = min(s.intervalCount + 1, traceLength)
        }
        if time > s.previousPresent {
            s.previousPresent = time
            s.presentTimes.add(time)
        }
    }

    /// A flush: pictures drawn before can no longer be matched to a presentation (Android `forgetPending`).
    func forgetPending() {
        state.withLock { s in
            s.pending.removeAll(keepingCapacity: true)
            s.previousPresent = 0
            s.intervalCount = 0
        }
    }

    /// The display link's refresh, seconds (the run line's display rate).
    func setRefresh(_ seconds: Double) {
        state.withLock { $0.refreshSeconds = seconds }
    }

    /// The display's refresh rate the pictures were drawn for, nil before the first refresh.
    public var displayHz: Double? {
        state.withLock { s in s.refreshSeconds.map { 1 / $0 } }
    }

    /// The window since the last call, then a new one; nil on the first call (no window yet).
    public func drain(now: Double) -> Window? {
        state.withLock { s in
            let start = s.windowStart
            s.windowStart = now
            let decode = s.decode.summarize(), handOff = s.handOff.summarize(), frameWait = s.frameWait.summarize()
            let present = s.present.summarize(), toPresent = s.toPresent.summarize()
            let completion = s.completeToPresent.summarize(), queue = s.queue.summarize(), render = s.renderSync.summarize()
            defer { s.decoded = 0; s.released = 0; s.skipped = 0; s.presented = 0; s.unshown = 0 }
            guard let start else { return nil }
            return Window(
                seconds: now - start, decoded: s.decoded, released: s.released, skipped: s.skipped, presented: s.presented,
                unshown: s.unshown, decode: decode, handOff: handOff, frameWait: frameWait, present: present,
                toPresent: toPresent, completeToPresent: completion, queue: queue, renderSync: render)
        }
    }

    /// The last presentation intervals in milliseconds, oldest first (Android `presentIntervals`).
    public var presentIntervals: [Double] {
        state.withLock { s in
            (0..<s.intervalCount).map { s.intervals[(s.intervalHead - s.intervalCount + $0 + Self.traceLength) % Self.traceLength] }
        }
    }

    /// The 1 % low of the presented pictures, else of the hand-overs when the display reports no presentation; nil while
    /// too few were shown.
    public var onePercentLowFPS: Double? {
        state.withLock { $0.presentTimes.onePercentLowFPS ?? $0.releaseTimes.onePercentLowFPS }
    }

    /// The 1 % low of what the display really presented only (Android `presentedOnePercentLowFps`); nil without
    /// presentations.
    public var presentedOnePercentLowFPS: Double? {
        state.withLock { $0.presentTimes.onePercentLowFPS }
    }

    /// Pictures dropped before they were drawn and pictures the display never presented, over the whole stream.
    public var droppedTotal: Int {
        state.withLock { $0.skippedTotal + $0.unshownTotal }
    }
}
