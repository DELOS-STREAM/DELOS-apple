import Synchronization

/// DELOS Pearl's bit-rate input, ported 1:1 from DELOS for Android's `PearlQuality.java` (issue #116): the bits per stream
/// pixel the stream really carries, measured as the net was trained, from the sizes of the last ``frames`` encoded frames
/// (I-frames included). Hosts send less than the configured rate (CBR without filler), so the configured rate stands in
/// only until the first frame arrives.
///
/// The receive thread adds every frame (``add(frameNumber:bytes:)``, from ``VideoOutput``); the drawing thread reads
/// ``qn`` once per frame. The stream's per-frame quantiser (``qp``) travels with it to Pearl.
public final class PearlQuality: Sendable {
    /// The frames the bits are averaged over (Android `FRAMES`).
    static let frames = 30
    /// The net's bit-rate input of a usual stream: 0.16 bits per pixel, 20 Mbps at 1080p60. The renderer uses it until a
    /// stream sets up its own measurement.
    static let usual = normalised(0.16)

    private struct Ring {
        var sizes = [Int](repeating: 0, count: PearlQuality.frames)
        var count = 0, newest = -1, frameNumber = 0
        var sum = 0
    }

    private let pixels: Int
    /// Written by the receive thread only.
    private let ring = Mutex(Ring())
    /// The bit pattern of the net's input now, read by the drawing thread.
    private let current: Atomic<UInt32>
    /// The stream's per-frame quantiser, read from the decode units' bitstream.
    let qp: StreamQp

    /// A stream of `width` × `height` at the configured `bitrateKbps` and `fps`, coded as `codec`.
    init(width: Int, height: Int, bitrateKbps: Int, fps: Int, codec: VideoCodec) {
        pixels = width * height
        qp = StreamQp(codec: codec, width: width, height: height)
        current = Atomic(Self.normalised(Float(bitrateKbps) * 1000 / (Float(fps) * Float(pixels))).bitPattern)
    }

    /// Counts a decode unit of `bytes` of frame `frameNumber`. The units of one frame (an IDR frame comes as its parameter
    /// sets and its picture) add up to that frame's size.
    func add(frameNumber: Int, bytes: Int) {
        let qn = ring.withLock { r in
            if r.count > 0, frameNumber == r.frameNumber {
                r.sizes[r.newest] += bytes
            } else {
                r.newest = (r.newest + 1) % Self.frames
                if r.count == Self.frames { r.sum -= r.sizes[r.newest] } else { r.count += 1 }
                r.sizes[r.newest] = bytes
                r.frameNumber = frameNumber
            }
            r.sum += bytes
            return Self.normalised(Float(r.sum) * 8 / (Float(r.count) * Float(pixels)))
        }
        current.store(qn.bitPattern, ordering: .relaxed)
    }

    /// The net's bit-rate input now (``PearlNet/qn(_:)`` of the measured bits per pixel).
    var qn: Float { Float(bitPattern: current.load(ordering: .relaxed)) }

    /// The net's input for `bpp` bits per pixel, kept within ``PearlNet/qMinBpp``...``PearlNet/qMaxBpp``.
    static func normalised(_ bpp: Float) -> Float {
        PearlNet.qn(max(PearlNet.qMinBpp, min(PearlNet.qMaxBpp, bpp)))
    }
}
