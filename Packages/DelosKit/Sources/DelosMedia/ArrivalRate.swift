import DelosCore

/// The frame rate a console really sends, for the pacing (ArrivalRate.java): a 30 fps game may arrive as 30 frames under a setting of 60. It is one of the
/// two rates a console has, ``low`` or ``high``, starts as the setting and changes rarely: down only after ``lowWindows`` windows of a steady low rate, so a
/// loading screen or a dip does not count, and up within about a second, because pacing 60 frames as 30 would drop every second one, while pacing 30 as 60
/// only loses the slack against jitter.
struct ArrivalRate: Sendable {
    static let low = 30, high = 60
    /// A window ends with the first frame this long after the one it started with, so its rate has no counting error. Seconds, as all times here.
    static let window = 0.5
    /// No frame for so long: nothing was sent, which says nothing about the rate.
    static let gap = 1.0
    /// Windows of the low rate, not all in a row, before the rate goes down (10 s).
    static let lowWindows = 20
    /// Windows in a row above the low rate before the rate goes up.
    static let highWindows = 2
    /// A window of the low rate, whose ends jitter; less is a stall or a loading screen, which counts for nothing.
    private static let lowRates = 27.0...33.0
    /// Above it a window shows that more than the low rate comes.
    private static let aboveLow = 36.0
    /// Above it the high rate is there: what was counted for the low one is void.
    private static let nearHigh = 45.0

    /// The rate to pace by now.
    private(set) var fps: Int
    private var start = 0.0, last = 0.0
    private var frames = -1
    private var windows = 0

    init(setting: Int) { fps = setting >= Self.high ? Self.high : Self.low }

    /// A frame was complete at `time`, on any clock that does not jump. True when the rate changed.
    mutating func arrived(_ time: Double) -> Bool {
        if frames < 0 || time < last || time - last > Self.gap {
            windows = 0
            startWindow(time)
            return false
        }
        last = time
        frames += 1
        guard time - start >= Self.window else { return false }
        defer { startWindow(time) }
        return ended(rate: Double(frames) / (time - start))
    }

    private mutating func startWindow(_ time: Double) { (start, last, frames) = (time, time, 0) }

    private mutating func ended(rate: Double) -> Bool {
        if fps == Self.low {
            windows = rate > Self.aboveLow ? windows + 1 : 0
            return windows >= Self.highWindows && change(to: Self.high, rate)
        }
        if rate > Self.nearHigh {
            windows = 0
        } else if rate > Self.lowRates.upperBound {
            // Jitter across a window's end, or a game between the two rates: a few of these take back what was counted
            windows = max(0, windows - 2)
        } else if Self.lowRates.contains(rate) {
            windows += 1
            return windows >= Self.lowWindows && change(to: Self.low, rate)
        }
        return false
    }

    private mutating func change(to rate: Int, _ measured: Double) -> Bool {
        DiagLog.i("Stream", "Pacing: frames arrive at \((measured * 10).rounded() / 10) fps, paced as \(rate) instead of \(fps)")
        (fps, windows) = (rate, 0)
        return true
    }
}
