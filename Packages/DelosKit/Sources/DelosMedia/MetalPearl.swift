import Metal

/// PearlShaders.metal `PearlCombineUniforms`.
struct PearlCombineUniforms {
    var lowSize: SIMD2<Float>
    var outSize: SIMD2<Float>
    var sharpen: Float
    /// The Metal struct's padding to 24 bytes, so the bytes handed over are the struct's own.
    var padding: Float = 0
}

/// DELOS Pearl, the upscaler, ported from DELOS for Android's `Pearl.java` (issue #116): igv's pretrained
/// FSRCNNX_x2_8-0-4-1 (ThirdParty/fsrcnnx, LGPL-3.0) on the stream's luma. Every pass of the network file is a
/// convolution `bias + Σ weight × tap` with an optional PReLU; `tools/pearl/generate_shaders.py` turns them into the
/// compute kernels of PearlNetwork.metal (half precision, edge-clamped reads, the two halves of an 8-channel layer in one
/// kernel), which run at the stream's size into `rgba16Float` textures. The last pass (``combine``) replaces the file's
/// aggregation: it reads the 2× luma from the four sub-pixel channels with bilinear weights at the output's own size,
/// sharpens it by ``ownSharpness`` and adds the luma difference to the bilinear colour.
///
/// Used from the renderer's drawing thread only.
final class MetalPearl {
    /// Pearl's own sharpening (Pearl.java:41; owner, 2026-12-06: part of the upscaler, not a setting): the presentation
    /// pass's bounded cross filter at a fixed 50 % on the network's luma at the output's pixel spacing. The Sharpness
    /// setting adds the presentation's pass on top.
    static let ownSharpness: Float = 0.5

    private let kernels: MetalComputeKernels
    /// The stream's luma (LUMA) and the network's feature maps by name, at the stream's size.
    private var luma: (any MTLTexture)?
    private var maps: [String: any MTLTexture] = [:]

    init(cache: MetalPipelineCache) {
        kernels = MetalComputeKernels(cache: cache)
    }

    func releaseResources() {
        luma = nil
        maps = [:]
    }

    /// Encodes the upscaling of the stream picture `source` into `output` (any size; `shaderWrite`) in `encoder`
    /// (Pearl.java:186-218), sharpened by `sharpness` (``ownSharpness``; other values only for comparisons). False when a
    /// texture or a kernel could not be made.
    func encode(
        source: any MTLTexture, into output: any MTLTexture, sharpness: Float = ownSharpness, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        let size = (width: source.width, height: source.height)
        guard let luma = ensureTextures(size) else { return false }
        guard kernels.dispatch("pearlLuma", textures: [source, luma], size: size, encoder: encoder) else { return false }
        for pass in PearlNetwork.passes {
            let textures = pass.reads.compactMap { $0 == "LUMA" ? luma : maps[$0] } + pass.writes.compactMap { maps[$0] }
            guard textures.count == pass.reads.count + pass.writes.count,
                  kernels.dispatch(pass.kernel, textures: textures, size: size, encoder: encoder)
            else { return false }
        }
        guard let sub = maps["SUBCONV1"] else { return false }
        let uniforms = PearlCombineUniforms(
            lowSize: SIMD2(Float(size.width), Float(size.height)), outSize: SIMD2(Float(output.width), Float(output.height)),
            sharpen: sharpness * 0.375)
        return kernels.dispatch(
            "pearlCombine", textures: [sub, source, output], uniforms: uniforms, size: (output.width, output.height),
            encoder: encoder)
    }

    /// The luma and the feature maps at `size`, made again when it changes.
    private func ensureTextures(_ size: (width: Int, height: Int)) -> (any MTLTexture)? {
        let cache = kernels.cache
        if let luma, luma.width == size.width, luma.height == size.height, maps.count == PearlNetwork.featureMaps.count {
            return luma
        }
        releaseResources()
        let usage: MTLTextureUsage = [.shaderRead, .shaderWrite]
        guard let made = cache.texture(.r16Float, width: size.width, height: size.height, usage: usage) else { return nil }
        for name in PearlNetwork.featureMaps {
            guard let map = cache.texture(.rgba16Float, width: size.width, height: size.height, usage: usage) else {
                releaseResources()
                return nil
            }
            maps[name] = map
        }
        luma = made
        return made
    }
}
