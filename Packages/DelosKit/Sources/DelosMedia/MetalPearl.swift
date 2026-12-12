import Metal

/// DELOS Pearl, the upscaler, ported from DELOS for Android's `Pearl.java` (issue #116; owner 2026-12-11: our own
/// edge-adaptive upscaler, steered per pixel by a tiny net). Compute kernels of PearlShaders.metal, each the Metal twin of
/// a step of ``PearlFilter`` or ``PearlNet``, the CPU references that explain them:
/// 1. `pearlDeblock` at the stream's size: smooths the decoder's 8 px block borders on flat content, and makes the
///    deblocked luma's mip level ``PearlFilter/clarityLevel`` for the net's features (Android: glGenerateMipmap);
/// 2. `pearlNetFeatures`, `pearlNetContext` and `pearlNetHeads` at half the stream's size: the net, which looks at a few
///    pixels around each 2 × 2 block and writes Pearl's raw parameters there;
/// 3. `pearlSmooth` at the stream's size: the deblocking and a light smoothing, as much as the net picks, and the smoothed
///    luma's mip level for the clarity's local mean;
/// 4. `pearlDetail` at the stream's size: the sharpen and the clarity lift behind the noise gate, at the net's strengths
///    plus what the Sharpness setting adds, and the net's residual;
/// 5. `pearlUpscale` into the output: the edge-adaptive 12-tap upscale (`pearlUpscaleHalf`, its kernel's weights in half
///    precision, for the app's 8-bit and half-float pictures).
///
/// The net's weights are ``PearlNet/shipped()``: one constant buffer (``PearlNet/constants``), its channel and head counts
/// function constants of the pipelines (Android writes them into the shaders' source as GLSL constants); layer 1's bias,
/// with the stream's bit rate and the upscale's scale folded in (``PearlNet/l1Bias(_:_:)``), is set every frame. Values stay in the
/// stream's encoding (SDR gamma or HDR PQ/HLG code values); the stream-size pictures have the stream picture's format:
/// `rgba8Unorm` for SDR, as the study's measurements used, `rgba16Float` for ten-bit video (Android: RGBA8 and RGBA16F);
/// the means are `r32Float` (Android: levels of those textures), the net's layers and raw parameters half floats as
/// Android's RGBA16F (floats for a float stream picture).
///
/// Used from the renderer's drawing thread only.
final class MetalPearl {
    /// One kernel's dispatch: ``encode(source:into:sharpness:hdr:qn:encoder:)`` runs them in order in one encoder;
    /// `PearlBenchmark` times them one by one.
    struct Pass {
        let name: String
        let encode: (any MTLComputeCommandEncoder) -> Bool
    }

    /// The stream pixels a threadgroup of `pearlDeblock` and `pearlSmooth` writes (`TILE` × `TILE`, one per thread); the
    /// other kernels run in threadgroups of the same size too (the net's context and heads 15 % faster than in 8 × 8 ones).
    static let tile = 16

    private let net: PearlNet?
    private let kernels: MetalComputeKernels
    private let weights: (any MTLBuffer)?
    /// The stream-size pictures (deblocked, smoothed, detailed) and their means.
    private var deblocked: (any MTLTexture)?
    private var deblockedMean: (any MTLTexture)?
    private var smoothed: (any MTLTexture)?
    private var smoothedMean: (any MTLTexture)?
    private var detailed: (any MTLTexture)?
    /// The net's half-size textures: its two layers of up to eight channels each (four per texture) and its raw heads: the
    /// deblock and smoothing heads (`mixing`), the detail strength, gate scale and clarity heads (`strengths`) and the four
    /// residual heads.
    private var layers: [(any MTLTexture)?] = [nil, nil, nil, nil]
    private var mixing: (any MTLTexture)?
    private var strengths: (any MTLTexture)?
    private var residual: (any MTLTexture)?

    /// Without the net's weights (a missing or malformed resource) nothing is encoded.
    init(cache: MetalPipelineCache) {
        let net = try? PearlNet.shipped()
        self.net = net
        kernels = net.map { Self.kernels(cache: cache, net: $0) } ?? MetalComputeKernels(cache: cache)
        weights = net.flatMap { Self.weights(device: cache.device, net: $0) }
    }

    /// Pearl's kernels for `net`: its channel and head counts are the function constants `CHANNELS` and `HEADS`.
    static func kernels(cache: MetalPipelineCache, net: PearlNet) -> MetalComputeKernels {
        let constants = MTLFunctionConstantValues()
        var channels = Int32(net.channels), heads = Int32(net.headCount)
        constants.setConstantValue(&channels, type: .int, index: 0)
        constants.setConstantValue(&heads, type: .int, index: 1)
        return MetalComputeKernels(cache: cache, constants: constants)
    }

    /// `net`'s weights as the net kernels' constant buffer (``PearlNet/constants``).
    static func weights(device: any MTLDevice, net: PearlNet) -> (any MTLBuffer)? {
        net.constants.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
    }

    func releaseResources() {
        deblocked = nil
        deblockedMean = nil
        smoothed = nil
        smoothedMean = nil
        detailed = nil
        layers = [nil, nil, nil, nil]
        mixing = nil
        strengths = nil
        residual = nil
    }

    /// Encodes the upscaling of the stream picture `source` into `output` (any size; `shaderWrite`) in `encoder`
    /// (Pearl.java `render`). `sharpness`: the Sharpness setting, 0–1; `hdr`: the stream is HDR video; `qn`: the net's
    /// bit-rate input (``PearlQuality/qn``), the scale input follows from the sizes. False when a texture, a kernel or the
    /// net's weights could not be made.
    func encode(
        source: any MTLTexture, into output: any MTLTexture, sharpness: Float, hdr: Bool, qn: Float,
        encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        guard let passes = passes(source: source, into: output, sharpness: sharpness, hdr: hdr, qn: qn) else { return false }
        return passes.allSatisfy { $0.encode(encoder) }
    }

    /// Pearl's dispatches for `source` into `output`, in order; nil when a texture or the net's weights could not be made.
    func passes(source: any MTLTexture, into output: any MTLTexture, sharpness: Float, hdr: Bool, qn: Float) -> [Pass]? {
        guard let net, let weights else { return nil }
        let stream = (width: source.width, height: source.height), target = (width: output.width, height: output.height)
        let half = (width: PearlNet.half(stream.width), height: PearlNet.half(stream.height))
        let means = PearlFilter.Mip.size(width: stream.width, height: stream.height, level: PearlFilter.clarityLevel)
        // A float stream picture (the tests' exact comparison) keeps the net's values in floats too
        let float32 = source.pixelFormat == .rgba32Float
        let four: MTLPixelFormat = float32 ? .rgba32Float : .rgba16Float, two: MTLPixelFormat = float32 ? .rg32Float : .rg16Float
        deblocked = texture(deblocked, size: stream, format: source.pixelFormat)
        deblockedMean = texture(deblockedMean, size: means, format: .r32Float)
        layers = layers.map { texture($0, size: half, format: four) }
        mixing = texture(mixing, size: half, format: two)
        strengths = texture(strengths, size: half, format: four)
        residual = texture(residual, size: half, format: four)
        smoothed = texture(smoothed, size: stream, format: source.pixelFormat)
        smoothedMean = texture(smoothedMean, size: means, format: .r32Float)
        detailed = texture(detailed, size: stream, format: source.pixelFormat)
        guard let deblocked, let deblockedMean, let first = layers[0], let second = layers[1], let third = layers[2],
              let fourth = layers[3], let mixing, let strengths, let residual, let smoothed, let smoothedMean, let detailed
        else { return nil }
        let kernels = kernels, tile = Self.tile
        let flag: Float = hdr ? 1 : 0
        let sharpness = max(0, min(1, sharpness))
        let l1Bias = net.l1Bias(qn, PearlNet.sn(target.height, stream.height))
        let scale = SIMD2(Float(stream.width) / Float(target.width), Float(stream.height) / Float(target.height))
        // The upscale's colours and weights in half precision for the app's pictures, in floats for a float one
        let upscale = float32 ? "pearlUpscale" : "pearlUpscaleHalf"
        return [
            Pass(name: "deblock") {
                kernels.dispatch(
                    "pearlDeblock", textures: [source, deblocked, deblockedMean], size: stream, group: tile, encoder: $0)
            },
            Pass(name: "net features") { encoder in
                l1Bias.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 2) }
                return kernels.dispatch("pearlNetFeatures", textures: [deblocked, deblockedMean, first, second], uniforms: flag,
                                        buffer: weights, size: half, group: tile, encoder: encoder)
            },
            Pass(name: "net context") {
                kernels.dispatch("pearlNetContext", textures: [first, second, third, fourth], buffer: weights, size: half,
                                 group: tile, encoder: $0)
            },
            Pass(name: "net heads") {
                kernels.dispatch("pearlNetHeads", textures: [third, fourth, mixing, strengths, residual], buffer: weights,
                                 size: half, group: tile, encoder: $0)
            },
            Pass(name: "smooth") {
                kernels.dispatch("pearlSmooth", textures: [source, deblocked, mixing, smoothed, smoothedMean], size: stream,
                                 group: tile, encoder: $0)
            },
            Pass(name: "detail") {
                kernels.dispatch("pearlDetail", textures: [smoothed, smoothedMean, strengths, residual, detailed],
                                 uniforms: sharpness, size: stream, group: tile, encoder: $0)
            },
            Pass(name: "upscale") {
                kernels.dispatch(upscale, textures: [detailed, output], uniforms: scale, size: target, group: tile, encoder: $0)
            },
        ]
    }

    /// `texture` when it has `size` and `format`, otherwise a new one.
    private func texture(
        _ texture: (any MTLTexture)?, size: (width: Int, height: Int), format: MTLPixelFormat
    ) -> (any MTLTexture)? {
        if let texture, texture.width == size.width, texture.height == size.height, texture.pixelFormat == format { return texture }
        return kernels.cache.texture(format, width: size.width, height: size.height, usage: [.shaderRead, .shaderWrite])
    }
}
