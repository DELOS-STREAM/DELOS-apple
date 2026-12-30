import Foundation
import Metal
import QuartzCore
import Synchronization
import os
import simd

/// One moment of a tunnel: the scene's clock and travel, the smoothed progress of its speed and the exit's opening (`HyperspaceConfig.kt ·
/// TunnelFrame`).
struct TunnelFrame: Equatable, Sendable {
    let time, travel, progress, opening: Double
    var text = TunnelText.usual
}

/// Draws the launch tunnels (Tunnels.metal) on a queue of its own (`TunnelRenderer.android.kt`, OpenGL ES there): the scene at
/// ``LaunchLook/renderScale`` of the resolution into a picture and a depth, then that picture and the dust over it at the full one, with the
/// exit's opening left transparent.
///
/// Making a pipeline takes a while the first time, so it never happens in a frame of the window: ``prepare(_:)`` does it ahead, and an
/// ``Output`` that is not ready yet simply has no picture. Everything goes some seconds after the last use.
final class TunnelRenderer: @unchecked Sendable {
    static let shared = TunnelRenderer()
    private static let logger = Logger(subsystem: "io.github.meitoncz.delos", category: "LaunchTunnel")
    /// How long after its last use everything goes.
    static let rest = 5.0
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    /// Mirrors `SceneUniforms` of Tunnels.metal.
    struct SceneUniforms {
        var resolution, flight, p0, p1, p2, p3, pw, pg, text, ceiling: SIMD4<Float>
    }

    /// Mirrors `DustUniforms` of Tunnels.metal.
    struct DustUniforms {
        var size, flight, stream, kinds, r, glints, p1, p2, p3, pw, pg: SIMD4<Float>
    }

    /// Mirrors `DustTextUniforms` of Tunnels.metal.
    struct DustTextUniforms {
        var size, text: SIMD4<Float>
    }

    /// The picture of one start in its layer.
    final class Output: Sendable {
        let tunnel: LaunchTunnel
        nonisolated(unsafe) let layer: CAMetalLayer
        private let renderer: TunnelRenderer
        private let onReady: @MainActor @Sendable () -> Void
        private struct State {
            var latest: (TunnelFrame, TunnelColours)?
            var posted = false, released = false, ready = false
        }
        private let state = Mutex(State())
        // Only on the renderer's queue
        nonisolated(unsafe) fileprivate var failed = false, drawn = false

        /// The first frame is there.
        var ready: Bool { state.withLock(\.ready) }

        /// [onReady]: the first frame is there.
        init(tunnel: LaunchTunnel, layer: CAMetalLayer, renderer: TunnelRenderer = .shared, onReady: @escaping @MainActor @Sendable () -> Void) {
            self.tunnel = tunnel
            self.layer = layer
            self.renderer = renderer
            self.onReady = onReady
            renderer.queue.async { renderer.outputs += 1 }
        }

        /// Shows [frame] as soon as the queue gets to it; one it did not get to in time is left out.
        func draw(_ frame: TunnelFrame, _ colours: TunnelColours) {
            let post = state.withLock { state in
                guard !state.released else { return false }
                state.latest = (frame, colours)
                defer { state.posted = true }
                return !state.posted
            }
            guard post else { return }
            renderer.queue.async { [self] in
                let now = state.withLock { state in
                    defer { state.posted = false; state.latest = nil }
                    return state.released ? nil : state.latest
                }
                guard let (frame, colours) = now, !failed else { return }
                do {
                    guard try renderer.draw(self, frame, colours) else { return }
                } catch {
                    // The tunnel is left out (the calm scene stays) and the next start tries again
                    TunnelRenderer.logger.error("No tunnel: \(error.localizedDescription, privacy: .public)")
                    failed = true
                    renderer.world = nil
                }
            }
        }

        fileprivate func shown() {
            guard !drawn else { return }
            drawn = true
            state.withLock { $0.ready = true }
            Task { @MainActor in onReady() }
        }

        /// The view is gone.
        func release() {
            guard state.withLock({ state in defer { state.released = true }; return !state.released }) else { return }
            renderer.queue.async { [renderer] in
                renderer.outputs -= 1
                renderer.restLater()
            }
        }
    }

    enum Failure: Error { case noDevice, noFunction(String) }

    /// All that is kept between frames.
    private final class World {
        let device: any MTLDevice
        let commands: any MTLCommandQueue
        let library: any MTLLibrary
        let copy, dust: any MTLRenderPipelineState
        var scenes: [LaunchTunnel: any MTLRenderPipelineState] = [:]
        /// The scene's picture, with the small levels the dust reads the light around it from, and its depth.
        var targets: (picture: any MTLTexture, depth: any MTLTexture)?

        init() throws {
            guard let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue() else { throw Failure.noDevice }
            self.device = device
            self.commands = commands
            library = try device.makeDefaultLibrary(bundle: .module)
            copy = try Self.pipeline(device, library, "delosTunnelVertex", library.makeFunction(name: "delosTunnelCopy"), [TunnelRenderer.pixelFormat])
            // Light adds up and covers nothing, also over the opening (its alpha is 0); only a glint covers what lies under it
            dust = try Self.pipeline(device, library, "delosTunnelDust", library.makeFunction(name: "delosTunnelDustLight"),
                                     [TunnelRenderer.pixelFormat], adds: true)
        }

        private static func pipeline(_ device: any MTLDevice, _ library: any MTLLibrary, _ vertex: String, _ fragment: (any MTLFunction)?,
                                     _ formats: [MTLPixelFormat], adds: Bool = false) throws -> any MTLRenderPipelineState {
            guard let vertexFunction = library.makeFunction(name: vertex), let fragment else { throw Failure.noFunction(vertex) }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragment
            for (index, format) in formats.enumerated() {
                guard let attachment = descriptor.colorAttachments[index] else { continue }
                attachment.pixelFormat = format
                guard adds else { continue }
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }

        func scene(_ tunnel: LaunchTunnel) throws -> any MTLRenderPipelineState {
            if let scene = scenes[tunnel] { return scene }
            let values = MTLFunctionConstantValues()
            var index = tunnel.index
            values.setConstantValue(&index, type: .int, index: 0)
            let scene = try Self.pipeline(device, library, "delosTunnelVertex", library.makeFunction(name: "delosTunnelScene", constantValues: values),
                                          [.rgba8Unorm, .r8Unorm])
            scenes[tunnel] = scene
            return scene
        }

        func targets(width: Int, height: Int) throws -> (picture: any MTLTexture, depth: any MTLTexture) {
            if let targets, targets.picture.width == width, targets.picture.height == height { return targets }
            func texture(_ format: MTLPixelFormat, mipmapped: Bool) throws -> any MTLTexture {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
                descriptor.usage = [.renderTarget, .shaderRead]
                descriptor.storageMode = .private
                guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure.noDevice }
                return texture
            }
            let made = (picture: try texture(.rgba8Unorm, mipmapped: true), depth: try texture(.r8Unorm, mipmapped: false))
            targets = made
            return made
        }
    }

    #if DEBUG
    /// Who measures the frames (``TunnelBenchmark``).
    let probe = Mutex<TunnelFrames?>(nil)
    #endif

    private let queue = DispatchQueue(label: "io.github.meitoncz.delos.launch-tunnel", qos: .userInteractive)
    // Only on the queue
    private var world: World?
    private var outputs = 0
    private var ending: DispatchWorkItem?

    /// Makes [tunnel] ready ahead of a start, beside the interface, not against it.
    func prepare(_ tunnel: LaunchTunnel) {
        queue.async(qos: .utility) { [self] in
            // The end the last use planned would take this one away again
            ending?.cancel()
            do { _ = try ready().scene(tunnel) } catch { Self.logger.error("No tunnel ahead: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// The shell left the screen: a tunnel made ready and not used need not stay.
    func restSoon() { queue.async { self.restLater() } }

    private func restLater() {
        ending?.cancel()
        let end = DispatchWorkItem { [weak self] in
            guard let self, outputs == 0 else { return }
            world = nil
        }
        ending = end
        queue.asyncAfter(deadline: .now() + Self.rest, execute: end)
    }

    private func ready() throws -> World {
        if let world { return world }
        let made = try World()
        world = made
        return made
    }

    /// Whether there was a drawable to draw into.
    private func draw(_ output: Output, _ frame: TunnelFrame, _ colours: TunnelColours) throws -> Bool {
        let world = try ready()
        _ = try world.scene(output.tunnel)
        guard output.layer.drawableSize.width >= 1, let drawable = output.layer.nextDrawable(), let buffer = world.commands.makeCommandBuffer() else {
            return false
        }
        try encode(world, output.tunnel, colours, frame, into: drawable.texture, buffer)
        #if DEBUG
        probe.withLock { $0 }?.watch(buffer, drawable)
        #endif
        buffer.present(drawable)
        let first = !output.drawn
        if first { buffer.addCompletedHandler { done in if done.status == .completed { self.queue.async { output.shown() } } } }
        buffer.commit()
        return true
    }

    /// One frame outside a window (tests, measurements): the texture and the GPU's time for it in seconds.
    func picture(_ tunnel: LaunchTunnel, _ colours: TunnelColours, _ frame: TunnelFrame, width: Int, height: Int) throws -> (texture: any MTLTexture, gpu: Double) {
        try queue.sync {
            let world = try ready()
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = .shared
            guard let texture = world.device.makeTexture(descriptor: descriptor), let buffer = world.commands.makeCommandBuffer() else { throw Failure.noDevice }
            try encode(world, tunnel, colours, frame, into: texture, buffer)
            buffer.commit()
            buffer.waitUntilCompleted()
            if let error = buffer.error { throw error }
            return (texture, buffer.gpuEndTime - buffer.gpuStartTime)
        }
    }

    private func encode(_ world: World, _ tunnel: LaunchTunnel, _ colours: TunnelColours, _ frame: TunnelFrame, into target: any MTLTexture,
                        _ buffer: any MTLCommandBuffer) throws {
        let size = Self.sceneSize(width: target.width, height: target.height)
        let targets = try world.targets(width: size.width, height: size.height), shades = colours.shades
        let recipe = TunnelRecipe(tunnel), text = frame.text.vector
        func light(_ c: RGBA) -> SIMD4<Float> { SIMD4(Float(c.red), Float(c.green), Float(c.blue), 1) }

        let scene = MTLRenderPassDescriptor()
        for (index, texture) in [targets.picture, targets.depth].enumerated() {
            scene.colorAttachments[index].texture = texture
            scene.colorAttachments[index].loadAction = .dontCare
            scene.colorAttachments[index].storeAction = .store
        }
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: scene) else { throw Failure.noDevice }
        encoder.setRenderPipelineState(try world.scene(tunnel))
        var uniforms = SceneUniforms(
            resolution: SIMD4(Float(size.width), Float(size.height), Float(recipe.pace), Float(recipe.gain * colours.gain)),
            flight: SIMD4(Float(frame.time), Float(frame.progress), Float(frame.opening), Float(frame.travel)),
            p0: light(shades.deep), p1: light(shades.main), p2: light(shades.accent), p3: light(shades.third), pw: light(shades.white),
            pg: light(shades.glint), text: text, ceiling: SIMD4(Float(TunnelText.ceiling(colours.ink)), 0, 0, 0))
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        if tunnel == .classic {
            let travel = (frame.travel + LaunchTravel.exit(smoothed: frame.progress, opening: frame.opening)) * recipe.pace
            let still = ClassicTunnel.uniforms(shades, time: Float(frame.time), travel: Float(travel), progress: Float(frame.progress),
                                               opening: Float(LaunchLook.unit(frame.opening)))
            encoder.setFragmentBytes(still, length: MemoryLayout<SIMD4<Float>>.stride * still.count, index: 1)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        // The dust reads the light around it from the small levels
        let blit = buffer.makeBlitCommandEncoder()
        blit?.generateMipmaps(for: targets.picture)
        blit?.endEncoding()

        let window = MTLRenderPassDescriptor()
        window.colorAttachments[0].texture = target
        window.colorAttachments[0].loadAction = .dontCare
        window.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: window) else { throw Failure.noDevice }
        defer { encoder.endEncoding() }
        encoder.setRenderPipelineState(world.copy)
        var full = SIMD2(Float(target.width), Float(target.height))
        encoder.setFragmentBytes(&full, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setFragmentTexture(targets.picture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        guard frame.opening < 1 else { return }

        encoder.setRenderPipelineState(world.dust)
        var flying = DustUniforms(
            size: SIMD4(full.x, full.y, full.y / 1080, recipe.mode),
            flight: SIMD4(Float(frame.time), Float(frame.progress), Float(frame.opening),
                          Float((frame.travel + LaunchTravel.exit(smoothed: frame.progress, opening: frame.opening)) * recipe.pace)),
            stream: SIMD4(recipe.streams, recipe.spread, recipe.helix, 0),
            kinds: SIMD4(TunnelRecipe.motes, TunnelRecipe.glints, TunnelRecipe.slivers, 0),
            r: SIMD4(recipe.from, recipe.to, Float(recipe.pace), recipe.bend), glints: SIMD4(Float(colours.glints), 0, 0, 0),
            p1: light(shades.main), p2: light(shades.accent), p3: light(shades.third), pw: light(shades.white), pg: light(shades.glint))
        encoder.setVertexBytes(&flying, length: MemoryLayout<DustUniforms>.stride, index: 0)
        var behind = DustTextUniforms(size: SIMD4(full.x, full.y, Float(frame.opening), 0), text: text)
        encoder.setFragmentBytes(&behind, length: MemoryLayout<DustTextUniforms>.stride, index: 0)
        encoder.setVertexTexture(targets.picture, index: 0)
        encoder.setVertexTexture(targets.depth, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: TunnelRecipe.dust)
    }

    /// The scene's own size for a window of [width] × [height] pixels (`TunnelRenderer.android.kt · draw`).
    static func sceneSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let scene = max(480, Int((Double(width) * LaunchLook.renderScale).rounded()))
        return (scene, max(1, Int((Double(scene) * Double(height) / Double(width)).rounded())))
    }
}
