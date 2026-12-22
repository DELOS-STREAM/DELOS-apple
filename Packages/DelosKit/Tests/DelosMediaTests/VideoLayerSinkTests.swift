import CoreVideo
import Foundation
import Metal
import Synchronization
import Testing
@testable import DelosMedia

/// Apple TV's video-layer output (``VideoLayerSink``, DELOS-apple#103).
struct VideoLayerSinkTests {
    /// An effect picture goes to the layer in the decoder's own format, with the decoded picture's codes and colour tags:
    /// HDR's PQ codes survive the RGB drawing and the pack exactly enough that plain and drawn pictures match.
    @Test @MainActor func drawnPicturesPackBackToTheDecodedCodesFormatAndTags() throws {
        let drawer = try #require(MetalFrameDrawer())
        let sink = try #require(VideoLayerSink(device: drawer.device, library: drawer.cache.library))
        sink.resize(to: CGRect(x: 0, y: 0, width: 4, height: 4), scale: 1)
        let cases: [(OSType, ColorConversion, (y: Int, cb: Int, cr: Int), tolerance: Int)] = [
            (kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, ColorConversion(), (120, 110, 140), 1),
            (kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
             ColorConversion(matrix: .bt2020, range: .limited, transfer: .pq, bitDepth: 10), (600, 480, 560), 2),
        ]
        for (format, conversion, codes, tolerance) in cases {
            let source = try PixelBuffers.make(
                width: 4, height: 4, format: format, luma: { _, _ in codes.y }, chroma: { _, _ in (codes.cb, codes.cr) })
            if conversion.isHDR {
                CVBufferSetAttachment(source, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                CVBufferSetAttachment(
                    source, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
                CVBufferSetAttachment(source, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
                CVBufferSetAttachment(source, kCVImageBufferContentLightLevelInfoKey, Data([3, 232, 1, 144]) as CFData, .shouldPropagate)
            }
            let target = try #require(sink.drawingTarget(for: conversion))
            let output = try #require(sink.outputBuffer(for: conversion, width: target.width, height: target.height))
            let command = try #require(drawer.queue.makeCommandBuffer())
            #expect(drawer.draw(source, conversion: conversion, into: target, commandBuffer: command))
            #expect(sink.encodePack(target, into: output, like: source, conversion: conversion, commandBuffer: command))
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed)

            #expect(CVPixelBufferGetPixelFormatType(output) == format)
            #expect(ColorConversion(pixelBuffer: output) == conversion)
            #expect(CVBufferCopyAttachment(output, kCVImageBufferContentLightLevelInfoKey, nil) as? Data
                == (conversion.isHDR ? Data([3, 232, 1, 144]) : nil))
            let (y, cb, cr) = try codesAt(output, wide: conversion.bitDepth > 8)
            #expect(abs(y - codes.y) <= tolerance, "luma \(y), expected \(codes.y)")
            #expect(abs(cb - codes.cb) <= tolerance, "Cb \(cb), expected \(codes.cb)")
            #expect(abs(cr - codes.cr) <= tolerance, "Cr \(cr), expected \(codes.cr)")
        }
    }

    /// A picture handed to the layer as it was decoded has its "render and sync" time: until its refresh (1.7.2 lost it).
    @Test @MainActor func aPictureTheLayerTakesAsItIsHasItsRenderAndSyncTime() throws {
        let clock = VirtualClock()
        guard let pipeline = MetalPipeline(pacing: .lowestLatency, fps: 60, clock: clock.reading, perf: nil, ab: .off) else { return }
        defer { pipeline.invalidate() }
        let drawer = try #require(MetalFrameDrawer())
        let sink = try #require(VideoLayerSink(device: drawer.device, library: drawer.cache.library))
        _ = pipeline.abFrames.drain(now: 0)
        for i in 0..<3 {
            let now = 1 + Double(i) / 60
            clock.set(now)
            let picture = try PixelBuffers.make(
                width: 2, height: 2, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, luma: { _, _ in 100 }, chroma: { _, _ in (128, 128) })
            #expect(pipeline.enqueue(decoded: picture, sourceTime: Double(i) / 60, decodeSeconds: 0.002, completeAt: now))
            pipeline.tick(RefreshTick(presentation: now + 0.016, refresh: 1.0 / 60, drawable: nil, sink: sink))
        }
        let window = try #require(pipeline.abFrames.drain(now: 2))
        #expect(window.released == 3 && window.presented == 3 && window.unshown == 0)
        #expect(abs((window.renderSync?.averageMilliseconds ?? 0) - 16) < 0.5)
    }

    /// The layer never goes back in time: a drawing handed over after a later one, or after a flush, is not shown.
    @Test @MainActor func picturesReachTheLayerInDrawingOrderAndNotAfterAFlush() throws {
        let drawer = try #require(MetalFrameDrawer())
        let sink = try #require(VideoLayerSink(device: drawer.device, library: drawer.cache.library))
        let picture = try PixelBuffers.make(
            width: 2, height: 2, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, luma: { _, _ in 100 },
            chroma: { _, _ in (128, 128) })
        let earlier = sink.ticket(), later = sink.ticket()
        #expect(sink.show(picture, ticket: later))
        #expect(!sink.show(picture, ticket: earlier))
        let beforeFlush = sink.ticket()
        sink.flush()
        #expect(!sink.show(picture, ticket: beforeFlush))
        #expect(sink.show(picture, ticket: sink.ticket()))
    }

    /// Once an effect drew, the pictures keep being drawn until the release has passed since the last one that needed it.
    @Test @MainActor func drawingStaysOnUntilTheReleaseAfterTheLastEffect() throws {
        let drawer = try #require(MetalFrameDrawer())
        let sink = try #require(VideoLayerSink(device: drawer.device, library: drawer.cache.library))
        #expect(!sink.drawsOnGPU(effect: false, now: 10))
        #expect(sink.drawsOnGPU(effect: true, now: 11))
        #expect(sink.drawsOnGPU(effect: false, now: 11 + VideoLayerSink.effectRelease - 0.1))
        #expect(!sink.drawsOnGPU(effect: false, now: 11 + VideoLayerSink.effectRelease + 0.1))
    }

    /// Through the pipeline: the arrival's picture is drawn and handed over at its GPU's end, a later plain picture is handed
    /// over as decoded; each counts as shown once at its refresh, so the counters neither lose pictures nor grow a backlog.
    @Test @MainActor func theArrivalIsDrawnAndALaterPlainPictureGoesAsDecodedEachShownOnce() async throws {
        let clock = VirtualClock()
        let pipeline = try #require(MetalPipeline(pacing: .phaseLock, fps: 60, clock: clock.reading))
        defer { pipeline.invalidate() }
        let sink = try #require(VideoLayerSink(device: pipeline.drawer.device, library: pipeline.drawer.cache.library))
        sink.resize(to: CGRect(x: 0, y: 0, width: 64, height: 36), scale: 1)
        let shown = Mutex<[Double]>([])
        pipeline.observePresented { frame in shown.withLock { $0.append(frame.presentation) } }
        var stream = try ReplayStream(fixture: "frames.h264", codec: .h264)
        let refresh = 1.0 / 60

        // The arrival poses the picture from 55 % of its 2.2 s on: drawn on the GPU
        clock.set(1)
        pipeline.startArrival(duration: 2.2)
        #expect(pipeline.enqueue(try stream.sample(0), completeAt: nil))
        pipeline.waitForDecodes()
        clock.set(2.3)
        pipeline.tick(RefreshTick(presentation: 2.32, refresh: refresh, drawable: nil, deadline: nil, sink: sink))
        for _ in 0..<200 where shown.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(shown.withLock { $0 } == [2.32])

        // Past the arrival and the effect's release: the decoded picture itself, at once
        clock.set(2.3 + VideoLayerSink.effectRelease + 1.2)
        #expect(pipeline.enqueue(try stream.sample(1), completeAt: nil))
        pipeline.waitForDecodes()
        let plain = 2.3 + VideoLayerSink.effectRelease + 1.22
        pipeline.tick(RefreshTick(presentation: plain, refresh: refresh, drawable: nil, deadline: nil, sink: sink))
        #expect(shown.withLock { $0 } == [2.32, plain])
        #expect(!sink.drawsOnGPU(effect: false, now: plain))
        let counters = pipeline.counters()
        #expect(counters.totalFrames == 2 && counters.droppedFrames == 0)
    }

    /// The codes at the top left: the luma sample and its chroma pair.
    private func codesAt(_ buffer: CVPixelBuffer, wide: Bool) throws -> (Int, Int, Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let luma = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
        let chroma = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
        if wide {
            let y = luma.assumingMemoryBound(to: UInt16.self)[0], c = chroma.assumingMemoryBound(to: UInt16.self)
            return (Int(y >> 6), Int(c[0] >> 6), Int(c[1] >> 6))
        }
        let y = luma.assumingMemoryBound(to: UInt8.self)[0], c = chroma.assumingMemoryBound(to: UInt8.self)
        return (Int(y), Int(c[0]), Int(c[1]))
    }
}
