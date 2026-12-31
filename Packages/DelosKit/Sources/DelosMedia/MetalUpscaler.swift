import Foundation
import Metal

/// The GPU passes of an upscaled drawing that a ``GPUPassObserver`` can time apart.
enum GPUPass: Int, CaseIterable, Sendable {
    /// DELOS Pearl's compute pass: deblocking, upscale and sharpen (``MetalPearl``).
    case conversion, pearl, sharpen, present
    /// Ambient mode's passes (``MetalAmbient``), together.
    case ambient
    /// DELOS Tide's compute passes (``MetalTide``: luma, motion, camera, dense field), together.
    case tide
}

/// Sees each pass descriptor before its encoder is made (to attach counter sample buffers, for example).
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
    /// Compute pipelines by kernel and function constants' key (``MetalComputeKernels``).
    private var computes: [String: any MTLComputePipelineState] = [:]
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

    /// The compute pipeline of `kernel` with the function constants `constants`, whose `key` names them (the same key, the
    /// same constants), made once for the cache's lifetime.
    func compute(
        _ kernel: String, constants: (values: MTLFunctionConstantValues, key: String)?
    ) -> (any MTLComputePipelineState)? {
        let name = constants.map { kernel + "#" + $0.key } ?? kernel
        if let pipeline = computes[name] { return pipeline }
        let function = if let constants {
            try? library.makeFunction(name: kernel, constantValues: constants.values)
        } else {
            library.makeFunction(name: kernel)
        }
        guard let function, let made = try? device.makeComputePipelineState(function: function) else { return nil }
        computes[name] = made
        return made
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
        if let uniforms {
            withMetalBytes(of: uniforms) { encoder.setFragmentBytes($0, length: $1, index: 0) }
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
/// PearlShaders.metal), with the function constants `constants` (DELOS Pearl's net) if any, whose key names them. The
/// pipelines are the cache's (``MetalPipelineCache/compute(_:constants:)``), made once per kernel and key, so a new
/// ``MetalPearl`` with the same constants (the debug net switch, the upscaler off and on) compiles nothing again: a compile
/// on the drawing thread took the stream's refreshes away for up to a second on the iPad (2026-12-13).
final class MetalComputeKernels {
    let cache: MetalPipelineCache
    private let constants: (values: MTLFunctionConstantValues, key: String)?
    private var pipelines: [String: any MTLComputePipelineState] = [:]

    init(cache: MetalPipelineCache, constants: (values: MTLFunctionConstantValues, key: String)? = nil) {
        self.cache = cache
        self.constants = constants
    }

    /// Dispatches `kernel` over `size` threads in `group` × `group` threadgroups (the kernels bound-check), with `uniforms`
    /// at buffer 0 and `buffer` at buffer 1. False when the kernel cannot be made.
    func dispatch<Uniforms: BitwiseCopyable>(
        _ kernel: String, textures: [any MTLTexture], uniforms: Uniforms, buffer: (any MTLBuffer)? = nil,
        size: (width: Int, height: Int), group: Int = 8, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        withMetalBytes(of: uniforms) { encoder.setBytes($0, length: $1, index: 0) }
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
        guard let made = cache.compute(kernel, constants: constants) else { return nil }
        pipelines[kernel] = made
        return made
    }
}

/// Hands `body` the bytes of `uniforms` and how many the Metal struct has: its size there is Swift's stride, so the padding after the last member goes along.
private func withMetalBytes<Uniforms: BitwiseCopyable>(of uniforms: Uniforms, _ body: (UnsafeRawPointer, Int) -> Void) {
    withUnsafeTemporaryAllocation(of: Uniforms.self, capacity: 1) { room in
        room.initialize(repeating: uniforms)
        body(UnsafeRawPointer(room.baseAddress!), MemoryLayout<Uniforms>.stride)
    }
}

/// UpscalerShaders.metal `SharpenUniforms`.
struct SharpenUniforms {
    /// 1 / width, 1 / height of the sampled texture.
    var texelSize: SIMD2<Float>
    /// The sharpness, 0–1.
    var strength: Float

    init(sampled: (width: Int, height: Int), strength: Float) {
        texelSize = SIMD2(1 / Float(sampled.width), 1 / Float(sampled.height))
        self.strength = strength
    }
}

/// What the upscaler made of one frame: the texture the presentation pass samples.
struct UpscaledPicture {
    var texture: any MTLTexture
    var dimensions: UpscalerDimensions
}

/// DELOS Pearl reconstructs and sharpens the stream's RGB picture at the upscaler's internal size, the Sharpness setting
/// being its gated extra sharpening (``MetalPearl``; DelosOutput.java:789-797 of DELOS for Android). The presentation pass
/// then resamples the picture into the view. Sharpen only applies CAS at the stream's size, into the view itself when the
/// picture is shown at that size. HDR retains its encoded PQ/HLG values in 0–1. Used from the renderer's drawing thread only.
final class MetalUpscaler {
    /// What the stream's RGB picture (the upscalers' colour input) must allow besides being drawn into.
    static let sourceUsage: MTLTextureUsage = [.renderTarget, .shaderRead]

    private let cache: MetalPipelineCache
    private var pearl: MetalPearl
    /// DELOS Pearl's output at the internal size (DelosOutput's `supersampleTexture`).
    private var output: (any MTLTexture)?

    init(cache: MetalPipelineCache) {
        self.cache = cache
        pearl = MetalPearl(cache: cache)
    }

    /// The largest texture side the GPU takes.
    var maxTextureSize: Int { cache.device.supportsFamily(.apple3) || cache.device.supportsFamily(.mac2) ? 16_384 : 8192 }

    func releaseResources() {
        pearl.releaseResources()
        output = nil
    }

    /// Encodes the upscaling of `source` for a picture of `presentation` pixels and returns what the presentation pass
    /// samples; nil when a texture or a pass could not be made. DELOS Pearl runs at every size, also for a stream
    /// as large as the picture or larger (DelosOutput.java:751-798), and sharpens by `sharpness` (the Sharpness setting,
    /// 0–1). `hdr`: the stream is HDR video (the net of DELOS Pearl gets it as a feature); `qn`: the net's bit-rate input
    /// (``PearlQuality/qn``); `frame`: the inputs of DELOS Pearl's steps (``MetalPearl/Frame``); `net`: the neural model DELOS
    /// Pearl runs (the Neural model setting): Pearl starts again when it changes.
    func upscale(
        source: any MTLTexture, mode: UpscalerMode, presentation: (width: Int, height: Int), supersamplingLevel: Int,
        net: PearlNet = .default, sharpness: Float, hdr: Bool, qn: Float, frame: MetalPearl.Frame = MetalPearl.Frame(), commandBuffer: any MTLCommandBuffer
    ) -> UpscaledPicture? {
        let stream = (width: source.width, height: source.height)
        if mode == .sharpen {
            // No scaling at any supersampling level: the internal size is the stream's, only the pass runs
            let dimensions = UpscalerDimensions(
                presentationWidth: presentation.width, presentationHeight: presentation.height,
                internalWidth: stream.width, internalHeight: stream.height)
            return UpscaledPicture(texture: source, dimensions: dimensions)
        }
        let dimensions = UpscalerDimensions.plan(
            source: stream, presentation: presentation, maxTextureSize: maxTextureSize,
            supersamplingLevel: supersamplingLevel)
        if output?.width != dimensions.internalWidth || output?.height != dimensions.internalHeight
            || output?.pixelFormat != source.pixelFormat {
            output = cache.texture(
                source.pixelFormat, width: dimensions.internalWidth, height: dimensions.internalHeight,
                usage: [.shaderRead, .shaderWrite])
        }
        guard let output, let encoder = cache.computeEncoder(.pearl, commandBuffer: commandBuffer) else { return nil }
        if pearl.model != net {
            pearl.releaseResources()
            pearl = MetalPearl(cache: cache, model: net)
        }
        let encoded = pearl.encode(
            source: source, into: output, sharpness: sharpness, hdr: hdr, qn: qn, frame: frame, encoder: encoder)
        encoder.endEncoding()
        return encoded ? UpscaledPicture(texture: output, dimensions: dimensions) : nil
    }

    /// Sharpens at the stream's size into `viewport` of `target`, which has that size (nil: the whole target).
    func sharpen(
        _ picture: UpscaledPicture, sharpness: Float, into target: any MTLTexture, viewport: MTLViewport? = nil,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let stream = (width: picture.texture.width, height: picture.texture.height)
        return cache.draw(
            "casFragment", into: target, textures: [picture.texture],
            uniforms: SharpenUniforms(sampled: stream, strength: sharpness), viewport: viewport, clear: true, pass: .sharpen,
            commandBuffer: commandBuffer)
    }

    /// The presentation pass: resamples `picture` into `viewport` of `target`.
    func present(
        _ picture: UpscaledPicture, sharpness: Float, into target: any MTLTexture, viewport: MTLViewport?, crop: SIMD4<Float>,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let sampled = (width: picture.texture.width, height: picture.texture.height)
        return cache.draw(
            "presentFragment", into: target, textures: [picture.texture],
            uniforms: SharpenUniforms(sampled: sampled, strength: sharpness),
            viewport: viewport, crop: crop, clear: true, pass: .present, commandBuffer: commandBuffer)
    }
}
