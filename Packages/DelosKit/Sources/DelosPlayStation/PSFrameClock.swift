import Foundation

/// An even source clock for a console's frames. A PC host stamps each frame with its capture time, and phase lock places
/// the frames on that even clock plus the 99th percentile of their arrival after it, which absorbs the network's jitter. A
/// console sends no capture time, and the local receive time of a frame's first packet carries all the jitter, so phase
/// lock could not smooth it. The console sends at the stream's frame rate with a 16-bit frame index, so a frame's source
/// time is its unwrapped index times the frame period plus an offset: the lower envelope of receive time minus that, which
/// follows a faster console clock at once and a slower one by up to ``leakUs`` a frame. A gap of more than ``resetFrames``
/// frames (in index or in time: a pause, a lost stream) starts the clock again at the frame that ends it.
public struct PSFrameClock: Sendable {
    /// How far the envelope may rise a frame, microseconds: a console up to 3 ms a second slower than the nominal rate at
    /// 60 fps, and a lasting rise of the network's delay, are followed.
    public static let leakUs = 50.0
    /// The longest gap, in frames, the clock bridges without starting again.
    public static let resetFrames = 120

    private let periodUs: Double
    private var lastIndex: Int?
    private var lastReceivedUs: Double = 0
    private var unwrapped: Double = 0
    private var offsetUs: Double = 0

    public init(fps: Int) {
        periodUs = 1_000_000 / Double(max(fps, 1))
    }

    /// The source time, microseconds on the receive clock, of frame `index` (16 bits, wrapping) whose first packet
    /// arrived at `receivedUs`; never later than `receivedUs`.
    public mutating func sourceTimeUs(index: Int, receivedUs: UInt64) -> UInt64 {
        let received = Double(receivedUs)
        let step = lastIndex.map { (index - $0) & 0xFFFF } ?? 0
        // The same index again (a repeated unit): the same time
        if lastIndex != nil, step == 0 { return UInt64(max(0, offsetUs + unwrapped * periodUs)) }
        let elapsedFrames = (received - lastReceivedUs) / periodUs
        if lastIndex == nil || step > Self.resetFrames || elapsedFrames > Double(Self.resetFrames) {
            unwrapped = 0
            offsetUs = received
        } else {
            unwrapped += Double(step)
            offsetUs = min(offsetUs + Self.leakUs * Double(step), received - unwrapped * periodUs)
        }
        lastIndex = index & 0xFFFF
        lastReceivedUs = received
        return UInt64(max(0, offsetUs + unwrapped * periodUs))
    }
}
