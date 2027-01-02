import CoreGraphics
import Foundation
import Metal

/// How a cover without the focus shows its art: the tone, and the plate under art that is not opaque.
struct ArtTone: Equatable, Sendable {
    let saturation: Double
    let brightness: Double
    let plate: RGBA
}

/// Paints the frames of a playing cover into pictures, for the layer that stands for the cover (``DissolveSlices``): off the main thread, a frame
/// at a time.
actor ArtPainter {
    /// The cover's art, and, where it lies in a strip, the whole cover dissolved as the shader would.
    struct Painted: Sendable {
        let cover: DissolvePicture
        let strip: DissolvePicture?
    }

    /// The strips over the cover, in pixels from its leading edge; [most]: σ at their outer ends.
    struct Strips: Equatable, Sendable {
        var start: FadeDissolve.Ramp?
        var end: FadeDissolve.Ramp?
        var most: Double
    }

    private static let format = MTLPixelFormat.bgra8Unorm
    private static let gpu: (device: any MTLDevice, queue: any MTLCommandQueue, cover: any MTLRenderPipelineState, dissolve: any MTLRenderPipelineState)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeDefaultLibrary(bundle: .module) else { return nil }
        func pipeline(_ name: String) -> (any MTLRenderPipelineState)? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "delosAmbientVertex")
            descriptor.fragmentFunction = library.makeFunction(name: name)
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let cover = pipeline("delosArtCover"), let dissolve = pipeline("delosArtDissolve") else { return nil }
        return (device, queue, cover, dissolve)
    }()

    private let tone: ArtTone
    private let width: Int
    private let height: Int
    private let shape: any MTLTexture
    private let over: any MTLTexture
    private let clear: any MTLTexture

    /// [cover]: the picture of the still cover, whose shape the frames get; [over]: what lies on its art, clear elsewhere.
    init?(cover: CGImage, over: CGImage?, tone: ArtTone) {
        guard Self.gpu != nil, let shape = HeroTextures.texture(cover), let clear = HeroTextures.clear() else { return nil }
        (self.shape, self.over, self.clear, self.tone) = (shape, over.flatMap(HeroTextures.texture) ?? clear, clear, tone)
        (width, height) = (cover.width, cover.height)
    }

    func paint(_ frame: CGImage, strips: Strips?) -> Painted? {
        guard let gpu = Self.gpu, let picture = HeroTextures.texture(frame), let buffer = gpu.queue.makeCommandBuffer(),
              let cover = target(width, height) else { return nil }
        // Cropped to fill, as `aspectRatio(.fill)`
        let scale = max(Double(width) / Double(frame.width), Double(height) / Double(frame.height))
        let uniforms = [
            SIMD4(Float(width), Float(height), Float(Double(width) / (Double(frame.width) * scale)), Float(Double(height) / (Double(frame.height) * scale))),
            SIMD4(Float(tone.saturation), Float(tone.brightness), 0, 0), tone.plate.vector(tone.plate.alpha)]
        draw(gpu.cover, into: cover, [picture, shape, clear], uniforms, buffer)
        var strip: (any MTLTexture)?
        let margin = strips.map { Int((EdgeDissolve.reach * $0.most).rounded(.up)) + 1 } ?? 0
        if let strips, let covered = target(width, height), let across = target(width + 2 * margin, height + 2 * margin), let along = target(width + 2 * margin, height + 2 * margin) {
            func ramp(_ ramp: FadeDissolve.Ramp?) -> SIMD4<Float> {
                ramp.map { SIMD4(Float($0.from + Double(margin)), Float($0.to + Double(margin)), Float($0.slope), 0) } ?? SIMD4(1, 0, 0, 0)
            }
            let ramps = [ramp(strips.start), ramp(strips.end)]
            draw(gpu.cover, into: covered, [picture, shape, over], uniforms, buffer)
            draw(gpu.dissolve, into: across, [covered], [SIMD4(0, 1, Float(margin), 0)] + ramps, buffer)
            draw(gpu.dissolve, into: along, [across], [SIMD4(1, 0, Float(margin), 1)] + ramps, buffer)
            strip = along
        }
        #if os(macOS)
        if !gpu.device.hasUnifiedMemory, let blit = buffer.makeBlitCommandEncoder() {
            for texture in [cover, strip].compactMap({ $0 }) { blit.synchronize(resource: texture) }
            blit.endEncoding()
        }
        #endif
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed, let whole = image(cover) else { return nil }
        return Painted(cover: DissolvePicture(sharp: whole),
                       strip: strip.flatMap(image).map { DissolvePicture(image: $0, size: CGSize(width: $0.width, height: $0.height), margin: Double(margin)) })
    }

    private func target(_ width: Int, _ height: Int) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        return Self.gpu?.device.makeTexture(descriptor: descriptor)
    }

    private func draw(_ pipeline: any MTLRenderPipelineState, into target: any MTLTexture, _ textures: [any MTLTexture], _ uniforms: [SIMD4<Float>],
                      _ buffer: any MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(uniforms, length: MemoryLayout<SIMD4<Float>>.stride * uniforms.count, index: 0)
        encoder.setFragmentTextures(textures, range: 0..<textures.count)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func image(_ texture: any MTLTexture) -> CGImage? {
        var data = Data(count: texture.width * texture.height * 4)
        data.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return DissolvePicture.image(data, width: texture.width, height: texture.height)
    }
}

/// The art that plays in a cover its picture stands for: each frame of the cover's own player goes through the ``ArtPainter`` onto the picture.
/// In a strip, where every frame is dissolved too, ``stripPace`` times a second at most.
@MainActor final class DissolveArt {
    static let stripPace = 10.0
    private let painter: ArtPainter?
    private weak var slices: DissolveSlices?
    private let spot: ScrollSpot
    private var painting = false
    private var next: CGImage?
    private var painted = ContinuousClock.now - .seconds(1)

    init(_ pictures: DissolvePictures, tone: ArtTone, slices: DissolveSlices, spot: ScrollSpot) {
        painter = ArtPainter(cover: pictures.sharp.image, over: pictures.over, tone: tone)
        (self.slices, self.spot) = (slices, spot)
    }

    /// The player shows [frame]; nil: it has stopped, and the still picture is back.
    func show(_ frame: CGImage?) {
        next = frame
        guard let frame else { slices?.show(art: nil); return }
        guard let painter, !painting, !spot.stirred else { return }
        let strips = slices?.strips
        if strips != nil, .now - painted < .seconds(1 / Self.stripPace) { return }
        (painting, painted) = (true, .now)
        Task {
            let done = await painter.paint(frame, strips: strips)
            painting = false
            guard let slices, next != nil else { return }
            BodyCount.note("art-frame", of: spot.fade.focus)
            // The row may have moved on meanwhile
            if let done { slices.show(art: .init(cover: done.cover, strip: slices.strips == strips && !spot.stirred ? done.strip : nil)) }
        }
    }
}
