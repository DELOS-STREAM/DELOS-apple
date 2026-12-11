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
final class MetalTideCamera {
    let lumaWidth: Int, lumaHeight: Int, motionWidth: Int, motionHeight: Int, blockX: Int, blockY: Int
    let gridWidth: Int, gridHeight: Int
    private let tilesWidth: Int, tilesHeight: Int
    private var levelWidth = [Int](repeating: 0, count: 3), levelHeight = [Int](repeating: 0, count: 3)
    private let kernels: MetalComputeKernels
    /// The pyramids at 1/2, 1/4, 1/8 of the luma size, the search's levels, its row results, its median, the ladder and the
    /// result (TideCamera.java:106-109, 268-284).
    private let older: [any MTLTexture], newer: [any MTLTexture], search: [any MTLTexture]
    private let rows: any MTLTexture, statTiles: any MTLTexture, local: any MTLTexture, ladder: any MTLTexture, output: any MTLTexture
    /// The statistics' sum and the search's vectors, read by the CPU.
    private let statSum: any MTLBuffer, vectors: any MTLBuffer
    private let px: [Double], py: [Double]
    private var matrix = matrix_identity_float3x3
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
              let vectors = cache.device.makeBuffer(length: max(1, gridWidth * gridHeight) * 16, options: .storageModeShared)
        else { return nil }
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

    /// The search's vectors into the CPU's buffer, after the search in the same command buffer.
    func encodeReadback(commandBuffer: any MTLCommandBuffer) {
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        blit.copy(
            from: search[3], sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
            sourceSize: MTLSize(width: gridWidth, height: gridHeight, depth: 1), to: vectors, destinationOffset: 0,
            destinationBytesPerRow: gridWidth * 16, destinationBytesPerImage: gridWidth * gridHeight * 16)
        blit.endEncoding()
    }

    /// The camera fitted to the search's vectors, once its command buffer completed (TideCamera.java:187-199).
    func fit() -> Bool {
        let count = gridWidth * gridHeight
        let values = vectors.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
        var vx = [Double](repeating: 0, count: count), vy = vx, weight = vx
        for i in 0..<count {
            let v = values[i]
            vx[i] = Double(v.x)
            vy[i] = Double(v.y)
            let best = Double(v.z), zero = Double(v.w)
            weight[i] = max(0, zero - best) / (zero + 1)
        }
        let h = TideCamera.fitCamera(vx: vx, vy: vy, x: px, y: py, w: weight, lw: Double(lumaWidth), lh: Double(lumaHeight))
        guard h.count >= 8, h.allSatisfy(\.isFinite) else { return false }
        // q = H (px, py, 1), by columns
        matrix = simd_float3x3(
            SIMD3(Float(h[0]), Float(h[3]), Float(h[6])), SIMD3(Float(h[1]), Float(h[4]), Float(h[7])),
            SIMD3(Float(h[2]), Float(h[5]), 1))
        return true
    }

    /// The search's local vectors through the median, the ladder over the pair's field `own`, and the median once more into
    /// ``field`` (TideCamera.java:200-224). `sign`: the vectors' orientation.
    func encodeLadder(
        own: any MTLTexture, olderLuma: any MTLTexture, newerLuma: any MTLTexture, sign: SIMD2<Float>,
        encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        let lumaSize = SIMD2(Float(lumaWidth), Float(lumaHeight))
        let uniforms = TideLadderUniforms(
            camera: matrix,
            blocks: TideBlockUniforms(block: SIMD2(Float(blockX), Float(blockY)) / lumaSize, scale: sign / lumaSize),
            sgn: sign, blockPx: SIMD2(Float(blockX), Float(blockY)),
            span: SIMD2(Float(gridWidth * TideCamera.BLOCK * 8), Float(gridHeight * TideCamera.BLOCK * 8)), lumaSize: lumaSize)
        return kernels.dispatch(
            "tideMedian", textures: [local, search[3]], uniforms: Float(0), size: (gridWidth, gridHeight), encoder: encoder)
            && kernels.dispatch(
                "tideCameraLadder", textures: [ladder, own, local, olderLuma, newerLuma], uniforms: uniforms,
                size: (motionWidth, motionHeight), encoder: encoder)
            && kernels.dispatch(
                "tideMedian", textures: [output, ladder], uniforms: Float(0), size: (motionWidth, motionHeight), encoder: encoder)
    }
}
