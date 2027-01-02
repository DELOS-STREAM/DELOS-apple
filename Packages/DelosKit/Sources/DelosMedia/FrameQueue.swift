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
/// Balanced, Smoothest video and Balanced with FPS limit: a frame is initially due at once. Balanced assigns refreshes
/// at the stream cadence with one frame of slack (Android `RefreshRelease.java`, #324) and latches late: a refresh with no frame
/// waiting at its callback waits for the next frame until its latest drawing time (``waitsForFrame(before:)``). The
/// other two show the due frames in turn, one per refresh, and cut a backlog that lasted half a second by one frame.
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
/// Balanced does, so a frame decoded after the callback still makes that refresh. At the display's own rate one late frame
/// would leave a frame waiting at every callback from then on, drawn although the next one would have made the same refresh:
/// after ``followedLimit`` such refreshes in a row the queue catches up, one refresh waits for the next frame and drops the
/// one behind.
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
        var target: Int64?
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
    /// Lowest latency: the latest drawing time of the refresh that just drew a frame which had waited for its callback, until
    /// the next frame comes, and how many such refreshes in a row saw that frame come in time for them.
    private var waitedUntil: Double?
    private var followed = 0
    private let catchesUpNewest: Bool
    public private(set) var counters = FrameQueueCounters()
    private var pacer: FramePacer
    /// The rate a console's frames arrive at; nil on a PC's stream, whose host was asked for a rate and keeps it.
    private var rate: ArrivalRate?
    /// Phase lock's arrival estimate; nil in the other modes.
    private var phase: ArrivalPhase?
    /// Phase lock: the presentation time of the last refresh the display link called back for.
    private var lastPresentation: Double?
    /// Phase lock: since when the frames shown were due a refresh or more before the refresh that showed them.
    private var behindSince: Double?
    private var entries: [Entry] = []
    private var shownOnce = false

    /// How far before its due time a frame may be shown, in refreshes.
    static var earlyTolerance: Double { 0.5 }
    /// A stream whose frame interval is below this share of the refresh is faster than the display.
    static var fasterStream: Double { 0.9 }
    /// Phase lock: seconds the frames may be shown a refresh behind before the queue catches up by dropping one.
    static var behindLimit: Double { 1 }
    /// Lowest latency: refreshes in a row whose next frame came in time before one waits for it, and how long before the
    /// refresh's latest drawing time "in time" is, seconds. Fewer refreshes or a shorter margin gain more on paper and skip
    /// more frames than the replays of the iPad's jitter allow (`DeviceJitterReplayTests`).
    static var followedLimit: Int { 60 }
    static var followedMargin: Double { 0.0015 }
    /// How far the stream's frame interval may be from the refresh to be the display's own rate.
    static var matchedRates: Double { 0.1 }
    /// Seconds before its latest drawing time at which a refresh that waits while a frame is there draws that frame after all.
    static var heldMargin: Double { 0.001 }

    /// - Parameter legacy: the presentation before DELOS-android #173 for Balanced, Smoothest video and Balanced with FPS
    ///   limit (Balanced's one-frame and Smoothest's two-frame jitter buffer), which only the debug A/B measurement asks
    ///   for (``StreamAb``, `-ab_pacing legacy`).
    /// - Parameter followsArrivalRate: a console's stream (``ArrivalRate``).
    public init(pacing: FramePacing, fps: Int, capacity: Int = 4, legacy: Bool = false, followsArrivalRate: Bool = false) {
        rate = followsArrivalRate ? ArrivalRate(setting: fps) : nil
        self.capacity = max(capacity, 1)
        unbuffered = pacing == .warp || pacing == .warp2
        backlog = pacing == .smoothness ? 2 : 1
        pacer = FramePacer(pacing: pacing, fps: fps)
        phase = pacing == .phaseLock ? ArrivalPhase() : nil
        release = legacy ? nil : RefreshRelease.policy(for: pacing).map(RefreshRelease.init(policy:))
        nano = pacing == .fastVSync ? NanoPacer() : nil
        latchesNewest = pacing == .fastVSync || pacing == .lowestLatency
        catchesUpNewest = pacing == .lowestLatency
        entries.reserveCapacity(self.capacity + 1)
    }

    /// Paces the frames at [fps] from now on (``FramePacer/retime(fps:)``).
    public mutating func retime(fps: Int) {
        // What arrives counts more than what was asked for
        if rate == nil { pacer.retime(fps: fps) }
    }

    /// The queue of another pacing mode from now on: what it counted stays, the frames that wait are dropped.
    func repaced(_ pacing: FramePacing, legacy: Bool, followsArrivalRate: Bool) -> Self {
        var next = Self(pacing: pacing, fps: pacedFPS, capacity: capacity, legacy: legacy, followsArrivalRate: followsArrivalRate)
        next.counters = counters
        next.counters.dropped += entries.count
        return next
    }

    /// Changes the newest frame that waits, which keeps its time. False when none waits.
    mutating func changeNewest(_ change: (inout Frame) -> Void) -> Bool {
        guard !entries.isEmpty else { return false }
        change(&entries[entries.count - 1].frame)
        return true
    }

    /// The rate the frames are paced at.
    public var pacedFPS: Int { Int((1 / pacer.interval).rounded()) }

    public var waiting: Int { entries.count }

    /// Phase lock: how long frames are held for the network's jitter (the 99th percentile arrival minus the median),
    /// seconds; nil in the other modes and before the first frame.
    public var phaseMargin: Double? { phase?.margin }

    /// Adds a frame decoded at `arrival` (seconds); `source` is the host's time of the frame on the host's clock (seconds),
    /// nil when unknown; `enqueued` when the frame was handed to the decoder (Fast V-Sync's time stamp, as Android's
    /// presentation time stamp is the decode unit's enqueue time), nil for `arrival`. Returns when it is due.
    @discardableResult
    public mutating func push(_ frame: Frame, arrival: Double, source: Double? = nil, enqueued: Double? = nil) -> Double {
        if rate?.arrived(enqueued ?? arrival) == true, let fps = rate?.fps { pacer.retime(fps: fps) }
        let due = phase?.due(arrival: arrival, source: source, interval: pacer.interval)
            ?? fastVSyncDue(arrival: arrival, timestamp: enqueued ?? arrival)
            ?? (release != nil ? arrival : pacer.presentationTime(arrival: arrival) ?? arrival)
        counters.pushed += 1
        if let latest = waitedUntil {
            followed = arrival <= latest - Self.followedMargin ? followed + 1 : 0
            waitedUntil = nil
        }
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
        nano!.update(streamFPS: pacedFPS, refreshHz: displayRefresh.map { 1 / $0 } ?? 0, now: arrival)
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
    /// for it. Balanced, Fast V-Sync and Lowest latency (late latch): no frame waits, or Lowest latency catches up
    /// (`catchUp`; false with frame generation, whose steps the refresh must not hold up). A refresh that waits although a
    /// frame is there draws that one ``heldMargin`` before `latest`. Always false in the other modes. Asked once per callback.
    public mutating func waitsForFrame(before latest: Double, catchUp: Bool = true) -> Bool {
        // The late latch: a refresh with no frame waiting takes the next one due before `latest`
        if release?.policy == .newest || latchesNewest {
            guard catchesUpNewest, catchUp else { return entries.isEmpty }
            // Only at the display's own rate: a slower stream catches up at a refresh without a frame, and with a faster one
            // every refresh has a frame waiting
            let matched = displayRefresh.map { abs(pacer.interval / $0 - 1) < Self.matchedRates } ?? false
            if entries.isEmpty || !matched || followed >= Self.followedLimit {
                let waits = entries.isEmpty || matched
                waitedUntil = nil
                followed = 0
                return waits
            }
            waitedUntil = latest
            return false
        }
        guard let next = phase?.nextDue(interval: pacer.interval), next <= latest else { return false }
        return entries.isEmpty || catchingUp && entries.allSatisfy { $0.due <= latest - pacer.interval }
    }

    /// Phase lock: the frames have been shown a refresh behind for ``behindLimit``.
    private var catchingUp: Bool {
        guard let behindSince, let lastPresentation else { return false }
        return lastPresentation - behindSince >= Self.behindLimit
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
        if latchesNewest { displayRefresh = refresh }
        // Phase lock: its latest drawing time. Fast V-Sync and Lowest latency: the latest drawing time too, the late latch
        // (Android releases the frame and the compositor shows it at the next refresh). The paced modes: the refresh
        // nearest to the time.
        let balanced = release?.policy == .newest
        let horizon = phase != nil || latchesNewest || balanced ? latest ?? presentation : presentation + Self.earlyTolerance * refresh
        var dueCount = 0
        if balanced, refresh > 0 {
            dueCount = scheduleBalanced(at: presentation, deadline: horizon, refresh: refresh)
        } else {
            while dueCount < entries.count, entries[dueCount].due <= horizon { dueCount += 1 }
        }
        guard dueCount > 0 else {
            if shownOnce { counters.repeatedRefreshes += 1 }
            return nil
        }
        let skipped: Int
        if phase != nil {
            skipped = phaseLockedSkip(dueCount: dueCount, horizon: horizon, refresh: refresh, missed: missed, catchingUp: catchingUp)
        } else if latchesNewest || balanced {
            // Balanced also catches up to the latest scheduled picture if the GPU skipped a refresh.
            skipped = dueCount - 1
        } else if release != nil {
            skipped = release!.inOrderSkip(due: dueCount, at: presentation)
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

    private mutating func scheduleBalanced(at presentation: Double, deadline: Double, refresh: Double) -> Int {
        func ns(_ seconds: Double) -> Int64 { Int64((seconds * 1_000_000_000).rounded()) }
        let grid = ns(presentation)
        let latch = ns(min(deadline, presentation))
        let period = max(1, ns(refresh))
        let frameInterval = Int64(pacer.interval * 1_000_000_000)
        var index = 0
        while index < entries.count, entries[index].due <= deadline {
            if entries[index].target == nil {
                // The display link supplies the current drawing deadline; an unassigned frame can't
                // make a refresh we've already serviced, even if it arrived before that refresh's latch.
                let arrival = max(ns(entries[index].due), latch - period + 1)
                let decision = release!.target(now: arrival, grid: grid, deadline: latch, period: period,
                                               frameInterval: frameInterval, arrived: ns(entries[index].due))
                if decision.replaces, index > 0 {
                    // A display faster than the stream has a refresh free before the one both want: the frame that waited
                    // is shown there. It is dropped only where that refresh went by or shows another frame.
                    let earlier = decision.time - period
                    if earlier >= grid - period / 2, index < 2 || entries[index - 2].target ?? .min < earlier - period / 2 {
                        entries[index - 1].target = earlier
                    } else {
                        entries.remove(at: index - 1)
                        counters.dropped += 1
                        index -= 1
                    }
                }
                entries[index].target = decision.time
            }
            index += 1
        }
        var due = 0
        while due < index, let target = entries[due].target, target <= grid + period / 2 { due += 1 }
        return due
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
        waitedUntil = nil
        followed = 0
        shownOnce = false
    }

    /// Forgets the peak, so the next reading shows the peak of its own window.
    public mutating func resetPeak() {
        counters.peakWaiting = 0
    }
}
