import CoreVideo
import Foundation
import Metal
import Testing
@testable import DelosMedia

/// End-to-end flow, confidence and extrapolation measurements, not just successful GPU encoding.
@Suite(.serialized) struct TideMotionTests {
    /// Same decoded input and display size before/after flow sizing changes; excludes CPU upload and shader warm-up.
    @Test func iPadOutputGPUTime() throws {
        let drawer = try #require(MetalFrameDrawer())
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 2752, height: 2064, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        var samples: [Double] = []
        for frame in 0..<9 {
            let input = try PixelBuffers.make(
                width: 1920, height: 1080, format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                luma: { x, y in Int((value(x: x, y: y, shift: frame * 30, frame: frame,
                                          width: 1920, height: 1080, hud: true) * 255).rounded()) },
                chroma: { _, _ in (128, 128) })
            let command = try #require(drawer.queue.makeCommandBuffer())
            #expect(drawer.draw(input, conversion: ColorConversion(range: .full), into: target,
                                commandBuffer: command, generation: (1 + Double(frame) / 30, 0)))
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed)
            if frame > 1 { samples.append((command.gpuEndTime - command.gpuStartTime) * 1000) }
        }
        print("Tide iPad output=2752x2064 video=1920x1080 frames=\(samples.count) medianGPU=\(samples.sorted()[samples.count / 2])ms device=\(drawer.device.name)")
    }

    @Test func flowTexturesFollowVideoNotOutputSize() throws {
        let drawer = try #require(MetalFrameDrawer())
        let tide = MetalTide(cache: drawer.cache)
        var original: TideMotion?
        for size in [(1920, 1080), (2752, 2064), (1280, 720)] {
            let target = try #require(drawer.cache.texture(
                .bgra8Unorm, width: size.0, height: size.1, usage: [.renderTarget, .shaderRead]))
            let geometry = PictureGeometry.make(video: (1920, 1080), target: size, mode: .fit)
            let picture = try #require(tide.target(like: target, video: (1920, 1080), geometry: geometry))
            let motion = try #require(tide.motion)
            #expect(picture.width == size.0 && picture.height == size.1)
            #expect(motion.width == 960 && motion.height == 540)
            #expect(motion.motion.width == 960 && motion.motion.height == 540)
            #expect(motion.reactiveMask.width == 960 && motion.reactiveMask.height == 540)
            if let original { #expect(motion === original) } else { original = motion }
        }
    }

    @Test(arguments: [VideoScaleMode.fit, .fill, .stretch])
    func flowPixelsMapThroughViewportAndCrop(_ mode: VideoScaleMode) throws {
        let drawer = try #require(MetalFrameDrawer())
        let width = 160, height = 120
        let sourceDescription = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        sourceDescription.storageMode = .shared
        sourceDescription.usage = [.shaderRead, .renderTarget]
        let source = try #require(drawer.device.makeTexture(descriptor: sourceDescription))
        let target = try #require(drawer.device.makeTexture(descriptor: sourceDescription))
        var gradient = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let p = (y * width + x) * 4
                let value = UInt8((Double(x) / Double(width - 1) * 255).rounded())
                gradient[p] = value; gradient[p + 1] = value; gradient[p + 2] = value
            }
        }
        gradient.withUnsafeBytes {
            source.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                           withBytes: $0.baseAddress!, bytesPerRow: width * 4)
        }
        let flowDescription = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rg32Float, width: 96, height: 54, mipmapped: false)
        flowDescription.storageMode = .shared
        let flow = try #require(drawer.device.makeTexture(descriptor: flowDescription))
        // An affine field makes bilinear interpolation observable, not just constant-vector scaling.
        let vectors = (0..<(96 * 54)).map { SIMD2<Float>(-4 - Float($0 % 96) / 16, 0) }
        vectors.withUnsafeBytes {
            flow.replace(region: MTLRegionMake2D(0, 0, 96, 54), mipmapLevel: 0,
                         withBytes: $0.baseAddress!, bytesPerRow: 96 * 8)
        }
        let maskDescription = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Float, width: 96, height: 54, mipmapped: false)
        maskDescription.storageMode = .shared
        let mask = try #require(drawer.device.makeTexture(descriptor: maskDescription))
        let rejection = [Float](repeating: 0, count: 96 * 54)
        rejection.withUnsafeBytes {
            mask.replace(region: MTLRegionMake2D(0, 0, 96, 54), mipmapLevel: 0,
                         withBytes: $0.baseAddress!, bytesPerRow: 96 * 4)
        }
        let geometry = PictureGeometry.make(video: (192, 108), target: (width, height), mode: mode)
        var uniforms = TidePresentUniforms()
        uniforms.phase = 0.5
        uniforms.viewport = SIMD4(Float(geometry.viewport.originX) / Float(width),
                                  Float(geometry.viewport.originY) / Float(height),
                                  Float(geometry.viewport.width) / Float(width),
                                  Float(geometry.viewport.height) / Float(height))
        uniforms.crop = geometry.crop
        let command = try #require(drawer.queue.makeCommandBuffer())
        #expect(drawer.cache.draw("tideFragment", into: target, textures: [source, flow, mask],
                                  uniforms: uniforms, clear: true, commandBuffer: command))
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        let output = try read(target, bytesPerPixel: 4, drawer: drawer)
        for y in [4, height / 2, height - 5] {
            for x in [width / 3, width * 2 / 3] {
                let local = (Float(y) + 0.5 - Float(geometry.viewport.originY)) / Float(geometry.viewport.height)
                var expected = Float(x) / Float(width - 1)
                if local >= 0 && local <= 1 {
                    let flowUV = geometry.crop.x + (Float(x) + 0.5 - Float(geometry.viewport.originX))
                        / Float(geometry.viewport.width) * geometry.crop.z
                    let dx = -4 - (flowUV * 96 - 0.5) / 16
                    let outputPixels = dx / 96 * Float(geometry.viewport.width) / geometry.crop.z * 0.5
                    expected = (Float(x) + outputPixels) / Float(width - 1)
                }
                #expect(abs(Float(output[(y * width + x) * 4]) / 255 - expected) < 0.008)
            }
        }
    }

    @Test(arguments: [640, 1920], [8, 30, 40])
    func texturedCameraPan(width: Int, pan: Int) throws {
        try measure(width: width, pan: pan, hud: false)
    }

    @Test(arguments: [640, 1920])
    func stationaryHUDOverCameraPan(width: Int) throws {
        try measure(width: width, pan: 30, hud: true)
    }

    private func measure(width: Int, pan: Int, hud: Bool) throws {
        let height = width * 9 / 16
        let drawer = try #require(MetalFrameDrawer())
        let tide = MetalTide(cache: drawer.cache)
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        let upload = try #require(drawer.device.makeTexture(descriptor: description))
        let geometry = PictureGeometry.make(video: (width, height), target: (width, height), mode: .stretch)
        let picture = try #require(tide.target(like: target, video: (width, height), geometry: geometry))
        let lumaDescription = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        lumaDescription.storageMode = .shared
        lumaDescription.usage = .shaderRead
        let luma = try #require(drawer.device.makeTexture(descriptor: lumaDescription))
        var gpuSamples: [Double] = []
        let lastFrame = 4
        for frame in 0...lastFrame {
            let pixels = pixels(width: width, height: height, shift: frame * pan, frame: frame, hud: hud)
            pixels.withUnsafeBytes {
                upload.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                               withBytes: $0.baseAddress!, bytesPerRow: width * 4)
            }
            let lumaPixels = stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
            lumaPixels.withUnsafeBytes {
                luma.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                             withBytes: $0.baseAddress!, bytesPerRow: width)
            }
            let command = try #require(drawer.queue.makeCommandBuffer())
            let copy = try #require(command.makeBlitCommandEncoder())
            copy.copy(from: upload, to: picture)
            copy.endEncoding()
            #expect(tide.real(luma: luma, range: SIMD2(0, 1), timestamp: 1 + Double(frame) / 30,
                              hdr: false, commandBuffer: command))
            #expect(tide.present(into: target, phase: 0.5, commandBuffer: command))
            command.commit()
            command.waitUntilCompleted()
            #expect(command.status == .completed)
            if frame > 0 { gpuSamples.append((command.gpuEndTime - command.gpuStartTime) * 1000) }
        }
        let motion = try #require(tide.motion)
        let flow = try read(motion.motion, bytesPerPixel: 4, drawer: drawer)
        let reactive = try read(motion.reactiveMask, bytesPerPixel: 2, drawer: drawer)
        let generated = try read(target, bytesPerPixel: 4, drawer: drawer)
        var confident = 0, count = 0
        var magnitude: Double = 0, hudError: Double = 0
        var hudCount = 0
        var errors = [Double](repeating: 0, count: pan + 1)
        var disocclusionError: Double = 0, disocclusionCount = 0
        let gpu = gpuSamples.sorted()[gpuSamples.count / 2]
        let shift = lastFrame * pan
        // Newly revealed pixels have no correspondence and must keep the current real picture.
        for y in stride(from: 48, to: height - 48, by: 3) {
            for x in 0..<pan {
                let output = Double(generated[(y * width + x) * 4]) / 255
                disocclusionError += abs(output - value(x: x, y: y, shift: shift, frame: lastFrame, width: width, height: height, hud: false))
                disocclusionCount += 1
            }
        }
        // Ignore the newly revealed border, but retain texture, compression noise and all motion layers.
        for y in stride(from: 48, to: height - 48, by: 3) {
            for x in stride(from: 80, to: width - 80, by: 3) {
                let p = y * width + x
                let output = Double(generated[p * 4]) / 255
                if hud && isHUD(x: x, y: y, width: width, height: height) {
                    hudError += abs(output - value(x: x, y: y, shift: shift, frame: lastFrame, width: width, height: height, hud: true))
                    hudCount += 1
                    continue
                }
                // Keep the HUD's disocclusion footprint out of the background's translation score.
                if hud && x > width / 3 - 48 && x < width * 2 / 3 + pan + 48 && y < height / 3 + 48 { continue }
                let fp = (y * motion.height / height) * motion.width + x * motion.width / width
                let dx = Double(Float16(bitPattern: UInt16(flow[fp * 4]) | UInt16(flow[fp * 4 + 1]) << 8))
                    * Double(width) / Double(motion.width)
                let dy = Double(Float16(bitPattern: UInt16(flow[fp * 4 + 2]) | UInt16(flow[fp * 4 + 3]) << 8))
                    * Double(height) / Double(motion.height)
                let rejection = Float(Float16(bitPattern: UInt16(reactive[fp * 2]) | UInt16(reactive[fp * 2 + 1]) << 8))
                if rejection < 0.5 { confident += 1 }
                magnitude += hypot(dx, dy)
                count += 1
                for extra in 0...pan {
                    let expected = value(x: x, y: y, shift: shift + extra, frame: lastFrame, width: width, height: height, hud: false)
                    errors[extra] += abs(output - expected)
                }
            }
        }
        let advance = try #require(errors.indices.min(by: { errors[$0] < errors[$1] }))
        let confidence = Double(confident) / Double(count)
        let meanMotion = magnitude / Double(count)
        let hudMAE = hudCount > 0 ? hudError / Double(hudCount) : 0
        let disocclusionMAE = disocclusionError / Double(disocclusionCount)
        print("TideMotion width=\(width) pan=\(pan) hud=\(hud) advance=\(advance) confidence=\(confidence) motion=\(meanMotion) gpu=\(gpu)ms hudMAE=\(hudMAE) disocclusionMAE=\(disocclusionMAE)")
        #expect(abs(Double(advance) - Double(pan) * 0.5) <= 2)
        #expect(confidence > 0.65)
        #expect(abs(meanMotion - Double(pan)) < Double(pan) * 0.2 + 1)
        #expect(hudMAE < 0.025)
        #expect(disocclusionMAE < 0.025)
    }

    private func read(_ texture: any MTLTexture, bytesPerPixel: Int, drawer: MetalFrameDrawer) throws -> [UInt8] {
        let stride = (texture.width * bytesPerPixel + 255) / 256 * 256
        let buffer = try #require(drawer.device.makeBuffer(length: stride * texture.height, options: .storageModeShared))
        let command = try #require(drawer.queue.makeCommandBuffer())
        let copy = try #require(command.makeBlitCommandEncoder())
        copy.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: stride, destinationBytesPerImage: stride * texture.height)
        copy.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        let bytes = buffer.contents().assumingMemoryBound(to: UInt8.self)
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * bytesPerPixel)
        for y in 0..<texture.height {
            result.withUnsafeMutableBytes { destination in
                destination.baseAddress!.advanced(by: y * texture.width * bytesPerPixel)
                    .copyMemory(from: bytes.advanced(by: y * stride), byteCount: texture.width * bytesPerPixel)
            }
        }
        return result
    }

    private func pixels(width: Int, height: Int, shift: Int, frame: Int, hud: Bool) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let v = UInt8((value(x: x, y: y, shift: shift, frame: frame, width: width, height: height, hud: hud) * 255).rounded())
                let p = (y * width + x) * 4
                pixels[p] = v; pixels[p + 1] = v; pixels[p + 2] = v
            }
        }
        return pixels
    }

    private func isHUD(x: Int, y: Int, width: Int, height: Int) -> Bool {
        x >= width / 3 && x < width * 2 / 3 && y >= height / 6 && y < height / 3
    }

    private func value(x: Int, y: Int, shift: Int, frame: Int, width: Int, height: Int, hud: Bool) -> Double {
        if hud && isHUD(x: x, y: y, width: width, height: height) {
            return ((x / 7 + y / 9) & 1) == 0 ? 0.85 : 0.12
        }
        let u = x - shift
        // Incommensurate broad scene detail, fine texture and frame-varying block/quantisation noise.
        let broad = 0.5 + 0.16 * sin(Double(u) * 0.073 + sin(Double(y) * 0.041))
            + 0.13 * cos(Double(y) * 0.097 + Double(u) * 0.037)
            + 0.09 * sin(Double(u + y) * 0.191)
        let texture = Double(hash(u / 4, y / 4) & 255) / 255 - 0.5
        let noise = Double(hash(x / 8 + frame * 17, y / 8 - frame * 13) & 255) / 255 - 0.5
        return min(0.98, max(0.02, broad + texture * 0.12 + noise * 0.025))
    }

    private func hash(_ x: Int, _ y: Int) -> UInt32 {
        var n = UInt32(truncatingIfNeeded: x) &* 0x45d9f3b ^ UInt32(truncatingIfNeeded: y) &* 0x119de1f3
        n = (n ^ (n >> 16)) &* 0x45d9f3b
        return n ^ (n >> 16)
    }
}
