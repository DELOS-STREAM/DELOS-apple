import Foundation
import Metal
#if canImport(MetalFX)
import MetalFX
#endif

/// The GPU passes of an upscaled drawing that a ``GPUPassObserver`` can time apart.
enum GPUPass: Int, CaseIterable, Sendable {
    case conversion, metalFX, sharpen, present
    /// Ambient mode's passes (``MetalAmbient``), together.
    case ambient
}

/// Sees each pass descriptor before its encoder is made (to attach counter sample buffers, for example). MetalFX's own
/// encoders inside `encode(commandBuffer:)` take no descriptor and are not seen.
protocol GPUPassObserver: AnyObject {
    func willEncode(_ pass: GPUPass, render: MTLRenderPassDescriptor)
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

/// UpscalerShaders.metal `CASUniforms`.
struct CASUniforms {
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

/// Whether this GPU runs MetalFX Spatial. A missing scaler falls back to Sharpen only.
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
        mode == .sharpen || spatial
    }

    public func effectiveMode(_ mode: UpscalerMode) -> UpscalerMode {
        supports(mode) ? mode : .sharpen
    }

    func scales(_ mode: UpscalerMode) -> ClosedRange<Float> { 1...Float.greatestFiniteMagnitude }
}

/// What the upscaler made of one frame: the texture the presentation pass samples, and how.
struct UpscaledPicture {
    var texture: any MTLTexture
    /// The MetalFX modes sharpen (CAS) while the picture is presented; Sharpen only's picture was sharpened at the stream's
    /// size already and is presented as it is, scaled to the view.
    var sharpenAtPresentation: Bool
    var dimensions: UpscalerDimensions
}

/// Spatial reconstructs the current RGB frame; Sharpen only applies CAS at the stream's size.
/// Spatial output is sharpened during presentation. HDR retains its encoded PQ/HLG values in 0–1.
/// Used from the renderer's drawing thread only.
final class MetalUpscaler {
    /// What the stream's RGB picture (the scalers' colour input) must allow besides being drawn into.
    static let sourceUsage: MTLTextureUsage = [.renderTarget, .shaderRead]

    let support: MetalFXSupport
    private let cache: MetalPipelineCache
    private var scaler: MetalFXScaler?

    init(cache: MetalPipelineCache, support: MetalFXSupport) {
        self.cache = cache
        self.support = support
    }

    /// The largest texture side the GPU takes.
    var maxTextureSize: Int { cache.device.supportsFamily(.apple3) || cache.device.supportsFamily(.mac2) ? 16_384 : 8192 }


    func releaseResources() {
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
    /// samples; nil when a texture, a scaler or a pass could not be made.
    func upscale(
        source: any MTLTexture, mode: UpscalerMode, presentation: (width: Int, height: Int), supersamplingLevel: Int,
        commandBuffer: any MTLCommandBuffer
    ) -> UpscaledPicture? {
        let stream = (width: source.width, height: source.height)
        if mode == .sharpen {
            // No scaling at any supersampling level: the internal size is the stream's, only the pass runs
            let dimensions = UpscalerDimensions(
                presentationWidth: presentation.width, presentationHeight: presentation.height,
                internalWidth: stream.width, internalHeight: stream.height)
            return UpscaledPicture(texture: source, sharpenAtPresentation: false, dimensions: dimensions)
        }
        var dimensions = UpscalerDimensions.plan(
            source: stream, presentation: presentation, maxTextureSize: maxTextureSize,
            supersamplingLevel: supersamplingLevel)
        guard let output = Self.scalerOutput(
            input: stream, target: (dimensions.internalWidth, dimensions.internalHeight), scales: support.scales(mode))
        else {
            // MetalFX only enlarges: a stream as large as the picture or larger is sampled into it directly
            return UpscaledPicture(texture: source, sharpenAtPresentation: true, dimensions: dimensions)
        }
        guard support.supports(mode) else {
            (dimensions.internalWidth, dimensions.internalHeight) = stream
            return UpscaledPicture(texture: source, sharpenAtPresentation: true, dimensions: dimensions)
        }
        dimensions.internalWidth = output.width
        dimensions.internalHeight = output.height
        let key = MetalFXScaler.Key(
            mode: mode, inputWidth: stream.width, inputHeight: stream.height, outputWidth: output.width,
            outputHeight: output.height, format: source.pixelFormat)
        if scaler?.key != key {
            scaler = MetalFXScaler(key: key, cache: cache)
        }
        guard let scaler else { return nil }
        guard scaler.encodeSpatial(color: source, commandBuffer: commandBuffer) else { return nil }
        return UpscaledPicture(texture: scaler.output, sharpenAtPresentation: true, dimensions: dimensions)
    }

    /// Sharpens at the stream's size.
    func sharpen(
        _ picture: UpscaledPicture, sharpness: Float, into target: any MTLTexture, commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let stream = (width: picture.texture.width, height: picture.texture.height)
        return cache.draw(
            "casFragment", into: target, textures: [picture.texture],
            uniforms: CASUniforms(sampled: stream, strength: sharpness), clear: true, pass: .sharpen,
            commandBuffer: commandBuffer)
    }

    /// The presentation pass: samples `picture` into `viewport` of `target`, sharpened by `sharpness` in the MetalFX modes.
    func present(
        _ picture: UpscaledPicture, sharpness: Float, into target: any MTLTexture, viewport: MTLViewport?, crop: SIMD4<Float>,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let sampled = (width: picture.texture.width, height: picture.texture.height)
        return cache.draw(
            "casFragment", into: target, textures: [picture.texture],
            uniforms: CASUniforms(sampled: sampled, strength: picture.sharpenAtPresentation ? sharpness : 0),
            viewport: viewport, crop: crop, clear: true, pass: .present, commandBuffer: commandBuffer)
    }
}

/// One Spatial scaler and output texture, recreated when the sizes or format change.
/// Kept as `AnyObject` because MetalFX exists on tvOS only from 27.1.
final class MetalFXScaler {
    struct Key: Equatable {
        var mode: UpscalerMode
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
        guard key.mode == .spatial, #available(tvOS 27.1, *) else { return nil }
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
