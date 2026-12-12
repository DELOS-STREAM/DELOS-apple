import Foundation
import Metal
#if canImport(MetalFX)
import MetalFX
#endif

/// The GPU passes of an upscaled drawing that a ``GPUPassObserver`` can time apart.
enum GPUPass: Int, CaseIterable, Sendable {
    /// DELOS Pearl's compute pass: deblocking, upscale and sharpen (``MetalPearl``).
    case conversion, pearl, sharpen, present
    /// Ambient mode's passes (``MetalAmbient``), together.
    case ambient
}

/// Sees each pass descriptor before its encoder is made (to attach counter sample buffers, for example). MetalFX's own
/// encoders inside `encode(commandBuffer:)` take no descriptor and are not seen.
protocol GPUPassObserver: AnyObject {
    func willEncode(_ pass: GPUPass, render: MTLRenderPassDescriptor)
    func willEncode(_ pass: GPUPass, compute: MTLComputePassDescriptor)
}

/// The render pipeline states of one Metal library, made once per fragment function and pixel format; every draw uses
/// ``MetalPipelineCache/vertexFunction`` (one triangle with a crop, VideoShaders.metal).
final class MetalPipelineCache {
    let device: any MTLDevice
    let library: any MTLLibrary
    private var renders: [Key: any MTLRenderPipelineState] = [:]
    /// Sees the descriptors of the passes encoded through this cache; nil changes nothing.
    weak var passObserver: (any GPUPassObserver)?

    private struct Key: Hashable {
        var fragment: String
        var format: MTLPixelFormat
    }

    init(device: any MTLDevice, library: any MTLLibrary) {
        self.device = device
        self.library = library
    }

    func render(_ fragment: String, for format: MTLPixelFormat) -> (any MTLRenderPipelineState)? {
        let key = Key(fragment: fragment, format: format)
        if let pipeline = renders[key] { return pipeline }
        let description = MTLRenderPipelineDescriptor()
        description.vertexFunction = library.makeFunction(name: "videoVertex")
        description.fragmentFunction = library.makeFunction(name: fragment)
        description.colorAttachments[0].pixelFormat = format
        guard description.fragmentFunction != nil, let pipeline = try? device.makeRenderPipelineState(descriptor: description) else {
            return nil
        }
        renders[key] = pipeline
        return pipeline
    }

    /// The crop that shows the whole picture.
    static let wholePicture = SIMD4<Float>(0, 0, 1, 1)

    /// A pass that clears `texture` to black (or keeps nothing of it, or with `load` keeps what it holds) and stores what is
    /// drawn.
    static func pass(into texture: any MTLTexture, clear: Bool = true, load: Bool = false) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = load ? .load : clear ? .clear : .dontCare
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }

    /// Encodes one full-viewport draw of `fragment` into `target` from `textures`, with `uniforms` at fragment buffer 0 and
    /// `data` (at most 4 KB) at fragment buffer 1; `load` keeps what the target holds outside the viewport. `pass` is what
    /// ``passObserver`` is told the draw is.
    @discardableResult
    func draw<Uniforms: BitwiseCopyable>(
        _ fragment: String, into target: any MTLTexture, textures: [any MTLTexture], uniforms: Uniforms?,
        viewport: MTLViewport? = nil, crop: SIMD4<Float> = wholePicture, clear: Bool = false, load: Bool = false,
        data: [SIMD4<Float>]? = nil, pass: GPUPass = .present, commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let descriptor = Self.pass(into: target, clear: clear, load: load)
        passObserver?.willEncode(pass, render: descriptor)
        guard let pipeline = render(fragment, for: target.pixelFormat),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return false }
        encoder.setViewport(viewport ?? MTLViewport(
            originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: 0, zfar: 1))
        encoder.setRenderPipelineState(pipeline)
        var crop = crop
        encoder.setVertexBytes(&crop, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        for (index, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: index) }
        if var uniforms {
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        }
        if let data {
            data.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    /// A compute encoder for `pass` in `commandBuffer`, whose descriptor ``passObserver`` sees first.
    func computeEncoder(_ pass: GPUPass, commandBuffer: any MTLCommandBuffer) -> (any MTLComputeCommandEncoder)? {
        let descriptor = MTLComputePassDescriptor()
        passObserver?.willEncode(pass, compute: descriptor)
        return commandBuffer.makeComputeCommandEncoder(descriptor: descriptor)
    }

    func texture(
        _ format: MTLPixelFormat, width: Int, height: Int, levels: Int = 1, usage: MTLTextureUsage
    ) -> (any MTLTexture)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: max(1, width), height: max(1, height), mipmapped: levels > 1)
        if levels > 1 { description.mipmapLevelCount = levels }
        description.usage = usage
        description.storageMode = .private
        return device.makeTexture(descriptor: description)
    }
}

/// The compute pipelines of one Metal library's kernels (DELOS Tide's in TideShaders.metal, DELOS Pearl's in
/// PearlShaders.metal), made once per kernel, with the function constants `constants` (DELOS Pearl's net) if any.
final class MetalComputeKernels {
    let cache: MetalPipelineCache
    private let constants: MTLFunctionConstantValues?
    private var pipelines: [String: any MTLComputePipelineState] = [:]

    init(cache: MetalPipelineCache, constants: MTLFunctionConstantValues? = nil) {
        self.cache = cache
        self.constants = constants
    }

    /// Dispatches `kernel` over `size` threads in `group` × `group` threadgroups (the kernels bound-check), with `uniforms`
    /// at buffer 0 and `buffer` at buffer 1. False when the kernel cannot be made.
    func dispatch<Uniforms: BitwiseCopyable>(
        _ kernel: String, textures: [any MTLTexture], uniforms: Uniforms, buffer: (any MTLBuffer)? = nil,
        size: (width: Int, height: Int), group: Int = 8, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        var uniforms = uniforms
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        return dispatch(kernel, textures: textures, buffer: buffer, size: size, group: group, encoder: encoder)
    }

    /// Dispatches `kernel`, which takes no uniforms (`buffer`, if any, at buffer 1), over `size` threads in `group` × `group`
    /// threadgroups (a kernel that shares a tile in threadgroup memory takes its tile's size).
    func dispatch(
        _ kernel: String, textures: [any MTLTexture], buffer: (any MTLBuffer)? = nil, size: (width: Int, height: Int),
        group: Int = 8, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        guard let pipeline = pipeline(kernel) else { return false }
        encoder.setComputePipelineState(pipeline)
        for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
        if let buffer { encoder.setBuffer(buffer, offset: 0, index: 1) }
        encoder.dispatchThreadgroups(
            MTLSize(width: (size.width + group - 1) / group, height: (size.height + group - 1) / group, depth: 1),
            threadsPerThreadgroup: MTLSize(width: group, height: group, depth: 1))
        return true
    }

    private func pipeline(_ kernel: String) -> (any MTLComputePipelineState)? {
        if let existing = pipelines[kernel] { return existing }
        let function = if let constants {
            try? cache.library.makeFunction(name: kernel, constantValues: constants)
        } else {
            cache.library.makeFunction(name: kernel)
        }
        guard let function, let made = try? cache.device.makeComputePipelineState(function: function) else { return nil }
        pipelines[kernel] = made
        return made
    }
}

/// UpscalerShaders.metal `SharpenUniforms`.
struct SharpenUniforms {
    /// 1 / width, 1 / height of the sampled texture.
    var texelSize: SIMD2<Float>
    /// The sharpness, 0–1.
    var strength: Float
    /// The Metal struct's padding to 16 bytes, so the bytes handed over are the struct's own.
    var padding: Float = 0

    init(sampled: (width: Int, height: Int), strength: Float) {
        texelSize = SIMD2(1 / Float(sampled.width), 1 / Float(sampled.height))
        self.strength = strength
    }
}

/// Whether this GPU runs MetalFX Spatial. Without its scaler the MetalFX Spatial mode falls back to Sharpen only; DELOS
/// Pearl and Sharpen only run everywhere.
public struct MetalFXSupport: Sendable, Equatable {
    public var spatial: Bool
    public static let none = MetalFXSupport(spatial: false)
    public static let system = probe(MTLCreateSystemDefaultDevice())

    static func probe(_ device: (any MTLDevice)?) -> MetalFXSupport {
        #if canImport(MetalFX)
        guard let device, #available(tvOS 27.1, *) else { return .none }
        return MetalFXSupport(spatial: MTLFXSpatialScalerDescriptor.supportsDevice(device))
        #else
        return .none
        #endif
    }

    public func supports(_ mode: UpscalerMode) -> Bool {
        mode != .spatial || spatial
    }

    public func effectiveMode(_ mode: UpscalerMode) -> UpscalerMode {
        supports(mode) ? mode : .sharpen
    }

    func scales(_ mode: UpscalerMode) -> ClosedRange<Float> { 1...Float.greatestFiniteMagnitude }
}

/// What the upscaler made of one frame: the texture the presentation pass samples, and how.
struct UpscaledPicture {
    var texture: any MTLTexture
    var dimensions: UpscalerDimensions
    /// The presentation pass's fragment function: `presentFragment` resamples DELOS Pearl's picture (sharpened already,
    /// the Sharpness setting included) and Sharpen only's; `casFragment` sharpens MetalFX Spatial's output by the Sharpness
    /// setting, as before DELOS Pearl.
    var presentation = "presentFragment"
}

/// DELOS Pearl reconstructs and sharpens the stream's RGB picture at the upscaler's internal size, the Sharpness setting
/// being its gated extra sharpening (``MetalPearl``; DelosOutput.java:789-797 of DELOS for Android); MetalFX Spatial
/// enlarges it by one factor on both axes up to that size (Apple only; owner, 2026-12-11: kept next to DELOS Pearl to
/// compare them). The presentation pass then samples the picture into the view: Pearl's resampled only, MetalFX Spatial's
/// with the Sharpness setting. Sharpen only applies CAS at the stream's size. HDR retains its encoded PQ/HLG values in 0–1.
/// Used from the renderer's drawing thread only.
final class MetalUpscaler {
    /// What the stream's RGB picture (the upscalers' colour input) must allow besides being drawn into.
    static let sourceUsage: MTLTextureUsage = [.renderTarget, .shaderRead]

    let support: MetalFXSupport
    private let cache: MetalPipelineCache
    private let pearl: MetalPearl
    /// DELOS Pearl's output at the internal size (DelosOutput's `supersampleTexture`).
    private var output: (any MTLTexture)?
    private var scaler: MetalFXScaler?

    init(cache: MetalPipelineCache, support: MetalFXSupport) {
        self.cache = cache
        self.support = support
        pearl = MetalPearl(cache: cache)
    }

    /// The largest texture side the GPU takes.
    var maxTextureSize: Int { cache.device.supportsFamily(.apple3) || cache.device.supportsFamily(.mac2) ? 16_384 : 8192 }

    func releaseResources() {
        pearl.releaseResources()
        output = nil
        scaler = nil
    }

    /// The size MetalFX writes for a stream of `input` pixels when the upscaler's internal size is `target`: the stream
    /// enlarged by one factor on both axes, the smaller of the two (MetalFX keeps the aspect ratio; the presentation
    /// stretches the rest), at most the largest factor in `scales`. Nil when that factor does not enlarge the stream or is
    /// below the smallest in `scales` (a stream as large as the picture or larger): the stream is then presented directly.
    static func scalerOutput(
        input: (width: Int, height: Int), target: (width: Int, height: Int), scales: ClosedRange<Float>
    ) -> (width: Int, height: Int)? {
        guard input.width > 0, input.height > 0 else { return nil }
        let fit = min(Float(target.width) / Float(input.width), Float(target.height) / Float(input.height))
        let scale = min(fit, scales.upperBound)
        guard scale > 1, scale >= scales.lowerBound else { return nil }
        let output = (width: Int((Float(input.width) * scale).rounded()), height: Int((Float(input.height) * scale).rounded()))
        guard output.width > input.width || output.height > input.height else { return nil }
        return (max(output.width, input.width), max(output.height, input.height))
    }

    /// Encodes the upscaling of `source` for a picture of `presentation` pixels and returns what the presentation pass
    /// samples; nil when a texture, a scaler or a pass could not be made. DELOS Pearl runs at every size, also for a stream
    /// as large as the picture or larger (DelosOutput.java:751-798), and sharpens by `sharpness` (the Sharpness setting,
    /// 0–1); MetalFX only enlarges. `mode` is the one that runs (``MetalFXSupport/effectiveMode(_:)``). `hdr`: the stream is
    /// HDR video (the net of DELOS Pearl gets it as a feature); `qn`: the net's bit-rate input (``PearlQuality/qn``).
    func upscale(
        source: any MTLTexture, mode: UpscalerMode, presentation: (width: Int, height: Int), supersamplingLevel: Int,
        sharpness: Float, hdr: Bool, qn: Float, commandBuffer: any MTLCommandBuffer
    ) -> UpscaledPicture? {
        let stream = (width: source.width, height: source.height)
        if mode == .sharpen {
            // No scaling at any supersampling level: the internal size is the stream's, only the pass runs
            let dimensions = UpscalerDimensions(
                presentationWidth: presentation.width, presentationHeight: presentation.height,
                internalWidth: stream.width, internalHeight: stream.height)
            return UpscaledPicture(texture: source, dimensions: dimensions)
        }
        var dimensions = UpscalerDimensions.plan(
            source: stream, presentation: presentation, maxTextureSize: maxTextureSize,
            supersamplingLevel: supersamplingLevel)
        if mode == .spatial {
            return upscaleSpatial(source: source, dimensions: &dimensions, commandBuffer: commandBuffer)
        }
        if output?.width != dimensions.internalWidth || output?.height != dimensions.internalHeight
            || output?.pixelFormat != source.pixelFormat {
            output = cache.texture(
                source.pixelFormat, width: dimensions.internalWidth, height: dimensions.internalHeight,
                usage: [.shaderRead, .shaderWrite])
        }
        guard let output, let encoder = cache.computeEncoder(.pearl, commandBuffer: commandBuffer) else { return nil }
        let encoded = pearl.encode(source: source, into: output, sharpness: sharpness, hdr: hdr, qn: qn, encoder: encoder)
        encoder.endEncoding()
        return encoded ? UpscaledPicture(texture: output, dimensions: dimensions) : nil
    }

    private func upscaleSpatial(
        source: any MTLTexture, dimensions: inout UpscalerDimensions, commandBuffer: any MTLCommandBuffer
    ) -> UpscaledPicture? {
        let stream = (width: source.width, height: source.height)
        guard let output = Self.scalerOutput(
            input: stream, target: (dimensions.internalWidth, dimensions.internalHeight), scales: support.scales(.spatial))
        else {
            // MetalFX only enlarges: a stream as large as the picture or larger is sampled into it directly
            return UpscaledPicture(
                texture: source, dimensions: dimensions, presentation: "casFragment")
        }
        dimensions.internalWidth = output.width
        dimensions.internalHeight = output.height
        let key = MetalFXScaler.Key(
            inputWidth: stream.width, inputHeight: stream.height, outputWidth: output.width,
            outputHeight: output.height, format: source.pixelFormat)
        if scaler?.key != key {
            scaler = MetalFXScaler(key: key, cache: cache)
        }
        guard let scaler, scaler.encodeSpatial(color: source, commandBuffer: commandBuffer) else { return nil }
        return UpscaledPicture(
            texture: scaler.output, dimensions: dimensions, presentation: "casFragment")
    }

    /// Sharpens at the stream's size.
    func sharpen(
        _ picture: UpscaledPicture, sharpness: Float, into target: any MTLTexture, commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let stream = (width: picture.texture.width, height: picture.texture.height)
        return cache.draw(
            "casFragment", into: target, textures: [picture.texture],
            uniforms: SharpenUniforms(sampled: stream, strength: sharpness), clear: true, pass: .sharpen,
            commandBuffer: commandBuffer)
    }

    /// The presentation pass: samples `picture` into `viewport` of `target` with its ``UpscaledPicture/presentation``,
    /// which for MetalFX Spatial sharpens by `sharpness`.
    func present(
        _ picture: UpscaledPicture, sharpness: Float, into target: any MTLTexture, viewport: MTLViewport?, crop: SIMD4<Float>,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let sampled = (width: picture.texture.width, height: picture.texture.height)
        return cache.draw(
            picture.presentation, into: target, textures: [picture.texture],
            uniforms: SharpenUniforms(sampled: sampled, strength: sharpness),
            viewport: viewport, crop: crop, clear: true, pass: .present, commandBuffer: commandBuffer)
    }
}

/// One Spatial scaler and output texture, recreated when the sizes or format change.
/// Kept as `AnyObject` because MetalFX exists on tvOS only from 27.1.
final class MetalFXScaler {
    struct Key: Equatable {
        var inputWidth: Int
        var inputHeight: Int
        var outputWidth: Int
        var outputHeight: Int
        var format: MTLPixelFormat
    }

    let key: Key
    let output: any MTLTexture
    private let scaler: AnyObject

    init?(key: Key, cache: MetalPipelineCache) {
        #if canImport(MetalFX)
        guard #available(tvOS 27.1, *) else { return nil }
        self.key = key
        let description = MTLFXSpatialScalerDescriptor()
        description.inputWidth = key.inputWidth
        description.inputHeight = key.inputHeight
        description.outputWidth = key.outputWidth
        description.outputHeight = key.outputHeight
        description.colorTextureFormat = key.format
        description.outputTextureFormat = key.format
        description.colorProcessingMode = .perceptual
        guard let scaler = description.makeSpatialScaler(device: cache.device),
              scaler.colorTextureUsage.isSubset(of: MetalUpscaler.sourceUsage),
              let output = cache.texture(
                key.format, width: key.outputWidth, height: key.outputHeight, usage: scaler.outputTextureUsage.union(.shaderRead))
        else { return nil }
        self.scaler = scaler
        self.output = output
        #else
        return nil
        #endif
    }

    func encodeSpatial(color: any MTLTexture, commandBuffer: any MTLCommandBuffer) -> Bool {
        #if canImport(MetalFX)
        guard #available(tvOS 27.1, *), let scaler = scaler as? any MTLFXSpatialScaler else { return false }
        scaler.colorTexture = color
        scaler.outputTexture = output
        scaler.inputContentWidth = key.inputWidth
        scaler.inputContentHeight = key.inputHeight
        scaler.encode(commandBuffer: commandBuffer)
        return true
        #else
        return false
        #endif
    }
}
