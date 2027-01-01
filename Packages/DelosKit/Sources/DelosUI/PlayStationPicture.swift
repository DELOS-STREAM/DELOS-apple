import DelosCore
import Foundation
import Metal

/// One picture of the PlayStation side's background at a moment: 1920 × 1080 picture pixels, wider or higher where the screen is.
struct PlayStationPicture {
    let dark: Bool
    /// Seconds on the background's clock.
    let time: Double
    let width: Double, height: Double
    /// Pixels of the texture per picture pixel.
    let scale: Double

    /// [size] in points, [density] pixels each.
    init(dark: Bool, time: Double, size: CGSize, density: Double) {
        let point = Self.point(size)
        self.dark = dark
        self.time = time
        width = size.width / point
        height = size.height / point
        scale = point * density
    }

    /// Points per picture pixel.
    private static func point(_ size: CGSize) -> Double { min(size.width / 1920, size.height / 1080) }

    /// The centres of the blue and the cyan glow in parts of the picture's size, the same in both themes.
    var glows: SIMD4<Float> {
        SIMD4(Float(0.62 + 0.14 * sin(time * 0.07)), Float(0.42 + 0.12 * cos(time * 0.05)), Float(0.22 + 0.1 * cos(time * 0.06)), Float(0.8 + 0.08 * sin(time * 0.08)))
    }

    /// The phases of the two sines of each line, the same in both themes.
    var lines: SIMD4<Float> {
        SIMD4(PlayStationDust.phase(time * 0.16), PlayStationDust.phase(time * 0.16 * 1.4),
              PlayStationDust.phase(time * 0.23 + 2.1), PlayStationDust.phase(time * 0.23 * 1.4))
    }
}

/// Draws a ``PlayStationPicture`` on the GPU. Its pipelines are made once, off the main thread; until then, or where that fails, the ground shows.
final class PlayStationProgram: Sendable {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let navy, veil, vignette, lights, dust: any MTLRenderPipelineState
    private let placing: any MTLComputePipelineState
    static let format = MTLPixelFormat.bgra8Unorm

    /// The program once it is made.
    @MainActor private(set) static var made: PlayStationProgram?

    @MainActor static func load() async -> PlayStationProgram? {
        let program = await making.value
        made = program
        return program
    }

    private static let making = Task.detached(priority: .userInitiated) { () -> PlayStationProgram? in
        do { return try await PlayStationProgram() } catch {
            DiagLog.w("Background", "The PlayStation background has no pipeline: \(error)")
            return nil
        }
    }

    init?() async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let library = try device.makeDefaultLibrary(bundle: .module)
        func pipeline(_ vertex: String, _ fragment: String, over: Bool) async throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = Self.format
            // Premultiplied: a color without alpha adds up (plus-lighter), one with it covers
            target.isBlendingEnabled = over
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try await device.makeRenderPipelineState(descriptor: descriptor)
        }
        navy = try await pipeline("delosAmbientVertex", "delosPlayStationNavy", over: false)
        veil = try await pipeline("delosAmbientVertex", "delosPlayStationVeil", over: false)
        vignette = try await pipeline("delosAmbientVertex", "delosPlayStationVignette", over: true)
        lights = try await pipeline("delosPlayStationLightVertex", "delosPlayStationDust", over: true)
        dust = try await pipeline("delosPlayStationDustVertex", "delosPlayStationDust", over: true)
        guard let place = library.makeFunction(name: "delosPlayStationDustPlace") else { return nil }
        placing = try await device.makeComputePipelineState(function: place)
        self.device = device
        self.queue = queue
    }

    /// Draws [picture] into [texture]: the navy or the veil, the large lights and the motes of [dust], if there is any of the picture's size, and
    /// on the veil the shell's vignette in [scrim].
    func draw(_ picture: PlayStationPicture, dust motes: PlayStationDust?, scrim: RGBA = PlayStationVeil.scrim, into texture: any MTLTexture, _ buffer: any MTLCommandBuffer) {
        let frame = motes?.uniforms(time: picture.time, scale: picture.scale, dark: picture.dark) ?? []
        let length = MemoryLayout<SIMD4<Float>>.stride
        if let motes, let encoder = buffer.makeComputeCommandEncoder() {
            encoder.setComputePipelineState(placing)
            encoder.setBytes(frame, length: length * frame.count, index: 0)
            encoder.setBuffer(motes.motes, offset: 0, index: 1)
            encoder.setBuffer(motes.places, offset: 0, index: 2)
            let group = placing.threadExecutionWidth
            encoder.dispatchThreadgroups(MTLSize(width: (motes.moteCount + group - 1) / group, height: 1, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: group, height: 1, depth: 1))
            encoder.endEncoding()
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        func cover(_ pipeline: any MTLRenderPipelineState, _ uniforms: [SIMD4<Float>]) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(uniforms, length: length * uniforms.count, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        cover(picture.dark ? navy : veil, picture.dark ? PlayStationNavy.uniforms(picture) : PlayStationVeil.uniforms(picture))
        if let motes {
            encoder.setVertexBytes(frame, length: length * frame.count, index: 0)
            let sprites = PlayStationLights.sprites(time: picture.time, width: picture.width, height: picture.height, dark: picture.dark)
            if !sprites.isEmpty {
                encoder.setRenderPipelineState(lights)
                encoder.setVertexBytes(sprites, length: length * sprites.count, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sprites.count / 3)
            }
            encoder.setRenderPipelineState(dust)
            encoder.setVertexBuffer(motes.places, offset: 0, index: 1)
            encoder.setVertexBuffer(motes.parts, offset: 0, index: 2)
            let points = PlayStationDust.points(dark: picture.dark)
            encoder.setVertexBytes(points, length: length * points.count, index: 3)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: motes.partCount)
        }
        if !picture.dark {
            cover(vignette, [SIMD4(Float(picture.width * picture.scale), Float(picture.height * picture.scale), 0, 0), scrim.vector(scrim.alpha)])
        }
        encoder.endEncoding()
    }
}
