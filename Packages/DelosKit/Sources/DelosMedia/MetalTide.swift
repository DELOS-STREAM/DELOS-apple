import Metal

/// A real picture after scaling and colour conversion, and its optical flow. The final-picture history is deliberately
/// separate from MetalFX Temporal's input-resolution history: generated pictures never enter either history.
/// All resources stay on the GPU and are reused. HDR remains in the target's original floating-point/10-bit format.
final class MetalTide {
    private let cache: MetalPipelineCache
    private(set) var picture: (any MTLTexture)?
    private var motion: VideoMotion?
    private var sourceTime: Double?
    private var valid = false

    init(cache: MetalPipelineCache) { self.cache = cache }

    func reset() {
        sourceTime = nil
        valid = false
        motion?.reset()
    }

    func target(like target: any MTLTexture) -> (any MTLTexture)? {
        if picture?.width != target.width || picture?.height != target.height || picture?.pixelFormat != target.pixelFormat {
            picture = cache.texture(target.pixelFormat, width: target.width, height: target.height, usage: [.renderTarget, .shaderRead])
            motion = VideoMotion(cache: cache, width: target.width, height: target.height, usage: .shaderRead)
            reset()
        }
        return motion == nil ? nil : picture
    }

    func real(timestamp: Double, hdr: Bool, commandBuffer: any MTLCommandBuffer) -> Bool {
        guard let picture, let motion else { return false }
        // Resize and arrival redraws are not new source pictures.
        guard timestamp != sourceTime else { return true }
        guard let reset = motion.render(source: picture, timestamp: timestamp, hdr: hdr, commandBuffer: commandBuffer) else {
            valid = false
            return false
        }
        sourceTime = timestamp
        valid = !reset
        return true
    }

    func present(into target: any MTLTexture, phase: Float, commandBuffer: any MTLCommandBuffer) -> Bool {
        guard let picture, let motion else { return false }
        let amount = valid ? phase : 0
        return cache.draw(
            "tideFragment", into: target, textures: [picture, motion.motion, motion.reactiveMask],
            uniforms: amount, clear: true, commandBuffer: commandBuffer)
    }
}
