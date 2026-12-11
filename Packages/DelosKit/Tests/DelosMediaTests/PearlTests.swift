import Foundation
import Metal
import Testing
@testable import DelosMedia

/// DELOS Pearl's compute kernels (``MetalPearl``) against ``PearlFilter``, their CPU reference, and Pearl in the upscaler.
@Suite struct PearlTests {
    /// A stream-like picture at a size off the block grid: 8 × 8 blocks of a starved gradient, hard and soft edges, a
    /// diagonal, black and white areas and fine noise.
    static let picture: ReferenceImage = {
        var state: UInt32 = 116
        func noise() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24) - 0.5
        }
        return ReferenceImage(width: 61, height: 45) { x, y in
            let blocks = 0.3 + 0.02 * Float(x / 8) + 0.015 * Float(y / 8)
            var rgb = SIMD3<Float>(blocks, blocks * 0.9, blocks * 1.1)
            if x > 30 { rgb = x > 44 ? SIMD3(0.1, 0.75, 0.4) : SIMD3(0.85, 0.2, 0.3) }
            if y > 30 { rgb = x + y > 60 ? SIMD3(1, 1, 1) : SIMD3(0, 0, 0) }
            if abs(x - y - 5) < 2 { rgb = SIMD3(0.9, 0.85, 0.1) }
            rgb += SIMD3(noise(), noise(), noise()) * (3 / 255)
            return SIMD4(rgb.x, rgb.y, rgb.z, 1)
        }.quantized
    }()

    static func filterPicture(_ image: ReferenceImage) -> PearlFilter.Picture {
        var p = PearlFilter.Picture(width: image.width, height: image.height)
        for y in 0..<image.height { for x in 0..<image.width { for c in 0..<3 { p.set(c, x, y, image.texel(x, y)[c]) } } }
        return p
    }

    static func referenceImage(_ p: PearlFilter.Picture) -> ReferenceImage {
        ReferenceImage(width: p.width, height: p.height) { x, y in SIMD4(p.at(0, x, y), p.at(1, x, y), p.at(2, x, y), 1) }
    }

    /// The PSNR of the RGB channels of two pictures of one size, 0–1 values.
    static func psnr(_ a: ReferenceImage, _ b: ReferenceImage) -> Double {
        let squares = zip(a.pixels, b.pixels).reduce(0.0) { sum, pair in
            let d = pair.0 - pair.1
            return sum + Double(d.x * d.x + d.y * d.y + d.z * d.z)
        }
        return 10 * log10(1 / (squares / Double(a.pixels.count * 3)))
    }

    @Test(arguments: [(122, 90), (92, 68), (61, 45), (40, 30)])
    func theKernelsMatchTheReferenceWithFloatIntermediates(width: Int, height: Int) throws {
        // Twice, 1.5 times, the stream's own size and smaller; float pictures throughout, as the reference computes
        let stream = Self.filterPicture(Self.picture)
        for sharpness: Float in [0, 0.5, 1] {
            let gpu = try Self.upscale(Self.picture, format: .rgba32Float, width: width, height: height, sharpness: sharpness)
            let cpu = Self.referenceImage(PearlFilter.run(stream, width, height, sharpness))
            let largest = UpscalerGPU.difference(gpu, cpu)
            #expect(largest < 1e-4, "\(width)x\(height) at \(sharpness): largest \(largest)")
        }
    }

    @Test(arguments: [MTLPixelFormat.rgba8Unorm, .rgba16Float])
    func theAppsFormatsMatchTheReferenceStoredTheSameWay(format: MTLPixelFormat) throws {
        // The app's 8-bit SDR and ten-bit pictures: the stream, the two intermediates and the output are stored in the
        // stream's format, so the reference rounds its steps' pictures as that format holds them
        func stored(_ p: PearlFilter.Picture) -> PearlFilter.Picture {
            var copy = p
            copy.planes = p.planes.map { plane in
                plane.map { format == .rgba16Float ? Float(Float16($0)) : (min(max($0, 0), 1) * 255).rounded() / 255 }
            }
            return copy
        }
        let stream = stored(Self.filterPicture(Self.picture))
        let upscaled = stored(PearlFilter.upscale(stored(PearlFilter.deblock(stream)), 122, 90))
        for sharpness: Float in [0, 1] {
            let gpu = try Self.upscale(Self.picture, format: format, width: 122, height: 90, sharpness: sharpness)
            let cpu = Self.referenceImage(stored(PearlFilter.sharpen(upscaled, sharpness)))
            let psnr = Self.psnr(gpu, cpu)
            #expect(psnr >= 55, "\(format.rawValue) at \(sharpness): \(psnr) dB")
            // The comparison can fail: the plain bilinear picture is far from the reference
            let bilinear = ReferenceImage(width: 122, height: 90) { x, y in
                Self.picture.sample((Float(x) + 0.5) / 122, (Float(y) + 0.5) / 90)
            }
            #expect(Self.psnr(bilinear, cpu) < 45)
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
            source: source, mode: .pearl, presentation: (40, 24), supersamplingLevel: 1, sharpness: 0, commandBuffer: command))
        #expect(native.texture.width == 52 && native.texture.height == 32 && native.presentation == "presentFragment")
        #expect(native.dimensions.isSupersampling)
        // A larger picture: the picture's size
        let upscaled = try #require(upscaler.upscale(
            source: source, mode: .pearl, presentation: (100, 60), supersamplingLevel: 2, sharpness: 1, commandBuffer: command))
        #expect(upscaled.texture.width == 100 && upscaled.texture.height == 60 && !upscaled.dimensions.isSupersampling)
        // Sharpen only keeps the stream's picture
        let sharpen = try #require(upscaler.upscale(
            source: source, mode: .sharpen, presentation: (100, 60), supersamplingLevel: 2, sharpness: 1, commandBuffer: command))
        #expect(sharpen.texture === source)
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
        let source = try Self.picture.texture(drawer.device)
        let output = try #require(drawer.cache.texture(.rgba8Unorm, width: 122, height: 90, usage: [.shaderRead, .shaderWrite]))
        let command = try #require(drawer.queue.makeCommandBuffer())
        timer.begin()
        let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
        #expect(MetalPearl(cache: drawer.cache).encode(source: source, into: output, sharpness: 1, encoder: encoder))
        encoder.endEncoding()
        let drawing = try #require(timer.end())
        command.commit()
        command.waitUntilCompleted()
        // The compute pass is (nearly) the whole command buffer: its time is in the same seconds as the buffer's
        let pearl = try #require(timer.times(of: drawing)?[.pearl]), buffer = command.gpuEndTime - command.gpuStartTime
        #expect(pearl > 0.5 * buffer && pearl <= buffer + 1e-4, "pearl \(pearl) s, buffer \(buffer) s")
    }

    /// DELOS Pearl's picture of `image`, uploaded in `format` (its intermediates and output then have that format), at
    /// `width` × `height` and the Sharpness `sharpness` (0–1).
    static func upscale(
        _ image: ReferenceImage, format: MTLPixelFormat, width: Int, height: Int, sharpness: Float
    ) throws -> ReferenceImage {
        let drawer = try UpscalerGPU.drawer()
        let source = try image.sourceTexture(drawer.device, format: format)
        let output = try readableTexture(drawer.device, format: format, width: width, height: height)
        let command = try #require(drawer.queue.makeCommandBuffer())
        let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
        #expect(MetalPearl(cache: drawer.cache).encode(source: source, into: output, sharpness: sharpness, encoder: encoder))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed && command.error == nil)
        return read(output)
    }

    static func readableTexture(_ device: any MTLDevice, format: MTLPixelFormat, width: Int, height: Int) throws -> any MTLTexture {
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        description.usage = [.shaderRead, .shaderWrite]
        description.storageMode = .shared
        return try #require(device.makeTexture(descriptor: description))
    }

    /// An `rgba8Unorm`, `rgba16Float` or `rgba32Float` texture's pixels.
    static func read(_ texture: any MTLTexture) -> ReferenceImage {
        let region = MTLRegionMake2D(0, 0, texture.width, texture.height), count = texture.width * texture.height
        switch texture.pixelFormat {
        case .rgba8Unorm:
            var bytes = [UInt8](repeating: 0, count: count * 4)
            texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: region, mipmapLevel: 0)
            return ReferenceImage(width: texture.width, height: texture.height) { x, y in
                let i = (y * texture.width + x) * 4
                return SIMD4((0..<4).map { Float(bytes[i + $0]) / 255 })
            }
        case .rgba16Float:
            var halves = [Float16](repeating: 0, count: count * 4)
            texture.getBytes(&halves, bytesPerRow: texture.width * 8, from: region, mipmapLevel: 0)
            return ReferenceImage(width: texture.width, height: texture.height) { x, y in
                let i = (y * texture.width + x) * 4
                return SIMD4((0..<4).map { Float(halves[i + $0]) })
            }
        default:
            return UpscalerGPU.read(texture)
        }
    }
}

extension ReferenceImage {
    /// The picture with its values rounded as a half-float texture holds them.
    var halfPrecision: ReferenceImage {
        var copy = self
        copy.pixels = pixels.map { p in SIMD4((0..<4).map { Float(Float16(p[$0])) }) }
        return copy
    }

    /// The picture as a stream picture in `format` (`rgba8Unorm`, `rgba16Float` or `rgba32Float`).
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
