import CoreVideo
import Foundation
import Metal
import Testing
@testable import DelosMedia

/// Sharpen only through the drawer: a picture at its own size is sharpened straight into the target, any other one by way of
/// a texture of the stream's size. Both are compared with the three passes both took before (the conversion, CAS, the
/// bilinear presentation), encoded here one by one.
@Suite struct SharpenOnlyDrawingTests {
    /// At the picture's own size, 8-bit pictures are the former ones exactly and 10-bit ones within one code value (the
    /// former ones were rounded to half floats once more); bars around the picture stay black.
    @Test(arguments: [false, true], [(64, 36), (64, 48), (80, 36)])
    func aPictureAtItsOwnSizeIsTheFormerOne(wide: Bool, view: (Int, Int)) throws {
        let rig = try SharpenRig(wide: wide)
        let picture = try rig.picture(seed: 1)
        for sharpness in [0, 60, 100] {
            let new = try rig.draw(picture, sequence: sharpness, view: view, sharpness: sharpness)
            let former = try rig.former(picture, view: view, sharpness: sharpness)
            #expect(rig.largestDifference(new, former) <= (wide ? 1 : 0))
        }
        #expect(rig.presentsApart != true)
    }

    /// Enlarged, reduced, cropped (Fill) and stretched pictures take the former passes and are the former ones exactly.
    @Test(arguments: [false, true], [
        (VideoScaleMode.fit, 128, 72), (.fit, 100, 100), (.fit, 40, 30), (.fill, 64, 72), (.fill, 100, 36), (.stretch, 70, 50),
    ])
    func aScaledOrCroppedPictureIsUnchanged(wide: Bool, placed: (mode: VideoScaleMode, width: Int, height: Int)) throws {
        let rig = try SharpenRig(wide: wide)
        let picture = try rig.picture(seed: 2), view = (placed.width, placed.height)
        let new = try rig.draw(picture, sequence: 0, view: view, scaleMode: placed.mode)
        #expect(try rig.former(picture, view: view, scaleMode: placed.mode) == new)
        #expect(rig.presentsApart != false)
    }

    /// The same frame drawn again (a resize, the end of the arrival, a new Sharpness) is that frame at every size, never
    /// the one before it.
    @Test(arguments: [false, true]) func theSameFrameDrawnAgainIsTheSamePicture(wide: Bool) throws {
        let rig = try SharpenRig(wide: wide)
        let first = try rig.picture(seed: 3), second = try rig.picture(seed: 4)
        let own = (64, 36), larger = (128, 72)
        _ = try rig.draw(first, sequence: 0, view: own)
        let once = try rig.draw(second, sequence: 1, view: own)
        #expect(try rig.draw(second, sequence: 1, view: own) == once)
        #expect(rig.drawer.lastReport?.fresh == false)
        #expect(rig.largestDifference(
            try rig.draw(second, sequence: 1, view: own, sharpness: 100), try rig.former(second, view: own, sharpness: 100)) <= 1)
        #expect(try rig.draw(second, sequence: 1, view: larger) == rig.former(second, view: larger))
        #expect(try rig.draw(second, sequence: 1, view: own) == once)

        let pose = ArrivalPose(scaleX: 1.1, scaleY: 1.1, skew: 0, warp: 0, blur: 4, chromatic: 0)
        let posed = try rig.draw(second, sequence: 1, view: own, arrival: pose)
        #expect(posed != once)
        #expect(try rig.draw(second, sequence: 1, view: own, arrival: pose) == posed)
        #expect(try rig.draw(second, sequence: 1, view: own) == once)
    }

    /// DELOS Tide keeps the sharpened picture of a frame, drawn by the former passes.
    @Test(arguments: [false, true]) func withFrameGenerationThePictureIsTheFormerOne(wide: Bool) throws {
        let rig = try SharpenRig(wide: wide)
        let picture = try rig.picture(seed: 5)
        let shown = try rig.draw(
            picture, sequence: 0, view: (64, 36), generation: .picture(TidePicture(number: 1, startedOver: true)))
        #expect(rig.largestDifference(shown, try rig.former(picture, view: (64, 36))) <= 1)
        #expect(rig.presentsApart != false)
    }
}

/// Draws 64 × 36 pictures with Sharpen only through a drawer, and by the former three passes.
final class SharpenRig {
    let drawer: MetalFrameDrawer
    private let conversion: ColorConversion
    private let wide: Bool
    private let stream = (width: 64, height: 36)
    /// Whether the last drawing had a presentation pass of its own; nil when the GPU cannot time passes.
    private(set) var presentsApart: Bool?

    /// `wide`: HDR10 pictures instead of 8-bit SDR ones.
    init(wide: Bool) throws {
        drawer = try #require(MetalFrameDrawer())
        conversion = wide ? ColorConversion(matrix: .bt2020, range: .limited, transfer: .pq, bitDepth: 10) : ColorConversion()
        self.wide = wide
    }

    /// A picture of edges and noise.
    func picture(seed: UInt32) throws -> CVPixelBuffer {
        var state = seed
        func noise(_ range: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 8) % range
        }
        let depth = wide ? 4 : 1
        return try PixelBuffers.make(
            width: stream.width, height: stream.height,
            format: wide ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            luma: { x, y in ((x / 5 + y / 7) % 2 == 0 ? 40 : 150) * depth + noise(80 * depth) },
            chroma: { _, _ in (90 * depth + noise(70 * depth), 100 * depth + noise(60 * depth)) })
    }

    func draw(
        _ picture: CVPixelBuffer, sequence: Int, view: (Int, Int), scaleMode: VideoScaleMode = .fit, sharpness: Int = 60,
        arrival: ArrivalPose? = nil, generation: TideDrawing? = nil
    ) throws -> [UInt32] {
        let target = try target(view), command = try #require(drawer.queue.makeCommandBuffer())
        let settings = UpscalerSettings(enabled: true, mode: .sharpen, sharpness: sharpness)
        #expect(drawer.draw(
            picture, conversion: conversion, into: target, commandBuffer: command, arrival: arrival, scaleMode: scaleMode,
            upscale: UpscaleRequest(settings: settings, sequence: sequence, qn: 0), generation: generation))
        let passes = drawer.lastPasses
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        presentsApart = passes.flatMap { drawer.passTimer?.times(of: $0) }.map { $0[.present] != nil }
        return words(target)
    }

    /// The conversion into an RGB texture, CAS into another one and the presentation pass, at the drawing's geometry.
    func former(
        _ picture: CVPixelBuffer, view: (Int, Int), scaleMode: VideoScaleMode = .fit, sharpness: Int = 60
    ) throws -> [UInt32] {
        let format: MTLPixelFormat = wide ? .rgba16Float : .rgba8Unorm
        let usage: MTLTextureUsage = [.renderTarget, .shaderRead]
        let source = try #require(drawer.cache.texture(format, width: stream.width, height: stream.height, usage: usage))
        let sharpened = try #require(drawer.cache.texture(format, width: stream.width, height: stream.height, usage: usage))
        let target = try target(view), command = try #require(drawer.queue.makeCommandBuffer())
        let settings = UpscalerSettings(enabled: true, mode: .sharpen, sharpness: sharpness)
        let uniforms = SharpenUniforms(sampled: stream, strength: Float(settings.effectiveSharpness) / 100)
        let geometry = PictureGeometry.make(video: stream, target: (view.0, view.1), mode: scaleMode)
        #expect(drawer.cache.draw(
            "videoFragment", into: source,
            textures: [try plane(picture, 0, wide ? .r16Unorm : .r8Unorm), try plane(picture, 1, wide ? .rg16Unorm : .rg8Unorm)],
            uniforms: conversion.uniforms, commandBuffer: command))
        #expect(drawer.cache.draw("casFragment", into: sharpened, textures: [source], uniforms: uniforms, commandBuffer: command))
        #expect(drawer.cache.draw(
            "presentFragment", into: target, textures: [sharpened], uniforms: uniforms, viewport: geometry.viewport,
            crop: geometry.crop, clear: true, commandBuffer: command))
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        return words(target)
    }

    /// The largest difference of a colour channel, in code values of the drawable's format.
    func largestDifference(_ a: [UInt32], _ b: [UInt32]) -> Int {
        let bits = wide ? 10 : 8, mask: UInt32 = (1 << UInt32(bits)) - 1
        guard a.count == b.count else { return .max }
        var largest = 0
        for (p, q) in zip(a, b) {
            for shift in [0, bits, 2 * bits] { largest = max(largest, abs(Int(p >> shift & mask) - Int(q >> shift & mask))) }
        }
        return largest
    }

    private func target(_ view: (Int, Int)) throws -> any MTLTexture {
        try UpscalerGPU.target(drawer.device, width: view.0, height: view.1, format: LayerRetagger.drawableFormat(conversion))
    }

    private func words(_ texture: any MTLTexture) -> [UInt32] {
        var words = [UInt32](repeating: 0, count: texture.width * texture.height)
        texture.getBytes(
            &words, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return words
    }

    private func plane(_ picture: CVPixelBuffer, _ index: Int, _ format: MTLPixelFormat) throws -> any MTLTexture {
        let surface = try #require(CVPixelBufferGetIOSurface(picture)?.takeUnretainedValue())
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: CVPixelBufferGetWidthOfPlane(picture, index),
            height: CVPixelBufferGetHeightOfPlane(picture, index), mipmapped: false)
        return try #require(drawer.device.makeTexture(descriptor: description, iosurface: surface, plane: index))
    }
}
