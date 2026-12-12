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

    static let net = try! NacreNet.shipped()

    @Test(arguments: [(122, 90), (92, 68), (61, 45), (40, 30)])
    func theKernelsMatchTheReferenceWithFloatIntermediates(width: Int, height: Int) throws {
        // Twice, 1.5 times, the stream's own size and smaller; float pictures throughout, as the reference computes; the net's
        // bit-rate input at both ends of its range and a usual stream's
        let stream = Self.filterPicture(Self.picture)
        for (sharpness, hdr, qn): (Float, Bool, Float) in [
            (0, false, PearlQuality.usual), (0.5, false, -1.5), (1, false, 1.5), (1, true, PearlQuality.usual), (0, true, -1.5),
        ] {
            let gpu = try Self.upscale(
                Self.picture, format: .rgba32Float, width: width, height: height, sharpness: sharpness, hdr: hdr, qn: qn)
            let cpu = Self.referenceImage(PearlFilter.run(stream, width, height, sharpness, Self.net, hdr, qn))
            let largest = UpscalerGPU.difference(gpu, cpu)
            print("PearlTests whole \(width)x\(height) Sharpness \(Int(sharpness * 100)) HDR \(hdr) qn \(qn): largest \(largest)")
            // The kernels' last-bit differences reach the upscale, whose edge-length ratios of near-equal neighbours magnify
            // them (Android's GLES upscale against its reference: 1.3e-4; with the net 0.006 code values; gq1 on the Mac's
            // OpenGL with float textures at 0.01-0.3 bpp: 0.053 code values). The starved end (qn -1.5) smooths most and
            // leaves the flattest neighbours: 1.7e-3 there at 122x90, every kernel on its own within 2e-5. Nacre told these
            // outputs are the smallest screen (on -2) smooths SDR at Sharpness 0 as much: 2.4e-3 at 122x90 (2026-12-13)
            let bound: Float = qn < -1 || (sharpness == 0 && !hdr) ? 2.5e-3 : 5e-4
            #expect(largest < bound, "\(width)x\(height) at \(sharpness), HDR \(hdr), qn \(qn): largest \(largest)")
        }
    }

    @Test(arguments: [MTLPixelFormat.rgba8Unorm, .rgba16Float])
    func theAppsFormatsMatchTheReferenceStoredTheSameWay(format: MTLPixelFormat) throws {
        // The app's 8-bit SDR and ten-bit pictures: the stream, the deblocked, smoothed and detailed pictures and the output
        // are stored in the stream's format and the net's raw parameters in half floats, so the reference rounds its steps'
        // pictures as those formats hold them (the means are float textures)
        func stored(_ p: PearlFilter.Picture) -> PearlFilter.Picture {
            var copy = p
            copy.planes = p.planes.map { plane in
                plane.map { format == .rgba16Float ? Float(Float16($0)) : (min(max($0, 0), 1) * 255).rounded() / 255 }
            }
            return copy
        }
        let stream = stored(Self.filterPicture(Self.picture))
        let deblocked = stored(PearlFilter.deblock(stream))
        let z = Self.net.heads(
            NacreNet.features(deblocked, false), NacreNet.half(stream.width), NacreNet.half(stream.height),
            PearlQuality.usual, NacreNet.sn(90, stream.height), NacreNet.on(90)
        ).map { $0.map { Float(Float16($0)) } }
        for sharpness: Float in [0, 1] {
            let gpu = try Self.upscale(
                Self.picture, format: format, width: 122, height: 90, sharpness: sharpness, hdr: false, qn: PearlQuality.usual)
            let p = NacreNet.params(z, stream.width, stream.height, sharpness)
            let detailed = stored(PearlFilter.detail(stored(PearlFilter.smooth(stream, deblocked, p)), p))
            let cpu = Self.referenceImage(stored(PearlFilter.upscale(detailed, 122, 90)))
            let psnr = Self.psnr(gpu, cpu)
            print("PearlTests format \(format.rawValue) Sharpness \(Int(sharpness * 100)): \(psnr) dB")
            #expect(psnr >= 55, "\(format.rawValue) at \(sharpness): \(psnr) dB")
            // The comparison can fail: the plain bilinear picture is far from the reference
            let bilinear = ReferenceImage(width: 122, height: 90) { x, y in
                Self.picture.sample((Float(x) + 0.5) / 122, (Float(y) + 0.5) / 90)
            }
            #expect(Self.psnr(bilinear, cpu) < 45)
        }
    }

    @Test(arguments: [(61, 45), (23, 17), (9, 6), (3, 2)])
    func eachKernelMatchesItsStepAtOddSizes(width: Int, height: Int) throws {
        // The stream's sizes off the 4 px grid of the clarity's mean (floor(w/4) x floor(h/4), the last rows and columns left
        // out, at least 1 x 1) and off the net's 2 x 2 blocks and its tiles (the half size rounded up); each kernel on the
        // GPU's result of the one before it, against its step on the reference's
        let image = ReferenceImage(width: width, height: height) { x, y in Self.picture.texel(x, y) }
        let drawer = try UpscalerGPU.drawer()
        let kernels = MetalPearl.kernels(cache: drawer.cache, net: Self.net)
        let weights = try #require(MetalPearl.weights(device: drawer.device, net: Self.net))
        let stream = (width: width, height: height), half = (width: NacreNet.half(width), height: NacreNet.half(height))
        let means = PearlFilter.Mip.size(width: width, height: height, level: PearlFilter.clarityLevel)
        #expect(means.width == max(1, width / 4) && means.height == max(1, height / 4))
        func texture(_ format: MTLPixelFormat, _ size: (width: Int, height: Int)) throws -> any MTLTexture {
            try Self.readableTexture(drawer.device, format: format, width: size.width, height: size.height)
        }
        let source = try image.texture(drawer.device, format: .rgba32Float)
        let deblocked = try texture(.rgba32Float, stream), deblockedMean = try texture(.r32Float, means)
        let layers = try (0..<4).map { _ in try texture(.rgba32Float, half) }
        let mixing = try texture(.rg32Float, half), strengths = try texture(.rgba32Float, half)
        let residual = try texture(.rgba32Float, half)
        let smoothed = try texture(.rgba32Float, stream), smoothedMean = try texture(.r32Float, means)
        // The steps' inputs, unused without the stream's quantiser (the CDEF codes, the previous picture, the change, the luma)
        let codes = try texture(.r8Uint, (1, 1)), previous = try texture(.rgba32Float, stream)
        let change = try texture(.r32Float, means), luma = try texture(.r32Float, stream)
        let picture = Self.filterPicture(image)
        let cpuDeblocked = PearlFilter.deblock(picture)
        // The net at both ends of the bit-rate input, scale 1.5x
        let sn = NacreNet.sn(height * 3 / 2, height), on = NacreNet.on(height * 3 / 2)
        for (sharpness, qn): (Float, Float) in [(0, -1.5), (1, 1.5), (0, 0)] {
            let detailed = try texture(.rgba32Float, stream)
            let l1Bias = Self.net.l1Bias(qn, sn, on)
            let command = try #require(drawer.queue.makeCommandBuffer())
            let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
            #expect(kernels.dispatch(
                "pearlDeblock", textures: [source, deblocked, deblockedMean], uniforms: Float(1), size: stream,
                group: MetalPearl.tile, encoder: encoder))
            l1Bias.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 2) }
            #expect(kernels.dispatch(
                "pearlNetFeatures", textures: [deblocked, deblockedMean, layers[0], layers[1]], uniforms: Float(1),
                buffer: weights, size: half, encoder: encoder))
            #expect(kernels.dispatch(
                "pearlNetContext", textures: [layers[0], layers[1], layers[2], layers[3]], buffer: weights, size: half,
                encoder: encoder))
            #expect(kernels.dispatch(
                "pearlNetHeads", textures: [layers[2], layers[3], mixing, strengths, residual], buffer: weights, size: half,
                encoder: encoder))
            #expect(kernels.dispatch(
                "pearlSmooth", textures: [source, deblocked, mixing, smoothed, smoothedMean, codes], uniforms: Float(0),
                size: stream, group: MetalPearl.tile, encoder: encoder))
            let uniforms = MetalPearl.DetailUniforms(
                sharpness: sharpness, qpScale: 1, debandThreshold: 0, stillBlend: 0, stillT: 0, writeLuma: 0)
            #expect(kernels.dispatch(
                "pearlDetail", textures: [smoothed, smoothedMean, strengths, residual, detailed, previous, change, luma],
                uniforms: uniforms, size: stream, encoder: encoder))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed)

            // Each kernel against its step on the GPU's result of the kernels before it
            let gpuDeblocked = Self.filterPicture(Self.read(deblocked))
            let deblockError = UpscalerGPU.difference(Self.read(deblocked), Self.referenceImage(cpuDeblocked))
            let meanError = Self.largest(
                Self.floats(deblockedMean, 1), PearlFilter.Mip.of(gpuDeblocked, PearlFilter.clarityLevel).luma)
            let z = Self.net.heads(NacreNet.features(gpuDeblocked, true), half.width, half.height, qn, sn, on)
            let heads = (Self.floats(mixing, 2), Self.floats(strengths, 4), Self.floats(residual, 4))
            var gpuZ = z
            for i in 0..<(half.width * half.height) {
                for k in 0..<2 { gpuZ[k][i] = heads.0[2 * i + k] }
                for k in 0..<3 { gpuZ[2 + k][i] = heads.1[4 * i + k] }
                for k in 0..<4 { gpuZ[5 + k][i] = heads.2[4 * i + k] }
            }
            let netError = zip(z, gpuZ).map { Self.largest($0, $1) }.max() ?? .infinity
            let p = NacreNet.params(gpuZ, width, height, sharpness)
            let smoothError = UpscalerGPU.difference(
                Self.read(smoothed), Self.referenceImage(PearlFilter.smooth(picture, gpuDeblocked, p)))
            let gpuSmoothed = Self.filterPicture(Self.read(smoothed))
            let smoothMeanError = Self.largest(
                Self.floats(smoothedMean, 1), PearlFilter.Mip.of(gpuSmoothed, PearlFilter.clarityLevel).luma)
            let detailError = UpscalerGPU.difference(Self.read(detailed), Self.referenceImage(PearlFilter.detail(gpuSmoothed, p)))
            print("PearlTests \(width)x\(height) Sharpness \(Int(sharpness * 100)) qn \(qn): deblock \(deblockError), mean \(meanError), "
                + "net \(netError), smooth \(smoothError), mean \(smoothMeanError), detail \(detailError)")
            #expect(deblockError < 1e-6 && meanError < 1e-6 && smoothMeanError < 1e-6,
                    "\(width)x\(height): deblock \(deblockError), means \(meanError) \(smoothMeanError)")
            #expect(netError < 1e-4 && smoothError < 1e-5 && detailError < 1e-5,
                    "\(width)x\(height) at \(sharpness): net \(netError), smooth \(smoothError), detail \(detailError)")
        }
    }

    /// Three pictures in a row through Pearl's steps (as Android's `tools/pearl/check_glsl.py` runs them): a picture, the
    /// same with its right half moved 3 px right (and softened, so the history holds more detail to carry) and that motion in
    /// DELOS Tide's field, and Tide's redraw of it (the carry without motion); the stream's mean Qstep 20. `tuning`: the steps' strengths; the outputs of the kernels and of
    /// ``PearlSteps/frame(_:_:_:_:_:_:_:_:_:_:_:_:_:_:)``, float pictures throughout.
    static func stepsFrames(
        width: Int, height: Int, tuning: PearlSteps.Tuning, hdr: Bool = false, qstep: Float = 0
    ) throws -> [(gpu: ReferenceImage, cpu: ReferenceImage)] {
        let drawer = try UpscalerGPU.drawer()
        let pearl = MetalPearl(cache: drawer.cache, tuning: tuning)
        let first = Self.picture
        let moved = ReferenceImage(width: first.width, height: first.height) { x, y in
            x >= first.width / 2
                ? (first.texel(max(first.width / 2, x - 3), y) + first.texel(max(first.width / 2, x - 4), y)) / 2
                : first.texel(x, y)
        }
        // The field: 8 x 6 cells of Tide's luma pixels, scaled 1:1 to stream pixels; the right half's content was 3 px left
        let cells = (width: 8, height: 6)
        let field = try Self.readableTexture(drawer.device, format: .rg32Float, width: cells.width, height: cells.height)
        let vectors = (0..<(cells.width * cells.height)).flatMap { i -> [Float] in
            (i % cells.width) >= cells.width / 2 ? [-3, 0] : [0, 0]
        }
        field.replace(region: MTLRegionMake2D(0, 0, cells.width, cells.height), mipmapLevel: 0, withBytes: vectors,
                      bytesPerRow: cells.width * 8)
        let w = first.width, h = first.height
        // pearlCarry's vector per pixel: its cell's, rounded to whole pixels
        var vx = [Int](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let cx = min(cells.width - 1, Int((Float(x) + 0.5) * Float(cells.width) / Float(w)))
                let cy = min(cells.height - 1, Int((Float(y) + 0.5) * Float(cells.height) / Float(h)))
                vx[y * w + x] = Int((vectors[(cy * cells.width + cx) * 2] + 0.5).rounded(.down))
            }
        }
        let zero = [Int](repeating: 0, count: w * h)
        var history = PearlSteps.History()
        var results: [(gpu: ReferenceImage, cpu: ReferenceImage)] = []
        for (n, (image, motion)) in [(first, nil), (moved, Optional(vx)), (moved, Optional(zero))].enumerated() {
            var frame = MetalPearl.Frame(meanQstep: 20, qstep: qstep, tide: true)
            if n == 1 {
                frame.motion = field
                frame.motionScale = SIMD2(1, 1)
            }
            frame.samePicture = n == 2
            let source = try image.texture(drawer.device, format: .rgba32Float)
            let output = try readableTexture(drawer.device, format: .rgba32Float, width: width, height: height)
            let command = try #require(drawer.queue.makeCommandBuffer())
            let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
            #expect(pearl.encode(source: source, into: output, sharpness: 0.5, hdr: hdr, qn: PearlQuality.usual, frame: frame,
                                 encoder: encoder))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed && command.error == nil)
            let cpu = PearlSteps.frame(
                Self.filterPicture(image), width, height, 0.5, Self.net, hdr, PearlQuality.usual, 20, qstep, &history,
                motion.map { $0 }, motion.map { _ in zero }, n, tuning)
            results.append((read(output), Self.referenceImage(cpu)))
        }
        return results
    }

    @Test(arguments: [(122, 90), (61, 45), (40, 30)])
    func theStepKernelsMatchTheReference(width: Int, height: Int) throws {
        // Every step the app runs (CDEF, still blend, carry with and without motion), against the CPU reference over the
        // same three pictures; the stream-size history stays the GPU's own
        for hdr in [false, true] {
            let frames = try Self.stepsFrames(width: width, height: height, tuning: PearlSteps.Tuning(), hdr: hdr)
            for (n, pair) in frames.enumerated() {
                let largest = UpscalerGPU.difference(pair.gpu, pair.cpu)
                print("PearlTests steps \(width)x\(height) HDR \(hdr) picture \(n): largest \(largest)")
                #expect(largest < 5e-4, "\(width)x\(height) HDR \(hdr) picture \(n): largest \(largest)")
            }
            // The comparison can fail: the steps changed the pictures (the CDEF the first, the carry the second)
            let plain = Self.referenceImage(PearlFilter.run(
                Self.filterPicture(Self.picture), width, height, 0.5, Self.net, hdr, PearlQuality.usual))
            var noCarry = PearlSteps.Tuning()
            noCarry.carry = 0
            let uncarried = try Self.stepsFrames(width: width, height: height, tuning: noCarry, hdr: hdr)
            #expect(UpscalerGPU.difference(frames[0].cpu, plain) > 0.5 / 255)
            #expect(UpscalerGPU.difference(frames[1].cpu, uncarried[1].cpu) > 0.5 / 255)
        }
    }

    @Test func theStepsSwitchedOffInTheAppMatchTheReferenceWhenOn() throws {
        // Deband (k 3), grain (2/255) and the QP gate scaling (exponent 1, the picture's Qstep 28) on: the deband's
        // threshold test tips where the GPU's bilinear taps differ in the last bits (Android: 2.1 code values in single
        // pixels, a mean of 0.0003), so single pixels may move by a few code values; the mean stays tiny
        var all = PearlSteps.Tuning()
        all.deband = 3
        all.grain = 2 / 255
        all.qpGateExp = 1
        for (n, pair) in try Self.stepsFrames(width: 92, height: 68, tuning: all, qstep: 28).enumerated() {
            let differences = zip(pair.gpu.pixels, pair.cpu.pixels).map { p, q in
                max(abs(p.x - q.x), abs(p.y - q.y), abs(p.z - q.z))
            }
            let largest = differences.max() ?? .infinity, mean = differences.reduce(0, +) / Float(differences.count)
            print("PearlTests every step on, picture \(n): largest \(largest * 255), mean \(mean * 255) code values")
            #expect(largest < 4 / 255 && mean < 0.05 / 255, "picture \(n): largest \(largest * 255), mean \(mean * 255)")
        }
    }

    /// A float texture's values of `channels` channels, pixel by pixel.
    static func floats(_ texture: any MTLTexture, _ channels: Int) -> [Float] {
        var values = [Float](repeating: 0, count: texture.width * texture.height * channels)
        values.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: texture.width * 4 * channels,
                             from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return values
    }

    static func largest(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? zip(a, b).map { abs($0 - $1) }.max() ?? 0 : .infinity
    }

    @Test func theUpscalerRunsPearlAtTheInternalSize() throws {
        let drawer = try UpscalerGPU.drawer()
        let upscaler = MetalUpscaler(cache: drawer.cache)
        let source = try #require(drawer.cache.texture(.rgba8Unorm, width: 40, height: 24, usage: MetalUpscaler.sourceUsage))
        let command = try #require(drawer.queue.makeCommandBuffer())
        // A stream at the picture's size supersamples (4/3 at level 1)
        let native = try #require(upscaler.upscale(
            source: source, mode: .pearl, presentation: (40, 24), supersamplingLevel: 1, sharpness: 0, hdr: false,
            qn: PearlQuality.usual, commandBuffer: command))
        #expect(native.texture.width == 52 && native.texture.height == 32)
        #expect(native.dimensions.isSupersampling)
        // A larger picture: the picture's size
        let upscaled = try #require(upscaler.upscale(
            source: source, mode: .pearl, presentation: (100, 60), supersamplingLevel: 2, sharpness: 1, hdr: true,
            qn: PearlQuality.usual, commandBuffer: command))
        #expect(upscaled.texture.width == 100 && upscaled.texture.height == 60 && !upscaled.dimensions.isSupersampling)
        // Sharpen only keeps the stream's picture
        let sharpen = try #require(upscaler.upscale(
            source: source, mode: .sharpen, presentation: (100, 60), supersamplingLevel: 2, sharpness: 1, hdr: false,
            qn: PearlQuality.usual, commandBuffer: command))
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
        #expect(MetalPearl(cache: drawer.cache).encode(source: source, into: output, sharpness: 1, hdr: false, qn: PearlQuality.usual,
                                                         encoder: encoder))
        encoder.endEncoding()
        let drawing = try #require(timer.end())
        command.commit()
        command.waitUntilCompleted()
        // The compute pass is (nearly) the whole command buffer: its time is in the same seconds as the buffer's
        let pearl = try #require(timer.times(of: drawing)?[.pearl]), buffer = command.gpuEndTime - command.gpuStartTime
        #expect(pearl > 0.5 * buffer && pearl <= buffer + 1e-4, "pearl \(pearl) s, buffer \(buffer) s")
    }

    /// DELOS Pearl's picture of `image`, uploaded in `format` (its intermediates and output then have that format), at
    /// `width` × `height` and the Sharpness `sharpness` (0–1); `hdr`: as HDR video.
    static func upscale(
        _ image: ReferenceImage, format: MTLPixelFormat, width: Int, height: Int, sharpness: Float, hdr: Bool, qn: Float
    ) throws -> ReferenceImage {
        let drawer = try UpscalerGPU.drawer()
        let source = try image.sourceTexture(drawer.device, format: format)
        let output = try readableTexture(drawer.device, format: format, width: width, height: height)
        let command = try #require(drawer.queue.makeCommandBuffer())
        let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
        #expect(MetalPearl(cache: drawer.cache).encode(
            source: source, into: output, sharpness: sharpness, hdr: hdr, qn: qn, encoder: encoder))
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
