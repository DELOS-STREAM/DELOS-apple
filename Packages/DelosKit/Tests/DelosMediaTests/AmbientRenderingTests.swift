import CoreVideo
import Foundation
import Metal
import Testing
@testable import DelosMedia

/// Ambient mode on the GPU: the bars of a fitted picture are filled, the picture itself is untouched.
@Suite struct AmbientRenderingTests {
    /// A 256 × 128 picture drawn `frames` times (new frames each time) into a 256 × 256 target; its pixels, 0–1.
    private func render(
        _ pixelBuffer: CVPixelBuffer, ambient: AmbientSettings, scaleMode: VideoScaleMode = .fit, frames: Int = 1
    ) throws -> (Int, Int) -> SIMD3<Double> {
        let drawer = try #require(MetalFrameDrawer())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 256, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        for sequence in 0..<frames {
            let commandBuffer = try #require(drawer.queue.makeCommandBuffer())
            #expect(drawer.draw(
                pixelBuffer, conversion: ColorConversion(), into: target, commandBuffer: commandBuffer, scaleMode: scaleMode,
                ambient: AmbientRequest(settings: ambient, sequence: sequence)))
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            // Glow's light follows its time constants: real time passes between the frames
            if frames > 1 { Thread.sleep(forTimeInterval: 0.03) }
        }
        var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
        target.getBytes(&bytes, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0)
        return { x, y in
            let i = (y * 256 + x) * 4
            return SIMD3(Double(bytes[i + 2]), Double(bytes[i + 1]), Double(bytes[i])) / 255
        }
    }

    /// Limited-range BT.709 codes of red, and of white and black.
    private func picture(_ code: (Int, Int) -> (y: Int, cb: Int, cr: Int)) throws -> CVPixelBuffer {
        try PixelBuffers.make(
            width: 256, height: 128, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            luma: { x, y in code(x, y).y }, chroma: { x, y in let c = code(2 * x, 2 * y); return (c.cb, c.cr) })
    }

    @Test func blurFillsTheBarsWithThePictureAtItsOpacity() throws {
        let red = try picture { _, _ in (63, 102, 240) }
        let pixel = try render(red, ambient: AmbientSettings(enabled: true, style: .blur, opacity: 60, blur: 40))
        // The bars (rows 0–63 and 192–255) show the red picture at 60 %; the picture is as it was
        for (x, y) in [(128, 10), (4, 60), (250, 200), (128, 250)] {
            let p = pixel(x, y)
            #expect(abs(p.x - 0.6) < 0.05 && p.y < 0.05 && p.z < 0.05, "\(x), \(y): \(p)")
        }
        let inside = pixel(128, 128)
        #expect(inside.x > 0.95 && inside.y < 0.05)
    }

    @Test func offAndFillLeaveNoFill() throws {
        let red = try picture { _, _ in (63, 102, 240) }
        let off = try render(red, ambient: AmbientSettings(enabled: false, style: .blur, opacity: 100))
        #expect(off(128, 10) == .zero)
        // Fill covers the target: there are no bars, the picture is everywhere
        let fill = try render(red, ambient: AmbientSettings(enabled: true, style: .blur, opacity: 100), scaleMode: .fill)
        #expect(fill(128, 10).x > 0.95)
    }

    @Test func removeLetterboxingFillsTheBarsTheGameDrawsInsideItsPicture() throws {
        // Red with black rows 0–15 and 112–127 (a letterbox inside the frame), on a target of the frame's own shape
        let boxed = try picture { _, y in y < 16 || y >= 112 ? (16, 128, 128) : (63, 102, 240) }
        let drawer = try #require(MetalFrameDrawer())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 128, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        func red(_ x: Int, _ y: Int) -> Double {
            var pixel = [UInt8](repeating: 0, count: 4)
            target.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
            return Double(pixel[2]) / 255
        }
        let settings = AmbientSettings(enabled: true, style: .blur, opacity: 60, blur: 40, removeLetterbox: true)
        // A sample every interval; the cut is made once the bars held for the settling run
        for sequence in 0...(LetterboxDetector.settleSamples + 2) {
            let commandBuffer = try #require(drawer.queue.makeCommandBuffer())
            #expect(drawer.draw(
                boxed, conversion: ColorConversion(), into: target, commandBuffer: commandBuffer,
                ambient: AmbientRequest(settings: settings, sequence: sequence, reducedMotion: true)))
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            if sequence == 0 { #expect(red(128, 8) < 0.02, "the game's own bars before the cut") }
            Thread.sleep(forTimeInterval: LetterboxDetector.sampleInterval + 0.01)
        }
        // The game's bars show the fill made from the picture's part that stays (red at 60 %); the picture is untouched
        #expect(abs(red(128, 8) - 0.6) < 0.06, "\(red(128, 8))")
        #expect(abs(red(128, 120) - 0.6) < 0.06, "\(red(128, 120))")
        #expect(red(128, 64) > 0.95)
    }

    @Test func glowLightsTheBarOnlyWhereTheEdgeIsBright() throws {
        // White along the middle of the top edge, black everywhere else
        let patch = try picture { x, y in x >= 96 && x < 160 && y < 12 ? (235, 128, 128) : (16, 128, 128) }
        let pixel = try render(patch, ambient: AmbientSettings(enabled: true, style: .glow, opacity: 100, blur: 20), frames: 24)
        // Above the patch the top bar glows out to the screen's edge; its far corners and the whole bottom bar (a dark edge,
        // beyond the top lights' long reach) stay black
        #expect(pixel(128, 56).x > 0.2, "\(pixel(128, 56))")
        #expect(pixel(128, 2).x > 0.55, "\(pixel(128, 2))")
        #expect(pixel(8, 56).x < 0.02, "\(pixel(8, 56))")
        #expect(pixel(128, 200).x < 0.02, "\(pixel(128, 200))")
        #expect(pixel(128, 160).x < 0.02, "the picture itself")
    }
}
