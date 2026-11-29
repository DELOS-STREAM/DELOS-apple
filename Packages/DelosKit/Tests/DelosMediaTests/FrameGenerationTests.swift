import CoreVideo
import Metal
import Testing
@testable import DelosMedia

@Suite struct FrameGenerationTests {
    @Test func tideMotionRequiresAnUninterruptedPairOfRealPictures() {
        #expect(TideMotion.startsAgain(valid: false, previous: 1, timestamp: 1.016, hdrChanged: false))
        #expect(!TideMotion.startsAgain(valid: true, previous: 1, timestamp: 1.016, hdrChanged: false))
        #expect(TideMotion.startsAgain(valid: true, previous: 1, timestamp: 1.06, hdrChanged: false))
        #expect(TideMotion.startsAgain(valid: true, previous: 1, timestamp: 1, hdrChanged: false))
        #expect(TideMotion.startsAgain(valid: true, previous: 1, timestamp: 1.016, hdrChanged: true))
    }

    @Test func storedMultipliersRoundTripAndUnknownValuesStayOff() {
        for value in ["0", "2", "3", "4"] { #expect(FrameGenerationSettings(value: value).storedValue == value) }
        #expect(!FrameGenerationSettings(value: "1").enabled)
        #expect(!FrameGenerationSettings(value: "unknown").enabled)
        #expect(FrameGenerationSettings(enabled: true, multiplier: 99).multiplier == 4)
    }

    @Test(arguments: [2, 3, 4]) func generatedStepsUseDistinctRefreshesAndStopAtTheNextPicture(_ multiplier: Int) {
        var pacer = FrameGenerationPacer(fps: 30)
        pacer.real(source: 0, presentedAt: 1)
        #expect(pacer.step(at: 1.0 + 1.0 / 120, refresh: 1.0 / 120, multiplier: multiplier) == nil)
        pacer.real(source: 1.0 / 30, presentedAt: 2)
        var phases: [Float] = []
        for slot in 1...4 {
            if let phase = pacer.step(at: 2 + Double(slot) / 120, refresh: 1.0 / 120, multiplier: multiplier) { phases.append(phase) }
        }
        #expect(phases.count == multiplier - 1)
        #expect(phases == phases.sorted() && phases.allSatisfy { $0 > 0 && $0 < 1 })
        #expect(pacer.step(at: 2.2, refresh: 1.0 / 120, multiplier: multiplier) == nil)
    }

    @Test func sixtyFPSOnProMotionHasOnlyOneSpareRefreshEvenAtFourTimes() {
        var pacer = FrameGenerationPacer(fps: 60)
        pacer.real(source: 1, presentedAt: 1)
        pacer.real(source: 1 + 1.0 / 60, presentedAt: 2)
        let phase = pacer.step(at: 2 + 1.0 / 120, refresh: 1.0 / 120, multiplier: 4)
        #expect(abs((phase ?? 0) - 0.5) < 0.001)
        #expect(pacer.step(at: 2 + 1.0 / 60, refresh: 1.0 / 120, multiplier: 4) == nil)
        pacer.reset()
        #expect(pacer.step(at: 3, refresh: 1.0 / 120, multiplier: 4) == nil)
    }

    @Test func aLongGapOrOutOfOrderSourceStartsANewPair() {
        var pacer = FrameGenerationPacer(fps: 30)
        pacer.real(source: 1, presentedAt: 1)
        pacer.real(source: 2, presentedAt: 2)
        #expect(pacer.step(at: 2.01, refresh: 1.0 / 120, multiplier: 4) == nil)
        pacer.real(source: 1, presentedAt: 3)
        #expect(pacer.step(at: 3.01, refresh: 1.0 / 120, multiplier: 4) == nil)
        #expect(pacer.step(at: 3.01, refresh: .nan, multiplier: 4) == nil)
    }

    @Test(arguments: [false, true]) func encoderRepeatsDoNotCountAsGamePictures(_ hdr: Bool) throws {
        var cadence = FramePictureCadence()
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let scale = hdr ? 4 : 1
        func picture(_ level: Int) throws -> CVPixelBuffer {
            try PixelBuffers.make(width: 64, height: 64, format: format,
                                  luma: { _, _ in level * scale }, chroma: { _, _ in (128 * scale, 128 * scale) })
        }
        #expect(cadence.isNew(try picture(40)))
        #expect(!cadence.isNew(try picture(40)))
        #expect(!cadence.showsLastPicture)
        #expect(!cadence.isNew(try picture(42)))
        #expect(!cadence.showsLastPicture)
        #expect(cadence.isNew(try picture(100)))
        cadence.reset()
        #expect(cadence.isNew(try picture(100)))
    }

    @Test func aRefinementAfterFastMotionRepeatsThePictureAsOnAndroid() throws {
        var cadence = FramePictureCadence()
        // The left fifth of the picture (13 of 64 columns) at `left`, the rest at `right`
        func picture(left: Int, right: Int) throws -> CVPixelBuffer {
            try PixelBuffers.make(width: 64, height: 64, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  luma: { x, _ in x < 13 ? left : right }, chroma: { _, _ in (128, 128) })
        }
        #expect(cadence.isNew(try picture(left: 40, right: 40)))
        #expect(cadence.isNew(try picture(left: 100, right: 100)))
        // A fifth of the cells change right after the whole picture moved: the encoder refining the same picture
        #expect(!cadence.isNew(try picture(left: 160, right: 100)))
        // ...yet it is still drawn: only an identical picture is skipped (FrameGenerator.java:232-241 UPDATE)
        #expect(cadence.showsLastPicture)
        // Right after a repeat the same small change counts as a new picture (FrameGenerator.java:807-809)
        #expect(cadence.isNew(try picture(left: 100, right: 100)))
    }

    @Test func generatedFramesAreCountedOnlyAfterSuccessfulPresentation() {
        var ledger = FramePresentationLedger()
        let generated = ledger.submitted(sequence: 1, due: 1, decodedAt: 0.98, generated: true)!
        ledger.gpuCompleted(ticket: generated, succeeded: true)
        #expect(ledger.generated == 0)
        ledger.complete(ticket: generated, at: 1.01)
        ledger.complete(ticket: generated, at: 1.01)
        #expect(ledger.generated == 1 && ledger.shown == 1)
        let skipped = ledger.submitted(sequence: 1, due: 1.02, decodedAt: 0.98, generated: true)!
        ledger.gpuCompleted(ticket: skipped, succeeded: false)
        #expect(ledger.generated == 1 && ledger.dropped == 1)
    }

    @Test(arguments: [MTLPixelFormat.bgra8Unorm, .rgba16Float]) func tideWarpsRealPixelsWithoutChangingTheirFormat(_ format: MTLPixelFormat) throws {
        let drawer = try #require(MetalFrameDrawer())
        let tide = MetalTide(cache: drawer.cache)
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 64, height: 64, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        let geometry = PictureGeometry.make(video: (64, 64), target: (64, 64), mode: .stretch)
        let real = try #require(tide.target(like: target, video: (64, 64), geometry: geometry))
        let lumaDescription = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: 64, height: 64, mipmapped: false)
        lumaDescription.storageMode = .shared
        let luma = try #require(drawer.device.makeTexture(descriptor: lumaDescription))
        let gray = [UInt8](repeating: 128, count: 64 * 64)
        gray.withUnsafeBytes {
            luma.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 64)
        }
        #expect(real.pixelFormat == format)
        for frame in 0..<2 {
            let command = try #require(drawer.queue.makeCommandBuffer())
            let pass = MetalPipelineCache.pass(into: real)
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.7, green: 0.2, blue: 0.1, alpha: 1)
            let encoder = try #require(command.makeRenderCommandEncoder(descriptor: pass))
            encoder.endEncoding()
            #expect(tide.real(luma: luma, range: SIMD2(0, 1), timestamp: 1 + Double(frame) / 30,
                              hdr: format == .rgba16Float, commandBuffer: command))
            #expect(tide.present(into: target, phase: frame == 0 ? 0 : 0.5, commandBuffer: command))
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed)
        }
    }
}
