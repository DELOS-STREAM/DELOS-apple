import Foundation
import CoreVideo

/// DELOS Tide makes frames between the two newest game pictures (interpolation, Android #171): each picture is shown one
/// step later for it. There is no mode setting (Android 5864b455b).
public struct FrameGenerationSettings: Equatable, Sendable {
    public var enabled: Bool
    public var multiplier: Int

    public init(enabled: Bool = false, multiplier: Int = 2) {
        self.enabled = enabled
        self.multiplier = min(max(multiplier, 2), 4)
    }

    public init(value: String) {
        let value = Int(value) ?? 0
        self.init(enabled: (2...4).contains(value), multiplier: value == 0 ? 2 : value)
    }

    public var storedValue: String { enabled ? String(min(max(multiplier, 2), 4)) : "0" }
}

/// The CPU decisions of DELOS Tide, ported 1:1 from Android `TideDecisions` (Tide.java:1083-1162): integer nanoseconds and
/// the same rounding, so a plan here is Android's plan for the same pictures.
enum TideDecisions {
    static let CELLS_X = 64, CELLS_Y = 36
    static let MOVING_PAIR_CELLS = 60
    static let MAX_CHANGED_CELLS = CELLS_X * CELLS_Y / 200, REFINE_PERCENT = 35
    static let MAX_GAP_INTERVALS: Int64 = 3

    /// Right after a picture that moved, a change below `REFINE_PERCENT` of that picture's changed cells is the encoder
    /// refining the same picture (Tide.java:1101).
    static func refinement(changed: Int, lastWasRepeat: Bool, lastPictureCells: Int) -> Bool {
        !lastWasRepeat && changed > MAX_CHANGED_CELLS && lastPictureCells >= MOVING_PAIR_CELLS
            && changed * 100 < lastPictureCells * REFINE_PERCENT
    }

    /// Tide.java:1106.
    static func repeated(changed: Int, refinement: Bool) -> Bool { changed <= MAX_CHANGED_CELLS || refinement }

    /// Tide.java:1120.
    static func validPair(frames: Int, interval: Int64, period: Int64, previousInterval: Int64) -> Bool {
        frames > 0 && interval > 0 && period > 0 && (previousInterval == 0 || interval <= previousInterval * MAX_GAP_INTERVALS)
    }

    /// The game interval that plans the steps: an interval more than a quarter off the smoothed one is left out; two such
    /// intervals in a row on the same side that agree with each other are the game's new rate (Tide.java:1132, ad2ca072a).
    static func smoothInterval(_ smoothed: Int64, _ interval: Int64, _ previousInterval: Int64) -> Int64 {
        if smoothed == 0 { return interval }
        let side = side(interval, smoothed)
        if side == 0 { return (smoothed * 3 + interval) / 4 }
        return previousInterval > 0 && Self.side(previousInterval, smoothed) == side && Self.side(interval, previousInterval) == 0
            ? interval : smoothed
    }

    /// -1, 0 or 1: `interval` more than a quarter shorter than `reference`, within a quarter of it, more than a quarter longer.
    private static func side(_ interval: Int64, _ reference: Int64) -> Int {
        interval * 4 > reference * 5 ? 1 : interval * 4 < reference * 3 ? -1 : 0
    }

    /// Refreshes a game frame spans, rounded down unless within a quarter of the next whole count (Android
    /// `TideDecisions.refreshes`): 60 fps on a 90 Hz panel (1.5) is 1, no generated frames; 60 fps on 144 Hz and 48 fps on
    /// 120 Hz are 2.
    static func refreshes(_ interval: Int64, _ period: Int64) -> Int {
        max(1, Int((Double(interval) / Double(period) + 0.25).rounded(.down)))
    }

    /// Frames per game frame: the multiplier, capped by the refreshes, lowered to the largest count that spreads evenly
    /// when there is one above 1 (Tide.java:1153, #172 S2).
    static func steps(_ refreshes: Int, _ multiplier: Int) -> Int {
        let most = min(refreshes, multiplier)
        var even = most
        while even > 1 {
            if refreshes % even == 0 { return even }
            even -= 1
        }
        return most
    }

    /// Tide.java:1159.
    static func offset(_ nextStep: Int, _ refreshes: Int, _ steps: Int) -> Int {
        Int((Float(nextStep * refreshes) / Float(steps)).rounded(.toNearestOrAwayFromZero))
    }
}

/// What a refresh between two game pictures shows: a frame interpolated at `tau`, or the newest picture itself (the last
/// step, Tide.java:419-423).
enum TideStep: Equatable {
    case interpolated(Float)
    case picture
}

/// The plan of DELOS Tide's steps, the CPU half of Android's `Tide` (Tide.java:339-411, 414-436): a new picture becomes the
/// newest of the pair and the steps until the next one are planned from the interval to the picture before and the display
/// refresh. With a pair and two steps or more it interpolates: the refresh the picture takes shows the first frame between
/// it and the picture before (the anchor, 8421190bf), the following steps show the next times, and the picture itself comes
/// as the last step. Apple always has its motion estimation (``TideMotion``), so it never extrapolates (Android extrapolates
/// only without GL_QCOM_motion_estimation, Tide.java:429-436). The steps are counted in refreshes since the refresh the
/// picture took, as Android's scheduled presentation counts them (DelosOutput.java:996-1002).
struct TidePlan {
    private(set) var frames = 0
    private var newestTimestamp: Int64 = 0
    /// The smoothed game interval that plans the steps and the newest pair's own interval, nanoseconds.
    private var interval: Int64 = 0, lastInterval: Int64 = 0
    private(set) var steps = 1, nextStep = 1, refreshes = 1
    /// New pictures of the game so far (Tide.java:328); not reset, as Android's.
    private(set) var pictures = 0
    /// Steps whose refresh had passed (DelosOutput `frameGenLate`).
    private(set) var late = 0
    private var pairError = 0, previousPairError = 0
    /// The refresh the plan counts from: the one the newest picture took, or the anchor's when it waits
    /// (``anchorDelay``).
    private var pictureRefresh: Double?
    /// Refreshes the newest picture's anchor waits after the refresh that took the picture (Apple, ``TideAnchorPacer``):
    /// that refresh only prepares the pair, and every step moves as far, so the frames stay evenly spaced.
    private(set) var anchorDelay = 0

    /// Forgets the pair (Tide.java:555): the next picture starts over.
    mutating func reset() {
        frames = 0
        interval = 0
        lastInterval = 0
        steps = 1
        refreshes = 1
        nextStep = 1
        pictureRefresh = nil
        anchorDelay = 0
    }

    /// A new picture of the game (source time `timestamp`, seconds) taken by the refresh at `presentation`, a display
    /// refresh of `period` seconds; `error` is its summed difference to the picture before (``FramePictureCadence``).
    /// `delay`: refreshes its anchor should wait (``TideAnchorPacer``), at most until the picture's own step falls on the
    /// refresh the next picture is due at, and not at all when every refresh shows a step (``maximumAnchorDelay``); without
    /// interpolation there is no anchor to wait.
    /// Returns whether the pair started over (the field before it says nothing about it) and whether it is a cut.
    mutating func newPicture(
        timestamp: Double, period: Double, multiplier: Int, error: Int?, presentation: Double, delay: Int = 0
    ) -> (startedOver: Bool, cut: Bool) {
        let timestampNs = Int64((timestamp * 1e9).rounded()), periodNs = Int64((period * 1e9).rounded())
        var cut = false
        if frames > 0, let error {
            previousPairError = pairError
            pairError = error
            // A cut or a sudden start: estimated without a pre-shift (Tide.java:368-370)
            cut = previousPairError > 0 && pairError > previousPairError * 3
        }
        let interval = frames > 0 ? timestampNs - newestTimestamp : 0
        newestTimestamp = timestampNs
        steps = 1
        refreshes = 1
        nextStep = 1
        var startedOver = false
        if TideDecisions.validPair(frames: frames, interval: interval, period: periodNs, previousInterval: self.interval) {
            self.interval = TideDecisions.smoothInterval(self.interval, interval, lastInterval)
            lastInterval = interval
            refreshes = TideDecisions.refreshes(self.interval, periodNs)
            steps = TideDecisions.steps(refreshes, multiplier)
            frames += 1
        } else {
            // The first picture, or one after a gap: no pair yet (Tide.java:388-392)
            frames = 1
            self.interval = 0
            lastInterval = 0
            startedOver = true
        }
        pictures += 1
        // The anchor that waits is the pair's step 0: it shows the anchor's time on the refresh the plan counts from
        anchorDelay = interpolates ? min(max(delay, 0), maximumAnchorDelay) : 0
        if anchorDelay > 0 { nextStep = 0 }
        pictureRefresh = presentation + Double(anchorDelay) * period
        return (startedOver, cut)
    }

    /// The most refreshes an anchor may wait: the picture's own step then falls on the refresh the next picture is due at
    /// (a 30 fps game at 2× on 120 Hz: 2). None when every refresh shows a step (60 fps at 2× or 30 fps at 4× on 120 Hz):
    /// the refresh that takes a picture would then have to draw the last step before it, so a new picture that came a
    /// refresh early cut that step and one that came after its refresh left a refresh with nothing new. On the iPad (M5) at
    /// 60 fps that waiting state also ran every GPU pass at about half speed and so never ended: shown 57-82 of 120 against
    /// 98-115 without it (diagnostic logs of 2026-12-13, AV1 and PyroWave); the Mac's harness reproduces the gaps on a fast
    /// GPU (the tests' `PyroWaveTideBenchmark`).
    var maximumAnchorDelay: Int {
        guard refreshes > steps else { return 0 }
        return max(0, refreshes - TideDecisions.offset(steps - 1, refreshes, steps))
    }

    /// With a waiting anchor: the refresh at `time` comes right before the one that shows the newest picture itself, its
    /// pair's last step. A new picture then waits a refresh, so the one before is still shown (``MetalPipeline``).
    func holdsNewPicture(at time: Double, refresh: Double) -> Bool {
        guard anchorDelay > 0, frames >= 2, nextStep == steps - 1, let index = refreshIndex(at: time, refresh: refresh)
        else { return false }
        return index == nextOffset - 1
    }

    /// Tide.java:295.
    var interpolates: Bool { frames >= 2 && steps >= 2 }

    /// Tide.java:399.
    var hasStep: Bool { frames >= 2 && nextStep < steps }

    /// The refresh after the newest picture the next step is shown on (Tide.java:408).
    var nextOffset: Int { TideDecisions.offset(nextStep, refreshes, steps) }

    /// The time of the anchor, the first frame between the pair (Tide.java:304).
    var anchorTau: Float { Float(TideDecisions.offset(1, refreshes, steps)) / Float(refreshes) }

    /// The refresh at `time` counted from the newest picture's.
    private func refreshIndex(at time: Double, refresh: Double) -> Int? {
        guard let pictureRefresh, refresh.isFinite, refresh > 0 else { return nil }
        return Int(((time - pictureRefresh) / refresh).rounded())
    }

    /// Whether the refresh at `time` shows a step, without taking it: a late-latching refresh asks before it waits for the
    /// next real picture (``MetalPipeline``).
    func stepDue(at time: Double, refresh: Double) -> Bool {
        guard hasStep, let index = refreshIndex(at: time, refresh: refresh) else { return false }
        var next = nextStep
        while next < steps, TideDecisions.offset(next, refreshes, steps) < index { next += 1 }
        return next < steps && TideDecisions.offset(next, refreshes, steps) == index
    }

    /// The step the refresh at `time` shows, taken; steps whose refresh has passed are skipped (DelosOutput.java:1000) and
    /// a later step waits for its refresh. Each step shows the content of the next step's time, the last one the newest
    /// picture itself (Tide.java:417-425); a waiting anchor (step 0) shows the anchor's time.
    mutating func step(at time: Double, refresh: Double) -> TideStep? {
        guard hasStep, let index = refreshIndex(at: time, refresh: refresh) else { return nil }
        while hasStep, nextOffset < index {
            nextStep += 1
            late += 1
        }
        guard hasStep, nextOffset == index else { return nil }
        nextStep += 1
        if nextStep >= steps { return .picture }
        return .interpolated(Float(TideDecisions.offset(nextStep, refreshes, steps)) / Float(refreshes))
    }
}

/// How long DELOS Tide's anchor waits (Apple). The anchor needs all of a new picture's GPU work (DELOS Pearl, Tide's luma,
/// the pair's motion, the frame itself), and the display link's drawable is due two refreshes after its callback. Apple's
/// GPU runs at its lowest clock once the stream's load looks light: on the iPad Pro (M5), 120 Hz, a 30 fps game with
/// Tide 2× and Pearl, Pearl's pass went from 3.5 to 13.5 ms after 13-20 s of every stream, the picture's work to about
/// 24 ms, and every anchor showed a refresh late while the picture's own step was on time: 1-3-1-3 refreshes instead of
/// 2-2 (diagnostic logs of 2026-12-12 and 2026-12-13). The system offers no way to keep the clock up. So the refresh that
/// takes a picture prepares the pair without showing anything when that work would not end in time, and the anchor and
/// every step follow as many refreshes later (``TidePlan/anchorDelay``): the frames stay evenly spaced, the picture a
/// little later, and only while the GPU is that slow.
///
/// The work's time is measured per picture from the moment its refresh took it to the end of the anchor's GPU work, less
/// the GPU's wait for the anchor's own refresh when it waited; the 90th percentile of the last 16 pictures plans the next
/// one. A shorter wait needs 2 ms more room than a longer one, so a time near the edge does not switch back and forth.
struct TideAnchorPacer {
    static let window = 16, fraction = 0.9
    /// Room kept between the end of the work and the presentation, and the more a shorter wait needs, seconds.
    static let margin = 0.001, lowering = 0.002
    /// The longest wait asked for (``TidePlan/maximumAnchorDelay`` may allow less).
    static let maximumDelay = 2

    private var needed = RunningPercentile(capacity: window, fraction: fraction)
    private(set) var delay = 0
    /// The picture prepared without its anchor: its number, when its refresh took it and when its GPU work ended.
    private var prepared: (picture: Int, taken: Double, end: Double?)?
    /// That picture's anchor, drawn on a later refresh, if its GPU work ended before the preparation's was reported.
    private var anchor: (picture: Int, start: Double, end: Double)?

    /// The work's time of the pictures so far (90th percentile, seconds); nil before the first one.
    var neededSeconds: Double? { needed.value }

    /// The refreshes the anchor of a picture taken now waits: the fewest after which the anchor's presentation, `lead`
    /// seconds away at no wait, leaves ``margin`` after the work's time.
    mutating func delay(lead: Double, refresh: Double) -> Int {
        guard let time = needed.value, refresh > 0, lead.isFinite else {
            delay = 0
            return 0
        }
        func fewest(room: Double) -> Int {
            var wait = 0
            while wait < Self.maximumDelay, lead + Double(wait) * refresh < time + room { wait += 1 }
            return wait
        }
        let wanted = fewest(room: Self.margin)
        delay = wanted >= delay ? wanted : max(wanted, min(delay, fewest(room: Self.margin + Self.lowering)))
        return delay
    }

    /// A picture's refresh drew its anchor itself: taken at `taken`, its GPU work ended at `end`.
    mutating func anchorDrawn(taken: Double, end: Double) {
        needed.add(end - taken)
    }

    /// A picture's refresh at `taken` prepared it without its anchor (``TidePlan/anchorDelay``).
    mutating func preparing(picture: Int, taken: Double) {
        prepared = (picture, taken, nil)
        anchor = nil
    }

    /// The preparation's GPU work ended at `end`.
    mutating func prepared(picture: Int, end: Double) {
        guard prepared?.picture == picture else { return }
        prepared?.end = end
        finish()
    }

    /// The waiting anchor's GPU work ran from `start` to `end`.
    mutating func anchorDrawn(picture: Int, start: Double, end: Double) {
        guard prepared?.picture == picture else { return }
        anchor = (picture, start, end)
        finish()
    }

    private mutating func finish() {
        guard let prepared, let preparedEnd = prepared.end, let anchor else { return }
        // The GPU waited for the anchor's refresh after the preparation: that wait is not part of the work
        needed.add(anchor.end - max(0, anchor.start - preparedEnd) - prepared.taken)
        self.prepared = nil
        self.anchor = nil
    }
}

/// The game may run at 30 fps inside a 60 fps video stream. Compare a fixed 64×36 grid, with sixteen Y'CbCr samples per
/// cell (Android Tide.java DIFF and `TideDecisions`, :49, :1101-1108): a picture repeats the last one when at most 1 in
/// 200 cells changed (re-encoding noise), or, right after a picture that moved (at least 60 cells), when fewer than 35 % of
/// that picture's changed cells did: on fast motion the console's encoder sends the repeat as a refinement of the same
/// picture (about 15-20 % of the cells, measured on the Odin). Without this rule fast motion feeds Tide a pair with almost
/// no motion and then a jump, so only slow motion looked smooth. Storage is allocated once, never per frame.
struct FramePictureCadence {
    /// What a decoded frame is to DELOS Tide (Tide.java `classify`): the game's next picture, a repeat with a changed detail
    /// (a pointer, typed text, the encoder's refinement), or the same picture again.
    enum Kind { case picture, update, same }

    /// The grid of samples of the decoded frames (Android Tide's `PictureChange`).
    private var change = PictureChange()
    private var lastPictureCells = 0
    private var lastWasRepeat = false
    /// The latest test's summed mean difference (``PictureChange/Difference/error``): how far the picture moved
    /// (Tide.java:366-370).
    private(set) var error = 0

    mutating func reset() { change.forget(); lastPictureCells = 0; lastWasRepeat = false; error = 0 }

    mutating func classify(_ buffer: CVPixelBuffer) -> Kind {
        guard change.sample(buffer) else {
            // The first frame (or one of a new size or format, or one that could not be read): no pair to compare
            change.keepNewest()
            lastPictureCells = 0
            lastWasRepeat = false
            error = 0
            return .picture
        }
        change.compareNewest()
        change.keepNewest()
        let changed = change.difference.changed
        error = change.difference.error
        let refinement = TideDecisions.refinement(
            changed: changed, lastWasRepeat: lastWasRepeat, lastPictureCells: lastPictureCells)
        let repeated = TideDecisions.repeated(changed: changed, refinement: refinement)
        if !repeated { lastPictureCells = changed }
        lastWasRepeat = repeated
        return repeated ? changed == 0 ? .same : .update : .picture
    }
}
