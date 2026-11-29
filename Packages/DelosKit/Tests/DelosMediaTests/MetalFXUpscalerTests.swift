import Foundation
import Metal
import Testing
@testable import DelosMedia

/// Spatial scaler sizing, fallback and GPU reconstruction for SDR and HDR input formats.
@Suite struct MetalFXUpscalerTests {
    // MARK: Sizes and modes

    @Test func theScalerOutputEnlargesTheStreamByOneFactor() {
        let any: ClosedRange<Float> = 1...Float.greatestFiniteMagnitude
        // 1080p into 1440p: 4/3 on both axes
        #expect(MetalUpscaler.scalerOutput(input: (1920, 1080), target: (2560, 1440), scales: any)! == (2560, 1440))
        // A wider picture (Stretch): the smaller factor, the aspect ratio kept; the presentation stretches the rest
        #expect(MetalUpscaler.scalerOutput(input: (1920, 1080), target: (3840, 1600), scales: any)! == (2844, 1600))
        // MetalFX only enlarges: a stream as large as the picture or larger, or a factor below the scaler's smallest, has none
        #expect(MetalUpscaler.scalerOutput(input: (1920, 1080), target: (1920, 1080), scales: any) == nil)
        #expect(MetalUpscaler.scalerOutput(input: (3840, 2160), target: (1920, 1080), scales: any) == nil)
        #expect(MetalUpscaler.scalerOutput(input: (0, 0), target: (100, 100), scales: any) == nil)
    }

    @Test func withoutMetalFXEveryModeFallsBackToSharpenOnly() {
        #expect(MetalFXSupport.none.effectiveMode(.spatial) == .sharpen)
        #expect(MetalFXSupport.none.effectiveMode(.sharpen) == .sharpen)
        let spatialOnly = MetalFXSupport.scalers(spatial: true)
        #expect(spatialOnly.effectiveMode(.spatial) == .spatial && spatialOnly.effectiveMode(.sharpen) == .sharpen)
        #expect(MetalFXSupport.probe(nil) == .none)
    }


    @Test(.enabled(if: MetalFXSupport.system.spatial))
    func spatialUpscalesOnThisGPU() throws {
        let drawer = try UpscalerGPU.drawer()
        let picture = ReferenceImage.pattern(width: 128, height: 72)
        let flat = ReferenceImage.uniform(SIMD4(0.3, 0.6, 0.2, 1), width: 128, height: 72)
        let bilinear = ReferenceImage(width: 256, height: 144) { x, y in picture.sample((Float(x) + 0.5) / 256, (Float(y) + 0.5) / 144) }
        // 8-bit SDR and the half floats of 10-bit streams.
        for format in [MTLPixelFormat.rgba8Unorm, .rgba16Float] {
            let upscaler = MetalUpscaler(cache: drawer.cache, support: .system)
            for (image, reference) in [(flat, ReferenceImage.uniform(SIMD4(0.3, 0.6, 0.2, 1), width: 256, height: 144)), (picture, bilinear)] {
                let source = try sourceTexture(image, format: format, drawer: drawer)
                let command = try #require(drawer.queue.makeCommandBuffer())
                let made = try #require(upscaler.upscale(
                    source: source, mode: .spatial, presentation: (256, 144), supersamplingLevel: 1,
                    commandBuffer: command))
                #expect(made.texture.width == 256 && made.texture.height == 144 && made.sharpenAtPresentation)
                #expect(made.dimensions.internalWidth == 256 && !made.dimensions.isSupersampling)
                let readable = try UpscalerGPU.target(drawer.device, width: 256, height: 144)
                #expect(upscaler.present(
                    made, sharpness: 0, into: readable, viewport: nil, crop: MetalPipelineCache.wholePicture,
                    commandBuffer: command))
                command.commit()
                command.waitUntilCompleted()
                #expect(command.status == .completed && command.error == nil)
                let output = UpscalerGPU.read(readable)
                #expect(output.pixels.allSatisfy { p in (0..<3).allSatisfy { p[$0] >= 0 && p[$0] <= 1 && !p[$0].isNaN } })
                #expect(UpscalerGPU.meanDifference(output, reference) < 0.05, "\(format.rawValue)")
            }
        }
    }


    /// `image` as the scalers' colour input (``MetalUpscaler/sourceUsage``) in `format`.
    private func sourceTexture(_ image: ReferenceImage, format: MTLPixelFormat, drawer: MetalFrameDrawer) throws -> any MTLTexture {
        let plain = try image.texture(drawer.device)
        let source = try #require(drawer.cache.texture(format, width: image.width, height: image.height, usage: MetalUpscaler.sourceUsage))
        let command = try #require(drawer.queue.makeCommandBuffer())
        #expect(drawer.cache.draw(
            "casFragment", into: source, textures: [plain], uniforms: CASUniforms(sampled: (image.width, image.height), strength: 0),
            commandBuffer: command))
        command.commit()
        command.waitUntilCompleted()
        return source
    }
}
