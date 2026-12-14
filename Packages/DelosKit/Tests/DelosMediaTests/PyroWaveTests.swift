import CoreMedia
import CoreVideo
import DelosCore
import Metal
import QuartzCore
import Foundation
import Testing
@testable import DelosMedia

private typealias Reference = PyroWaveReference

/// Keeps the pictures a decoder hands over.
private final class CapturingRenderer: VideoRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [CVPixelBuffer] = []
    var pictures: [CVPixelBuffer] { lock.withLock { kept } }
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { false }
    func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        lock.withLock { kept.append(pixelBuffer) }
        return true
    }
    func flush() {}
    var name: String { "Capturing" }
    func presentationCounters() async -> VideoPresentationCounters? { nil }
    @MainActor var hostLayer: CALayer { CALayer() }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}

/// A test picture: smooth gradients, a sharp edge and fine texture, different in every component.
private func picture(_ layout: PyroWaveLayout) -> [Reference.Plane] {
    (0..<3).map { component in
        let size = layout.planeSize(of: component)
        let phase = Double(component) * 0.7
        return Reference.Plane(width: size.width, height: size.height) { x, y in
            let smooth = 0.5 + 0.25 * sin(Double(x) * 0.05 + phase) * cos(Double(y) * 0.04)
            let edge = x > size.width / 3 && y < size.height / 2 ? 0.15 : -0.1
            let texture = 0.04 * sin(Double(x * y) * 0.9 + phase)
            return min(max(smooth + edge + texture, 0.02), 0.98)
        }
    }
}

/// A frame cut into packets of [packetSize] bytes, as the core delivers it; [lost] are the indices of packets whose
/// bytes were lost (zero-filled).
private func segments(of frame: [UInt8], packetSize: Int, lost: Set<Int> = []) -> (bytes: [UInt8], segments: [PyroWaveFraming.Segment]) {
    var bytes = frame
    var result: [PyroWaveFraming.Segment] = []
    var offset = 0
    while offset < frame.count {
        let size = min(packetSize, frame.count - offset)
        let isLost = lost.contains(result.count)
        if isLost { for i in offset..<(offset + size) { bytes[i] = 0 } }
        result.append(PyroWaveFraming.Segment(offset: offset, size: size, lost: isLost))
        offset += size
    }
    return (bytes, result)
}

/// The planes of a decoded pixel buffer as values 0...1: luma, Cb, Cr.
private func planes(of buffer: CVPixelBuffer, tenBit: Bool) -> [Reference.Plane] {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    func sample(_ plane: Int, _ x: Int, _ y: Int, _ channel: Int, _ channels: Int) -> Double {
        let row = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)! + y * CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        if tenBit {
            return Double(row.assumingMemoryBound(to: UInt16.self)[x * channels + channel] >> 6) / 1023
        }
        return Double(row.assumingMemoryBound(to: UInt8.self)[x * channels + channel]) / 255
    }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
    let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1), chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
    return [
        Reference.Plane(width: width, height: height) { sample(0, $0, $1, 0, 1) },
        Reference.Plane(width: chromaWidth, height: chromaHeight) { sample(1, $0, $1, 0, 2) },
        Reference.Plane(width: chromaWidth, height: chromaHeight) { sample(1, $0, $1, 1, 2) },
    ]
}

private func largestDifference(_ a: Reference.Plane, _ b: Reference.Plane) -> Double {
    zip(a.values, b.values).map { abs($0 - $1) }.max() ?? .infinity
}

@Suite struct PyroWaveLayoutTests {
    @Test func blockIndexOf1080p() {
        // Hand-counted from the specification's block index ordering: level 4 (60 x 34 bands) 2 x 2 blocks in all twelve
        // bands, then three high bands of three components per level, level 0 for luma only
        let layout = try! #require(PyroWaveLayout(width: 1920, height: 1080, chroma444: false))
        #expect(layout.alignedWidth == 1920 && layout.alignedHeight == 1088)
        #expect(layout.coarseBlockCount == 48)
        #expect(layout.blockCount == 48 + 108 + 360 + 1215 + 1530)
        // The coarsest LL band of luma comes first, the finest luma band last
        #expect(layout.blockMeta[0][4][0] == PyroWaveLayout.BlockInfo(offset: 0, stride: 2, count: 4))
        #expect(layout.blockMeta[0][0][3].offset + layout.blockMeta[0][0][3].count == layout.blockCount)
        #expect(layout.blockMeta[1][0][1].count == 0)
        let full = try! #require(PyroWaveLayout(width: 1920, height: 1080, chroma444: true))
        #expect(full.blockCount == layout.blockCount + 2 * 1530)
    }

    @Test func sizesTheBitStreamCannotCarry() {
        #expect(PyroWaveLayout(width: 1921, height: 1080, chroma444: false) == nil)  // 4:2:0 needs an even size
        #expect(PyroWaveLayout(width: 1921, height: 1081, chroma444: true) != nil)
        #expect(PyroWaveLayout(width: 16385, height: 1080, chroma444: true) == nil)
        #expect(PyroWaveLayout(width: 34, height: 30, chroma444: false)?.alignedWidth == 128)  // the minimum image size
    }
}

@Suite struct PyroWavePacketsTests {
    private let layout = PyroWaveLayout(width: 200, height: 136, chroma444: false)!

    private func frame() -> Reference.Encoded { Reference.encode(picture(layout), layout: layout) }

    @Test func aWholeFrameIsReadyAndDuplicatesCountOnce() throws {
        let encoded = frame()
        var packets = PyroWavePackets(layout: layout)
        let bytes = encoded.frame + encoded.records[5].bytes
        #expect(bytes.withUnsafeBytes { packets.push($0) })
        #expect(packets.decodedBlocks == encoded.records.count)
        #expect(packets.payload.count == encoded.records.map(\.bytes.count).reduce(0, +) / 4)
        #expect(packets.isReady(allowPartialFrame: false))
        packets.markDecoded()
        #expect(!packets.isReady(allowPartialFrame: false))
    }

    @Test func malformedRecordsAreRejected() {
        let encoded = frame()
        var packets = PyroWavePackets(layout: layout)
        // payload_words of zero would never advance
        var empty = encoded.records[0].bytes
        empty[2] = 0
        empty[3] &= 0xF0
        #expect(!empty.withUnsafeBytes { packets.push($0) })
        // A block index past the frame's blocks
        var outside = encoded.records[0].bytes
        let index = layout.blockCount
        outside[5] = UInt8(index & 0xFF)
        outside[6] = UInt8((index >> 8) & 0xFF)
        #expect(!outside.withUnsafeBytes { packets.push($0) })
        // A record cut short
        #expect(!Array(encoded.records[0].bytes.dropLast(4)).withUnsafeBytes { packets.push($0) })
    }

    @Test func aPartialFrameNeedsItsCoarseBandsAndNinetyPercent() {
        let encoded = frame()
        var packets = PyroWavePackets(layout: layout)
        // Without one finest-level block: decodable only as a partial frame
        let finest = encoded.records.last!.blockIndex
        let missingFine = encoded.header + encoded.records.filter { $0.blockIndex != finest }.flatMap(\.bytes)
        #expect(missingFine.withUnsafeBytes { packets.push($0) })
        #expect(!packets.isReady(allowPartialFrame: false))
        #expect(packets.isReady(allowPartialFrame: true))
        // Without the coarsest LL band's first block: not even as a partial frame
        packets.clear()
        let missingCoarse = encoded.header + encoded.records.filter { $0.blockIndex != 0 }.flatMap(\.bytes)
        #expect(missingCoarse.withUnsafeBytes { packets.push($0) })
        #expect(!packets.isReady(allowPartialFrame: true))
    }

    @Test func anOlderSequenceIsIgnoredAndANewerOneStartsOver() {
        let current = Reference.encode(picture(layout), layout: layout, sequence: 3)
        let older = Reference.encode(picture(layout), layout: layout, sequence: 2)
        let newer = Reference.encode(picture(layout), layout: layout, sequence: 4)
        var packets = PyroWavePackets(layout: layout)
        #expect(current.frame.withUnsafeBytes { packets.push($0) })
        #expect(older.records[0].bytes.withUnsafeBytes { packets.push($0) })
        #expect(packets.decodedBlocks == current.records.count)
        #expect(newer.records[0].bytes.withUnsafeBytes { packets.push($0) })
        #expect(packets.decodedBlocks == 1)
    }
}

@Suite struct PyroWaveFramingTests {
    private let layout = PyroWaveLayout(width: 200, height: 136, chroma444: false)!

    private func parse(_ bytes: [UInt8], segments: [PyroWaveFraming.Segment] = [], critical: Int = 0) throws -> PyroWaveFraming.Frame {
        var frame = PyroWaveFraming.Frame()
        try bytes.withUnsafeBytes { try PyroWaveFraming.parse($0, segments: segments, criticalPackets: critical, layout: layout, into: &frame) }
        return frame
    }

    @Test func recordFramingSkipsPadding() throws {
        let encoded = Reference.encode(picture(layout), layout: layout)
        let padding: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 2, 0, 0, 0] + [UInt8](repeating: 0, count: 8)
        let first = encoded.header + encoded.records[0].bytes
        let bytes = first + padding + encoded.records.dropFirst().flatMap(\.bytes)
        let frame = try parse(bytes)
        #expect(frame.framing == .records)
        #expect(frame.blockRecords == encoded.records.count)
        #expect(frame.paddingBytes == padding.count)
        #expect(!frame.partial)
        #expect(frame.spans == [
            PyroWaveFraming.Span(offset: 0, size: first.count),
            PyroWaveFraming.Span(offset: first.count + padding.count, size: bytes.count - first.count - padding.count),
        ])
    }

    @Test func lengthPrefixedFraming() throws {
        let encoded = Reference.encode(picture(layout), layout: layout)
        let packet = encoded.frame
        let bytes = withUnsafeBytes(of: UInt32(1).littleEndian, Array.init) + withUnsafeBytes(of: UInt32(packet.count).littleEndian, Array.init) + packet
        let frame = try parse(bytes)
        #expect(frame.framing == .lengthPrefixed)
        #expect(frame.spans == [PyroWaveFraming.Span(offset: 8, size: packet.count)])
        // A lost packet cannot be parsed past
        #expect(throws: PyroWaveFraming.ParseError.self) {
            try parse(bytes, segments: [.init(offset: 0, size: 8, lost: false), .init(offset: 8, size: packet.count, lost: true)])
        }
    }

    @Test func aFrameMissingAnnouncedBlocksIsRejectedUnlessPacketsWereLost() throws {
        let encoded = Reference.encode(picture(layout), layout: layout)
        #expect(throws: PyroWaveFraming.ParseError.self) { try parse(encoded.header + encoded.records.dropLast().flatMap(\.bytes)) }
        // The first packet carries the sequence header: without it nothing decodes
        let cut = segments(of: encoded.frame, packetSize: 256, lost: [0])
        #expect(throws: PyroWaveFraming.ParseError.self) { try parse(cut.bytes, segments: cut.segments) }
    }

    @Test func lostPacketsMarkTheFramePartial() throws {
        let encoded = Reference.encode(picture(layout), layout: layout)
        // A packet after the coarsest level's records
        let coarseEnd = encoded.header.count
            + encoded.records.filter { $0.blockIndex < layout.coarseBlockCount }.map(\.bytes.count).reduce(0, +)
        let lost = coarseEnd / 256 + 1
        let cut = segments(of: encoded.frame, packetSize: 256, lost: [lost])
        #expect(cut.segments.count > lost + 1)
        let frame = try parse(cut.bytes, segments: cut.segments)
        #expect(frame.partial)
        #expect(frame.blockRecords < encoded.records.count)
        // Without flagged record starts the rest of the frame is lost with the record header; the coarse level came first
        #expect(frame.coarseLevelIntact)
        // The host's count of packets holding the coarsest level decides when it announces one
        let critical = try parse(cut.bytes, segments: cut.segments, critical: lost + 1)
        #expect(!critical.coarseLevelIntact)
    }

    @Test func aSequenceHeaderForAnotherStreamIsRejected() {
        let other = PyroWaveLayout(width: 202, height: 136, chroma444: false)!
        let encoded = Reference.encode(picture(other), layout: other)
        #expect(throws: PyroWaveFraming.ParseError.self) { try parse(encoded.frame) }
    }
}

/// The GPU decoder against the CPU reference: the same coefficients, decoded by both.
@Suite(.enabled(if: DecoderSupport.pyroWave, "PyroWave needs an Apple GPU of family 7 or newer"))
struct PyroWaveDecodingTests {
    private func decode(_ layout: PyroWaveLayout, tenBit: Bool = false, frame: [UInt8], segments: [PyroWaveFraming.Segment] = [],
                        hdr: Bool = false) throws -> CVPixelBuffer? {
        let renderer = CapturingRenderer()
        let stream = try #require(PyroWaveStream(
            width: layout.width, height: layout.height, chroma444: layout.chroma444, tenBit: tenBit, fullRange: true,
            colorSpace: .rec709, renderer: renderer))
        let outcome = frame.withUnsafeBytes {
            stream.submit($0, segments: segments, criticalPackets: 0, hdr: hdr, metadata: nil, sourceTime: 1, completeAt: nil)
        }
        stream.finish()
        let pictures = renderer.pictures
        #expect(pictures.count == (outcome == .decoding ? 1 : 0))
        return pictures.first
    }

    @Test(arguments: [(200, 136, false), (416, 270, false), (200, 136, true), (96, 70, true)])
    func decodesWhatTheReferenceDecodes(width: Int, height: Int, chroma444: Bool) throws {
        let layout = try #require(PyroWaveLayout(width: width, height: height, chroma444: chroma444))
        let encoded = Reference.encode(picture(layout), layout: layout)
        let buffer = try #require(try decode(layout, frame: encoded.frame))
        let format = CVPixelBufferGetPixelFormatType(buffer)
        #expect(format == (chroma444 ? kCVPixelFormatType_444YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarFullRange))
        for (decoded, expected) in zip(planes(of: buffer, tenBit: false), encoded.expected) {
            #expect(decoded.width == expected.width && decoded.height == expected.height)
            // Half-float band storage and threadgroup memory, then 8-bit planes
            #expect(largestDifference(decoded, expected) < 3.0 / 255)
        }
    }

    @Test func tenBitPlanesKeepTheirCodeInTheHighBits() throws {
        let layout = try #require(PyroWaveLayout(width: 200, height: 136, chroma444: false))
        let encoded = Reference.encode(picture(layout), layout: layout)
        let buffer = try #require(try decode(layout, tenBit: true, frame: encoded.frame, hdr: true))
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)
        for (decoded, expected) in zip(planes(of: buffer, tenBit: true), encoded.expected) {
            #expect(largestDifference(decoded, expected) < 4.0 / 1023)
        }
        // The low six bits of every sample are zero, as the format promises
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt16.self)
        #expect((0..<200).allSatisfy { luma[$0] & 0x3F == 0 })
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        // A stream in HDR mode is BT.2020 with PQ
        let conversion = try #require(ColorConversion(pixelBuffer: buffer))
        #expect(conversion == ColorConversion(matrix: .bt2020, range: .full, transfer: .pq, bitDepth: 10))
    }

    @Test func aLostPacketBlursOnlyWhatItCarried() throws {
        let layout = try #require(PyroWaveLayout(width: 416, height: 270, chroma444: false))
        let full = Reference.encode(picture(layout), layout: layout)
        // Lose the packet that holds the last record (a block of the finest luma level)
        let last = full.records.last!
        let start = full.frame.count - last.bytes.count
        var bytes = full.frame
        for i in start..<bytes.count { bytes[i] = 0 }
        let packets = [PyroWaveFraming.Segment(offset: 0, size: start, lost: false),
                       PyroWaveFraming.Segment(offset: start, size: bytes.count - start, lost: true)]
        let expected = Reference.encode(picture(layout), layout: layout, dropping: [last.blockIndex]).expected
        let buffer = try #require(try decode(layout, frame: bytes, segments: packets))
        for (decoded, plane) in zip(planes(of: buffer, tenBit: false), expected) {
            #expect(largestDifference(decoded, plane) < 3.0 / 255)
        }
    }

    @Test func aFrameWithoutItsCoarseLevelIsSkipped() throws {
        let layout = try #require(PyroWaveLayout(width: 200, height: 136, chroma444: false))
        let encoded = Reference.encode(picture(layout), layout: layout)
        // The second packet holds coarsest-level blocks
        let cut = segments(of: encoded.frame, packetSize: 64, lost: [1])
        #expect(try decode(layout, frame: cut.bytes, segments: cut.segments) == nil)
    }

    @Test func anSDRPictureCarriesTheStreamsColours() throws {
        let layout = try #require(PyroWaveLayout(width: 200, height: 136, chroma444: false))
        let encoded = Reference.encode(picture(layout), layout: layout)
        let buffer = try #require(try decode(layout, tenBit: true, frame: encoded.frame, hdr: false))
        // A 10-bit stream outside the host's HDR mode is SDR BT.709 (Android: `hdrActive = tenBit && host HDR mode`)
        #expect(ColorConversion(pixelBuffer: buffer) == ColorConversion(matrix: .bt709, range: .full, transfer: .sdr, bitDepth: 10))
    }
}
