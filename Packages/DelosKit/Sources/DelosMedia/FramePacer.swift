import Foundation

/// Android's pacing choices with an honest display-layer mapping, except Lowest latency: on Apple, Phase lock takes its
/// place. Warp requests oversampling at the host, not generated frames. The order is Android's (`arrays.xml`
/// `video_frame_pacing_values`).
public enum FramePacing: String, CaseIterable, Codable, Sendable {
    /// Each frame is shown at the earliest refresh that its arrival makes 99 times out of 100 (`phase-lock`): the frames
    /// keep the host's cadence and wait only the few milliseconds of the network's jitter, not a whole frame (``FrameQueue``).
    /// The display layer (``DisplayLayerRenderer``), without a display link to lock to, shows each frame at once.
    case phaseLock = "phase-lock"
    /// Fast V-Sync (`fast-vsync`, Android's Nano Pacer): a stream that runs 1:1 with the display is paced on an even grid
    /// at the lower of the stream's frame rate and the display's refresh rate (``NanoPacer``), the newest frame wins; the
    /// display layer, without a display link, shows each frame at once.
    case fastVSync = "fast-vsync"
    /// Frames are spaced evenly with up to one frame of buffer (`balanced`).
    case balanced
    /// Balanced presentation with Android's host FPS cap just below the display refresh rate.
    case capFPS = "cap-fps"
    /// Frames are spaced evenly with up to two frames of buffer (`smoothness`): steadier, one frame more delay.
    case smoothness
    /// Lowest-latency presentation with twice/four times the configured host FPS.
    case warp
    case warp2

    /// The stored value of Lowest latency, which Phase lock replaced.
    static let lowestLatency = "latency"

    /// Reads a stored value; Lowest latency becomes Phase lock.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let stored = try container.decode(String.self)
        guard let pacing = FramePacing(stored: stored) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown frame pacing \(stored)")
        }
        self = pacing
    }

    /// The frames of buffer that absorb the network's jitter; 0 shows frames at once (Phase lock holds its frames by
    /// its own measure, not by whole frames).
    var bufferFrames: Double {
        switch self {
        case .phaseLock, .fastVSync, .warp, .warp2: 0
        case .balanced, .capFPS: 1
        case .smoothness: 2
        }
    }
}

/// Gives each frame the time it is shown at, so frames that arrive unevenly (the network bunches packets) still reach
/// the screen one refresh apart. A frame is shown at its arrival plus the buffer, but never sooner than nine tenths of a
/// frame after the previous one; the slack lets the pacer follow the host's clock, which runs a little faster or slower
/// than the device's. When frames pile up beyond the buffer (the stream stalled and caught up), the schedule starts
/// again from the newest frame instead of carrying the delay along.
///
/// The display layer shows a frame at the first refresh at or after its time, through a timebase on the host clock.
public struct FramePacer: Sendable {
    public let pacing: FramePacing
    /// Seconds per frame of the stream.
    public private(set) var interval: Double
    private var last: Double?

    public init(pacing: FramePacing, fps: Int) {
        self.pacing = pacing
        interval = 1 / Double(max(fps, 1))
    }

    /// Paces at [fps] from now on: the rate the host was told once the display's refresh rate is known (Cap FPS).
    public mutating func retime(fps: Int) {
        interval = 1 / Double(max(fps, 1))
    }

    /// When the frame that arrived at `arrival` (seconds, host clock) is shown; nil: at once.
    public mutating func presentationTime(arrival: Double) -> Double? {
        guard pacing.bufferFrames > 0 else { return nil }
        let buffer = pacing.bufferFrames * interval
        var time = max(arrival + buffer, (last ?? -.infinity) + 0.9 * interval)
        if time > arrival + buffer + 2 * interval { time = arrival + buffer }
        last = time
        return time
    }

    /// Forget the schedule (a new stream, or after the renderer was flushed).
    public mutating func reset() {
        last = nil
    }
}
