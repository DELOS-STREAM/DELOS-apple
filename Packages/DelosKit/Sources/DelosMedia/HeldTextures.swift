import CoreVideo

/// The decoded planes a command buffer reads, kept until the GPU is done with them, and the texture cache they came from: a texture
/// goes back to its cache as it is released, and CoreVideo crashes when the cache went first (a stream that ends with a frame still on
/// the GPU). The completion handler holds this; the cache is let go last.
final class HeldTextures: @unchecked Sendable {
    private var textures: [CVMetalTexture]
    let pixelBuffer: CVPixelBuffer
    private let cache: CVMetalTextureCache

    init(_ textures: [CVMetalTexture], of pixelBuffer: CVPixelBuffer, cache: CVMetalTextureCache) {
        self.textures = textures
        self.pixelBuffer = pixelBuffer
        self.cache = cache
    }

    deinit {
        withExtendedLifetime(cache) { textures.removeAll() }
    }
}
