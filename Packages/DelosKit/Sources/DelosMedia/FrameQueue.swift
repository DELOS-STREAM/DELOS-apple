import Foundation

/// What a ``FrameQueue`` did with its frames, cumulative since it was made.
public struct FrameQueueCounters: Sendable, Equatable {
    /// Frames handed to the queue (decoded frames).
    public var pushed = 0
    /// Frames taken to be drawn. Selection is not confirmation of presentation on a display.
    public var presented = 0
    /// Frames that were never shown: more than the backlog waited, or the queue was full.
    public var dropped = 0
    /// Refreshes that had no new frame to show after the first frame was shown (the previous picture stayed).
    public var repeatedRefreshes = 0
    /// Refreshes the queue was asked about.
    public var refreshes = 0
    /// Frames waiting in the queue, summed over the refreshes (divide by `refreshes` for the average).
    public var waitingSum = 0
    /// Most frames waiting at a refresh since the last ``FrameQueue/resetPeak()``.
    public var peakWaiting = 0
    /// Seconds the shown frames were late: the refresh's time minus the frame's due time, never below zero.
    public var accumulatedLateness = 0.0

    public init() {}
}

/// The decoded frames waiting for the display: gives each frame the time it is due, and at each refresh hands out the
/// frame to show. Phase lock times its frames by their arrival against the host's frame times (``ArrivalPhase``);
/// Balanced, Smoothest video and Balanced with FPS limit show each frame from its arrival on by the rules of
/// ``RefreshRelease`` (Android's presentation since DELOS-android #173: the newest frame wins at each refresh, no jitter
/// buffer); Warp, and those three in the presentation before #173 that the debug A/B measurement can ask for
/// (``StreamAb``, `-ab_pacing legacy`), time them by ``FramePacer`` (the same modes as the display layer's).
///
/// Balanced, Smoothest video and Balanced with FPS limit: a frame is due at once. Balanced shows the newest due frame and
/// drops the older ones, at most one new frame per 80 % of a stream frame, and latches late: a refresh with no frame
/// waiting at its callback waits for the next frame until its latest drawing time (``waitsForFrame(before:)``). When its
/// frames keep missing their refresh (three refreshes within a second each dropped a frame behind the one they showed),
/// Balanced rests the late latch and times its frames by the jitter buffer before #173 for two seconds, and longer while
/// frames keep coming late (``noteSkip(at:refresh:after:)``, ``noteArrival(_:)``). The other two show the due frames in
/// turn, one per refresh, and cut a backlog that lasted half a second by one frame.
///
/// Paced modes (Warp, and the presentation before #173): a frame is due when its time is within half a refresh of the
/// refresh's presentation time, so it is shown at the refresh nearest to its time. At a refresh the queue gives out the oldest frame that is due: frames keep their
/// order, one per refresh, and a frame that landed in the same refresh as the one before it is shown at the next refresh
/// instead of being dropped. Only when more than `backlog` frames would stay due behind the one shown does the queue
/// skip ahead (the frames skipped are dropped), so a stall that caught up cannot build delay.
///
/// Fast V-Sync: a frame is due at its target from ``NanoPacer`` while the stream runs 1:1 with the display, else at its
/// arrival; a frame is shown at the first refresh whose latest drawing time is at or after its due time (Android releases
/// it then, and the compositor shows it at the next refresh; a refresh with no frame waiting latches late as Balanced
/// does), and the newest due frame wins.
///
/// Lowest latency: a frame is due at its arrival, with no pacing hold, and the newest frame due before the refresh's
/// latest drawing time wins (Android `renderNewestFrameNow` drains the decoder and releases the newest frame at once;
/// its compositor shows it at the next refresh). A refresh with no frame waiting at its callback latches late, as
/// Balanced does, so a frame decoded after the callback still makes that refresh.
///
/// Phase lock: a frame is due at a refresh when its safe arrival time (the time its arrival makes 99 times out of 100)
/// is before the refresh's `latest` drawing time. So each frame goes to the earliest refresh it safely makes, and one that
/// arrived early is held for its own refresh rather than shown a refresh before its neighbours, which would leave a gap
/// where the next jittery frame misses. The hold is the jitter's margin (a few milliseconds), never a whole frame. The
/// backlog is one frame: two frames due at once (a late arrival next to an early one) are shown one after the other. A
/// frame shown after its own refresh went by puts the queue a refresh behind; after a second of that, the queue catches
/// up: it waits for the next frame (``waitsForFrame(before:)``) and drops the frame behind, so the delay cannot settle
/// at a whole frame more. When the display link skipped refreshes, the frames whose refresh went by are dropped at once
/// and the picture keeps the phase. ``waitsForFrame(before:)`` tells the renderer to keep the refresh's drawable while
/// the next frame is due before `latest`.
///
/// The backlog of the paced modes (the delay it adds is one refresh per waiting frame, and it drains at a refresh
/// without a new frame, which shows the waiting one instead of repeating the picture):
/// - Warp: at most one frame, without delaying a frame that can be drawn now. A stream faster than the display keeps no
///   backlog: the newest due frame wins.
/// - Before #173, Balanced, Balanced with FPS limit: one frame, kept until a late arrival drains it, not on a timer that
///   would discard a still-useful jitter reserve.
/// - Before #173, Smoothest: two frames, kept likewise.
///
/// A struct without a clock or a lock: the caller passes the times (seconds on one clock, the host clock in the app, a
/// virtual one in tests) and serializes the calls.
public struct FrameQueue<Frame> {
    private struct Entry {
        var frame: Frame
        var due: Double
    }

    /// Most frames held; a newer frame pushes the oldest one out (a decoder's output pool is small, so the queue is
    /// too).
    public let capacity: Int
    /// Frames that may stay due behind the one shown.
    public let backlog: Int
    /// Warp selects the newest frame when the stream is faster than the display.
    private let unbuffered: Bool
    /// Balanced, Smoothest video and Balanced with FPS limit with DELOS-android #173's presentation; nil in the other
    /// modes and with Apple's default presentation.
    private var release: RefreshRelease?
    /// Fast V-Sync's pacer; nil in the other modes.
    private var nano: NanoPacer?
    /// Fast V-Sync and Lowest latency: the newest frame due before the refresh's latest drawing time wins, and a refresh
    /// with no frame waiting latches late.
    private let latchesNewest: Bool
    /// Fast V-Sync: the display's refresh, seconds, from the last refresh asked about.
    private var displayRefresh: Double?
    public private(set) var counters = FrameQueueCounters()
    private var pacer: FramePacer
    /// Phase lock's arrival estimate; nil in the other modes.
    private var phase: ArrivalPhase?
    /// Phase lock: the presentation time of the last refresh the display link called back for.
    private var lastPresentation: Double?
    /// Phase lock: since when the frames shown were due a refresh or more before the refresh that showed them.
    private var behindSince: Double?
    private var entries: [Entry] = []
    private var shownOnce = false
    /// Balanced: until when (a presentation time) the late latch rests and the frames are timed by the jitter buffer of
    /// the presentation before #173, because they kept missing their refresh (``noteSkip(at:refresh:after:)``); nil while it
    /// latches.
    private var bufferedUntil: Double?
    /// Balanced: the refreshes (presentation times) that dropped a frame behind the one they showed, in the last
    /// ``skipWindow``.
    private var recentSkips: [Double] = []
    /// Balanced: the presentation time of the last refresh asked about, to tell a frame that missed its refresh from
    /// frames that piled up behind a callback the display link skipped.
    private var lastRefresh: Double?
    /// Balanced: the last frame's arrival, and the frames that came 1.5 stream frames or more after the one before them
    /// within the last ``skipWindow`` (``noteArrival(_:)``).
    private var lastArrival: Double?
    private var lateArrivals: [Double] = []

    /// How far before its due time a frame may be shown, in refreshes.
    static var earlyTolerance: Double { 0.5 }
    /// A stream whose frame interval is below this share of the refresh is faster than the display.
    static var fasterStream: Double { 0.9 }
    /// Phase lock: seconds the frames may be shown a refresh behind before the queue catches up by dropping one.
    static var behindLimit: Double { 1 }
    /// Balanced: refreshes that dropped a frame within ``skipWindow`` seconds before the late latch rests.
    static var skipsToBuffer: Int { 3 }
    static var skipWindow: Double { 1 }
    /// Balanced: frames that came late within ``skipWindow`` that keep the late latch resting (``noteArrival(_:)``).
    static var lateToStayBuffered: Int { 4 }
    /// Balanced: seconds the late latch rests at least, after which it latches again unless frames still come late.
    static var bufferedFor: Double { 2 }

    /// - Parameter legacy: the presentation before DELOS-android #173 for Balanced, Smoothest video and Balanced with FPS
    ///   limit (Balanced's one-frame and Smoothest's two-frame jitter buffer), which only the debug A/B measurement asks
    ///   for (``StreamAb``, `-ab_pacing legacy`).
    public init(pacing: FramePacing, fps: Int, capacity: Int = 4, legacy: Bool = false) {
        self.capacity = max(capacity, 1)
        unbuffered = pacing == .warp || pacing == .warp2
        backlog = pacing == .smoothness ? 2 : 1
        pacer = FramePacer(pacing: pacing, fps: fps)
        phase = pacing == .phaseLock ? ArrivalPhase() : nil
        release = legacy ? nil : RefreshRelease.policy(for: pacing).map(RefreshRelease.init(policy:))
        nano = pacing == .fastVSync ? NanoPacer() : nil
        latchesNewest = pacing == .fastVSync || pacing == .lowestLatency
        entries.reserveCapacity(self.capacity + 1)
    }

    /// Paces the frames at [fps] from now on (``FramePacer/retime(fps:)``).
    public mutating func retime(fps: Int) {
        pacer.retime(fps: fps)
    }

    public var waiting: Int { entries.count }

    /// Phase lock: how long frames are held for the network's jitter (the 99th percentile arrival minus the median),
    /// seconds; nil in the other modes and before the first frame.
    public var phaseMargin: Double? { phase?.margin }

    /// Adds a frame decoded at `arrival` (seconds); `source` is the host's time of the frame on the host's clock (seconds),
    /// nil when unknown; `enqueued` when the frame was handed to the decoder (Fast V-Sync's time stamp, as Android's
    /// presentation time stamp is the decode unit's enqueue time), nil for `arrival`. Returns when it is due.
    @discardableResult
    public mutating func push(_ frame: Frame, arrival: Double, source: Double? = nil, enqueued: Double? = nil) -> Double {
        if release?.policy == .newest { noteArrival(arrival) }
        let due = phase?.due(arrival: arrival, source: source, interval: pacer.interval)
            ?? fastVSyncDue(arrival: arrival, timestamp: enqueued ?? arrival)
            ?? (release != nil && !buffered(at: arrival) ? arrival : pacer.presentationTime(arrival: arrival) ?? arrival)
        counters.pushed += 1
        if entries.count == capacity {
            entries.removeFirst()
            counters.dropped += 1
        }
        entries.append(Entry(frame: frame, due: due))
        return due
    }

    /// Fast V-Sync: the frame's target while the stream runs 1:1 with the display, else at once. A frame that still waits
    /// for its target is replaced (Android drains the codec while it waits and keeps the newest). Nil in the other modes.
    private mutating func fastVSyncDue(arrival: Double, timestamp: Double) -> Double? {
        guard nano != nil else { return nil }
        nano!.update(streamFPS: Int((1 / pacer.interval).rounded()), refreshHz: displayRefresh.map { 1 / $0 } ?? 0, now: arrival)
        let waiting = entries.firstIndex { $0.due > arrival }
        guard let target = nano!.target(timestamp: timestamp, now: arrival, replacesWaiting: waiting != nil) else { return arrival }
        if let waiting {
            counters.dropped += entries.count - waiting
            entries.removeSubrange(waiting...)
        }
        return target
    }

    /// Phase lock: the next frame is safely due before `latest`, and no frame waits or the queue is catching up (the
    /// frames waiting are a refresh behind, as they have been for ``behindLimit``), so the refresh's drawing should wait
    /// for it. Balanced, Fast V-Sync and Lowest latency (late latch): no frame waits. Always false in the other modes.
    public func waitsForFrame(before latest: Double) -> Bool {
        // The late latch: a refresh with no frame waiting takes the next one due before `latest`
        if release?.policy == .newest || latchesNewest { return entries.isEmpty && !buffered(at: latest) }
        guard let next = phase?.nextDue(interval: pacer.interval), next <= latest else { return false }
        return entries.isEmpty || catchingUp && entries.allSatisfy { $0.due <= latest - pacer.interval }
    }

    /// Phase lock: the frames have been shown a refresh behind for ``behindLimit``.
    private var catchingUp: Bool {
        guard let behindSince, let lastPresentation else { return false }
        return lastPresentation - behindSince >= Self.behindLimit
    }

    /// Balanced: the late latch rests at `time` (``bufferedUntil``).
    private func buffered(at time: Double) -> Bool {
        bufferedUntil.map { time < $0 } ?? false
    }

    /// Balanced: a refresh at `presentation` showed a frame and dropped the one before it. Right after a callback the
    /// display link skipped that is the skipped refresh's frame; otherwise a frame came too late for its own refresh,
    /// which the late latch shows as a repeated refresh and then a dropped frame. The ``skipsToBuffer``th within
    /// ``skipWindow`` rests the late latch for ``bufferedFor``: the iPad's decoder took 11 ms instead of 3.9 for one frame in
    /// eight in one stream (DELOS-apple #9), 15 repeats and 15 drops a second, which the jitter buffer before #173 absorbs.
    private mutating func noteSkip(at presentation: Double, refresh: Double, after previous: Double?) {
        // A stream faster than the display drops frames by design; frames behind a skipped callback are not late
        guard pacer.interval >= Self.fasterStream * refresh,
              let previous, presentation - previous < 1.5 * refresh
        else { return }
        recentSkips.removeAll { presentation - $0 > Self.skipWindow }
        recentSkips.append(presentation)
        guard recentSkips.count >= Self.skipsToBuffer else { return }
        recentSkips.removeAll()
        bufferedUntil = presentation + Self.bufferedFor
    }

    /// Balanced: while the late latch rests, the ``lateToStayBuffered``th frame within ``skipWindow`` that came half a
    /// stream frame or more after its time (a gap of 1.5 frames before it) keeps it resting ``bufferedFor`` longer: the
    /// late frames that made it rest still come, and latching again would only drop frames until it rests again.
    private mutating func noteArrival(_ arrival: Double) {
        defer { lastArrival = arrival }
        guard let lastArrival, arrival - lastArrival > 1.5 * pacer.interval else { return }
        lateArrivals.removeAll { arrival - $0 > Self.skipWindow }
        lateArrivals.append(arrival)
        guard let until = bufferedUntil, arrival < until, lateArrivals.count >= Self.lateToStayBuffered else { return }
        bufferedUntil = max(until, arrival + Self.bufferedFor)
    }

    /// The frame to show at the refresh whose picture appears at `presentation` (seconds), `refresh` seconds long; nil
    /// when no frame is due, which leaves the previous picture on screen. `latest`: phase lock's last moment a frame can
    /// still be drawn for this refresh (without it, the presentation time), also Fast V-Sync's and Lowest latency's; the
    /// paced modes do not use it.
    public mutating func take(at presentation: Double, refresh: Double, latest: Double? = nil) -> (frame: Frame, due: Double)? {
        counters.refreshes += 1
        counters.waitingSum += entries.count
        counters.peakWaiting = max(counters.peakWaiting, entries.count)
        let missed = lastPresentation.map { presentation - $0 > 1.5 * refresh } ?? false
        let catchingUp = catchingUp
        if phase != nil { lastPresentation = presentation }
        let previous = lastRefresh
        lastRefresh = presentation
        // Balanced: the rest ends, and the cadence rule starts afresh
        if let until = bufferedUntil, presentation >= until {
            bufferedUntil = nil
            release?.reset()
        }
        if nano != nil { displayRefresh = refresh }
        // Phase lock: its latest drawing time. Fast V-Sync and Lowest latency: the latest drawing time too, the late latch
        // (Android releases the frame and the compositor shows it at the next refresh). The paced modes: the refresh
        // nearest to the time.
        let horizon = phase != nil || latchesNewest ? latest ?? presentation : presentation + Self.earlyTolerance * refresh
        var dueCount = 0
        while dueCount < entries.count, entries[dueCount].due <= horizon { dueCount += 1 }
        guard dueCount > 0 else {
            if shownOnce { counters.repeatedRefreshes += 1 }
            return nil
        }
        let skipped: Int
        if phase != nil {
            skipped = phaseLockedSkip(dueCount: dueCount, horizon: horizon, refresh: refresh, missed: missed, catchingUp: catchingUp)
        } else if latchesNewest {
            // Fast V-Sync and Lowest latency: the newest due frame
            skipped = dueCount - 1
        } else if release != nil && bufferedUntil == nil {
            guard let drop = release!.select(
                due: dueCount, at: presentation, minInterval: RefreshRelease.cadenceShare * pacer.interval)
            else {
                // Balanced's cadence rule holds the frames for a later refresh: the previous picture stays
                if shownOnce { counters.repeatedRefreshes += 1 }
                return nil
            }
            skipped = drop
            if drop > 0, release!.policy == .newest { noteSkip(at: presentation, refresh: refresh, after: previous) }
        } else {
            // Oldest due frame; skip ahead while more than the backlog would stay due behind it
            skipped = max(0, dueCount - 1 - (unbuffered && pacer.interval < Self.fasterStream * refresh ? 0 : backlog))
        }
        let entry = entries[skipped]
        entries.removeSubrange(0...skipped)
        counters.dropped += skipped
        counters.presented += 1
        counters.accumulatedLateness += max(0, presentation - entry.due)
        shownOnce = true
        if phase != nil {
            // A drop caught the queue up; still behind after it, a new second starts
            if skipped > 0 { behindSince = nil }
            behindSince = entry.due <= horizon - refresh ? behindSince ?? presentation : nil
        }
        return (entry.frame, entry.due)
    }

    /// Phase lock: the due frames to drop before the one shown.
    private func phaseLockedSkip(dueCount: Int, horizon: Double, refresh: Double, missed: Bool, catchingUp: Bool) -> Int {
        if missed {
            // The display link skipped refreshes: the frames whose refresh went by are not shown late
            var passed = 0
            while passed < dueCount - 1, entries[passed].due <= horizon - refresh { passed += 1 }
            return passed
        }
        // A second behind: the newest due frame is shown in its own refresh
        return catchingUp ? dueCount - 1 : max(0, dueCount - 1 - backlog)
    }

    /// A refresh at which nothing is drawn (the GPU is still busy, or phase lock waited for a frame that did not come in
    /// time): the frames wait and the previous picture stays.
    public mutating func idle(at presentation: Double) {
        counters.refreshes += 1
        counters.waitingSum += entries.count
        counters.peakWaiting = max(counters.peakWaiting, entries.count)
        if phase != nil { lastPresentation = presentation }
        lastRefresh = presentation
        if shownOnce { counters.repeatedRefreshes += 1 }
    }

    /// Drops the waiting frames and the pacing schedule (a new stream or after a decoder error); the counters stay.
    public mutating func flush() {
        entries.removeAll(keepingCapacity: true)
        pacer.reset()
        phase?.reset()
        release?.reset()
        nano?.reset()
        lastPresentation = nil
        behindSince = nil
        shownOnce = false
        bufferedUntil = nil
        recentSkips.removeAll()
        lastRefresh = nil
        lastArrival = nil
        lateArrivals.removeAll()
    }

    /// Forgets the peak, so the next reading shows the peak of its own window.
    public mutating func resetPeak() {
        counters.peakWaiting = 0
    }
}
