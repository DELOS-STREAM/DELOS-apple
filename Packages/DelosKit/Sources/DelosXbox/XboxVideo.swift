#if DELOS_XBOX
import DelosMedia
import Foundation
import Synchronization

/// The decoder and renderer as ``XboxVideo`` uses them.
protocol XboxDecoder: Sendable {
    /// Gets ready for pictures of this size; false when it cannot.
    func setup(width: Int, height: Int, framesPerSecond: Int) -> Bool
    /// False when it needs a keyframe.
    func submit(_ frame: XboxVideoFrame) -> Bool
    func cleanup()
}

/// ``XboxDecoder`` over the app's own path: VideoToolbox, the upscalers, the pacing and the statistics of a PC's stream.
final class XboxVideoOutput: XboxDecoder {
    private let video: VideoOutput

    init(_ video: VideoOutput) { self.video = video }

    func setup(width: Int, height: Int, framesPerSecond: Int) -> Bool { video.setup(format: .h264, width: width, height: height, frameRate: framesPerSecond) }

    func submit(_ frame: XboxVideoFrame) -> Bool {
        let first = Self.uptimeUs(frame.firstUs)
        return video.submit(annexB: frame.data, frameNumber: frame.number, keyFrame: frame.keyframe, receiveTimeUs: first, hostTimeUs: first, hdr: false) != .needIDRFrame
    }

    func cleanup() { video.cleanup() }

    /// A time of the core on the renderers' clock, which stands still while the device sleeps; the core's does not.
    static func uptimeUs(_ coreUs: Int64) -> UInt64 {
        let age = max(0, Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000) - coreUs)
        return UInt64(max(0, Int64(DispatchTime.now().uptimeNanoseconds / 1000) - age))
    }
}

/// The pictures of a stream into the decoder (XboxVideo.kt), which is set up from the first keyframe's own size: the answer of the console names
/// another profile, level and size than it sends. A keyframe of another size changes the decoder before it. ``picture(_:)`` is called from one
/// thread.
final class XboxVideo: @unchecked Sendable {
    private let decoder: any XboxDecoder
    private let framesPerSecond: () -> Int
    private let log: XboxLog
    /// The decoder refused to start with a picture of this size: the most pixels one may have from now on, or nil when the stream cannot go on.
    private let refused: (_ width: Int, _ height: Int) -> Int?
    private let started: () -> Void
    private var width = 0
    private var height = 0
    /// When the first picture that was too large came; nil: none did since the last that fitted.
    private var tooLargeSinceUs: Int64?

    /// `most`: the most pixels of a picture that this device's decoder is to get. The console starts with the size it likes and changes to the one
    /// asked for within seconds, so a keyframe of a larger picture is let go until one that fits comes.
    /// `running`: whether the decoder was set up, so that it has to be cleaned up.
    private let shared: Mutex<(most: Int, running: Bool)>
    /// How many pictures came to the decoder, and whether one is still being taken by it; the pictures' thread writes, any reads.
    private let taking = Mutex((given: 0, busy: false))
    var progress: (given: Int, busy: Bool) { taking.withLock { $0 } }

    init(_ decoder: any XboxDecoder, framesPerSecond: @escaping () -> Int, log: XboxLog, most: Int = .max,
         refused: @escaping (_ width: Int, _ height: Int) -> Int? = { _, _ in nil }, started: @escaping () -> Void) {
        (self.decoder, self.framesPerSecond, self.log, self.refused, self.started) = (decoder, framesPerSecond, log, refused, started)
        shared = Mutex((most, false))
    }

    /// False when the decoder needs a keyframe. Throws when it cannot be set up.
    func picture(_ frame: XboxVideoFrame) throws(XboxException) -> Bool {
        taking.withLock { $0 = ($0.given + 1, true) }
        defer { taking.withLock { $0.busy = false } }
        if frame.keyframe, try !fits(frame) { return false }
        if !shared.withLock({ $0.running }) {
            guard frame.keyframe else { return false }
            log.line("video: \(frame.width) × \(frame.height), setting up the decoder")
            guard decoder.setup(width: frame.width, height: frame.height, framesPerSecond: framesPerSecond()) else {
                guard let most = refused(frame.width, frame.height) else { throw XboxException(.decoder, Self.stage) }
                shared.withLock { $0.most = most }
                return false
            }
            shared.withLock { $0.running = true }
            (width, height) = (frame.width, frame.height)
            started()
        } else if frame.keyframe, frame.width != width || frame.height != height {
            (width, height) = (frame.width, frame.height)
            log.line("video: now \(width) × \(height)")
            guard decoder.setup(width: width, height: height, framesPerSecond: framesPerSecond()) else { throw XboxException(.decoder, Self.stage) }
        }
        return decoder.submit(frame)
    }

    private func fits(_ frame: XboxVideoFrame) throws(XboxException) -> Bool {
        if frame.width * frame.height <= shared.withLock({ $0.most }) {
            tooLargeSinceUs = nil
            return true
        }
        guard let since = tooLargeSinceUs else {
            tooLargeSinceUs = frame.completeUs
            log.line("video: \(frame.width) × \(frame.height) is too large for this decoder, waiting for a smaller picture")
            return false
        }
        if frame.completeUs - since > Self.smallerLimitUs { throw XboxException(.decoder, Self.stage, nil, "no_smaller_picture") }
        return false
    }

    /// Once no ``picture(_:)`` comes any more.
    func close() {
        let ran = shared.withLock { shared in
            defer { shared.running = false }
            return shared.running
        }
        if ran { decoder.cleanup() }
    }

    /// How long the console may keep sending a picture that is too large.
    static let smallerLimitUs: Int64 = 10_000_000
    /// The step of a failure of the decoder.
    static let stage = "video stream"
}
#endif
