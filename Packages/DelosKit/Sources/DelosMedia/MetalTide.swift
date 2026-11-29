import Metal

/// A real picture after scaling and colour conversion, and its optical flow.
/// Generated pictures never enter its real-frame history.
/// All resources stay on the GPU and are reused. HDR remains in the target's original floating-point/10-bit format.
final class MetalTide {
    private let cache: MetalPipelineCache
    private(set) var picture: (any MTLTexture)?
    private(set) var motion: TideMotion?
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
            motion = TideMotion(cache: cache, width: target.width, height: target.height, usage: .shaderRead)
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

/// Optical flow and confidence between real final-resolution pictures, used only by Tide frame generation.
final class TideMotion {
    /// The pyramid's levels: `tideLumaPyramid` reduces an 8 × 8 threadgroup to one texel of level 3.
    static let levels = 4
    /// A larger gap invalidates the real-picture pair used for extrapolation.
    static let maximumGap = 0.05
    static let flowFormat: MTLPixelFormat = .rg16Float

    let width: Int
    let height: Int
    let usage: MTLTextureUsage
    /// Backward motion in final-picture pixels.
    let motion: any MTLTexture
    /// Unreliable motion stays on the real pixel during extrapolation.
    let reactiveMask: any MTLTexture
    private let cache: MetalPipelineCache
    private var pipelines: [String: any MTLComputePipelineState] = [:]
    private var luma: [any MTLTexture] = []
    private var backward: [any MTLTexture] = []
    private var forward: [any MTLTexture] = []
    /// Per-pixel rejection before adding the boundary between competing motions.
    private let pixelMask: any MTLTexture
    private let scene: any MTLTexture
    private var index = 0
    private var previousTimestamp = -Double.infinity
    private var valid = false
    private var hdr = false

    init?(cache: MetalPipelineCache, width: Int, height: Int, usage: MTLTextureUsage) {
        self.cache = cache
        self.width = width
        self.height = height
        self.usage = usage
        let kernelUsage: MTLTextureUsage = [.shaderRead, .shaderWrite]
        for _ in 0..<2 {
            guard let texture = cache.texture(.r8Unorm, width: width, height: height, levels: Self.levels, usage: kernelUsage)
            else { return nil }
            luma.append(texture)
        }
        for level in 0..<Self.levels {
            let w = ((width >> level) + 7) / 8, h = ((height >> level) + 7) / 8
            guard let b = cache.texture(Self.flowFormat, width: w, height: h, usage: kernelUsage),
                  let f = cache.texture(Self.flowFormat, width: w, height: h, usage: kernelUsage) else { return nil }
            backward.append(b)
            forward.append(f)
        }
        guard let scene = cache.texture(.r16Float, width: 1, height: 1, usage: kernelUsage),
              let pixelMask = cache.texture(.r8Unorm, width: width, height: height, usage: kernelUsage),
              let motion = cache.texture(.rg16Float, width: width, height: height, usage: kernelUsage.union(usage)),
              let reactiveMask = cache.texture(
                .r16Float, width: width, height: height, usage: kernelUsage.union(usage))
        else { return nil }
        self.pixelMask = pixelMask
        self.scene = scene
        self.motion = motion
        self.reactiveMask = reactiveMask
    }

    func reset() { valid = false }

    /// Whether a frame needs a new real-picture pair: first frame, out-of-order frame, gap, or HDR change.
    static func startsAgain(valid: Bool, previous: Double, timestamp: Double, hdrChanged: Bool) -> Bool {
        !valid || timestamp <= previous || timestamp - previous > maximumGap || hdrChanged
    }

    /// Measures two real pictures; true disables extrapolation after a gap or format change, nil means encoding failed.
    func render(
        source: any MTLTexture, timestamp: Double, hdr: Bool, commandBuffer: any MTLCommandBuffer
    ) -> Bool? {
        let reset = Self.startsAgain(valid: valid, previous: previousTimestamp, timestamp: timestamp, hdrChanged: self.hdr != hdr)
        self.hdr = hdr
        previousTimestamp = timestamp
        let pass = MTLComputePassDescriptor()
        guard let encoder = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return nil }
        defer { encoder.endEncoding() }
        let pyramid = MTLSize(width: (width + 7) / 8, height: (height + 7) / 8, depth: 1)
        guard dispatch("tideLumaPyramid", textures: [luma[index], source], groups: pyramid, encoder: encoder) else { return nil }
        // Both flow inputs come from this frame after a reset, so no uninitialised texture is read
        if reset, !dispatch("tideLumaPyramid", textures: [luma[1 - index], source], groups: pyramid, encoder: encoder) {
            return nil
        }
        guard flow(current: luma[index], previous: luma[1 - index], into: backward, encoder: encoder),
              flow(current: luma[1 - index], previous: luma[index], into: forward, encoder: encoder)
        else { return nil }
        guard dispatch(
            "tideSceneChange", textures: [scene, luma[index], luma[1 - index]], groups: MTLSize(width: 1, height: 1, depth: 1),
            encoder: encoder)
        else { return nil }
        var inputSize = SIMD2<Int32>(Int32(width), Int32(height))
        guard dispatch(
            "tideMotion",
            textures: [motion, pixelMask, luma[index], luma[1 - index], backward[0], forward[0], scene],
            bytes: &inputSize, length: MemoryLayout<SIMD2<Int32>>.stride, groups: pyramid, encoder: encoder),
              dispatch("tideReactiveMask", textures: [reactiveMask, pixelMask, motion, luma[index]], groups: pyramid, encoder: encoder)
        else { return nil }
        index = 1 - index
        valid = true
        return reset
    }

    private func flow(
        current: any MTLTexture, previous: any MTLTexture, into output: [any MTLTexture], encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        for level in stride(from: Self.levels - 1, through: 0, by: -1) {
            let w = width >> level, h = height >> level
            // The coarsest level does not sample the coarse flow; a different texture is bound anyway
            var uniforms = TideFlowUniforms(
                level: Int32(level), coarsest: level == Self.levels - 1 ? 1 : 0, levelSize: SIMD2(Int32(w), Int32(h)))
            let coarse = level == Self.levels - 1 ? scene : output[level + 1]
            guard dispatch(
                "tideFlow", textures: [output[level], current, previous, coarse], bytes: &uniforms,
                length: MemoryLayout<TideFlowUniforms>.stride,
                groups: MTLSize(width: (output[level].width + 7) / 8, height: (output[level].height + 7) / 8, depth: 1),
                encoder: encoder)
            else { return false }
        }
        return true
    }

    private func dispatch(
        _ kernel: String, textures: [any MTLTexture], bytes: UnsafeRawPointer? = nil, length: Int = 0, groups: MTLSize,
        encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        let pipeline: any MTLComputePipelineState
        if let existing = pipelines[kernel] {
            pipeline = existing
        } else {
            guard let function = cache.library.makeFunction(name: kernel),
                  let made = try? cache.device.makeComputePipelineState(function: function) else { return false }
            pipelines[kernel] = made
            pipeline = made
        }
        encoder.setComputePipelineState(pipeline)
        for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
        if let bytes { encoder.setBytes(bytes, length: length, index: 0) }
        encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        return true
    }
}

/// The frame-generation motion kernels' uniforms.
struct TideFlowUniforms {
    var level: Int32
    var coarsest: Int32
    var levelSize: SIMD2<Int32>
}
