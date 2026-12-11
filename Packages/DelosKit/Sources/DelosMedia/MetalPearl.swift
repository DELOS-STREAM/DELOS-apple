import Metal

/// DELOS Pearl, the upscaler, ported 1:1 from DELOS for Android's `Pearl.java` (issue #116; owner 2026-12-11: our own
/// edge-adaptive upscaler). Three compute kernels of PearlShaders.metal, each the Metal twin of a step of
/// ``PearlFilter``, the CPU reference that explains them:
/// 1. `pearlDeblock` at the stream's size: smooths the decoder's 8 px block borders on flat content;
/// 2. `pearlUpscale` to the target size: the edge-adaptive 12-tap upscale;
/// 3. `pearlSharpen` into the output: the limited sharpen behind the noise gate, plus the Sharpness setting's gated extra
///    sharpening (``PearlFilter/extraStrength(_:)``).
///
/// Values stay in the stream's encoding (SDR gamma or HDR PQ/HLG code values); the two intermediate pictures have the
/// stream picture's format: `rgba8Unorm` for SDR, as the study's measurements used, `rgba16Float` for ten-bit video
/// (Android: RGBA8 and RGBA16F).
///
/// Used from the renderer's drawing thread only.
final class MetalPearl {
    private let kernels: MetalComputeKernels
    /// The deblocked stream picture (stream's size) and its upscale (output's size).
    private var deblocked: (any MTLTexture)?
    private var upscaled: (any MTLTexture)?

    init(cache: MetalPipelineCache) {
        kernels = MetalComputeKernels(cache: cache)
    }

    func releaseResources() {
        deblocked = nil
        upscaled = nil
    }

    /// Encodes the upscaling of the stream picture `source` into `output` (any size; `shaderWrite`) in `encoder`
    /// (Pearl.java `render`). `sharpness`: the Sharpness setting, 0–1. False when a texture or a kernel could not be made.
    func encode(source: any MTLTexture, into output: any MTLTexture, sharpness: Float, encoder: any MTLComputeCommandEncoder) -> Bool {
        let stream = (width: source.width, height: source.height), target = (width: output.width, height: output.height)
        deblocked = intermediate(deblocked, size: stream, format: source.pixelFormat)
        upscaled = intermediate(upscaled, size: target, format: source.pixelFormat)
        guard let deblocked, let upscaled else { return false }
        let scale = SIMD2(Float(stream.width) / Float(target.width), Float(stream.height) / Float(target.height))
        return kernels.dispatch("pearlDeblock", textures: [source, deblocked], size: stream, encoder: encoder)
            && kernels.dispatch("pearlUpscale", textures: [deblocked, upscaled], uniforms: scale, size: target, encoder: encoder)
            && kernels.dispatch(
                "pearlSharpen", textures: [upscaled, output], uniforms: PearlFilter.extraStrength(sharpness), size: target,
                encoder: encoder)
    }

    /// `texture` when it has `size` and `format`, otherwise a new one.
    private func intermediate(
        _ texture: (any MTLTexture)?, size: (width: Int, height: Int), format: MTLPixelFormat
    ) -> (any MTLTexture)? {
        if let texture, texture.width == size.width, texture.height == size.height, texture.pixelFormat == format { return texture }
        return kernels.cache.texture(format, width: size.width, height: size.height, usage: [.shaderRead, .shaderWrite])
    }
}
