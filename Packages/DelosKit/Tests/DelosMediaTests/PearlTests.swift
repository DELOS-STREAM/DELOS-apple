import Foundation
import Metal
import Testing
@testable import DelosMedia

/// DELOS Pearl on the GPU against ``PearlReference``, the network evaluated on the CPU from the network file itself.
@Suite struct PearlTests {
    let reference: PearlReference
    let picture = ReferenceImage.pattern(width: 40, height: 24)

    init() throws {
        reference = try PearlReference()
    }

    @Test func theReferenceReadsEveryPassOfTheNetworkFile() {
        // Feature maps 1-2, mappings 1_1-4_2, sub-band residuals 1-2, the sub-pixel convolution; the aggregation saves nothing
        #expect(reference.passes.map(\.save) == [
            "FEATURE1", "FEATURE2", "MODEL21", "MODEL22", "MODEL1", "MODEL2", "MODEL21", "MODEL22", "MODEL1", "MODEL2",
            "RES1", "RES2", "SUBCONV1",
        ])
        #expect(reference.passes[0].taps.count == 25 && reference.passes[2].taps.count == 18)
        #expect(reference.passes.last?.prelu == nil && reference.passes[10].taps.last?.weights.isEmpty == true)
    }

    @Test(arguments: [MTLPixelFormat.rgba8Unorm, .rgba16Float])
    func pearlMatchesTheNetworkOnTheCPU(format: MTLPixelFormat) throws {
        let stored = format == .rgba16Float ? picture.halfPrecision : picture
        // Twice the stream (the network's own grid), between, and smaller than the stream
        for (width, height) in [(80, 48), (60, 36), (32, 20)] {
            let gpu = try Self.upscale(picture, format: format, width: width, height: height)
            let cpu = reference.upscale(stored, width: width, height: height)
            // The GPU runs the passes in half precision, the reference in single precision with half-precision maps
            // (measured on an M-series Mac: at most 0.004, 0.0006 on average)
            let largest = UpscalerGPU.difference(gpu, cpu), mean = UpscalerGPU.meanDifference(gpu, cpu)
            #expect(largest < 0.006 && mean < 0.001, "\(format.rawValue) \(width)x\(height): largest \(largest), mean \(mean)")
            // The comparison can fail: the plain bilinear picture (no network, no sharpening) is far from both
            let bilinear = ReferenceImage(width: width, height: height) { x, y in
                stored.sample((Float(x) + 0.5) / Float(width), (Float(y) + 0.5) / Float(height))
            }
            #expect(UpscalerGPU.meanDifference(bilinear, cpu) > 10 * mean)
        }
    }

    @Test func theUpscalerRunsPearlAtTheInternalSize() throws {
        let drawer = try UpscalerGPU.drawer()
        // DELOS Pearl needs no MetalFX
        let upscaler = MetalUpscaler(cache: drawer.cache, support: .none)
        let source = try #require(drawer.cache.texture(.rgba8Unorm, width: 40, height: 24, usage: MetalUpscaler.sourceUsage))
        let command = try #require(drawer.queue.makeCommandBuffer())
        // A stream at the picture's size supersamples (4/3 at level 1)
        let native = try #require(upscaler.upscale(
            source: source, mode: .pearl, presentation: (40, 24), supersamplingLevel: 1, commandBuffer: command))
        #expect(native.sharpenAtPresentation && native.texture.width == 52 && native.texture.height == 32)
        #expect(native.dimensions.isSupersampling)
        // A larger picture: the picture's size
        let upscaled = try #require(upscaler.upscale(
            source: source, mode: .pearl, presentation: (100, 60), supersamplingLevel: 2, commandBuffer: command))
        #expect(upscaled.texture.width == 100 && upscaled.texture.height == 60 && !upscaled.dimensions.isSupersampling)
        // Sharpen only keeps the stream's picture
        let sharpen = try #require(upscaler.upscale(
            source: source, mode: .sharpen, presentation: (100, 60), supersamplingLevel: 2, commandBuffer: command))
        #expect(sharpen.texture === source && !sharpen.sharpenAtPresentation)
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
    }

    @Test func thePassTimerTimesPearlsComputePass() throws {
        let drawer = try UpscalerGPU.drawer()
        // The simulators have no timestamp counter; every Mac and device GPU the app runs on does
        guard let timer = GPUPassTimer(device: drawer.device) else { return }
        drawer.cache.passObserver = timer
        defer { drawer.cache.passObserver = drawer.passTimer }
        let source = try picture.texture(drawer.device)
        let output = try #require(drawer.cache.texture(.rgba8Unorm, width: 80, height: 48, usage: [.shaderRead, .shaderWrite]))
        let command = try #require(drawer.queue.makeCommandBuffer())
        timer.begin()
        let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
        #expect(MetalPearl(cache: drawer.cache).encode(source: source, into: output, encoder: encoder))
        encoder.endEncoding()
        let drawing = try #require(timer.end())
        command.commit()
        command.waitUntilCompleted()
        // The compute pass is (nearly) the whole command buffer: its time is in the same seconds as the buffer's
        let pearl = try #require(timer.times(of: drawing)?[.pearl]), buffer = command.gpuEndTime - command.gpuStartTime
        #expect(pearl > 0.5 * buffer && pearl <= buffer + 1e-4, "pearl \(pearl) s, buffer \(buffer) s")
    }

    @Test func thePresentationIsTheBoundedCrossFilter() throws {
        for sharpness: Float in [0, 0.5, 1] {
            let gpu = try UpscalerGPU.run(
                "presentFragment", source: picture, width: picture.width, height: picture.height,
                uniforms: SharpenUniforms(sampled: (picture.width, picture.height), strength: sharpness))
            #expect(UpscalerGPU.difference(gpu, UpscalerReference.present(picture, sharpness: sharpness)) < 2e-3)
        }
    }

    /// DELOS Pearl's picture of `image`, uploaded in `format`, at `width` × `height`.
    static func upscale(_ image: ReferenceImage, format: MTLPixelFormat, width: Int, height: Int) throws -> ReferenceImage {
        let drawer = try UpscalerGPU.drawer()
        let source = try image.sourceTexture(drawer.device, format: format)
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: height, mipmapped: false)
        description.usage = [.shaderRead, .shaderWrite]
        description.storageMode = .shared
        let output = try #require(drawer.device.makeTexture(descriptor: description))
        let pearl = MetalPearl(cache: drawer.cache)
        let command = try #require(drawer.queue.makeCommandBuffer())
        let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
        #expect(pearl.encode(source: source, into: output, encoder: encoder))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed && command.error == nil)
        return UpscalerGPU.read(output)
    }
}

extension ReferenceImage {
    /// The picture with its values rounded as a half-float texture holds them.
    var halfPrecision: ReferenceImage {
        var copy = self
        copy.pixels = pixels.map { p in SIMD4(PearlReference.half(p.x), PearlReference.half(p.y), PearlReference.half(p.z), PearlReference.half(p.w)) }
        return copy
    }

    /// The picture as a stream picture in `format` (`rgba8Unorm` or `rgba16Float`).
    func sourceTexture(_ device: any MTLDevice, format: MTLPixelFormat) throws -> any MTLTexture {
        guard format == .rgba16Float else { return try texture(device, format: format) }
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        description.usage = [.shaderRead, .renderTarget]
        description.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: description))
        let halves = pixels.flatMap { p in (0..<4).map { Float16(p[$0]) } }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: halves, bytesPerRow: width * 8)
        return texture
    }
}

extension UpscalerReference {
    /// `presentFragment` at the picture's own size, per channel.
    static func present(_ image: ReferenceImage, sharpness: Float) -> ReferenceImage {
        ReferenceImage(width: image.width, height: image.height) { x, y in
            let center = image.texel(x, y)
            guard sharpness > 0 else { return SIMD4(center.x, center.y, center.z, 1) }
            let left = image.texel(x - 1, y), right = image.texel(x + 1, y), down = image.texel(x, y - 1), up = image.texel(x, y + 1)
            var out = SIMD4<Float>(0, 0, 0, 1)
            for c in 0..<3 {
                let low = min(center[c], left[c], right[c], down[c], up[c]), high = max(center[c], left[c], right[c], down[c], up[c])
                let limit = min(0.06, (high - low) * 0.25)
                let detail = center[c] - (left[c] + right[c] + down[c] + up[c]) * 0.25
                out[c] = (center[c] + (detail * sharpness * 0.375).clamped(-limit, limit)).clamped(0, 1)
            }
            return out
        }
    }
}
