import Metal

/// DELOS Pearl, the upscaler, ported 1:1 from DELOS for Android's `Pearl.java` (issue #116; owner 2026-12-11: our own
/// edge-adaptive upscaler). Compute kernels of PearlShaders.metal, each the Metal twin of a step of ``PearlFilter``, the
/// CPU reference that explains them:
/// 1. `pearlDeblock` at the stream's size: smooths the decoder's 8 px block borders on flat content; `pearlMean` then
///    makes its luma's mip level ``PearlFilter/clarityLevel`` (the clarity's local mean; Android: glGenerateMipmap);
/// 2. `pearlDetail` at the stream's size: Sharpen only's sharpen and the clarity lift behind the noise gate, their
///    strengths from the Sharpness setting (``PearlFilter/detailStrength(_:)``, ``PearlFilter/clarityAmount(_:)``);
/// 3. `pearlUpscale` into the output: the edge-adaptive 12-tap upscale.
///
/// Values stay in the stream's encoding (SDR gamma or HDR PQ/HLG code values); the deblocked and detailed pictures have
/// the stream picture's format: `rgba8Unorm` for SDR, as the study's measurements used, `rgba16Float` for ten-bit video
/// (Android: RGBA8 and RGBA16F); the mean is `r32Float` (Android: a level of the deblocked texture).
///
/// Used from the renderer's drawing thread only.
final class MetalPearl {
    private let kernels: MetalComputeKernels
    /// The deblocked and the detailed stream picture (stream's size) and the deblocked picture's local mean
    /// (a quarter of it, rounded down).
    private var deblocked: (any MTLTexture)?
    private var mean: (any MTLTexture)?
    private var detailed: (any MTLTexture)?

    init(cache: MetalPipelineCache) {
        kernels = MetalComputeKernels(cache: cache)
    }

    func releaseResources() {
        deblocked = nil
        mean = nil
        detailed = nil
    }

    /// Encodes the upscaling of the stream picture `source` into `output` (any size; `shaderWrite`) in `encoder`
    /// (Pearl.java `render`). `sharpness`: the Sharpness setting, 0–1. False when a texture or a kernel could not be made.
    func encode(source: any MTLTexture, into output: any MTLTexture, sharpness: Float, encoder: any MTLComputeCommandEncoder) -> Bool {
        let stream = (width: source.width, height: source.height), target = (width: output.width, height: output.height)
        let means = PearlFilter.Mip.size(width: stream.width, height: stream.height, level: PearlFilter.clarityLevel)
        deblocked = intermediate(deblocked, size: stream, format: source.pixelFormat)
        mean = intermediate(mean, size: means, format: .r32Float)
        detailed = intermediate(detailed, size: stream, format: source.pixelFormat)
        guard let deblocked, let mean, let detailed else { return false }
        let detail = SIMD2(PearlFilter.detailStrength(sharpness), PearlFilter.clarityAmount(sharpness))
        let scale = SIMD2(Float(stream.width) / Float(target.width), Float(stream.height) / Float(target.height))
        return kernels.dispatch("pearlDeblock", textures: [source, deblocked], size: stream, encoder: encoder)
            && kernels.dispatch("pearlMean", textures: [deblocked, mean], size: means, encoder: encoder)
            && kernels.dispatch("pearlDetail", textures: [deblocked, mean, detailed], uniforms: detail, size: stream, encoder: encoder)
            && kernels.dispatch("pearlUpscale", textures: [detailed, output], uniforms: scale, size: target, encoder: encoder)
    }

    /// `texture` when it has `size` and `format`, otherwise a new one.
    private func intermediate(
        _ texture: (any MTLTexture)?, size: (width: Int, height: Int), format: MTLPixelFormat
    ) -> (any MTLTexture)? {
        if let texture, texture.width == size.width, texture.height == size.height, texture.pixelFormat == format { return texture }
        return kernels.cache.texture(format, width: size.width, height: size.height, usage: [.shaderRead, .shaderWrite])
    }
}
