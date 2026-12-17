import Metal
import simd
import Synchronization

/// DELOS Tide on fast camera motion, the GPU half of Android `TideCamera` (TideCamera.java; ``TideCamera`` holds the CPU
/// fit and the constants). On a pair the previous pair's field shows as fast (mean vector length or the share of vectors at
/// the search's edge), an own search of 32 × 32 luma px blocks over ±72 × ±56 luma px (1/8 size full search, refined at
/// 1/4, 1/2 and the luma size) gives the camera's motion, a robust homography is fitted to its vectors on the CPU, and each
/// block keeps the camera's motion, the search's local vector or its own vector, whichever explains it as well as the best
/// (the ladder), followed by the vector median. The fast flag is read one pair late, from GPU work long finished, so slow
/// pairs never wait.
///
/// The fit is the same pair's, as on Android, but nothing waits for it on the CPU: Android reads the search back on its GL
/// thread, and the same wait on the drawing thread held the display link's callbacks back on the iPad (the drawing's
/// encoding took 5-18 ms on fast pairs, 2026-12-13). The search's command buffer is committed on its own, its completion
/// handler fits the camera into the ladder's uniforms (``slots`` of them) and signals ``fitted``; the drawing's command
/// buffer waits for that signal on the GPU before the ladder (``encodeFitWait(_:commandBuffer:)``). A fit that fails (a GPU
/// error or a model that is not finite) leaves the identity camera: the ladder's camera candidate is then no motion.
final class MetalTideCamera {
    /// A fit in progress: its signal value and its slot of the readback and the ladder's uniforms.
    struct Fit {
        fileprivate let value: UInt64
        fileprivate let slot: Int
    }

    /// Fits whose readbacks and uniforms are kept apart: a pair's search completes long before the third pair after it.
    static let slots = 3

    let lumaWidth: Int, lumaHeight: Int, motionWidth: Int, motionHeight: Int, blockX: Int, blockY: Int
    let gridWidth: Int, gridHeight: Int
    private let tilesWidth: Int, tilesHeight: Int
    private var levelWidth = [Int](repeating: 0, count: 3), levelHeight = [Int](repeating: 0, count: 3)
    private let kernels: MetalComputeKernels
    /// The pyramids at 1/2, 1/4, 1/8 of the luma size, the search's levels, its row results, its median, the ladder and the
    /// result (TideCamera.java:106-109, 268-284).
    private let older: [any MTLTexture], newer: [any MTLTexture], search: [any MTLTexture]
    private let rows: any MTLTexture, statTiles: any MTLTexture, local: any MTLTexture, ladder: any MTLTexture, output: any MTLTexture
    /// The statistics' sum and the search's vectors per slot, read by the CPU.
    private let statSum: any MTLBuffer, vectors: [any MTLBuffer]
    /// The ladder's uniforms per slot, the camera written by the fit.
    private let ladderUniforms: any MTLBuffer
    /// Signalled with a fit's value once its camera is in its uniforms.
    private let fitted: any MTLSharedEvent
    private var fits: UInt64 = 0
    private let px: [Double], py: [Double]
    private(set) var pairs = 0, fastPairs = 0
    private var statPending = false
    /// The pair whose statistics are encoded last, and the last one whose command buffer completed.
    private var statPair = 0
    private let statDone = StatCompletion()

    private final class StatCompletion: Sendable {
        let pair = Mutex(-1)
    }

    init?(kernels: MetalComputeKernels, lumaWidth: Int, lumaHeight: Int, motionWidth: Int, motionHeight: Int, blockX: Int, blockY: Int) {
        self.kernels = kernels
        self.lumaWidth = lumaWidth
        self.lumaHeight = lumaHeight
        self.motionWidth = motionWidth
        self.motionHeight = motionHeight
        self.blockX = blockX
        self.blockY = blockY
        tilesWidth = (motionWidth + 7) / 8
        tilesHeight = (motionHeight + 7) / 8
        var w = lumaWidth, h = lumaHeight
        for k in 0..<3 {
            w /= 2
            h /= 2
            levelWidth[k] = w
            levelHeight[k] = h
        }
        gridWidth = levelWidth[2] / TideCamera.BLOCK
        gridHeight = levelHeight[2] / TideCamera.BLOCK
        let span = Double(TideCamera.BLOCK * 8)
        var px: [Double] = [], py: [Double] = []
        for j in 0..<max(0, gridHeight) {
            for i in 0..<max(0, gridWidth) {
                px.append((Double(i) + 0.5) * span)
                py.append((Double(j) + 0.5) * span)
            }
        }
        self.px = px
        self.py = py
        let cache = kernels.cache, usage: MTLTextureUsage = [.shaderRead, .shaderWrite]
        var older: [any MTLTexture] = [], newer: [any MTLTexture] = [], search: [any MTLTexture] = []
        for k in 0..<3 {
            guard let o = cache.texture(.r16Float, width: levelWidth[k], height: levelHeight[k], usage: usage),
                  let n = cache.texture(.r16Float, width: levelWidth[k], height: levelHeight[k], usage: usage) else { return nil }
            older.append(o)
            newer.append(n)
        }
        for _ in 0..<4 {
            guard let s = cache.texture(.rgba32Float, width: gridWidth, height: gridHeight, usage: usage) else { return nil }
            search.append(s)
        }
        guard let rows = cache.texture(
                .rgba32Float, width: gridWidth, height: gridHeight * (2 * TideCamera.RANGE_Y + 1), usage: usage),
              let statTiles = cache.texture(.rgba32Float, width: tilesWidth, height: tilesHeight, usage: usage),
              let local = cache.texture(.rg16Float, width: gridWidth, height: gridHeight, usage: usage),
              let ladder = cache.texture(.rg16Float, width: motionWidth, height: motionHeight, usage: usage),
              let output = cache.texture(.rg16Float, width: motionWidth, height: motionHeight, usage: usage),
              let statSum = cache.device.makeBuffer(length: 16, options: .storageModeShared),
              let ladderUniforms = cache.device.makeBuffer(
                  length: Self.slots * MemoryLayout<TideLadderUniforms>.stride, options: .storageModeShared),
              let fitted = cache.device.makeSharedEvent()
        else { return nil }
        let vectorBytes = max(1, gridWidth * gridHeight) * 16
        let vectors = (0..<Self.slots).compactMap { _ in cache.device.makeBuffer(length: vectorBytes, options: .storageModeShared) }
        guard vectors.count == Self.slots else { return nil }
        self.older = older
        self.newer = newer
        self.search = search
        self.rows = rows
        self.statTiles = statTiles
        self.local = local
        self.ladder = ladder
        self.output = output
        self.statSum = statSum
        self.vectors = vectors
        self.ladderUniforms = ladderUniforms
        self.fitted = fitted
    }

    /// Whether the luma size leaves a search grid worth fitting a camera to (TideCamera.java:136).
    var usable: Bool { gridWidth >= 4 && gridHeight >= 3 }

    /// The field the ladder made (valid after ``encodeLadder(own:olderLuma:newerLuma:sign:encoder:)``).
    var field: any MTLTexture { output }

    /// A new start: the next pair does not take the previous one's statistics (TideCamera.java:142).
    func forget() { statPending = false }

    /// Whether the previous pair's field was fast (TideCamera.java:158-166), from GPU work that has completed; a pair whose
    /// statistics are not done yet counts as slow.
    func takeFast() -> Bool {
        guard statPending, statDone.pair.withLock({ $0 }) == statPair else { return false }
        let sum = statSum.contents().load(as: SIMD4<Float>.self)
        return TideCamera.isFast(lengthSum: sum.x, capCount: sum.y, count: sum.z)
    }

    /// This pair's field statistics, read by the next pair (TideCamera.java:167-176).
    func encodeStat(field: any MTLTexture, encoder: any MTLComputeCommandEncoder, commandBuffer: any MTLCommandBuffer) {
        pairs += 1
        guard kernels.dispatch(
            "tideCameraStat", textures: [statTiles, field], uniforms: SIMD2(TideCamera.CAP_X, TideCamera.CAP_Y),
            size: (tilesWidth, tilesHeight), encoder: encoder),
              kernels.dispatch(
                "tideCameraStatSum", textures: [statTiles], uniforms: Float(0), buffer: statSum, size: (1, 1), encoder: encoder)
        else {
            statPending = false
            return
        }
        statPair += 1
        statPending = true
        let pair = statPair, done = statDone
        commandBuffer.addCompletedHandler { buffer in
            if buffer.status == .completed { done.pair.withLock { $0 = pair } }
        }
    }

    /// On a fast pair: the pyramids and the search (TideCamera.java:178-186). False when a kernel cannot be made.
    func encodeSearch(olderLuma: any MTLTexture, newerLuma: any MTLTexture, encoder: any MTLComputeCommandEncoder) -> Bool {
        fastPairs += 1
        for k in 0..<3 {
            guard kernels.dispatch(
                "tideCameraPool", textures: [older[k], k == 0 ? olderLuma : older[k - 1]], uniforms: Float(0),
                size: (levelWidth[k], levelHeight[k]), encoder: encoder),
                  kernels.dispatch(
                    "tideCameraPool", textures: [newer[k], k == 0 ? newerLuma : newer[k - 1]], uniforms: Float(0),
                    size: (levelWidth[k], levelHeight[k]), encoder: encoder)
            else { return false }
        }
        // Full at 1/8, then ±2 at 1/4 and 1/2, ±1 at the luma size (64 samples per block from 1/4 on)
        let block = TideCamera.BLOCK
        return self.search(older[2], newer[2], base: nil, block: block, stride: 1,
                           range: (TideCamera.RANGE_X, TideCamera.RANGE_Y), into: search[0], encoder: encoder)
            && self.search(older[1], newer[1], base: search[0], block: block * 2, stride: 1, range: (2, 2), into: search[1],
                           encoder: encoder)
            && self.search(older[0], newer[0], base: search[1], block: block * 4, stride: TideCamera.SPARSE_HALF, range: (2, 2),
                           into: search[2], encoder: encoder)
            && self.search(olderLuma, newerLuma, base: search[2], block: block * 8, stride: TideCamera.SPARSE_LUMA,
                           range: (1, 1), into: search[3], encoder: encoder)
    }

    private func search(
        _ olderLevel: any MTLTexture, _ newerLevel: any MTLTexture, base: (any MTLTexture)?, block: Int, stride: Int,
        range: (x: Int, y: Int), into target: any MTLTexture, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        let rowCount = 2 * range.y + 1
        let uniforms = TideSearchUniforms(
            blk: Int32(block), stride: Int32(stride), range: SIMD2(Int32(range.x), Int32(range.y)), useBase: base != nil ? 1 : 0,
            grid: SIMD2(Int32(gridWidth), Int32(gridHeight)))
        // Unused without a base; never the target
        return kernels.dispatch(
            "tideCameraSearch", textures: [rows, olderLevel, newerLevel, base ?? search[3]], uniforms: uniforms,
            size: (gridWidth, gridHeight * rowCount), encoder: encoder)
            && kernels.dispatch(
                "tideCameraRows", textures: [target, rows], uniforms: Int32(rowCount), size: (gridWidth, gridHeight),
                encoder: encoder)
    }

    /// After the search in `commandBuffer` (the search's own, committed next): its vectors into the CPU's buffer of a slot,
    /// and the camera fitted to them once the command buffer completes (TideCamera.java:187-199), into that slot's ladder
    /// uniforms; ``fitted`` is signalled then, whatever the outcome. `sign`: the vectors' orientation. Nil when the readback
    /// cannot be encoded.
    func encodeFit(commandBuffer: any MTLCommandBuffer, sign: SIMD2<Float>) -> Fit? {
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return nil }
        let slot = Int(fits % UInt64(Self.slots))
        blit.copy(
            from: search[3], sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
            sourceSize: MTLSize(width: gridWidth, height: gridHeight, depth: 1), to: vectors[slot], destinationOffset: 0,
            destinationBytesPerRow: gridWidth * 16, destinationBytesPerImage: gridWidth * gridHeight * 16)
        blit.endEncoding()
        fits += 1
        let value = fits, offset = slot * MemoryLayout<TideLadderUniforms>.stride
        let lumaSize = SIMD2(Float(lumaWidth), Float(lumaHeight))
        let uniforms = TideLadderUniforms(
            camera: matrix_identity_float3x3,
            blocks: TideBlockUniforms(block: SIMD2(Float(blockX), Float(blockY)) / lumaSize, scale: sign / lumaSize),
            sgn: sign, blockPx: SIMD2(Float(blockX), Float(blockY)),
            span: SIMD2(Float(gridWidth * TideCamera.BLOCK * 8), Float(gridHeight * TideCamera.BLOCK * 8)), lumaSize: lumaSize)
        ladderUniforms.contents().storeBytes(of: uniforms, toByteOffset: offset, as: TideLadderUniforms.self)
        let count = gridWidth * gridHeight, px = px, py = py, lw = Double(lumaWidth), lh = Double(lumaHeight)
        nonisolated(unsafe) let (read, written) = (vectors[slot], ladderUniforms)
        let fitted = fitted, base = uniforms
        commandBuffer.addCompletedHandler { buffer in
            defer { fitted.signaledValue = value }
            guard buffer.status == .completed,
                  let camera = Self.camera(vectors: read, count: count, x: px, y: py, lw: lw, lh: lh) else { return }
            var fittedUniforms = base
            fittedUniforms.camera = camera
            written.contents().storeBytes(of: fittedUniforms, toByteOffset: offset, as: TideLadderUniforms.self)
        }
        return Fit(value: value, slot: slot)
    }

    /// `commandBuffer` waits on the GPU, from here on, until `fit`'s camera is in its uniforms.
    func encodeFitWait(_ fit: Fit, commandBuffer: any MTLCommandBuffer) {
        commandBuffer.encodeWaitForEvent(fitted, value: fit.value)
    }

    /// The camera fitted to `count` search vectors of `vectors` at the block centres `x`, `y` of a `lw` × `lh` luma picture,
    /// as the matrix q = H (px, py, 1); nil when the fit is not finite (TideCamera.java:187-199).
    private static func camera(
        vectors: any MTLBuffer, count: Int, x: [Double], y: [Double], lw: Double, lh: Double
    ) -> simd_float3x3? {
        let values = vectors.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
        var vx = [Double](repeating: 0, count: count), vy = vx, weight = vx
        for i in 0..<count {
            let v = values[i]
            vx[i] = Double(v.x)
            vy[i] = Double(v.y)
            let best = Double(v.z), zero = Double(v.w)
            weight[i] = max(0, zero - best) / (zero + 1)
        }
        let h = TideCamera.fitCamera(vx: vx, vy: vy, x: x, y: y, w: weight, lw: lw, lh: lh)
        guard h.count >= 8, h.allSatisfy(\.isFinite) else { return nil }
        // q = H (px, py, 1), by columns
        return simd_float3x3(
            SIMD3(Float(h[0]), Float(h[3]), Float(h[6])), SIMD3(Float(h[1]), Float(h[4]), Float(h[7])),
            SIMD3(Float(h[2]), Float(h[5]), 1))
    }

    /// The search's local vectors through the median, the ladder over the pair's field `own` with `fit`'s camera, and the
    /// median once more into ``field`` (TideCamera.java:200-224), after ``encodeFitWait(_:commandBuffer:)``.
    func encodeLadder(
        own: any MTLTexture, olderLuma: any MTLTexture, newerLuma: any MTLTexture, fit: Fit, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        guard kernels.dispatch(
            "tideMedian", textures: [local, search[3]], uniforms: Float(0), size: (gridWidth, gridHeight), encoder: encoder)
        else { return false }
        encoder.setBuffer(ladderUniforms, offset: fit.slot * MemoryLayout<TideLadderUniforms>.stride, index: 0)
        return kernels.dispatch(
            "tideCameraLadder", textures: [ladder, own, local, olderLuma, newerLuma], size: (motionWidth, motionHeight),
            encoder: encoder)
            && kernels.dispatch(
                "tideMedian", textures: [output, ladder], uniforms: Float(0), size: (motionWidth, motionHeight), encoder: encoder)
    }
}
