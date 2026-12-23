import CoreVideo
import Metal
import Testing
@testable import DelosMedia

/// A stream that ends with a frame still on the GPU: the frame's textures are released after everything else let their cache go.
@Suite struct HeldTexturesTests {
    @Test func theTexturesOutliveTheRendererThatMadeThem() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let attributes = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as [CFString: Any]
        for _ in 0..<200 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
            let pixels = try #require(buffer)
            func hold() throws -> HeldTextures {
                var made: CVMetalTextureCache?
                CVMetalTextureCacheCreate(nil, nil, device, nil, &made)
                let cache = try #require(made)
                var texture: CVMetalTexture?
                CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixels, nil, .bgra8Unorm, 64, 64, 0, &texture)
                return HeldTextures([try #require(texture)], of: pixels, cache: cache)
            }
            let held = try hold()
            await Task.detached { withExtendedLifetime(held) {} }.value
        }
    }
}
