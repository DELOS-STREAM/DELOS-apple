import Foundation
import Metal
import QuartzCore
import Synchronization

/// What the renderer asks of Ambient mode for one drawing.
struct AmbientRequest {
    var settings: AmbientSettings
    /// The frame's number: Glow reads the picture's edges once per new frame.
    var sequence: Int
}

/// The bars around a fitted picture on its target, pixels; nil when the picture covers the target.
struct AmbientBars: Equatable {
    /// The bars are above and below the picture (else left and right).
    var topAndBottom: Bool
    /// The top or left bar's thickness, and the bottom or right one's (one may be 0 with a top-aligned picture).
    var first: Double
    var second: Double

    init?(viewport: MTLViewport, target: (width: Int, height: Int)) {
        let top = viewport.originY, bottom = Double(target.height) - viewport.originY - viewport.height
        let left = viewport.originX, right = Double(target.width) - viewport.originX - viewport.width
        if top + bottom >= 1 {
            (topAndBottom, first, second) = (true, max(0, top), max(0, bottom))
        } else if left + right >= 1 {
            (topAndBottom, first, second) = (false, max(0, left), max(0, right))
        } else {
            return nil
        }
    }

    /// The bars' rectangles on the target (only those at least a pixel thick).
    func rectangles(viewport: MTLViewport, target: (width: Int, height: Int)) -> [MTLViewport] {
        let width = Double(target.width), height = Double(target.height)
        var rects: [MTLViewport] = []
        if topAndBottom {
            if first >= 1 { rects.append(MTLViewport(originX: 0, originY: 0, width: width, height: first, znear: 0, zfar: 1)) }
            if second >= 1 {
                rects.append(MTLViewport(originX: 0, originY: height - second, width: width, height: second, znear: 0, zfar: 1))
            }
        } else {
            if first >= 1 { rects.append(MTLViewport(originX: 0, originY: 0, width: first, height: height, znear: 0, zfar: 1)) }
            if second >= 1 {
                rects.append(MTLViewport(originX: width - second, originY: 0, width: second, height: height, znear: 0, zfar: 1))
            }
        }
        return rects
    }
}

/// AmbientShaders.metal `AmbientBlurUniforms`.
struct AmbientBlurUniforms {
    var step: SIMD2<Float>
    var sigma: Float
    var radius: Float
}

/// AmbientShaders.metal `AmbientBandUniforms`.
struct AmbientBandUniforms {
    var topAndBottom: Float
    var slices: Float
    var band: Float
    var padding: Float = 0
}

/// AmbientShaders.metal `AmbientGlowUniforms`.
struct AmbientGlowUniforms {
    var size: SIMD2<Float>
    var padding = SIMD2<Float>(0, 0)
    var viewport: SIMD4<Float>
    var topAndBottom: Float
    var slices: Float
    var time: Float
    var margin: Float
    var bars: SIMD2<Float>
    var seeds: SIMD2<Float>
}

/// AmbientShaders.metal `AmbientCompositeUniforms`.
struct AmbientCompositeUniforms {
    var opacity: Float
    var saturation: Float
    var padding = SIMD2<Float>(0, 0)
}

/// Ambient mode on the Metal renderer (DELOS-android #174, the approved prototype `build/ambient-proto`): after the picture
/// is drawn, its bars are filled with a soft background made from the same frame. Nothing is drawn over the picture.
/// - Blur: the frame scaled to cover the screen, rendered at 1/12 of the screen's size, blurred and drawn with the opacity.
/// - Glow: the picture's edge bands are averaged into slices on the GPU and read back without waiting (one frame late);
///   ``AmbientGlow`` smooths them, and a light field drawn at 1/4 of the screen's size from those values is blurred and
///   drawn with the opacity.
///
/// Sizes in the prototype are pixels of a 1920-pixel-wide stage; here they scale with the screen's longer side.
/// Used from the drawing thread only; the readback's completion handlers hand their data over through a lock.
final class MetalAmbient {
    /// Blur's copy is this many times smaller than the screen, Glow's light field this many.
    static let blurDivisor = 12
    static let glowDivisor = 4
    /// The longest blur kernel, texels on each side.
    static let maximumRadius: Float = 64
    /// Readback buffers of the edge bands: more than drawings are ever in flight.
    static let readbacks = 3

    private let cache: MetalPipelineCache
    private let clock: () -> Double
    /// The small copy of the frame (Blur's fill or Glow's whole picture) and the blur's second texture.
    private var copy: (any MTLTexture)?
    private var spare: (any MTLTexture)?
    /// Glow's light field and its slices' average colours.
    private var field: (any MTLTexture)?
    private var band: (any MTLTexture)?
    private var buffers: [any MTLBuffer] = []
    private let readback = Readback()
    private var submitted = 0
    private var consumed = 0
    private var glow: AmbientGlow?
    private var lastSequence: Int?
    private var lastStep: Double?
    private var lastFrame: Double?
    /// Glow's own clock, seconds: it moves only with new frames, so a redraw of the same frame looks the same.
    private var time: Float = 0

    init(cache: MetalPipelineCache, clock: @escaping () -> Double = { CACurrentMediaTime() }) {
        self.cache = cache
        self.clock = clock
    }

    /// Encodes the fill of the bars around `geometry`'s picture on `target`. `picture` is the frame's size, `wide` a 10-bit
    /// frame (half-float textures), and `convert` draws the frame into a texture's viewport, showing `crop` of it.
    /// True when there are no bars (nothing to do) or the fill was encoded.
    func draw(
        _ request: AmbientRequest, picture: (width: Int, height: Int), wide: Bool, into target: any MTLTexture,
        geometry: PictureGeometry, commandBuffer: any MTLCommandBuffer,
        convert: (any MTLTexture, MTLViewport, SIMD4<Float>) -> Bool
    ) -> Bool {
        let size = (width: target.width, height: target.height)
        guard let bars = AmbientBars(viewport: geometry.viewport, target: size), picture.width > 0, picture.height > 0 else {
            return true
        }
        let settings = request.settings
        let scale = Float(max(size.width, size.height)) / 1920
        let layer: any MTLTexture
        let saturation: Float
        switch settings.style {
        case .blur:
            glow = nil
            guard let made = blurFill(settings, picture: picture, wide: wide, size: size, scale: scale,
                                      commandBuffer: commandBuffer, convert: convert)
            else { return false }
            layer = made
            saturation = AmbientSettings.blurSaturation
        case .glow:
            guard let made = glowField(request, bars: bars, picture: picture, wide: wide, geometry: geometry, size: size,
                                       scale: scale, commandBuffer: commandBuffer, convert: convert)
            else { return false }
            layer = made
            saturation = 1
        }
        let uniforms = AmbientCompositeUniforms(opacity: Float(settings.opacity) / 100, saturation: saturation)
        for rect in bars.rectangles(viewport: geometry.viewport, target: size) {
            let crop = SIMD4<Float>(
                Float(rect.originX / Double(size.width)), Float(rect.originY / Double(size.height)),
                Float(rect.width / Double(size.width)), Float(rect.height / Double(size.height)))
            guard cache.draw(
                "ambientCompositeFragment", into: target, textures: [layer], uniforms: uniforms, viewport: rect, crop: crop,
                load: true, pass: .ambient, commandBuffer: commandBuffer)
            else { return false }
        }
        return true
    }

    /// The part of the frame Blur's fill shows: the frame covers the screen and the prototype's margin around it (twice the
    /// blur plus 40 px), centred; the copy holds the screen's part of it.
    static func blurCrop(picture: (width: Int, height: Int), screen: (width: Int, height: Int), margin: Float) -> SIMD4<Float> {
        let width = Float(screen.width), height = Float(screen.height)
        let cover = max((width + 2 * margin) / Float(picture.width), (height + 2 * margin) / Float(picture.height))
        let shown = SIMD2<Float>(min(1, width / (cover * Float(picture.width))), min(1, height / (cover * Float(picture.height))))
        return SIMD4((1 - shown.x) / 2, (1 - shown.y) / 2, shown.x, shown.y)
    }

    private func blurFill(
        _ settings: AmbientSettings, picture: (width: Int, height: Int), wide: Bool, size: (width: Int, height: Int),
        scale: Float, commandBuffer: any MTLCommandBuffer, convert: (any MTLTexture, MTLViewport, SIMD4<Float>) -> Bool
    ) -> (any MTLTexture)? {
        let width = (size.width + Self.blurDivisor - 1) / Self.blurDivisor
        let height = (size.height + Self.blurDivisor - 1) / Self.blurDivisor
        guard let copy = texture(&copy, wide ? .rgba16Float : .rgba8Unorm, width: width, height: height),
              let spare = texture(&spare, copy.pixelFormat, width: width, height: height)
        else { return nil }
        let crop = Self.blurCrop(picture: picture, screen: size, margin: AmbientGlow.margin(blur: settings.blur, scale: scale))
        let whole = MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height), znear: 0, zfar: 1)
        guard convert(copy, whole, crop),
              blur(copy, spare: spare, sigma: Float(settings.blur) * scale / Float(Self.blurDivisor), commandBuffer: commandBuffer)
        else { return nil }
        return copy
    }

    private func glowField(
        _ request: AmbientRequest, bars: AmbientBars, picture: (width: Int, height: Int), wide: Bool,
        geometry: PictureGeometry, size: (width: Int, height: Int), scale: Float, commandBuffer: any MTLCommandBuffer,
        convert: (any MTLTexture, MTLViewport, SIMD4<Float>) -> Bool
    ) -> (any MTLTexture)? {
        let slices = AmbientGlow.slices(topAndBottom: bars.topAndBottom)
        if glow?.slices != slices {
            glow = AmbientGlow(slices: slices)
            lastStep = nil
        }
        let now = clock()
        if request.sequence != lastSequence {
            lastSequence = request.sequence
            if let lastFrame { time += Float(min(Double(AmbientGlow.maximumStep), max(0, now - lastFrame))) }
            lastFrame = now
            guard readEdges(slices: slices, topAndBottom: bars.topAndBottom, picture: picture, wide: wide,
                            commandBuffer: commandBuffer, convert: convert)
            else { return nil }
        }
        if let profile = readback.latest.withLock({ $0 }), profile.number > consumed, profile.slices == slices, var glow {
            consumed = profile.number
            glow.step(profiles: profile.profiles, dt: lastStep.map { Float(now - $0) } ?? 0)
            self.glow = glow
            lastStep = now
        }
        guard let glow else { return nil }
        let width = (size.width + Self.glowDivisor - 1) / Self.glowDivisor
        let height = (size.height + Self.glowDivisor - 1) / Self.glowDivisor
        guard let field = texture(&field, .rgba16Float, width: width, height: height),
              let spare = texture(&spare, .rgba16Float, width: width, height: height)
        else { return nil }
        let viewport = geometry.viewport
        let uniforms = AmbientGlowUniforms(
            size: SIMD2(Float(size.width), Float(size.height)),
            viewport: SIMD4(Float(viewport.originX), Float(viewport.originY), Float(viewport.width), Float(viewport.height)),
            topAndBottom: bars.topAndBottom ? 1 : 0, slices: Float(slices), time: time,
            margin: AmbientGlow.margin(blur: request.settings.blur, scale: scale),
            bars: SIMD2(Float(bars.first), Float(bars.second)), seeds: SIMD2(AmbientGlow.seeds.0, AmbientGlow.seeds.1))
        guard cache.draw(
            "ambientGlowFragment", into: field, textures: [], uniforms: uniforms, clear: true, data: Self.sliceData(glow),
            pass: .ambient, commandBuffer: commandBuffer),
            blur(field, spare: spare, sigma: AmbientGlow.softness * Float(request.settings.blur) * scale / Float(Self.glowDivisor),
                 commandBuffer: commandBuffer)
        else { return nil }
        return field
    }

    /// The slices as `ambientGlowFragment` reads them: colour and strength per slice of both edges, then the flares four
    /// to an entry.
    static func sliceData(_ glow: AmbientGlow) -> [SIMD4<Float>] {
        var data: [SIMD4<Float>] = []
        data.reserveCapacity(glow.slices * 2 + (glow.slices * 2 + 3) / 4)
        for edge in glow.edges {
            for i in 0..<glow.slices { data.append(SIMD4(edge.colour[i], edge.envelope[i])) }
        }
        let flares = glow.edges.flatMap(\.flare)
        for start in stride(from: 0, to: flares.count, by: 4) {
            var entry = SIMD4<Float>(0, 0, 0, 0)
            for j in 0..<min(4, flares.count - start) { entry[j] = flares[start + j] }
            data.append(entry)
        }
        return data
    }

    /// Glow, step 1: the picture into a small copy (four pixels per slice along the edges), the bands' slice averages into
    /// an N × 2 texture, and that into a buffer the CPU reads when the GPU has finished (no waiting here).
    private func readEdges(
        slices: Int, topAndBottom: Bool, picture: (width: Int, height: Int), wide: Bool, commandBuffer: any MTLCommandBuffer,
        convert: (any MTLTexture, MTLViewport, SIMD4<Float>) -> Bool
    ) -> Bool {
        let along = slices * 4
        let aspect = Double(picture.width) / Double(picture.height)
        let width = topAndBottom ? along : max(1, Int((Double(along) * aspect).rounded()))
        let height = topAndBottom ? max(1, Int((Double(along) / aspect).rounded())) : along
        if buffers.isEmpty {
            buffers = (0..<Self.readbacks).compactMap { _ in
                cache.device.makeBuffer(length: AmbientGlow.slicesAlongWidth * 2 * 16, options: .storageModeShared)
            }
        }
        // Every readback still running: this frame's edges are skipped
        let readback = readback
        guard let index = readback.busy.withLock({ slots -> Int? in
            guard let free = slots.firstIndex(of: false), free < buffers.count else { return nil }
            slots[free] = true
            return free
        }) else { return true }
        let release: @Sendable () -> Void = { readback.busy.withLock { $0[index] = false } }
        guard let copy = texture(&copy, wide ? .rgba16Float : .rgba8Unorm, width: width, height: height),
              let band = texture(&band, .rgba32Float, width: slices, height: 2, usage: [.renderTarget, .shaderRead]),
              convert(copy, MTLViewport(originX: 0, originY: 0, width: Double(width), height: Double(height), znear: 0, zfar: 1),
                      MetalPipelineCache.wholePicture),
              cache.draw(
                  "ambientBandFragment", into: band, textures: [copy],
                  uniforms: AmbientBandUniforms(topAndBottom: topAndBottom ? 1 : 0, slices: Float(slices), band: AmbientGlow.band),
                  clear: true, pass: .ambient, commandBuffer: commandBuffer),
              let blit = commandBuffer.makeBlitCommandEncoder()
        else {
            release()
            return false
        }
        let buffer = buffers[index]
        blit.copy(from: band, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: slices, height: 2, depth: 1), to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: slices * 16, destinationBytesPerImage: slices * 32)
        blit.endEncoding()
        submitted += 1
        let number = submitted
        nonisolated(unsafe) let shared = buffer
        commandBuffer.addCompletedHandler { done in
            defer { release() }
            guard done.status == .completed else { return }
            let floats = shared.contents().bindMemory(to: SIMD4<Float>.self, capacity: slices * 2)
            let profiles = (0..<2).map { edge in (0..<slices).map { i -> SIMD3<Float> in
                let v = floats[edge * slices + i]
                return SIMD3(v.x, v.y, v.z)
            } }
            readback.latest.withLock { current in
                if (current?.number ?? 0) < number { current = (number, slices, profiles) }
            }
        }
        return true
    }

    /// What the edge readbacks' completion handlers share with the drawing thread.
    private final class Readback: Sendable {
        /// The readback buffers in use by the GPU.
        let busy = Mutex([Bool](repeating: false, count: MetalAmbient.readbacks))
        /// The newest edge profile read back: its number, slice count and colours (edge, slice).
        let latest = Mutex<(number: Int, slices: Int, profiles: [[SIMD3<Float>]])?>(nil)
    }

    /// A two-pass Gaussian blur of `texture` (standard deviation `sigma` texels), through `spare`, back into `texture`.
    private func blur(_ texture: any MTLTexture, spare: any MTLTexture, sigma: Float, commandBuffer: any MTLCommandBuffer) -> Bool {
        let sigma = max(0.5, sigma)
        let radius = min(Self.maximumRadius, (3 * sigma).rounded(.up))
        let horizontal = AmbientBlurUniforms(step: SIMD2(1 / Float(texture.width), 0), sigma: sigma, radius: radius)
        let vertical = AmbientBlurUniforms(step: SIMD2(0, 1 / Float(texture.height)), sigma: sigma, radius: radius)
        return cache.draw("ambientBlurFragment", into: spare, textures: [texture], uniforms: horizontal, clear: false,
                          pass: .ambient, commandBuffer: commandBuffer)
            && cache.draw("ambientBlurFragment", into: texture, textures: [spare], uniforms: vertical, clear: false,
                          pass: .ambient, commandBuffer: commandBuffer)
    }

    /// `slot`'s texture, made again when its size or format changes.
    private func texture(
        _ slot: inout (any MTLTexture)?, _ format: MTLPixelFormat, width: Int, height: Int,
        usage: MTLTextureUsage = [.renderTarget, .shaderRead]
    ) -> (any MTLTexture)? {
        if let made = slot, made.width == width, made.height == height, made.pixelFormat == format { return made }
        slot = cache.texture(format, width: width, height: height, usage: usage)
        return slot
    }
}
