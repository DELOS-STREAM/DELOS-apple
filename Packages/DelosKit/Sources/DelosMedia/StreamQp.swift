import Foundation
import Synchronization

/// DELOS Pearl's per-frame quantiser input, ported 1:1 from DELOS for Android's `StreamQp.java` (#116, "Stream QP" in
/// docs/PEARL.md): the base QP and type of the newest picture, read from the bitstream (``StreamQpParser``), and how
/// coarse that is as a quantiser step.
///
/// The receive thread adds every frame (``add(_:)``, from ``VideoOutput``) and drains the diagnostic summary
/// (``takeSummary(nowMs:)``); the drawing thread reads ``frame`` and ``meanQstep`` once per frame: the frame is one atomic
/// value, so the fields of one picture always come together. It is the newest picture the decoder was given. The drawn
/// picture's own record comes from ``drawn(ptsUs:)``: the receive thread tells which presentation time a picture went into
/// the decoder with (``queued(ptsUs:)``), and the drawing thread looks up the presentation time its decoded frame carries
/// (``DecodedFrame/sourceTime``). Android also records the render timestamp a frame is released with, as its
/// SurfaceTexture frames carry no presentation time; VideoToolbox's frames carry theirs.
public final class StreamQp: Sendable {
    /// A picture whose stream bits per pixel stay below this is a near-empty inter frame (``nearEmpty(_:)``): about
    /// 1.5 KB at 1080p, where VideoToolbox's repeated frames measured about 1 KB and a moving picture tens of KB.
    static let nearEmptyBpp = 0.006
    /// An inter picture smaller than this share of the mean size of the ``meanFrames`` pictures before it is near-empty
    /// too, and ``belowMean(_:)``: on the steps bench's 30-in-60 streams (2026-12-12) this caught 90 % of VideoToolbox's
    /// repeated frames (the bit rule alone 60 %) and no new picture of NVENC or VideoToolbox.
    static let nearEmptyRatio = 0.2
    /// The pictures ``meanQstep`` averages over, as ``PearlQuality/frames``.
    static let meanFrames = PearlQuality.frames
    /// The diagnostic summary's window.
    static let summaryMs: UInt64 = 5000
    /// The pictures queued whose records ``drawn(ptsUs:)`` can still find.
    static let tracked = 32

    private static let knownBit: UInt64 = 1 << 18, nearEmptyBit: UInt64 = 1 << 19, belowMeanBit: UInt64 = 1 << 31

    /// AV1's quantiser for 8-bit video per base_q_idx (AV1 specification 7.12.2, Ac_Qlookup[0]). Divided by 8 it is on
    /// the HEVC scale: both reach about 228 at their top (AV1 255, HEVC QP 51).
    private static let av1AcQ: [Int16] = [
        4, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22,
        23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38,
        39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54,
        55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70,
        71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86,
        87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102,
        104, 106, 108, 110, 112, 114, 116, 118, 120, 122, 124, 126, 128, 130, 132, 134,
        136, 138, 140, 142, 144, 146, 148, 150, 152, 155, 158, 161, 164, 167, 170, 173,
        176, 179, 182, 185, 188, 191, 194, 197, 200, 203, 207, 211, 215, 219, 223, 227,
        231, 235, 239, 243, 247, 251, 255, 260, 265, 270, 275, 280, 285, 290, 295, 300,
        305, 311, 317, 323, 329, 335, 341, 347, 353, 359, 366, 373, 380, 387, 394, 401,
        408, 416, 424, 432, 440, 448, 456, 465, 474, 483, 492, 501, 510, 520, 530, 540,
        550, 560, 571, 582, 593, 604, 615, 627, 639, 651, 663, 676, 689, 702, 715, 729,
        743, 757, 771, 786, 801, 816, 832, 848, 864, 881, 898, 915, 933, 951, 969, 988,
        1007, 1026, 1046, 1066, 1087, 1108, 1129, 1151, 1173, 1196, 1219, 1243, 1267, 1292, 1317, 1343,
        1369, 1396, 1423, 1451, 1479, 1508, 1537, 1567, 1597, 1628, 1660, 1692, 1725, 1759, 1793, 1828,
    ]

    /// The receive thread's state: the parser, the mean's ring and the summary's window.
    private struct State {
        let parser: StreamQpParser
        var sequence: UInt64 = 0
        var logQsteps = [Double](repeating: 0, count: StreamQp.meanFrames)
        var logCount = 0, logNewest = -1
        var logSum = 0.0
        /// The sizes of the last ``meanFrames`` pictures.
        var sizes = [Int](repeating: 0, count: StreamQp.meanFrames)
        var sizeCount = 0, sizeNewest = -1, sizeSum = 0
        /// The newest picture's record until it is queued (0: the last unit was no picture).
        var unqueued: UInt64 = 0
        /// Presentation times and their records (``queued(ptsUs:)``).
        var queuedPts = [UInt64](repeating: 0, count: StreamQp.tracked)
        var queuedFrame = [UInt64](repeating: 0, count: StreamQp.tracked)
        var queuedNext = 0
        /// ``drawn(ptsUs:)``'s look-ups that found their picture and that did not, for the summary.
        var drawnFound = 0, drawnMissed = 0
        var windowStartMs: UInt64?
        var frames = 0, known = 0, intra = 0, nearEmptyFrames = 0, minQp = 0, maxQp = 0
        var sumQp = 0
        var sumQstep = 0.0
    }

    private let codec: VideoCodec
    private let nearEmptyBytes: Int
    private let state: Mutex<State>
    private let current = Atomic<UInt64>(0)
    private let mean = Atomic<UInt32>(Float(0).bitPattern)

    /// A stream of `codec` at `width` × `height`.
    init(codec: VideoCodec, width: Int, height: Int) {
        self.codec = codec
        nearEmptyBytes = Int(Self.nearEmptyBpp * Double(width * height) / 8)
        state = Mutex(State(parser: StreamQpParser(codec: codec)))
    }

    /// Reads one decode unit; a unit with a picture becomes the newest ``frame``.
    func add(_ unit: UnsafeRawBufferPointer) {
        state.withLock { s in
            s.unqueued = 0
            let result = s.parser.parse(unit)
            if result == StreamQpParser.noPicture { return }
            s.sequence = (s.sequence + 1) & 0x7FF
            var value = UInt64(unit.count) << 32 | s.sequence << 20
            let isKnown = result != StreamQpParser.unknown
            if isKnown {
                value |= Self.knownBit | UInt64(StreamQpParser.type(result)) << 16 | UInt64(result & 0xFFFF)
                if StreamQpParser.type(result) == StreamQpParser.typeInter {
                    if s.sizeCount > 0, Double(unit.count) < Self.nearEmptyRatio * Double(s.sizeSum) / Double(s.sizeCount) {
                        value |= Self.belowMeanBit | Self.nearEmptyBit
                    }
                    if unit.count <= nearEmptyBytes { value |= Self.nearEmptyBit }
                }
            }
            s.sizeNewest = (s.sizeNewest + 1) % Self.meanFrames
            if s.sizeCount == Self.meanFrames { s.sizeSum -= s.sizes[s.sizeNewest] } else { s.sizeCount += 1 }
            s.sizes[s.sizeNewest] = unit.count
            s.sizeSum += unit.count
            if isKnown {
                let log = log2(Double(qstep(value)))
                s.logNewest = (s.logNewest + 1) % Self.meanFrames
                if s.logCount == Self.meanFrames { s.logSum -= s.logQsteps[s.logNewest] } else { s.logCount += 1 }
                s.logQsteps[s.logNewest] = log
                s.logSum += log
                mean.store(Float(pow(2, s.logSum / Double(s.logCount))).bitPattern, ordering: .relaxed)
            }
            current.store(value, ordering: .releasing)
            s.unqueued = value
            s.frames += 1
            if isKnown {
                let qp = StreamQpParser.qp(result)
                if s.known == 0 || qp < s.minQp { s.minQp = qp }
                if s.known == 0 || qp > s.maxQp { s.maxQp = qp }
                s.known += 1
                s.sumQp += qp
                s.sumQstep += Double(qstep(value))
                if StreamQpParser.type(result) == StreamQpParser.typeIntra { s.intra += 1 }
                if value & Self.nearEmptyBit != 0 { s.nearEmptyFrames += 1 }
            }
        }
    }

    /// The picture of the last ``add(_:)``ed unit went into the decoder with presentation time `ptsUs`.
    func queued(ptsUs: UInt64) {
        state.withLock { s in
            guard s.unqueued != 0 else { return }
            s.queuedPts[s.queuedNext] = ptsUs
            s.queuedFrame[s.queuedNext] = s.unqueued
            s.queuedNext = (s.queuedNext + 1) % Self.tracked
            s.unqueued = 0
        }
    }

    /// The record of the picture that went into the decoder with presentation time `ptsUs` (the drawn frame's), or 0 when
    /// it is not known.
    func drawn(ptsUs: UInt64) -> UInt64 {
        state.withLock { s in
            for i in 1...Self.tracked {
                let slot = (s.queuedNext - i + Self.tracked) % Self.tracked
                if s.queuedPts[slot] == ptsUs, s.queuedFrame[slot] != 0 {
                    s.drawnFound += 1
                    return s.queuedFrame[slot]
                }
            }
            s.drawnMissed += 1
            return 0
        }
    }

    /// The newest picture's packed state: ``known(_:)``, ``qp(_:)``, ``type(_:)``, ``qstep(_:)``, ... of it.
    var frame: UInt64 { current.load(ordering: .acquiring) }

    /// The geometric mean of the last ``meanFrames`` read pictures' ``qstep(_:)``: the stream's quantiser level without
    /// one picture's swing (key frames, repeated frames). 0 before the first.
    var meanQstep: Float { Float(bitPattern: mean.load(ordering: .relaxed)) }

    /// Whether the picture's header was read; otherwise only ``bytes(_:)`` and ``sequence(_:)`` are set. 0: none yet.
    static func known(_ frame: UInt64) -> Bool { frame & knownBit != 0 }
    /// The picture's base QP: H.264/HEVC slice QP (-12...51, 8-bit scale), AV1 base_q_idx (0...255).
    static func qp(_ frame: UInt64) -> Int { Int(Int16(truncatingIfNeeded: frame)) }
    /// ``StreamQpParser/typeIntra`` or ``StreamQpParser/typeInter``; 0 if not ``known(_:)``.
    static func type(_ frame: UInt64) -> Int { Int(frame >> 16) & 3 }
    /// An inter picture of almost no bits (below ``nearEmptyBpp``, or ``belowMean(_:)``): an unchanged picture or a repeated
    /// game frame, which some encoders skip.
    static func nearEmpty(_ frame: UInt64) -> Bool { frame & nearEmptyBit != 0 }
    /// An inter picture below ``nearEmptyRatio`` of the mean size of the pictures before it: a repeated frame among moving
    /// ones. Not a still desktop's frames, which are all small alike.
    static func belowMean(_ frame: UInt64) -> Bool { frame & belowMeanBit != 0 }
    /// A counter of pictures (11 bits, wrapping): a new value is a new picture.
    static func sequence(_ frame: UInt64) -> Int { Int(frame >> 20) & 0x7FF }
    /// The picture's decode unit size in bytes.
    static func bytes(_ frame: UInt64) -> Int { Int(frame >> 32) }

    /// The picture's quantiser step in 8-bit code values: 2^((QP − 4) / 6) for H.264 and HEVC (doubling every 6 QP),
    /// AV1's quantiser / 8 on the same scale. 0 if not ``known(_:)``.
    func qstep(_ frame: UInt64) -> Float {
        Self.known(frame) ? Self.qstep(codec, Self.qp(frame)) : 0
    }

    /// The quantiser step of `qp` in `codec` (``qstep(_:)``).
    static func qstep(_ codec: VideoCodec, _ qp: Int) -> Float {
        if codec == .av1 { return Float(av1AcQ[qp & 0xFF]) / 8 }
        return Float(pow(2.0, Double(qp - 4) / 6))
    }

    /// The diagnostic log's line for the ``summaryMs`` window ending at `nowMs`, or nil before the window is full or
    /// without pictures. Receive thread.
    func takeSummary(nowMs: UInt64) -> String? {
        state.withLock { s in
            guard let start = s.windowStartMs else { s.windowStartMs = nowMs; return nil }
            guard nowMs - start >= Self.summaryMs, s.frames > 0 else { return nil }
            let seconds = String(format: "%.1f", Double(nowMs - start) / 1000)
            let line = s.known == 0
                ? "Stream QP \(seconds) s: \(s.frames) pictures, none read"
                : "Stream QP \(seconds) s: \(s.frames) pictures, QP min \(s.minQp) avg "
                    + String(format: "%.1f", Double(s.sumQp) / Double(s.known)) + " max \(s.maxQp), Qstep avg "
                    + String(format: "%.2f", s.sumQstep / Double(s.known))
                    + ", \(s.intra) intra, \(s.nearEmptyFrames) near-empty, \(s.frames - s.known) unread, drawn "
                    + "\(s.drawnFound) known \(s.drawnMissed) unknown"
            s.windowStartMs = nowMs
            s.drawnFound = 0; s.drawnMissed = 0
            s.frames = 0; s.known = 0; s.intra = 0; s.nearEmptyFrames = 0
            s.sumQp = 0
            s.sumQstep = 0
            return line
        }
    }
}
