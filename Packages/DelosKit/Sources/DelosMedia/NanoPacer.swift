import Foundation

/// Fast V-Sync's pacer (Android `NanoPacer.java`, adapted there from SicarioGaming/Starwire at 87624983, GPL-3.0,
/// originally Artemide by derflacco): detects a stream that runs 1:1 with the display (the lower of the stream's frame rate
/// and the display's refresh rate) and then gives each frame a target time on an even grid, mapped from the frame's time
/// stamp to the device clock with a slowly corrected slip. A frame never targets less than a frame after the one before
/// it (phase stabilization), and one that is a whole frame late is shown at once instead of a frame later. Without a
/// stable 1:1 cadence frames are shown as they come.
///
/// Android waits in the codec's output thread until the target and releases the newest frame then; here ``FrameQueue``
/// holds the frame until the first refresh whose latest drawing time is after its target and shows the newest due frame
/// (``MetalPipeline`` latches late, as the compositor does on Android). A frame that
/// arrives while an older one still waits for its target replaces it and is targeted from the same grid step (Android's
/// drain while it waits).
///
/// Times are seconds on one clock; the caller serializes the calls.
struct NanoPacer: Sendable {
    static let paceStabilityThreshold = 6
    static let tolerance = 0.15
    static let emaAlpha = 0.2
    static let slipCorrectionAlpha = 0.05
    /// A time stamp jump beyond this (or backwards) rebases the mapping (Android `PTS_JUMP_US`).
    static let timestampJump = 0.5
    /// Common display rates (and their NTSC-like 1000/1001 variants) that fractional refresh values snap to.
    static let commonRates: [Double] = [24, 30, 48, 50, 60, 72, 90, 100, 120, 144, 165, 240]

    /// A stable 1:1 cadence was found: frames are paced.
    private(set) var oneToOne = false
    private var interval = 0.0
    private var nextDeadline: Double?
    /// The grid step before the frame that still waits for its target (a newer frame replacing it starts from there).
    private var deadlineBeforeWaiting: Double?

    private var lastFrameTime: Double?
    private var emaInterval = 0.0
    private var stableCounter = 0
    private var unstableCounter = 0
    private var lastEvaluation: Double?

    // Time stamp -> device clock
    private var timestampBase: Double?
    private var monotonicBase = 0.0
    private var lastTimestamp: Double?
    /// Smoothed clock slip, seconds.
    private var slip = 0.0

    mutating func reset() {
        self = NanoPacer()
    }

    private mutating func rebase() {
        timestampBase = nil
        monotonicBase = 0
        lastTimestamp = nil
        slip = 0
    }

    /// Evaluates the cadence; called for every decoded frame at `now` with the stream's frame rate and the display's
    /// refresh rate (Android `updatePacingMode`).
    mutating func update(streamFPS: Int, refreshHz: Double, now: Double) {
        guard refreshHz > 1, refreshHz < 1000 else {
            reset()
            return
        }
        let rr = Self.snapRefreshRate(refreshHz)
        let streamHz = streamFPS <= 0 || streamFPS > 1000 ? rr : Double(streamFPS)
        // A stream target very close to the display rate is preferred, to avoid deterministic drift and drops
        let targetHz = abs(rr - streamHz) <= 0.25 ? streamHz : min(streamHz, rr)
        guard targetHz > 1 else {
            reset()
            return
        }
        let targetInterval = 1 / targetHz
        // 60 Hz behaviour unchanged; tighter gating at 90 Hz and above against false 1:1 entries
        let highHz = targetHz >= 90
        let stabilityThreshold = highHz ? 8 : Self.paceStabilityThreshold
        let disableThreshold = highHz ? stabilityThreshold + 4 : Self.paceStabilityThreshold + 2
        let tolerance = highHz ? 0.10 : Self.tolerance

        // The rate changed while pacing: resync at once
        if oneToOne, interval != targetInterval {
            interval = targetInterval
            nextDeadline = now + targetInterval
        }
        // Evaluated about every half frame
        if let lastEvaluation, now - lastEvaluation < targetInterval / 2 { return }
        lastEvaluation = now

        guard let last = lastFrameTime else {
            lastFrameTime = now
            emaInterval = targetInterval
            return
        }
        let sample = now - last
        lastFrameTime = now
        // Dropped or paused frames are skipped
        if sample > 2 * targetInterval { return }
        emaInterval += Self.emaAlpha * (sample - emaInterval)

        if abs(emaInterval - targetInterval) <= targetInterval * tolerance {
            stableCounter = min(stableCounter + 1, stabilityThreshold)
            unstableCounter = 0
        } else {
            unstableCounter = min(unstableCounter + 1, disableThreshold)
            stableCounter = 0
        }
        if !oneToOne, stableCounter >= stabilityThreshold {
            oneToOne = true
            stableCounter = 0
            interval = targetInterval
            nextDeadline = now + targetInterval
            rebase()
        } else if oneToOne, unstableCounter >= disableThreshold {
            oneToOne = false
            unstableCounter = 0
            interval = 0
            nextDeadline = nil
            deadlineBeforeWaiting = nil
            rebase()
        }
    }

    /// The target of the frame with time stamp `timestamp` that arrived at `now`, nil when the cadence is not 1:1 (shown
    /// at once). `replacesWaiting`: an older frame still waits for its target and this one takes its place.
    mutating func target(timestamp: Double, now: Double, replacesWaiting: Bool) -> Double? {
        guard oneToOne, interval > 0 else { return nil }
        if replacesWaiting { nextDeadline = deadlineBeforeWaiting } else { deadlineBeforeWaiting = nextDeadline }
        let target = computeTarget(timestamp: timestamp, period: interval, now: now)
        // Phase for the next frame
        nextDeadline = target + interval
        return target
    }

    private mutating func computeTarget(timestamp: Double, period: Double, now: Double) -> Double {
        guard let base = timestampBase, let last = lastTimestamp, timestamp >= last, timestamp - last <= Self.timestampJump else {
            // Rebase on a discontinuity
            timestampBase = timestamp
            monotonicBase = now
            lastTimestamp = timestamp
            slip = 0
            let deadline = nextDeadline ?? now + period
            nextDeadline = deadline
            return deadline
        }
        lastTimestamp = timestamp
        let ideal = monotonicBase + (timestamp - base)
        // Slip correction (low-pass), clamped to a frame
        slip += Self.slipCorrectionAlpha * ((ideal - now) - slip)
        slip = min(max(slip, -period), period)
        var target = ideal - slip
        // Phase stabilization
        if let nextDeadline, nextDeadline > target { target = nextDeadline }
        // Late: shown at once instead of a frame later
        if target - now <= -period { target = now }
        return target
    }

    /// Snaps common fractional rates (NTSC-like) and near-integers, conservatively so VRR-like values stay.
    static func snapRefreshRate(_ rate: Double) -> Double {
        for common in commonRates {
            if abs(rate - common) <= 0.2 || abs(rate - common * 1000 / 1001) <= 0.2 { return common }
        }
        return rate
    }
}
