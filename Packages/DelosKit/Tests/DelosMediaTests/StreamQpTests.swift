import Foundation
import Testing
@testable import DelosMedia

/// The per-frame QP DELOS Pearl reads from the bitstream (``StreamQp``, ``StreamQpParser``) against real encodes: small
/// clips from x264, x265, VideoToolbox (H.264, HEVC) and SVT-AV1, each frame's expected QP and type taken from FFmpeg's
/// `trace_headers` (Fixtures/streamqp, docs/PEARL.md "Stream QP"). Ported from Android's StreamQpTest; the units are
/// whole frames as ``VideoOutput`` assembles them (parameter sets with their picture).
@Suite struct StreamQpTests {
    static let w = 160, h = 90

    /// Fixture, codec, expected QP and type (I intra, P inter) of every picture in decode order.
    static let clips: [(String, VideoCodec, String)] = [
        ("x264.h264", .h264, "31I 36P 32P 29P 28P 27P 28I 30P 28P 27P"), // CABAC, two slices, weighted P, 3 refs
        ("x264cavlc.h264", .h264, "27I 36P 34P 33P 32P 32P 30I 35P 34P 33P"),
        ("x264b.h264", .h264, "38I 38P 37P 41P 37P 41P 41P 41P 38I 41P"), // B pyramid, MBAFF, scaling matrix, 160x96
        ("vt.h264", .h264, "23I 26P 27P 27P 27P 28P 25I 28P 29P 29P"),
        ("x265.hevc", .hevc, "30I 28P 24P 25P 24P 25P 23I 27P 25P 25P"), // two slices, reference sets in the slices
        ("x265m10.hevc", .hevc, "25I 35P 33P 32P 32P 32P 29I 34P 33P 32P"), // ten-bit, weighted P, adaptive QP
        ("x265b.hevc", .hevc, "38I 38P 41P 38P 41P 38P 41P 37I 41P 38P"), // B pyramid, weighted B
        ("vt.hevc", .hevc, "22I 25P 25P 25P 26P 27P 24I 27P 27P 26P"), // reference sets in the SPS, scaling lists
        ("svt.obu", .av1, "49I 160P 140P 144P 91P 169P 109I 152P 132P 132P"), // low delay
        ("svt10.obu", .av1, "70I 160P 152P 160P 129P 160P 76I 160P 127P 160P"), // ten-bit, hidden frames shown later
    ]

    static func expected(_ text: String) -> [(qp: Int, intra: Bool)] {
        text.split(separator: " ").map { (Int($0.dropLast())!, $0.hasSuffix("I")) }
    }

    @Test func readsEveryFramesQpAndType() throws {
        for (name, codec, text) in Self.clips {
            let expected = Self.expected(text)
            let qp = StreamQp(codec: codec, width: Self.w, height: Self.h)
            var picture = 0
            for unit in try Self.units(name, codec) {
                unit.withUnsafeBytes { qp.add($0) }
                let frame = qp.frame
                try #require(picture < expected.count, "\(name) picture \(picture)")
                #expect(StreamQp.known(frame), "\(name) picture \(picture)")
                #expect(StreamQp.qp(frame) == expected[picture].qp, "\(name) picture \(picture)")
                #expect(StreamQp.type(frame) == (expected[picture].intra ? StreamQpParser.typeIntra : StreamQpParser.typeInter),
                        "\(name) picture \(picture)")
                #expect(StreamQp.bytes(frame) == unit.count)
                picture += 1
            }
            #expect(picture == expected.count, "\(name)")
        }
    }

    @Test func qstepDoublesEverySixQpAndPutsAv1OnTheSameScale() {
        #expect(abs(StreamQp.qstep(.hevc, 28) - 16) <= 1e-4)
        #expect(abs(StreamQp.qstep(.hevc, 34) - 32) <= 1e-4)
        #expect(abs(StreamQp.qstep(.h264, 4) - 1) <= 1e-6)
        #expect(abs(StreamQp.qstep(.hevc, -8) - 0.25) <= 1e-6) // ten-bit streams go below 0
        // AV1's top (255) and HEVC's (QP 51) quantise alike: 1828 / 8 against 2^(47/6)
        #expect(abs(StreamQp.qstep(.av1, 255) - 228.5) <= 1e-4)
        #expect(abs(StreamQp.qstep(.hevc, 51) - StreamQp.qstep(.av1, 255)) <= 0.03 * 228.5)
        #expect(StreamQp.qstep(.av1, 0) == 0.5)
        #expect(StreamQp(codec: .hevc, width: Self.w, height: Self.h).qstep(0) == 0) // nothing read yet
    }

    @Test func meanQstepIsTheGeometricMeanOfTheLastThirtyPictures() throws {
        let qp = StreamQp(codec: .hevc, width: Self.w, height: Self.h)
        #expect(qp.meanQstep == 0)
        let units = try Self.units("x265.hevc", .hevc)
        for unit in units { unit.withUnsafeBytes { qp.add($0) } }
        // 30 28 24 25 24 25 23 27 25 25: the mean QP 25.6 as a step
        let step = Float(pow(2, (25.6 - 4) / 6))
        #expect(abs(qp.meanQstep - step) <= 1e-3)
        // Four passes are 40 pictures: the last 30 are three of the clip, the same mean
        for _ in 0..<3 { for unit in units { unit.withUnsafeBytes { qp.add($0) } } }
        #expect(abs(qp.meanQstep - step) <= 1e-3)
        // AV1 averages its own steps the same way
        let av1 = StreamQp(codec: .av1, width: Self.w, height: Self.h)
        for unit in try Self.units("svt.obu", .av1) { unit.withUnsafeBytes { av1.add($0) } }
        let logSum = [49, 160, 140, 144, 91, 169, 109, 152, 132, 132].reduce(0.0) { $0 + log(Double(StreamQp.qstep(.av1, $1))) }
        #expect(abs(av1.meanQstep - Float(exp(logSum / 10))) <= 1e-3)
    }

    @Test func flagsNearEmptyInterFramesAgainstTheStreamsSize() throws {
        // A still picture: the encoder spends 18 to 273 bytes on each inter frame, near-empty at 1080p (below 1555 bytes);
        // at 160x90 (below 10 bytes) only where a frame is below a fifth of the mean of the ones before it
        let at1080 = StreamQp(codec: .hevc, width: 1920, height: 1080), atClip = StreamQp(codec: .hevc, width: Self.w, height: Self.h)
        var inter = 0
        for unit in try Self.units("still.hevc", .hevc) {
            unit.withUnsafeBytes { at1080.add($0); atClip.add($0) }
            let intra = StreamQp.type(at1080.frame) == StreamQpParser.typeIntra
            #expect(StreamQp.nearEmpty(at1080.frame) == !intra)
            #expect(StreamQp.belowMean(atClip.frame) == StreamQp.nearEmpty(atClip.frame))
            #expect(StreamQp.belowMean(atClip.frame) == StreamQp.belowMean(at1080.frame))
            if !intra { inter += 1 }
        }
        #expect(inter == 5)
    }

    /// `unit` with zero bytes appended up to `length` (trailing zeros, which no header reads).
    static func padded(_ unit: [UInt8], _ length: Int) -> [UInt8] { unit + [UInt8](repeating: 0, count: max(0, length - unit.count)) }

    @Test func aRepeatAmongMovingPicturesIsBelowTheMean() throws {
        // A 30-in-60 stream: thirty moving inter pictures of 5000 bytes, then one below a fifth of their mean (a repeated
        // frame, as VideoToolbox sends it), then one at a fifth of the (now lower) mean, which is a real picture
        let units = try Self.units("x265.hevc", .hevc)
        let inter = try #require(units.last)
        let qp = StreamQp(codec: .hevc, width: 1920, height: 1080)
        for unit in units { unit.withUnsafeBytes { qp.add($0) } }
        for _ in 0..<30 { Self.padded(inter, 5000).withUnsafeBytes { qp.add($0) } }
        #expect(!StreamQp.belowMean(qp.frame))
        Self.padded(inter, 999).withUnsafeBytes { qp.add($0) }
        #expect(StreamQp.belowMean(qp.frame) && StreamQp.nearEmpty(qp.frame))
        // The mean is now (29 x 5000 + 999) / 30 = 4867, a fifth of it 973: 999 bytes is above it
        Self.padded(inter, 999).withUnsafeBytes { qp.add($0) }
        #expect(!StreamQp.belowMean(qp.frame))
        // Key frames are never near-empty
        let fresh = StreamQp(codec: .hevc, width: 1920, height: 1080)
        for _ in 0..<30 { Self.padded(inter, 50_000).withUnsafeBytes { fresh.add($0) } }
        var keys = 0
        for unit in units {
            unit.withUnsafeBytes { fresh.add($0) }
            if StreamQp.type(fresh.frame) == StreamQpParser.typeIntra {
                keys += 1
                #expect(!StreamQp.nearEmpty(fresh.frame))
            }
        }
        #expect(keys > 0)
    }

    @Test func theDrawnPictureIsFoundByItsPresentationTime() throws {
        let units = try Self.units("x265.hevc", .hevc)
        let qp = StreamQp(codec: .hevc, width: Self.w, height: Self.h)
        var records: [UInt64] = []
        let pts: UInt64 = 1_000
        for unit in units {
            let before = qp.frame
            unit.withUnsafeBytes { qp.add($0) }
            if qp.frame == before {
                qp.queued(ptsUs: pts) // no picture to record
                continue
            }
            records.append(qp.frame)
            qp.queued(ptsUs: pts + UInt64(records.count) * 16_667)
        }
        #expect(qp.drawn(ptsUs: pts + 16_667) == records[0])
        #expect(qp.drawn(ptsUs: pts + 5 * 16_667) == records[4])
        #expect(qp.drawn(ptsUs: 123) == 0) // never queued
        // A unit without a picture recorded nothing
        #expect(qp.drawn(ptsUs: pts) == 0)
        // Only the last `tracked` pictures are remembered
        for i in 0..<StreamQp.tracked {
            inter(units).withUnsafeBytes { qp.add($0) }
            qp.queued(ptsUs: 9_000_000 + UInt64(i))
        }
        #expect(qp.drawn(ptsUs: pts + 16_667) == 0)
        #expect(StreamQp.known(qp.drawn(ptsUs: 9_000_000 + UInt64(StreamQp.tracked) - 1)))
        #expect(qp.takeSummary(nowMs: 0) == nil)
        let line = try #require(qp.takeSummary(nowMs: StreamQp.summaryMs))
        #expect(line.hasSuffix("drawn 3 known 3 unknown"), "\(line)")

        func inter(_ units: [[UInt8]]) -> [UInt8] { units[units.count - 1] }
    }

    @Test func picturesBeforeTheirParameterSetsAreUnknownUntilTheNextKeyFrame() throws {
        for (name, codec, text) in Self.clips {
            let expected = Self.expected(text)
            let units = try Self.units(name, codec)
            // Join the stream after its first key frame: the inter pictures before the second one cannot be read
            let secondKey = try #require(expected.indices.dropFirst().first { expected[$0].intra })
            let qp = StreamQp(codec: codec, width: Self.w, height: Self.h)
            for i in 1..<secondKey {
                units[i].withUnsafeBytes { qp.add($0) }
                #expect(!StreamQp.known(qp.frame), "\(name) unit \(i)")
            }
            units[secondKey].withUnsafeBytes { qp.add($0) }
            #expect(StreamQp.known(qp.frame), "\(name)")
            #expect(StreamQp.type(qp.frame) == StreamQpParser.typeIntra, "\(name)")
        }
    }

    @Test func damagedUnitsNeverTrapAndTheStreamRecovers() throws {
        var random = SystemRandomNumberGenerator.Seeded(seed: 116)
        for (name, codec, text) in Self.clips {
            let expected = Self.expected(text)
            let units = try Self.units(name, codec)
            for _ in 0..<100 {
                let parser = StreamQpParser(codec: codec)
                for unit in units {
                    var damaged = unit
                    var length = damaged.count
                    switch random.next() % 4 {
                    case 0: // flipped bits
                        for _ in 0...Int(random.next() % 8) { damaged[Int(random.next() % UInt64(length))] ^= UInt8(1 << (random.next() % 8)) }
                    case 1: // cut short
                        length = Int(random.next() % UInt64(length + 1))
                    case 2: // garbage after the header
                        for i in min(length, 5 + Int(random.next() % 8))..<length { damaged[i] = UInt8(truncatingIfNeeded: random.next()) }
                    default: // intact
                        break
                    }
                    let result = damaged.withUnsafeBytes { parser.parse(UnsafeRawBufferPointer(rebasing: $0[0..<length])) }
                    if result != StreamQpParser.noPicture && result != StreamQpParser.unknown {
                        let type = StreamQpParser.type(result), qp = StreamQpParser.qp(result)
                        #expect(type == StreamQpParser.typeIntra || type == StreamQpParser.typeInter, "\(name)")
                        #expect(codec == .av1 ? (0...255).contains(qp) : (-12...51).contains(qp), "\(name) QP \(qp)")
                    }
                }
                // The same parser, fed the intact stream again, reads it all
                for (picture, unit) in units.enumerated() {
                    let result = unit.withUnsafeBytes { parser.parse($0) }
                    #expect(StreamQpParser.qp(result) == expected[picture].qp, "\(name) after damage")
                }
            }
        }
        // Units of pure noise
        let parsers = [StreamQpParser(codec: .h264), StreamQpParser(codec: .hevc), StreamQpParser(codec: .av1)]
        for _ in 0..<20_000 {
            var noise = (0..<Int(random.next() % 64)).map { _ in UInt8(truncatingIfNeeded: random.next()) }
            if noise.count > 4 && random.next() % 2 == 0 { noise[0] = 0; noise[1] = 0; noise[2] = 1 }
            for parser in parsers { _ = noise.withUnsafeBytes { parser.parse($0) } }
        }
    }

    @Test func summarisesEveryFiveSecondsForTheDiagnosticLog() throws {
        let qp = StreamQp(codec: .hevc, width: Self.w, height: Self.h)
        #expect(qp.takeSummary(nowMs: 1_000) == nil) // the window starts here
        for unit in try Self.units("x265.hevc", .hevc) { unit.withUnsafeBytes { qp.add($0) } }
        #expect(qp.takeSummary(nowMs: 5_999) == nil)
        let line = try #require(qp.takeSummary(nowMs: 6_000))
        // 30 28 24 25 24 25 23 27 25 25: min 23, mean 25.6, max 30, two key frames
        #expect(line.hasPrefix("Stream QP 5.0 s: 10 pictures, QP min 23 avg 25.6 max 30, Qstep avg "), "\(line)")
        #expect(line.contains(", 2 intra, "), "\(line)")
        #expect(line.hasSuffix(" 0 unread, drawn 0 known 0 unknown"), "\(line)")
        #expect(qp.takeSummary(nowMs: 12_000) == nil) // no pictures in the next window
    }

    // MARK: decode units

    /// The clip cut into frames as ``VideoOutput`` gets them: each picture with the parameter sets before it.
    static func units(_ name: String, _ codec: VideoCodec) throws -> [[UInt8]] {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/streamqp"))
        let stream = [UInt8](try Data(contentsOf: url))
        return codec == .av1 ? temporalUnits(stream) : annexBUnits(stream, codec)
    }

    private static func annexBUnits(_ stream: [UInt8], _ codec: VideoCodec) -> [[UInt8]] {
        var starts: [Int] = []
        if stream.count > 2 { for i in 2..<stream.count where stream[i] == 1 && stream[i - 1] == 0 && stream[i - 2] == 0 { starts.append(i + 1) } }
        var units: [[UInt8]] = []
        var picture: [UInt8] = []
        var hasSlice = false
        for (n, start) in starts.enumerated() {
            var end = n + 1 < starts.count ? starts[n + 1] - 3 : stream.count
            while n + 1 < starts.count && end > start && stream[end - 1] == 0 { end -= 1 }
            let nal = [0, 0, 0, 1] + stream[start..<end]
            let type = codec == .hevc ? Int(nal[4] >> 1) & 63 : Int(nal[4]) & 31
            let slice = codec == .hevc ? type <= 21 : type == 1 || type == 5
            let firstSlice = slice && nal[codec == .hevc ? 6 : 5] & 0x80 != 0
            if hasSlice && (!slice || firstSlice) {
                units.append(picture)
                picture = []
                hasSlice = false
            }
            picture += nal
            hasSlice = hasSlice || slice
        }
        if hasSlice { units.append(picture) }
        return units
    }

    private static func temporalUnits(_ stream: [UInt8]) -> [[UInt8]] {
        var units: [[UInt8]] = []
        var unitStart = 0, at = 0
        while at < stream.count {
            let obu = at
            let header = Int(stream[at])
            at += 1
            if header & 4 != 0 { at += 1 }
            var size = 0, shift = 0
            while true {
                let b = Int(stream[at])
                at += 1
                size |= (b & 0x7F) << shift
                shift += 7
                if b & 0x80 == 0 { break }
            }
            if (header >> 3) & 15 == 2 && obu > unitStart { // a temporal delimiter starts the next unit
                units.append(Array(stream[unitStart..<obu]))
                unitStart = obu
            }
            at += size
        }
        units.append(Array(stream[unitStart...]))
        return units
    }
}

private extension SystemRandomNumberGenerator {
    /// A seeded generator (SplitMix64), so a failure repeats.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
