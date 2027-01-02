import CoreVideo
import Foundation
import Metal
import QuartzCore

/// Where a picture goes on a target for a scale mode (Android `StreamDisplayPlanner`'s aspect ratio and fill flag, which
/// size the stream's SurfaceView): the viewport on the target, the part of the picture it shows, and the size of the whole
/// picture in pixels (the upscaler's presentation size; larger than the target for Fill).
struct PictureGeometry {
    var viewport: MTLViewport
    /// Origin and size of the shown part, in picture coordinates (0–1).
    var crop: SIMD4<Float>
    var presentationWidth: Int
    var presentationHeight: Int

    /// The whole picture of `video` pixels at its own size: each of its pixels on one pixel of the target.
    func isUnscaled(video: (width: Int, height: Int)) -> Bool {
        crop == MetalPipelineCache.wholePicture && viewport.width == Double(video.width) && viewport.height == Double(video.height)
    }

    /// The pixels a target may have more than the picture each way and still show it unscaled: a stream at the screen's own
    /// resolution has even sides, one pixel less than an odd screen side (iPhone Duo's inner display, 2853 × 2007). Scaling
    /// the picture by that pixel would blur all of it.
    static let oddSide = 1

    /// [topAligned] (`checkbox_enable_view_top_center`): Fit puts the picture at the top of the target instead of the
    /// middle, and Fill cuts off only its bottom; Stretch fills the target either way.
    static func make(
        video: (width: Int, height: Int), target: (width: Int, height: Int), mode: VideoScaleMode, topAligned: Bool = false
    ) -> PictureGeometry {
        let whole = MTLViewport(originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: 0, zfar: 1)
        guard video.width > 0, video.height > 0, target.width > 0, target.height > 0 else {
            return PictureGeometry(viewport: whole, crop: MetalPipelineCache.wholePicture, presentationWidth: target.width, presentationHeight: target.height)
        }
        if video != target, (0...oddSide).contains(target.width - video.width), (0...oddSide).contains(target.height - video.height) {
            return PictureGeometry(
                viewport: MTLViewport(originX: 0, originY: 0, width: Double(video.width), height: Double(video.height), znear: 0, zfar: 1),
                crop: MetalPipelineCache.wholePicture, presentationWidth: video.width, presentationHeight: video.height)
        }
        switch mode {
        case .fit:
            var fitted = MetalFrameDrawer.fittedViewport(video: video, target: target)
            if topAligned { fitted.originY = 0 }
            return PictureGeometry(
                viewport: fitted, crop: MetalPipelineCache.wholePicture,
                presentationWidth: Int(fitted.width), presentationHeight: Int(fitted.height))
        case .stretch:
            return PictureGeometry(
                viewport: whole, crop: MetalPipelineCache.wholePicture, presentationWidth: target.width, presentationHeight: target.height)
        case .fill:
            let scale = max(Double(target.width) / Double(video.width), Double(target.height) / Double(video.height))
            let width = max(Double(target.width), (Double(video.width) * scale).rounded())
            let height = max(Double(target.height), (Double(video.height) * scale).rounded())
            let shown = SIMD2<Float>(Float(Double(target.width) / width), Float(Double(target.height) / height))
            return PictureGeometry(
                viewport: whole, crop: SIMD4((1 - shown.x) / 2, topAligned ? 0 : (1 - shown.y) / 2, shown.x, shown.y),
                presentationWidth: Int(width), presentationHeight: Int(height))
        }
    }
}

/// What the renderer asks of the upscaler for one drawing.
struct UpscaleRequest {
    var settings: UpscalerSettings
    /// The frame's number: repeated drawings reuse the upscaled picture.
    var sequence: Int
    /// DELOS Pearl's bit-rate input for this frame (``PearlQuality/qn``).
    var qn: Float
    /// The stream's quantiser records for DELOS Pearl's steps (``PearlQuality/qp``; nil: none) and the frame's presentation
    /// time in microseconds, which finds its record (``StreamQp/drawn(ptsUs:)``).
    var qp: StreamQp? = nil
    var ptsUs: UInt64? = nil
}

/// What a drawing through the upscaler did, for the renderer's statistics and load decisions.
struct UpscaleReport {
    /// The mode that ran.
    var mode: UpscalerMode
    var dimensions: UpscalerDimensions
    /// True when this frame was upscaled now, false when an earlier upscaled picture was presented again.
    var fresh: Bool
}

/// Draws decoded pictures into Metal textures: the pixel buffer's planes become textures through a
/// `CVMetalTextureCache` (no copy: they share the IOSurface), a fragment shader converts the Y'CbCr to RGB
/// (``ColorConversion``) and the picture is placed on the target by the scale mode, on black. With the upscaler the
/// picture is converted at its own size first and the ``MetalUpscaler`` reconstructs and presents it.
///
/// Used from one thread at a time (the display link's).
final class MetalFrameDrawer: @unchecked Sendable {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let cache: MetalPipelineCache
    private let textureCache: CVMetalTextureCache
    private let upscaler: MetalUpscaler
    private var tide: MetalTide?
    /// Ambient mode's textures and Glow's state while it is on.
    private var ambient: MetalAmbient?
    /// The arrival pass's source (``LaunchArrival``), kept from frame to frame while it runs.
    private var arrivalTexture: (any MTLTexture)?
    /// The picture converted to RGB at its own size, the upscaler's input (Android's `colorTexture`).
    private var sourceTexture: (any MTLTexture)?
    /// Sharpen only's output at the stream's size, for a picture that is scaled, posed or kept by DELOS Tide; a picture at
    /// its own size is sharpened into the target itself (``UpscaleKey/sharpensIntoTarget``).
    private var sharpenedTexture: (any MTLTexture)?
    private var upscaled: (key: UpscaleKey, picture: UpscaledPicture)?
    /// DELOS Pearl's test before it shows a near-empty frame's previous picture again (``PearlSteps/reuseNearEmpty``) and
    /// the decoded frame of the picture Pearl last drew, its reference (Android DelosOutput's `pearlRepeat`). The grids are
    /// read only for a frame below the mean: the reference is kept as its decoded frame, not as its grid.
    private var pearlRepeat = PictureChange()
    private var pearlReference: CVPixelBuffer?
    private var drawn = 0
    /// What the last drawing through the upscaler did; nil when it was drawn directly.
    private(set) var lastReport: UpscaleReport?
    /// Every drawing's passes are timed (``StreamPerf``'s breakdown); otherwise only Sharpen only's (the statistics' reading).
    private let timed: Bool
    /// Times the passes apart; made at the first drawing that is timed, nil when the GPU has no timestamps.
    private(set) lazy var passTimer = GPUPassTimer(device: device)
    /// The last drawing's pass samples, to read once its command buffer has completed; nil when it was not timed.
    private(set) var lastPasses: GPUPassTimer.Drawing?

    private struct UpscaleKey: Equatable {
        var sequence: Int
        var mode: UpscalerMode
        var presentationWidth: Int
        var presentationHeight: Int
        var level: Int
        var net: PearlNet
        var sharpness: Int
        var format: MTLPixelFormat
        /// Sharpen only at the picture's own size: the kept picture is the converted one, and each drawing sharpens it into
        /// its target (Android draws `sharpen_only.frag` into its output too).
        var sharpensIntoTarget: Bool
    }

    /// `timed`: every drawing's passes are sampled (``passTimer``).
    init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), timed: Bool = false) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: .module) else { return nil }
        var textureCache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache) == kCVReturnSuccess, let textureCache else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.textureCache = textureCache
        cache = MetalPipelineCache(device: device, library: library)
        upscaler = MetalUpscaler(cache: cache)
        self.timed = timed
    }

    /// The rectangle of a `width` × `height` target the picture fills, in pixels: as large as fits, in the middle.
    static func fittedViewport(video: (width: Int, height: Int), target: (width: Int, height: Int)) -> MTLViewport {
        guard video.width > 0, video.height > 0, target.width > 0, target.height > 0 else {
            return MTLViewport(originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: 0, zfar: 1)
        }
        let scale = min(Double(target.width) / Double(video.width), Double(target.height) / Double(video.height))
        let width = (Double(video.width) * scale).rounded(), height = (Double(video.height) * scale).rounded()
        return MTLViewport(
            originX: ((Double(target.width) - width) / 2).rounded(), originY: ((Double(target.height) - height) / 2).rounded(),
            width: width, height: height, znear: 0, zfar: 1)
    }

    /// Encodes the drawing of `pixelBuffer` into `target` in `commandBuffer`, placed by `scaleMode` (at the top when
    /// `topAligned`, ``PictureGeometry/make(video:target:mode:topAligned:)``). With an `upscale`
    /// request the upscaler draws it (``lastReport`` says what it did). With an `arrival` pose the picture (converted, or
    /// upscaled) is first drawn into an RGB texture with mip levels (8-bit, or half floats for 10-bit pictures, which keep
    /// HDR's encoded values), and the arrival pass draws it posed. False when the buffer's format is not drawable or a
    /// texture or pass could not be made. With an `ambient` request that is on, a fitted picture's bars are filled
    /// (``MetalAmbient``); a fill that cannot be drawn leaves them black and does not fail the drawing. With a `generation`
    /// (DELOS Tide on) the picture goes into Tide's ring and the target shows what ``TideDrawing`` asks for
    /// (``tideGenerated`` says whether that was a generated frame); a step draws no picture at all.
    func draw(
        _ pixelBuffer: CVPixelBuffer, conversion: ColorConversion, into target: any MTLTexture,
        commandBuffer: any MTLCommandBuffer, arrival: ArrivalPose? = nil, scaleMode: VideoScaleMode = .fit,
        topAligned: Bool = false, upscale: UpscaleRequest? = nil, generation: TideDrawing? = nil,
        ambient request: AmbientRequest? = nil
    ) -> Bool {
        lastReport = nil
        tideGenerated = false
        let timer = timed || upscale?.settings.mode == .sharpen ? passTimer : nil
        cache.passObserver = timer
        timer?.begin()
        defer { lastPasses = timer?.end() }
        let output = target
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        let geometry = PictureGeometry.make(
            video: (width, height), target: (output.width, output.height), mode: scaleMode, topAligned: topAligned)
        let target: any MTLTexture
        if let generation {
            if tide == nil { tide = MetalTide(cache: cache) }
            guard let tide, tide.prepare(like: output, video: (width, height), geometry: geometry) else { return false }
            switch generation {
            case .interpolated(let tau):
                let drew = tide.step(tau: tau, into: output, commandBuffer: commandBuffer)
                tideGenerated = tide.generated
                return drew
            case .newest:
                return tide.showNewest(into: output, commandBuffer: commandBuffer)
            case .picture:
                target = tide.slot(newPicture: true)
            case .redraw:
                target = tide.slot(newPicture: false)
            }
        } else {
            tide = nil
            target = output
        }
        let wide = conversion.bitDepth > 8
        // With Tide the picture goes into its ring; its luma and the frame follow below
        let drew: Bool
        if let upscale {
            // With frame generation DELOS Pearl keeps its result's luma and carries detail along Tide's motion (a redraw of
            // the same picture without motion)
            var pearlTide: PearlTide?
            if let tide, let generation {
                switch generation {
                case .picture(let next): pearlTide = PearlTide(samePicture: false, motion: tide.pearlMotion(stream: (width, height), next: next))
                case .redraw: pearlTide = PearlTide(samePicture: true, motion: nil)
                case .interpolated, .newest: break
                }
            }
            drew = drawUpscaled(
                pixelBuffer, conversion: conversion, size: (width, height), wide: wide, into: target, geometry: geometry,
                commandBuffer: commandBuffer, arrival: arrival, request: upscale, tide: pearlTide)
        } else {
            releaseUpscaler()
            drew = drawDirect(
                pixelBuffer, conversion: conversion, size: (width, height), wide: wide, into: target, geometry: geometry,
                commandBuffer: commandBuffer, arrival: arrival)
        }
        guard drew else {
            // The ring's slot holds part of a picture: the pair starts over
            tide?.reset()
            return false
        }
        if let request, request.settings.enabled, scaleMode == .fit {
            if ambient == nil { ambient = MetalAmbient(cache: cache) }
            // Drawn into the real picture, so Tide's generated frames keep it
            _ = ambient?.draw(
                request, picture: (width, height), wide: wide, into: target, geometry: geometry, commandBuffer: commandBuffer,
                luma: { [self] in
                    // The letterbox detection reads the decoded luma plane, kept until the GPU is done with it
                    guard let plane = planeTexture(pixelBuffer, plane: 0, format: wide ? .r16Unorm : .r8Unorm),
                          let texture = CVMetalTextureGetTexture(plane)
                    else { return nil }
                    let held = HeldTextures([plane], of: pixelBuffer, cache: textureCache)
                    commandBuffer.addCompletedHandler { _ in withExtendedLifetime(held) {} }
                    let range = conversion.uniforms.range
                    return AmbientLuma(texture: texture, range: SIMD2(range.x, range.y))
                }
            ) { texture, viewport, crop in
                convert(pixelBuffer, conversion: conversion, into: texture, viewport: viewport, crop: crop, pass: .ambient,
                        commandBuffer: commandBuffer)
            }
        } else {
            ambient = nil
        }
        if let tide, let generation {
            if case .picture(let picture) = generation {
                // Decode-plane luma is independent of conversion, scaling, sharpening and the display's aspect ratio
                guard let luma = planeTexture(pixelBuffer, plane: 0, format: conversion.bitDepth > 8 ? .r16Unorm : .r8Unorm),
                      let source = CVMetalTextureGetTexture(luma)
                else {
                    tide.reset()
                    return false
                }
                let range = conversion.uniforms.range
                guard tide.real(luma: source, range: SIMD2(range.x, range.y), picture: picture, into: output,
                                commandBuffer: commandBuffer)
                else { return false }
                tideGenerated = tide.generated
                let held = HeldTextures([luma], of: pixelBuffer, cache: textureCache)
                commandBuffer.addCompletedHandler { _ in withExtendedLifetime(held) {} }
            } else {
                guard tide.showNewest(into: output, commandBuffer: commandBuffer) else { return false }
            }
        }
        drawn += 1
        if drawn % 60 == 0 { CVMetalTextureCacheFlush(textureCache, 0) }
        return true
    }

    func resetFrameGeneration() { tide?.reset() }

    /// DELOS Tide's fast-camera pairs so far (``MetalTideCamera``), for the throughput line.
    var tideFastPairs: Int { tide?.camera?.fastPairs ?? 0 }

    /// Ambient mode's letterbox trim is still easing: the picture needs drawing again even without a new frame.
    var ambientMoving: Bool { ambient?.moving ?? false }

    /// The last drawing showed a frame DELOS Tide generated (the anchor or a step between two pictures).
    private(set) var tideGenerated = false

    private func drawDirect(
        _ pixelBuffer: CVPixelBuffer, conversion: ColorConversion, size: (width: Int, height: Int), wide: Bool,
        into target: any MTLTexture, geometry: PictureGeometry, commandBuffer: any MTLCommandBuffer, arrival: ArrivalPose?
    ) -> Bool {
        if let arrival, let source = arrivalSource(width: size.width, height: size.height, wide: wide) {
            let whole = MTLViewport(originX: 0, originY: 0, width: Double(size.width), height: Double(size.height), znear: 0, zfar: 1)
            guard convert(pixelBuffer, conversion: conversion, into: source, viewport: whole, crop: MetalPipelineCache.wholePicture,
                          commandBuffer: commandBuffer)
            else { return false }
            return drawArrival(source, pose: arrival, into: target, geometry: geometry, commandBuffer: commandBuffer)
        }
        // The arrival is over (or has not begun): its texture is not kept for the rest of the stream
        arrivalTexture = nil
        return convert(pixelBuffer, conversion: conversion, into: target, viewport: geometry.viewport, crop: geometry.crop,
                       pass: .present, commandBuffer: commandBuffer)
    }

    /// DELOS Tide's part of a picture DELOS Pearl draws (Android DelosOutput's `pearlFrame.tide`): whether it is the same
    /// game picture again, and the motion from Pearl's last picture (``MetalTide/pearlMotion(stream:next:)``).
    struct PearlTide {
        var samePicture: Bool
        var motion: (field: any MTLTexture, scale: SIMD2<Float>)?
    }

    private func drawUpscaled(
        _ pixelBuffer: CVPixelBuffer, conversion: ColorConversion, size: (width: Int, height: Int), wide: Bool,
        into target: any MTLTexture, geometry: PictureGeometry, commandBuffer: any MTLCommandBuffer, arrival: ArrivalPose?,
        request: UpscaleRequest, tide: PearlTide?
    ) -> Bool {
        let settings = request.settings
        let mode = settings.mode
        let format: MTLPixelFormat = wide ? .rgba16Float : .rgba8Unorm
        let sharpensIntoTarget = mode == .sharpen && arrival == nil && tide == nil && geometry.isUnscaled(video: size)
        let key = UpscaleKey(
            sequence: request.sequence, mode: mode, presentationWidth: geometry.presentationWidth,
            presentationHeight: geometry.presentationHeight, level: settings.supersamplingLevel,
            net: settings.net, sharpness: settings.sharpness, format: format, sharpensIntoTarget: sharpensIntoTarget)
        let sharpness = Float(settings.effectiveSharpness) / 100
        let report: UpscaleReport
        let picture: UpscaledPicture
        // DELOS Pearl: the drawn picture's quantiser record (by its presentation time) and, without frame generation, whether
        // it is a near-empty repeat of the picture Pearl last drew, which then shows again as frame generation shows an
        // identical repeat (the steps bench: VideoToolbox's repeats, 2026-12-12)
        let fresh = upscaled?.key != key
        let streamQp = fresh && mode == .pearl ? request.qp : nil
        let record = streamQp.flatMap { qp in request.ptsUs.map { qp.drawn(ptsUs: $0) } } ?? 0
        var reuse = false
        if streamQp != nil, tide == nil, arrival == nil, PearlSteps.reuseNearEmpty {
            var same = upscaled?.key
            same?.sequence = key.sequence
            if same == key, StreamQp.belowMean(record), let reference = pearlReference {
                pearlRepeat.forget()
                _ = pearlRepeat.sample(reference)
                pearlRepeat.keepNewest()
                if pearlRepeat.sample(pixelBuffer) {
                    pearlRepeat.compareNewest()
                    reuse = pearlRepeat.difference.below(PearlSteps.reuseMaxChange)
                }
            }
            // A reused frame keeps the reference it repeats
            if !reuse { pearlReference = pixelBuffer }
        } else if fresh {
            pearlReference = nil
        }
        if let upscaled, !fresh || reuse {
            picture = upscaled.picture
            report = UpscaleReport(mode: mode, dimensions: picture.dimensions, fresh: false)
            if reuse { self.upscaled = (key, picture) }
        } else {
            if sourceTexture?.width != size.width || sourceTexture?.height != size.height || sourceTexture?.pixelFormat != format {
                sourceTexture = cache.texture(format, width: size.width, height: size.height, usage: MetalUpscaler.sourceUsage)
            }
            guard let source = sourceTexture else { return false }
            let whole = MTLViewport(
                originX: 0, originY: 0, width: Double(size.width), height: Double(size.height), znear: 0, zfar: 1)
            guard convert(pixelBuffer, conversion: conversion, into: source, viewport: whole, crop: MetalPipelineCache.wholePicture,
                          commandBuffer: commandBuffer)
            else { return false }
            var frame = MetalPearl.Frame()
            if let streamQp {
                frame.meanQstep = streamQp.meanQstep
                frame.qstep = streamQp.qstep(record)
            }
            if let tide {
                frame.tide = true
                frame.samePicture = tide.samePicture
                frame.motion = tide.motion?.field
                frame.motionScale = tide.motion?.scale ?? .zero
            }
            guard var made = upscaler.upscale(
                source: source, mode: mode, presentation: (geometry.presentationWidth, geometry.presentationHeight),
                supersamplingLevel: settings.supersamplingLevel, net: settings.net, sharpness: sharpness, hdr: conversion.isHDR,
                qn: request.qn, frame: frame, commandBuffer: commandBuffer)
            else { return false }
            report = UpscaleReport(mode: mode, dimensions: made.dimensions, fresh: true)
            if sharpensIntoTarget {
                sharpenedTexture = nil
            } else if mode == .sharpen {
                if sharpenedTexture?.width != size.width || sharpenedTexture?.height != size.height || sharpenedTexture?.pixelFormat != format {
                    sharpenedTexture = cache.texture(format, width: size.width, height: size.height, usage: [.renderTarget, .shaderRead])
                }
                guard let sharpened = sharpenedTexture,
                      upscaler.sharpen(made, sharpness: sharpness, into: sharpened, commandBuffer: commandBuffer)
                else { return false }
                made.texture = sharpened
            }
            picture = made
            upscaled = (key, picture)
        }
        if let arrival {
            // The arrival poses the upscaled picture: it is presented into the arrival's texture first, at the picture's
            // size for DELOS Pearl, at its own (the stream's) for Sharpen only
            let sourceSize = mode != .sharpen
                ? (width: geometry.presentationWidth, height: geometry.presentationHeight)
                : (width: picture.texture.width, height: picture.texture.height)
            guard let source = arrivalSource(width: sourceSize.width, height: sourceSize.height, wide: wide),
                  upscaler.present(picture, sharpness: sharpness, into: source, viewport: nil,
                                   crop: MetalPipelineCache.wholePicture, commandBuffer: commandBuffer),
                  drawArrival(source, pose: arrival, into: target, geometry: geometry, commandBuffer: commandBuffer)
            else { return false }
        } else {
            arrivalTexture = nil
            let drew = sharpensIntoTarget
                ? upscaler.sharpen(picture, sharpness: sharpness, into: target, viewport: geometry.viewport, commandBuffer: commandBuffer)
                : upscaler.present(picture, sharpness: sharpness, into: target, viewport: geometry.viewport,
                                   crop: geometry.crop, commandBuffer: commandBuffer)
            guard drew else { return false }
        }
        lastReport = report
        return true
    }

    /// The upscaler is off: release its textures and scaler.
    private func releaseUpscaler() {
        guard upscaled != nil || sourceTexture != nil else { return }
        upscaled = nil
        sourceTexture = nil
        sharpenedTexture = nil
        pearlReference = nil
        pearlRepeat.forget()
        upscaler.releaseResources()
    }

    /// The Y'CbCr to RGB conversion of `pixelBuffer` into `viewport` of `texture` (cleared to black first). `pass`: what
    /// the pass timer is told it is (the conversion into the drawable is the drawing's presentation).
    private func convert(
        _ pixelBuffer: CVPixelBuffer, conversion: ColorConversion, into texture: any MTLTexture, viewport: MTLViewport,
        crop: SIMD4<Float>, pass: GPUPass = .conversion, commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let wide = conversion.bitDepth > 8
        guard let luma = planeTexture(pixelBuffer, plane: 0, format: wide ? .r16Unorm : .r8Unorm),
              let chroma = planeTexture(pixelBuffer, plane: 1, format: wide ? .rg16Unorm : .rg8Unorm),
              let lumaTexture = CVMetalTextureGetTexture(luma), let chromaTexture = CVMetalTextureGetTexture(chroma)
        else { return false }
        guard cache.draw(
            "videoFragment", into: texture, textures: [lumaTexture, chromaTexture], uniforms: conversion.uniforms,
            viewport: viewport, crop: crop, clear: true, pass: pass, commandBuffer: commandBuffer)
        else { return false }
        // The textures must outlive the GPU's reading of them
        let held = HeldTextures([luma, chroma], of: pixelBuffer, cache: textureCache)
        commandBuffer.addCompletedHandler { _ in withExtendedLifetime(held) {} }
        return true
    }

    /// The arrival pass: mip levels of `source`, then `source` posed into the picture's place on `target`.
    private func drawArrival(
        _ source: any MTLTexture, pose: ArrivalPose, into target: any MTLTexture, geometry: PictureGeometry,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return false }
        blit.generateMipmaps(for: source)
        blit.endEncoding()
        return cache.draw(
            "arrivalFragment", into: target, textures: [source],
            uniforms: ArrivalUniforms(pose: pose, width: source.width, height: source.height),
            viewport: geometry.viewport, crop: geometry.crop, clear: true, commandBuffer: commandBuffer)
    }

    /// The arrival's RGB texture with a full mip chain, made again when the picture's size or depth changes.
    private func arrivalSource(width: Int, height: Int, wide: Bool) -> (any MTLTexture)? {
        let format: MTLPixelFormat = wide ? .rgba16Float : .rgba8Unorm
        if let source = arrivalTexture, source.width == width, source.height == height, source.pixelFormat == format {
            return source
        }
        let levels = Int(log2(Double(max(width, height)))) + 1
        arrivalTexture = cache.texture(format, width: width, height: height, levels: levels, usage: [.renderTarget, .shaderRead])
        return arrivalTexture
    }

    private func planeTexture(_ pixelBuffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, pixelBuffer, nil, format, CVPixelBufferGetWidthOfPlane(pixelBuffer, plane),
            CVPixelBufferGetHeightOfPlane(pixelBuffer, plane), plane, &texture)
        return status == kCVReturnSuccess ? texture : nil
    }
}
