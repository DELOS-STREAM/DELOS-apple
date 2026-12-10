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

    /// Tide.java:1144 (`Math.round` of a float).
    static func refreshes(_ interval: Int64, _ period: Int64) -> Int {
        max(1, Int((Float(interval) / Float(period)).rounded(.toNearestOrAwayFromZero)))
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
    /// The refresh the newest picture took.
    private var pictureRefresh: Double?

    /// Forgets the pair (Tide.java:555): the next picture starts over.
    mutating func reset() {
        frames = 0
        interval = 0
        lastInterval = 0
        steps = 1
        refreshes = 1
        nextStep = 1
        pictureRefresh = nil
    }

    /// A new picture of the game (source time `timestamp`, seconds) taken by the refresh at `presentation`, a display
    /// refresh of `period` seconds; `error` is its summed difference to the picture before (``FramePictureCadence``).
    /// Returns whether the pair started over (the field before it says nothing about it) and whether it is a cut.
    mutating func newPicture(
        timestamp: Double, period: Double, multiplier: Int, error: Int?, presentation: Double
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
        pictureRefresh = presentation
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
        return (startedOver, cut)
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
    /// picture itself (Tide.java:417-425).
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

/// The game may run at 30 fps inside a 60 fps video stream. Compare a fixed 64×36 grid, with sixteen Y'CbCr samples per
/// cell (Android Tide.java DIFF and `TideDecisions`, :49, :1101-1108): a picture repeats the last one when at most 1 in
/// 200 cells changed (re-encoding noise), or, right after a picture that moved (at least 60 cells), when fewer than 35 % of
/// that picture's changed cells did: on fast motion the console's encoder sends the repeat as a refinement of the same
/// picture (about 15-20 % of the cells, measured on the Odin). Without this rule fast motion feeds Tide a pair with almost
/// no motion and then a jump, so only slow motion looked smooth. Storage is allocated once, never per frame.
struct FramePictureCadence {
    private static let columns = TideDecisions.CELLS_X, rows = TideDecisions.CELLS_Y, samplesPerCell = 16 * 3
    private var samples = [UInt16](repeating: 0, count: Self.columns * Self.rows * Self.samplesPerCell)
    private var dimensions = SIMD2<Int>.zero
    private var format: OSType = 0
    private var valid = false
    private var lastPictureCells = 0
    private var lastWasRepeat = false
    /// The latest test's summed mean difference, Android DIFF's G channel (per cell the mean of the samples' largest
    /// channel difference, ×4, as a byte), summed over the cells: how far the picture moved (Tide.java:366-370).
    private(set) var error = 0

    mutating func reset() { valid = false; lastPictureCells = 0; lastWasRepeat = false; error = 0 }

    mutating func isNew(_ buffer: CVPixelBuffer) -> Bool {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let wide = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        guard CVPixelBufferGetPlaneCount(buffer) == 2, width > 0, height > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { reset(); return true }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { reset(); return true }
        let first = !valid || dimensions != SIMD2(width, height) || self.format != format
        dimensions = SIMD2(width, height)
        self.format = format
        valid = true
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        func code(_ row: UnsafeMutableRawPointer, _ index: Int) -> UInt16 {
            wide ? row.assumingMemoryBound(to: UInt16.self)[index] >> 8
                : UInt16(row.assumingMemoryBound(to: UInt8.self)[index])
        }
        var changed = 0, error = 0
        for cy in 0..<Self.rows {
            for cx in 0..<Self.columns {
                var largest = 0, sum = 0
                for sy in 0..<4 {
                    let y = min(height - 1, (cy * 4 + sy) * height / (Self.rows * 4))
                    let yRow = luma + y * yStride
                    let uvRow = chroma + min(chromaHeight - 1, y / 2) * uvStride
                    for sx in 0..<4 {
                        let x = min(width - 1, (cx * 4 + sx) * width / (Self.columns * 4))
                        let uv = min(chromaWidth - 1, x / 2) * 2
                        let offset = ((cy * Self.columns + cx) * 16 + sy * 4 + sx) * 3
                        let yCode = code(yRow, x), cb = code(uvRow, uv), cr = code(uvRow, uv + 1)
                        let m = max(abs(Int(samples[offset]) - Int(yCode)),
                                    abs(Int(samples[offset + 1]) - Int(cb)), abs(Int(samples[offset + 2]) - Int(cr)))
                        largest = max(largest, m)
                        sum += m
                        samples[offset] = yCode
                        samples[offset + 1] = cb
                        samples[offset + 2] = cr
                    }
                }
                // A cell changed when a sample moved by more than 3 of 255 (DIFF's R ×8 above 24)
                if largest > 3 { changed += 1 }
                error += min(255, (sum + 2) / 4)
            }
        }
        self.error = error
        if first { lastPictureCells = changed; lastWasRepeat = false; return true }
        let refinement = TideDecisions.refinement(
            changed: changed, lastWasRepeat: lastWasRepeat, lastPictureCells: lastPictureCells)
        let repeated = TideDecisions.repeated(changed: changed, refinement: refinement)
        if !repeated { lastPictureCells = changed }
        lastWasRepeat = repeated
        return !repeated
    }
}
