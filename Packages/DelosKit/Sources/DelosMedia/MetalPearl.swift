import Metal

/// DELOS Pearl, the upscaler, ported from DELOS for Android's `Pearl.java` (issue #116; owner 2026-12-11: our own
/// edge-adaptive upscaler, steered per pixel by a tiny net). Compute kernels of PearlShaders.metal, each the Metal twin of
/// a step of ``PearlFilter``, ``NacreNet`` or ``PearlSteps``, the CPU references that explain them:
/// 1. `pearlDeblock` at the stream's size: smooths the decoder's 8 px block borders on flat content, and makes the
///    deblocked luma's mip level ``PearlFilter/clarityLevel`` for the net's features and the still blend (Android:
///    pearl_mean.frag);
/// 2. `pearlNetFeatures`, `pearlNetContext` and `pearlNetHeads` at half the stream's size: the net, which looks at a few
///    pixels around each 2 × 2 block and writes Pearl's raw parameters there;
/// 3. `pearlCdefStats` and `pearlCdefDirections` (while the stream's quantiser is known), then `pearlSmooth` at the
///    stream's size: the deblocking, the CDEF-like smoothing next to edges and a light smoothing, as much as the net picks,
///    and the smoothed luma's mip level for the clarity's local mean; `pearlChange` where the picture stayed still;
/// 4. `pearlDetail` at the stream's size: the sharpen and the clarity lift behind the noise gate, at the net's strengths
///    plus what the Sharpness setting adds, the net's residual and the still blend; `pearlCarry` the detail carry while
///    DELOS Tide's motion is there;
/// 5. `pearlUpscale` into the output: the edge-adaptive 12-tap upscale (`pearlUpscaleHalf`, its kernel's weights in half
///    precision, for the app's 8-bit and half-float pictures), with `pearlGrainMeasure` and `pearlGrainDetect` before it
///    while the grain is on.
///
/// The net's weights are ``NacreNet/shipped()``: one constant buffer (``NacreNet/constants``), its channel and head counts
/// function constants of the pipelines (Android writes them into the shaders' source as GLSL constants); layer 1's bias,
/// with the stream's bit rate, the upscale's scale and Pearl's output height folded in (``NacreNet/l1Bias(_:_:_:)``), is set every frame. Deband and
/// grain are function constants too, compiled in only while on (Android's `PEARL_DEBAND`, `PEARL_GRAIN`). Pearl keeps its
/// last stream-size result and the deblocked picture's 4 px means for the next picture's still blend and carry (two of
/// each, in turn), and forgets them when the stream's size or format, the HDR state or the Sharpness changes. Values stay
/// in the stream's encoding (SDR gamma or HDR PQ/HLG code values); the stream-size pictures have the stream picture's
/// format: `rgba8Unorm` for SDR, as the study's measurements used, `rgba16Float` for ten-bit video (Android: RGBA8 and
/// RGBA16F); the means, the change and the result's luma are `r32Float` and `r16Float` (Android: R16F), the net's layers
/// and raw parameters and the CDEF's cell statistics half floats as Android's RGBA16F (floats for a float stream picture).
/// The deblock mix is not stored (Android: RGB10_A2): the CDEF's statistics and the smoothing make it from its inputs.
///
/// Used from the renderer's drawing thread only.
final class MetalPearl {
    /// One kernel's dispatch: ``encode(source:into:sharpness:hdr:qn:frame:encoder:)`` runs them in order in one encoder;
    /// `PearlBenchmark` times them one by one.
    struct Pass {
        let name: String
        let encode: (any MTLComputeCommandEncoder) -> Bool
    }

    /// One picture's inputs of Pearl's steps (``PearlSteps``; Android `Pearl.Frame`), filled by the caller before each
    /// ``encode(source:into:sharpness:hdr:qn:frame:encoder:)``: the stream's quantiser and DELOS Tide's motion. The default
    /// is a picture without either (the steps that need them off).
    struct Frame {
        /// The stream's mean quantiser step (``StreamQp/meanQstep``; 0: unknown, the quantiser's steps off).
        var meanQstep: Float = 0
        /// The drawn picture's own quantiser step (0: unknown); used only by ``PearlSteps/qpGateExp``.
        var qstep: Float = 0
        /// DELOS Tide runs: the result's luma is kept, so the next picture can carry detail.
        var tide = false
        /// The same game picture as Pearl's last one (Tide's redraw of it): the carry runs without motion.
        var samePicture = false
        /// Tide's motion field of its newest pair (nil: none, no carry unless ``samePicture``): x, y per cell in Tide's
        /// luma pixels, times ``motionScale`` the motion back to Pearl's last picture in stream pixels
        /// (``MetalTide/pearlMotion(stream:)``).
        var motion: (any MTLTexture)?
        var motionScale = SIMD2<Float>.zero
    }

    /// `pearlDetail`'s settings (PearlShaders.metal `DetailUniforms`).
    struct DetailUniforms {
        var sharpness: Float
        var qpScale: Float
        var debandThreshold: Float
        var stillBlend: Float
        var stillT: Float
        var writeLuma: UInt32
    }

    /// `pearlCarry`'s settings (PearlShaders.metal `CarryUniforms`).
    struct CarryUniforms {
        var motionScale: SIMD2<Float>
        var carryWeight: Float
        var carryT: Float
        var motionOn: UInt32
    }

    /// `pearlUpscale`'s settings (PearlShaders.metal `UpscaleUniforms`).
    struct UpscaleUniforms {
        var scale: SIMD2<Float>
        var grainOffset: SIMD2<Int32>
        var grainAmplitude: Float
    }

    /// The stream pixels a threadgroup of `pearlDeblock` and `pearlSmooth` writes (`TILE` × `TILE`, one per thread); the
    /// other kernels run in threadgroups of the same size too (the net's context and heads 15 % faster than in 8 × 8 ones).
    static let tile = 16

    private let net: NacreNet?
    private let kernels: MetalComputeKernels
    private let weights: (any MTLBuffer)?
    /// The steps' strengths: ``PearlSteps``' constants in the app; the tests vary them.
    let tuning: PearlSteps.Tuning
    /// The stream-size pictures (deblocked, smoothed) and their means; the deblocked picture's means two, in turn (this
    /// picture's and the last one's).
    private var deblocked: (any MTLTexture)?
    private var deblockedMeans: [(any MTLTexture)?] = [nil, nil]
    private var smoothed: (any MTLTexture)?
    private var smoothedMean: (any MTLTexture)?
    /// Pearl's results and their lumas, two in turn (the last one is the next picture's history), and the detail pass's
    /// picture and luma before the carry.
    private var pictures: [(any MTLTexture)?] = [nil, nil]
    private var lumas: [(any MTLTexture)?] = [nil, nil]
    private var scratch: (any MTLTexture)?
    private var scratchLuma: (any MTLTexture)?
    /// The CDEF's cell statistics and block codes, and the still blend's change map.
    private var cellStats: (any MTLTexture)?
    private var cellCross: (any MTLTexture)?
    private var codes: (any MTLTexture)?
    private var change: (any MTLTexture)?
    /// The grain's measures, smear map and tile (only while the grain is on).
    private var measures: (any MTLTexture)?
    private var smear: (any MTLTexture)?
    private var grainTile: (any MTLTexture)?
    /// The net's half-size textures: its two layers of up to eight channels each (four per texture) and its raw heads: the
    /// deblock and smoothing heads (`mixing`), the detail strength, gate scale and clarity heads (`strengths`) and the four
    /// residual heads.
    private var layers: [(any MTLTexture)?] = [nil, nil, nil, nil]
    private var mixing: (any MTLTexture)?
    private var strengths: (any MTLTexture)?
    private var residual: (any MTLTexture)?
    /// The history: which of the two results is the last one, whether it (with its means) and its luma may be used, and
    /// what it was drawn with.
    private var last = 0
    private var history = false, historyLuma = false
    private var lastHdr = false
    private var lastSharpness: Float = -1
    /// Pearl's picture number: the grain's offset.
    private var picture = 0

    /// The net this Pearl runs (``PearlNetSwitch``: Nacre 2, or in a debug build its faithful variant or gq1).
    let netChoice: Int

    /// Without the net's weights (a missing or malformed resource) nothing is encoded. `netChoice`: the net to run
    /// (``PearlNetSwitch/nacre``; the faithful variant and gq1 in debug builds only).
    init(cache: MetalPipelineCache, tuning: PearlSteps.Tuning = PearlSteps.Tuning(), netChoice: Int = PearlNetSwitch.nacre) {
        self.netChoice = netChoice
        let net = try? NacreNet.choice(netChoice)
        self.net = net
        self.tuning = tuning
        kernels = net.map { Self.kernels(cache: cache, net: $0, tuning: tuning) } ?? MetalComputeKernels(cache: cache)
        weights = net.flatMap { Self.weights(device: cache.device, net: $0) }
    }

    /// Pearl's kernels for `net`: its channel and head counts are the function constants `CHANNELS` and `HEADS`, whether
    /// deband and grain are compiled in (`tuning`'s strengths above 0) `DEBAND` and `GRAIN`. Pearls with the same constants
    /// share their compiled pipelines (``MetalComputeKernels``).
    static func kernels(
        cache: MetalPipelineCache, net: NacreNet, tuning: PearlSteps.Tuning = PearlSteps.Tuning()
    ) -> MetalComputeKernels {
        let constants = MTLFunctionConstantValues()
        var channels = Int32(net.channels), heads = Int32(net.headCount)
        var deband = tuning.deband > 0, grain = tuning.grain > 0
        constants.setConstantValue(&channels, type: .int, index: 0)
        constants.setConstantValue(&heads, type: .int, index: 1)
        constants.setConstantValue(&deband, type: .bool, index: 2)
        constants.setConstantValue(&grain, type: .bool, index: 3)
        return MetalComputeKernels(cache: cache, constants: (constants, "pearl-c\(channels)-h\(heads)-d\(deband)-g\(grain)"))
    }

    /// `net`'s weights as the net kernels' constant buffer (``NacreNet/constants``).
    static func weights(device: any MTLDevice, net: NacreNet) -> (any MTLBuffer)? {
        net.constants.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
    }

    func releaseResources() {
        deblocked = nil
        deblockedMeans = [nil, nil]
        smoothed = nil
        smoothedMean = nil
        pictures = [nil, nil]
        lumas = [nil, nil]
        scratch = nil
        scratchLuma = nil
        cellStats = nil
        cellCross = nil
        codes = nil
        change = nil
        measures = nil
        smear = nil
        layers = [nil, nil, nil, nil]
        mixing = nil
        strengths = nil
        residual = nil
        history = false
        historyLuma = false
    }

    /// Encodes the upscaling of the stream picture `source` into `output` (any size; `shaderWrite`) in `encoder`
    /// (Pearl.java `render`). `sharpness`: the Sharpness setting, 0–1; `hdr`: the stream is HDR video; `qn`: the net's
    /// bit-rate input (``PearlQuality/qn``), the scale input follows from the sizes; `frame`: the steps' inputs of this
    /// picture. False when a texture, a kernel or the net's weights could not be made.
    func encode(
        source: any MTLTexture, into output: any MTLTexture, sharpness: Float, hdr: Bool, qn: Float, frame: Frame = Frame(),
        encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        guard let passes = passes(source: source, into: output, sharpness: sharpness, hdr: hdr, qn: qn, frame: frame) else {
            history = false
            historyLuma = false
            return false
        }
        return passes.allSatisfy { $0.encode(encoder) }
    }

    /// Pearl's dispatches for `source` into `output`, in order, for the picture `frame`; nil when a texture or the net's
    /// weights could not be made. Pearl's history moves on to this picture.
    func passes(
        source: any MTLTexture, into output: any MTLTexture, sharpness: Float, hdr: Bool, qn: Float, frame: Frame = Frame()
    ) -> [Pass]? {
        guard let net, let weights else { return nil }
        let stream = (width: source.width, height: source.height), target = (width: output.width, height: output.height)
        let half = (width: NacreNet.half(stream.width), height: NacreNet.half(stream.height))
        let means = PearlFilter.Mip.size(width: stream.width, height: stream.height, level: PearlFilter.clarityLevel)
        let blocks = (width: (stream.width + PearlSteps.cdefBlock - 1) / PearlSteps.cdefBlock,
                      height: (stream.height + PearlSteps.cdefBlock - 1) / PearlSteps.cdefBlock)
        let cells = (width: 2 * blocks.width, height: 2 * blocks.height)
        // A float stream picture (the tests' exact comparison) keeps the net's values in floats too
        let float32 = source.pixelFormat == .rgba32Float
        let four: MTLPixelFormat = float32 ? .rgba32Float : .rgba16Float, two: MTLPixelFormat = float32 ? .rg32Float : .rg16Float
        let one: MTLPixelFormat = float32 ? .r32Float : .r16Float
        // The history is that of the same stream size and format only
        if pictures[0].map({ $0.width != stream.width || $0.height != stream.height || $0.pixelFormat != source.pixelFormat })
            ?? true {
            history = false
            historyLuma = false
        }
        deblocked = texture(deblocked, size: stream, format: source.pixelFormat)
        deblockedMeans = deblockedMeans.map { texture($0, size: means, format: .r32Float) }
        layers = layers.map { texture($0, size: half, format: four) }
        mixing = texture(mixing, size: half, format: two)
        strengths = texture(strengths, size: half, format: four)
        residual = texture(residual, size: half, format: four)
        smoothed = texture(smoothed, size: stream, format: source.pixelFormat)
        smoothedMean = texture(smoothedMean, size: means, format: .r32Float)
        pictures = pictures.map { texture($0, size: stream, format: source.pixelFormat) }
        lumas = lumas.map { texture($0, size: stream, format: one) }
        scratch = texture(scratch, size: stream, format: source.pixelFormat)
        scratchLuma = texture(scratchLuma, size: stream, format: one)
        cellStats = texture(cellStats, size: cells, format: four)
        cellCross = texture(cellCross, size: cells, format: one)
        codes = texture(codes, size: blocks, format: .r8Uint)
        change = texture(change, size: means, format: .r32Float)
        let grain = tuning.grain > 0
        if grain {
            measures = texture(measures, size: half, format: four)
            smear = texture(smear, size: half, format: .r32Float)
            if grainTile == nil { grainTile = Self.grainTile(kernels.cache) }
        }
        guard let deblocked, let meanNow = deblockedMeans[1 - last], let meanBefore = deblockedMeans[last],
              let first = layers[0], let second = layers[1], let third = layers[2], let fourth = layers[3], let mixing,
              let strengths, let residual, let smoothed, let smoothedMean, let picture = pictures[1 - last],
              let previous = pictures[last], let luma = lumas[1 - last], let lumaBefore = lumas[last], let scratch,
              let scratchLuma, let cellStats, let cellCross, let codes, let change,
              !grain || (measures != nil && smear != nil && grainTile != nil)
        else { return nil }
        let kernels = kernels, tile = Self.tile, tuning = tuning
        let sharpness = max(0, min(1, sharpness))
        // The previous result is this picture's history only while what Pearl draws did not change
        if hdr != lastHdr || sharpness != lastSharpness {
            history = false
            historyLuma = false
        }
        lastHdr = hdr
        lastSharpness = sharpness
        let sigma = PearlSteps.sigma(frame.meanQstep)
        let qpScale = PearlSteps.qpScale(frame.qstep, frame.meanQstep, tuning.qpGateExp)
        let cdefStrength = PearlSteps.cdefStrength(frame.meanQstep, tuning.cdef)
        let still = history && sigma > 0 && tuning.still > 0
        let carry = frame.tide && history && historyLuma && sigma > 0 && tuning.carry > 0
            && (frame.samePicture || frame.motion != nil)
        let flag: Float = hdr ? 1 : 0
        let l1Bias = net.l1Bias(qn, NacreNet.sn(target.height, stream.height), NacreNet.on(target.height))
        let detail = DetailUniforms(
            sharpness: sharpness, qpScale: qpScale,
            debandThreshold: PearlSteps.debandThreshold(frame.meanQstep, tuning.deband),
            stillBlend: still ? tuning.still : 0, stillT: PearlSteps.stillT * sigma, writeLuma: frame.tide ? 1 : 0)
        let motionOn = !frame.samePicture && frame.motion != nil
        let carrying = CarryUniforms(
            motionScale: frame.motionScale, carryWeight: tuning.carry, carryT: PearlSteps.carryAgree * sigma,
            motionOn: motionOn ? 1 : 0)
        let upscaling = UpscaleUniforms(
            scale: SIMD2(Float(stream.width) / Float(target.width), Float(stream.height) / Float(target.height)),
            grainOffset: PearlSteps.grainOffset(self.picture), grainAmplitude: grain ? tuning.grain : 0)
        let grainQ = PearlSteps.grainQ(frame.meanQstep)
        // The upscale's colours and weights in half precision for the app's pictures, in floats for a float one
        let upscale = float32 ? "pearlUpscale" : "pearlUpscaleHalf"
        var passes = [
            Pass(name: "deblock") {
                kernels.dispatch("pearlDeblock", textures: [source, deblocked, meanNow], uniforms: qpScale, size: stream,
                                 group: tile, encoder: $0)
            },
            Pass(name: "net features") { encoder in
                l1Bias.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 2) }
                return kernels.dispatch("pearlNetFeatures", textures: [deblocked, meanNow, first, second], uniforms: flag,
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
        ]
        if cdefStrength > 0 {
            passes.append(Pass(name: "cdef cells") {
                // A thread per pixel of the cells (TILE × TILE per threadgroup), one of each 4 × 4 sums its cell
                kernels.dispatch("pearlCdefStats", textures: [source, deblocked, mixing, cellStats, cellCross],
                                 size: (cells.width * PearlSteps.cdefCell, cells.height * PearlSteps.cdefCell), group: tile,
                                 encoder: $0)
            })
            passes.append(Pass(name: "cdef directions") {
                kernels.dispatch("pearlCdefDirections", textures: [cellStats, cellCross, codes], size: blocks, group: tile,
                                 encoder: $0)
            })
        }
        passes.append(Pass(name: "smooth") {
            kernels.dispatch("pearlSmooth", textures: [source, deblocked, mixing, smoothed, smoothedMean, codes],
                             uniforms: cdefStrength, size: stream, group: tile, encoder: $0)
        })
        if still {
            passes.append(Pass(name: "change") {
                kernels.dispatch("pearlChange", textures: [meanNow, meanBefore, change], size: means, group: tile, encoder: $0)
            })
        }
        // The detail pass draws the result, with its luma while Tide runs, or the carry's input
        passes.append(Pass(name: "detail") {
            kernels.dispatch(
                "pearlDetail",
                textures: [smoothed, smoothedMean, strengths, residual, carry ? scratch : picture, previous, change,
                           carry ? scratchLuma : luma],
                uniforms: detail, size: stream, group: tile, encoder: $0)
        })
        if carry {
            let motion = frame.motion ?? scratchLuma
            passes.append(Pass(name: "carry") {
                kernels.dispatch("pearlCarry", textures: [scratch, scratchLuma, lumaBefore, motion, picture, luma],
                                 uniforms: carrying, size: stream, group: tile, encoder: $0)
            })
        }
        if grain, let measures, let smear {
            passes.append(Pass(name: "grain") {
                kernels.dispatch("pearlGrainMeasure", textures: [picture, measures], size: half, group: tile, encoder: $0)
                    && kernels.dispatch("pearlGrainDetect", textures: [measures, smear], uniforms: grainQ, size: half,
                                        group: tile, encoder: $0)
            })
        }
        let grainTextures = grain ? [grainTile, smear].compactMap { $0 } : []
        passes.append(Pass(name: "upscale") {
            kernels.dispatch(upscale, textures: [picture, output] + grainTextures, uniforms: upscaling, size: target,
                             group: tile, encoder: $0)
        })
        last = 1 - last
        history = true
        historyLuma = frame.tide
        self.picture += 1
        return passes
    }

    /// The grain tile (``PearlSteps/grainTile()``) as an `r32Float` texture.
    private static func grainTile(_ cache: MetalPipelineCache) -> (any MTLTexture)? {
        let n = PearlSteps.grainTileSize
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: n, height: n, mipmapped: false)
        description.usage = .shaderRead
        description.storageMode = .shared
        guard let tile = cache.device.makeTexture(descriptor: description) else { return nil }
        let values = PearlSteps.grainTile()
        values.withUnsafeBytes {
            tile.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 4)
        }
        return tile
    }

    /// `texture` when it has `size` and `format`, otherwise a new one.
    private func texture(
        _ texture: (any MTLTexture)?, size: (width: Int, height: Int), format: MTLPixelFormat
    ) -> (any MTLTexture)? {
        if let texture, texture.width == size.width, texture.height == size.height, texture.pixelFormat == format { return texture }
        return kernels.cache.texture(format, width: size.width, height: size.height, usage: [.shaderRead, .shaderWrite])
    }
}
