import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Metal
import QuartzCore
import Synchronization

/// The Metal renderer's output on Apple TV (DELOS-apple#103): the system's video layer instead of a `CAMetalLayer`.
///
/// tvOS gives a `CAMetalLayer` no way to ask for HDR before tvOS 26 (`wantsExtendedDynamicRangeContent` is unavailable
/// there, `preferredDynamicRange` is tvOS 26), and its 4K drawables cost an A12 too much bandwidth to hold 4K 60 HDR.
/// Moonlight for tvOS hands the system its video, and Moonlight Pyro hands it the HDR pictures its Metal decoder made
/// (x420 into `AVSampleBufferDisplayLayer`); this output does the same and keeps every effect:
///
/// - A plain picture (no arrival, upscaler, DELOS Tide, Ambient or top alignment) goes to the layer as VideoToolbox
///   decoded it, with its colour tags and HDR metadata: no GPU work, the layer scales it (``setScaleMode(_:)``).
/// - A picture an effect draws is drawn as on the other devices, into an RGB texture the size of the layer, and packed
///   back to the decoder's two-plane format (`packBiplanar`, VideoLayerShaders.metal) with the decoded picture's tags, so
///   the layer gets one format throughout.
/// - Once an effect drew, every picture is drawn for ``effectRelease`` seconds after the last one that needed it, so the
///   layer does not switch between the two kinds at every change.
///
/// The layer reports no presentation per frame: a drawing counts as shown at its refresh, the pipeline's estimate
/// (``leadRefreshes``). Pictures go to the layer to be shown at once, in the order they were drawn: an effect frame whose
/// GPU work ends after a later picture was handed over, or after a flush, is dropped.
final class VideoLayerSink: @unchecked Sendable {
    /// Refreshes between the display link's callback and the refresh that shows a picture handed over in it [inference:
    /// the layer's lead time on an Apple TV is not measured yet].
    static let leadRefreshes = 1.0
    /// Seconds the drawn pictures go on after the last one that needed an effect.
    static let effectRelease = 3.0
    /// Pictures of the pool the layer and the drawings in flight may hold together; past it a drawing is dropped.
    static let poolLimit = 6

    nonisolated(unsafe) let layer: AVSampleBufferDisplayLayer
    private nonisolated(unsafe) let renderer: AVSampleBufferVideoRenderer
    private let device: any MTLDevice
    private let pack: any MTLComputePipelineState
    private let textureCache: CVMetalTextureCache

    /// An order and the flush it belongs to, taken when a drawing starts.
    struct Ticket: Sendable {
        var order: Int
        var generation: Int
    }

    private struct PoolKey: Equatable {
        var format: OSType
        var width: Int
        var height: Int
    }

    private struct State {
        var pixelSize = (width: 0, height: 0)
        var effectUntil = -Double.infinity
        var nextOrder = 0
        var shownOrder = -1
        var generation = 0
        var format: CMVideoFormatDescription?
        var pool: CVPixelBufferPool?
        var poolKey: PoolKey?
        var intermediate: (any MTLTexture)?
    }

    private let state = Mutex(State())
    /// Held while a picture is checked and enqueued, so two hand-overs from different threads keep their order.
    private let handing = NSLock()

    /// Nil when the pack kernel or the texture cache cannot be made.
    @MainActor
    init?(device: any MTLDevice, library: any MTLLibrary) {
        var cache: CVMetalTextureCache?
        guard let function = library.makeFunction(name: "packBiplanar"),
              let pack = try? device.makeComputePipelineState(function: function),
              CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess, let cache
        else { return nil }
        self.device = device
        self.pack = pack
        textureCache = cache
        layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = DisplayLayerRenderer.gravity(.fit)
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        renderer = layer.sampleBufferRenderer
    }

    /// The layer's pixel size; nil before the first layout.
    var pixelSize: (width: Int, height: Int)? {
        let size = state.withLock { $0.pixelSize }
        return size.width > 0 && size.height > 0 ? size : nil
    }

    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = bounds
        CATransaction.commit()
        let size = (width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded()))
        state.withLock { $0.pixelSize = size }
    }

    /// The decoded pictures are scaled by the layer; the drawn ones are already the layer's size.
    func setScaleMode(_ mode: VideoScaleMode) {
        DispatchQueue.main.async { [self] in layer.videoGravity = DisplayLayerRenderer.gravity(mode) }
    }

    /// Whether a drawing at `now` goes through the GPU: it needs an effect, or one did less than ``effectRelease`` ago.
    func drawsOnGPU(effect: Bool, now: Double) -> Bool {
        state.withLock { s in
            if effect { s.effectUntil = now + Self.effectRelease }
            return now < s.effectUntil
        }
    }

    /// The place of a drawing that starts now among those handed to the layer.
    func ticket() -> Ticket {
        state.withLock { s in
            defer { s.nextOrder += 1 }
            return Ticket(order: s.nextOrder, generation: s.generation)
        }
    }

    /// The RGB texture an effect drawing draws into, the layer's size: half floats' precision is not needed, the picture
    /// goes back to 8 or 10 bits (HDR's encoded values fit 10-bit unorm exactly). Reused: the queue orders its users.
    func drawingTarget(for conversion: ColorConversion) -> (any MTLTexture)? {
        guard let size = pixelSize else { return nil }
        let format: MTLPixelFormat = conversion.bitDepth > 8 ? .bgr10a2Unorm : .bgra8Unorm
        return state.withLock { s in
            if let texture = s.intermediate, texture.width == size.width, texture.height == size.height,
               texture.pixelFormat == format {
                return texture
            }
            let description = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: size.width, height: size.height, mipmapped: false)
            description.usage = [.renderTarget, .shaderRead]
            description.storageMode = .private
            s.intermediate = device.makeTexture(descriptor: description)
            return s.intermediate
        }
    }

    /// A picture of the pool for an effect drawing of `width` × `height`, in the decoder's format for `conversion`; nil
    /// when the layer and the drawings in flight hold ``poolLimit`` pictures already.
    func outputBuffer(for conversion: ColorConversion, width: Int, height: Int) -> CVPixelBuffer? {
        makeBuffer(format: Self.outputFormat(conversion), width: width, height: height)
    }

    /// Encodes the packing of `rgb` (``drawingTarget(for:)``) into `output` (``outputBuffer(for:width:height:)``), which
    /// gets the colour tags of `source`, the decoded picture it was drawn from. False when a texture cannot be made.
    func encodePack(
        _ rgb: any MTLTexture, into output: CVPixelBuffer, like source: CVPixelBuffer, conversion: ColorConversion,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        Self.copyColorTags(from: source, to: output)
        let wide = conversion.bitDepth > 8
        guard let luma = planeTexture(output, plane: 0, format: wide ? .r16Unorm : .r8Unorm),
              let chroma = planeTexture(output, plane: 1, format: wide ? .rg16Unorm : .rg8Unorm),
              let lumaTexture = CVMetalTextureGetTexture(luma), let chromaTexture = CVMetalTextureGetTexture(chroma),
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return false }
        let (kr, kb) = conversion.matrix.weights
        var uniforms = PackUniforms(
            range: conversion.uniforms.range, weights: SIMD2(Float(kr), Float(kb)),
            codeMax: wide ? 65535.0 / 64 : 255, unused: 0)
        encoder.setComputePipelineState(pack)
        encoder.setTexture(rgb, index: 0)
        encoder.setTexture(lumaTexture, index: 1)
        encoder.setTexture(chromaTexture, index: 2)
        encoder.setBytes(&uniforms, length: MemoryLayout<PackUniforms>.stride, index: 0)
        let width = pack.threadExecutionWidth, height = max(1, pack.maxTotalThreadsPerThreadgroup / width)
        encoder.dispatchThreadgroups(
            MTLSize(width: (chromaTexture.width + width - 1) / width, height: (chromaTexture.height + height - 1) / height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
        encoder.endEncoding()
        // The plane textures share the buffer's IOSurface: kept until the GPU is done with them
        let held = HeldTextures([luma, chroma], of: output, cache: textureCache)
        commandBuffer.addCompletedHandler { _ in withExtendedLifetime(held) {} }
        return true
    }

    /// Hands `pixelBuffer` to the layer to be shown at once, unless a later drawing was handed over already or the stream
    /// was flushed since `ticket` was taken. False when it was dropped.
    @discardableResult
    func show(_ pixelBuffer: CVPixelBuffer, ticket: Ticket) -> Bool {
        handing.lock()
        defer { handing.unlock() }
        let format = state.withLock { s -> CMVideoFormatDescription? in
            guard ticket.generation == s.generation, ticket.order > s.shownOrder else { return nil }
            s.shownOrder = ticket.order
            return DisplayLayerRenderer.format(of: pixelBuffer, last: &s.format)
        }
        guard let format, let sample = DisplayLayerRenderer.immediateSample(pixelBuffer, format: format) else { return false }
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
        return true
    }

    /// Drops the pictures waiting in the layer; drawings in flight are not shown.
    func flush() {
        state.withLock { $0.generation += 1 }
        renderer.flush()
    }

    // MARK: Pictures of the pool

    /// Whether the layer is given the decoded picture itself: VideoToolbox's two-plane 4:2:0 (PyroWave's 4:4:4 is drawn).
    static func showsAsDecoded(_ pixelBuffer: CVPixelBuffer) -> Bool {
        switch CVPixelBufferGetPixelFormatType(pixelBuffer) {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            true
        default: false
        }
    }

    /// The decoder's two-plane 4:2:0 format for the conversion (PyroWave's 4:4:4 goes out as 4:2:0 too).
    static func outputFormat(_ conversion: ColorConversion) -> OSType {
        switch (conversion.bitDepth > 8, conversion.range) {
        case (true, .limited): kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        case (true, .full): kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        case (false, .limited): kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case (false, .full): kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
    }

    /// The colour description of a picture: what the layer needs to show it, HDR's metadata included. A key the source
    /// lacks is taken off, so a recycled picture keeps no HDR metadata in an SDR stream.
    /// Immutable: the Core Foundation strings are constants.
    nonisolated(unsafe) static let colorTagKeys: [CFString] = [
        kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferYCbCrMatrixKey,
        kCVImageBufferMasteringDisplayColorVolumeKey, kCVImageBufferContentLightLevelInfoKey,
        kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocationBottomFieldKey,
    ]

    static func copyColorTags(from source: CVPixelBuffer, to target: CVPixelBuffer) {
        for key in colorTagKeys {
            if let value = CVBufferCopyAttachment(source, key, nil) {
                CVBufferSetAttachment(target, key, value, .shouldPropagate)
            } else {
                CVBufferRemoveAttachment(target, key)
            }
        }
    }

    private func makeBuffer(format: OSType, width: Int, height: Int) -> CVPixelBuffer? {
        let key = PoolKey(format: format, width: width, height: height)
        let pool = state.withLock { s -> CVPixelBufferPool? in
            if s.poolKey == key, let pool = s.pool { return pool }
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: format, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [String: Any](), kCVPixelBufferMetalCompatibilityKey: true,
            ]
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(
                kCFAllocatorDefault, [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary, attributes as CFDictionary,
                &made)
            s.pool = made
            s.poolKey = made == nil ? nil : key
            return made
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        let limit = [kCVPixelBufferPoolAllocationThresholdKey: Self.poolLimit] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, limit, &buffer) == kCVReturnSuccess
        else { return nil }
        return buffer
    }

    private func planeTexture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        let usage = [kCVMetalTextureUsage: MTLTextureUsage([.shaderWrite, .shaderRead]).rawValue] as CFDictionary
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, buffer, usage, format, CVPixelBufferGetWidthOfPlane(buffer, plane),
            CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &texture)
        return status == kCVReturnSuccess ? texture : nil
    }
}

/// The constants of `packBiplanar`; the layout matches the Metal struct of the same name (32 bytes).
struct PackUniforms {
    var range: SIMD4<Float>
    var weights: SIMD2<Float>
    var codeMax: Float
    var unused: Float
}

/// Starts and stops a renderer's refreshes (``MetalDisplayLinkTicker``, ``VideoLayerTicker``).
protocol RefreshTicking: AnyObject, Sendable {
    func start()
    func stop()
}

#if !os(macOS)
/// The refreshes of the video-layer output: a `CADisplayLink` on a thread of its own (`CAMetalDisplayLink` needs a Metal
/// layer). Its `targetTimestamp` is the next refresh, the CPU's deadline; the picture handed over then is expected
/// ``VideoLayerSink/leadRefreshes`` later, which is the refresh the pipeline plans for. Not on the Mac, whose display links
/// come from a view or a screen.
final class VideoLayerTicker: NSObject, RefreshTicking, @unchecked Sendable {
    private let handler: @Sendable (RefreshTick) -> Void
    private let sink: VideoLayerSink
    private let nominal: Double
    private let frameRate: Float
    private let running = Mutex(false)
    private let started = Mutex(false)

    init(sink: VideoLayerSink, frameRate: Double, handler: @escaping @Sendable (RefreshTick) -> Void) {
        self.sink = sink
        self.handler = handler
        self.frameRate = Float(max(frameRate, 1))
        nominal = 1 / max(frameRate, 1)
    }

    func start() {
        guard started.withLock({ state in
            defer { state = true }
            return !state
        }) else { return }
        running.withLock { $0 = true }
        let thread = Thread { [self] in
            let link = CADisplayLink(target: self, selector: #selector(refreshed(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: frameRate, maximum: frameRate, preferred: frameRate)
            let runLoop = RunLoop.current
            // Keeps the run loop alive between callbacks
            runLoop.add(Port(), forMode: .default)
            link.add(to: runLoop, forMode: .default)
            while running.withLock({ $0 }) {
                runLoop.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25))
            }
            // The link holds its target: invalidating it ends that cycle
            link.invalidate()
        }
        thread.name = "DELOS display link"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        running.withLock { $0 = false }
    }

    @objc private func refreshed(_ link: CADisplayLink) {
        running.withLock { active in
            guard active else { return }
            let measured = link.targetTimestamp - link.timestamp
            let refresh = measured > 0.5 * nominal && measured < 1.5 * nominal ? measured : nominal
            handler(RefreshTick(
                presentation: link.targetTimestamp + VideoLayerSink.leadRefreshes * refresh, refresh: refresh, drawable: nil,
                deadline: link.targetTimestamp, sink: sink))
        }
    }
}
#endif
