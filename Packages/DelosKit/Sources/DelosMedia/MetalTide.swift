import Metal
import simd

/// DELOS Tide's GPU half, ported from Android `Tide` (Tide.java; docs/FRAME_GENERATION.md there): the two newest game
/// pictures in a ring at the output's size (after colour conversion, the upscaler and Ambient mode, so generated frames keep
/// them), the motion between them at the luma size, and the frames between them. The plan (which time a refresh shows)
/// is ``TidePlan``'s; generated frames never enter the ring. All resources stay on the GPU and are reused; the ring keeps
/// the output's format (HDR's 10-bit PQ/HLG code values).
///
/// Per pair, once (Tide.java:572 `ensureMotion`): the block field from ``TideMotion`` (with the pre-shift's second estimate
/// and the per-block choice when the pair before has a field), the 3 × 3 vector median, the best of nine, on a fast pair the
/// camera's ladder (``MetalTideCamera``) and the still mask; per time τ the dense field; then the frame (`INTERP`).
///
/// Differences from Android, each a technical limit: the block vectors come from Apple's own flow, not the Adreno driver
/// (no Apple API estimates motion); their orientation is known (``sign``), so there is no `orient()` pass; the log-only
/// vector statistics (`STATS`) and the repeat test's GPU grid (Apple's ``FramePictureCadence`` reads the decoded planes
/// on the CPU) are not ported.
final class MetalTide {
    /// Apple's flow points back (where a block's content was in the older picture); Android's raw vectors are read with this
    /// orientation (Tide.java `signX`, `signY`), so every pass is Android's.
    static let sign = SIMD2<Float>(-1, -1)
    /// The driver's search window as its vectors show it (Tide.java:44): the pre-shift is held inside it.
    static let CAP_X: Float = 30, CAP_Y: Float = 25

    private let kernels: MetalComputeKernels
    private var cache: MetalPipelineCache { kernels.cache }
    private(set) var ring: [any MTLTexture] = []
    private var newest = -1
    /// Pictures put into the ring since it was made or reset: a pair needs two.
    private var held = 0
    private(set) var motion: TideMotion?
    private(set) var camera: MetalTideCamera?
    private var placement = (viewport: SIMD4<Float>(0, 0, 1, 1), crop: SIMD4<Float>(0, 0, 1, 1))
    /// The number of the newest picture (``TidePlan/pictures``) and of the picture whose field the median holds (-1: none).
    private var picture = 0, fieldPicture = -1
    private var motionReady = false, bestReady = false, fastReady = false, shiftActive = false
    /// Passes that could not be made: the frames go on without them, as Android's do (Tide.java:660-665, 688-693, 956-961).
    private var preShiftOff = false, bestOff = false, stillOff = false, denseOff = false, cameraOff = false
    /// A core pass could not be made: the ring's pictures are shown as they are.
    private(set) var failed = false
    private var denseTau: Float = -1
    /// The last drawing showed a generated frame (the anchor or a step), not a picture of the ring.
    private(set) var generated = false

    init(cache: MetalPipelineCache) { kernels = MetalComputeKernels(cache: cache) }

    /// Forgets the pair (Tide.java:555): the next picture starts over.
    func reset() {
        newest = -1
        held = 0
        motionReady = false
        fieldPicture = -1
        denseTau = -1
        camera?.forget()
    }

    /// Makes the ring at `output`'s size and format and the motion for the `video` size as `geometry` shows it (a new size or
    /// placement starts the pair over). False when the textures cannot be made.
    func prepare(like output: any MTLTexture, video: (width: Int, height: Int), geometry: PictureGeometry) -> Bool {
        let size = TideMotion.lumaSize(video: Self.shown(video: video, geometry: geometry))
        if motion?.width != size.width || motion?.height != size.height {
            motion = TideMotion(cache: cache, width: size.width, height: size.height)
            camera = nil
            cameraOff = false
            reset()
        }
        if ring.count != 2 || ring[0].width != output.width || ring[0].height != output.height
            || ring[0].pixelFormat != output.pixelFormat {
            ring = (0..<2).compactMap { _ in
                cache.texture(output.pixelFormat, width: output.width, height: output.height, usage: [.renderTarget, .shaderRead])
            }
            reset()
        }
        let viewport = SIMD4(
            Float(geometry.viewport.originX) / Float(output.width), Float(geometry.viewport.originY) / Float(output.height),
            Float(geometry.viewport.width) / Float(output.width), Float(geometry.viewport.height) / Float(output.height))
        if viewport != placement.viewport || geometry.crop != placement.crop {
            placement = (viewport, geometry.crop)
            // The older picture was placed differently: no frame between the two
            held = min(held, 1)
        }
        return motion != nil && ring.count == 2
    }

    /// The picture's size for the motion: the video's, or the size it is shown at when that is smaller (a 1080p stream on a
    /// 1280 × 800 screen), so Tide's passes cost the pixels shown, not the stream's (Android `DelosOutput.downscaleForGeneration`,
    /// Steam Deck 2026-12-13). The whole picture's presented size, also where Fill cuts part of it off.
    static func shown(video: (width: Int, height: Int), geometry: PictureGeometry) -> (width: Int, height: Int) {
        guard geometry.presentationWidth > 0, geometry.presentationHeight > 0,
              geometry.presentationWidth * geometry.presentationHeight < video.width * video.height
        else { return video }
        return (geometry.presentationWidth, geometry.presentationHeight)
    }

    /// The ring texture a picture is drawn into: the slot of a new picture, or the newest one's for a redraw (after a new
    /// ring, slot 0, which no pair uses: the next picture starts the pair over).
    func slot(newPicture: Bool) -> any MTLTexture {
        if newPicture { return ring[newest < 0 ? 0 : 1 - newest] }
        if newest < 0 {
            newest = 0
            held = 0
        }
        return ring[newest]
    }

    /// A new picture was drawn into ``slot(newPicture:)``: it becomes the newest of the pair, its luma (the decoded plane
    /// `luma`, normalised by `range`) is measured, and `output` shows the anchor (the first frame between the pair) when the
    /// plan asks for it, else the picture itself. A picture whose anchor waits (``TidePicture/deferred``) gets the pair's
    /// motion and nothing is drawn into `output`: a later refresh shows the anchor as a step.
    func real(
        luma source: any MTLTexture, range: SIMD2<Float>, picture next: TidePicture, into output: any MTLTexture,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        guard let motion else { return false }
        let slot = newest < 0 ? 0 : 1 - newest
        newest = slot
        held += 1
        picture = next.number
        motionReady = false
        denseTau = -1
        if next.startedOver || next.cut { fieldPicture = -1 }
        let anchor = held >= 2 && !failed ? next.anchor : nil
        // The camera's fast flag is the previous pair's (TideCamera.java:158-166); on a fast pair the motion runs in a command
        // buffer of its own, whose search the CPU fits a camera to when it completes; the frame's buffer waits for it on the GPU
        let fast = anchor != nil && (cameraIfUsable()?.takeFast() ?? false)
        let first = fast ? (commandBuffer.commandQueue.makeCommandBuffer() ?? commandBuffer) : commandBuffer
        guard let encoder = cache.computeEncoder(.tide, commandBuffer: first) else { return false }
        let measured = motion.luma(source: source, range: range, slot: slot, kernels: kernels, encoder: encoder)
        encoder.endEncoding()
        guard measured else {
            if first !== commandBuffer { first.commit() }
            failed = true
            return next.deferred || showNewest(into: output, commandBuffer: commandBuffer)
        }
        guard let anchor else {
            if first !== commandBuffer { first.commit() }
            return next.deferred || showNewest(into: output, commandBuffer: commandBuffer)
        }
        guard ensureMotion(first: first, last: commandBuffer) else {
            return next.deferred || showNewest(into: output, commandBuffer: commandBuffer)
        }
        if next.deferred { return true }
        return drawInterp(anchor, into: output, commandBuffer: commandBuffer)
    }

    /// A step between the pair at `tau` into `output` (Tide.java:414-425); the newest picture itself when there is no pair.
    func step(tau: Float, into output: any MTLTexture, commandBuffer: any MTLCommandBuffer) -> Bool {
        guard held >= 2, newest >= 0, !failed else { return showNewest(into: output, commandBuffer: commandBuffer) }
        if !motionReady {
            let fast = cameraIfUsable()?.takeFast() ?? false
            let first = fast ? (commandBuffer.commandQueue.makeCommandBuffer() ?? commandBuffer) : commandBuffer
            guard ensureMotion(first: first, last: commandBuffer) else {
                return showNewest(into: output, commandBuffer: commandBuffer)
            }
        }
        return drawInterp(tau, into: output, commandBuffer: commandBuffer)
    }

    /// The newest picture as it is (interpolation's last step, a redraw, or no pair yet).
    func showNewest(into output: any MTLTexture, commandBuffer: any MTLCommandBuffer) -> Bool {
        generated = false
        guard newest >= 0 else { return false }
        return cache.draw(
            "tideCopyFragment", into: output, textures: [ring[newest]], uniforms: Optional<Float>.none, clear: true,
            commandBuffer: commandBuffer)
    }

    /// DELOS Pearl's detail carry (#116; Tide.java `pearlMotion`): the field the warp samples, as the motion from Pearl's
    /// last picture back to it, for the picture `next` that Pearl draws before it enters the ring (Pearl runs before this
    /// pair takes that picture: the same motion again), for a stream of `stream` pixels. Nil when the newest pair has no
    /// estimated field or `next` starts over or is a cut. Apple's orientation is always known (``sign``). On a fast pair
    /// Tide estimates the next pair in a command buffer of its own, committed before Pearl's: the carry then reads that
    /// pair's motion, the one from Pearl's last picture to this one.
    func pearlMotion(
        stream: (width: Int, height: Int), next: TidePicture
    ) -> (field: any MTLTexture, scale: SIMD2<Float>)? {
        guard let motion, motionReady, !failed, held >= 2, newest >= 0, fieldPicture == picture, !next.startedOver, !next.cut
        else { return nil }
        // The warp shows a pixel moved by v × sign / luma size (uv) a step on: its content was at -v × sign before
        let scale = -Self.sign * SIMD2(Float(stream.width) / Float(motion.width), Float(stream.height) / Float(motion.height))
        return (warpField(motion), scale)
    }

    private func cameraIfUsable() -> MetalTideCamera? {
        guard !cameraOff, let motion else { return nil }
        if camera == nil {
            camera = MetalTideCamera(
                kernels: kernels, lumaWidth: motion.width, lumaHeight: motion.height, motionWidth: motion.motionWidth,
                motionHeight: motion.motionHeight, blockX: TideMotion.block, blockY: TideMotion.block)
            if !(camera?.usable ?? false) {
                camera = nil
                cameraOff = true
            }
        }
        return camera
    }

    /// The field the frames read: the camera's ladder on a fast pair, else the best of nine, else the median's
    /// (Tide.java:643).
    private func warpField(_ motion: TideMotion) -> any MTLTexture {
        if fastReady, let camera { return camera.field }
        return bestReady ? motion.best : motion.filtered
    }

    private var blockUniforms: TideBlockUniforms {
        let width = Float(motion?.width ?? 1), height = Float(motion?.height ?? 1)
        return TideBlockUniforms(
            block: SIMD2(Float(TideMotion.block) / width, Float(TideMotion.block) / height), scale: Self.sign / SIMD2(width, height))
    }

    /// The motion of the current pair, once per pair (Tide.java:572-620). `first` holds everything before the camera's fit
    /// and is committed here when it is not `last`; the rest goes into `last`, which waits on the GPU for the fit when the
    /// camera searched (``MetalTideCamera``): nothing here waits for the GPU.
    private func ensureMotion(first: any MTLCommandBuffer, last: any MTLCommandBuffer) -> Bool {
        if motionReady {
            if first !== last { first.commit() }
            return true
        }
        guard let motion, let encoder = cache.computeEncoder(.tide, commandBuffer: first) else {
            if first !== last { first.commit() }
            return false
        }
        bestReady = false
        fastReady = false
        denseTau = -1
        let older = 1 - newest
        shiftActive = prepareShift(motion, encoder: encoder)
        if shiftActive, !motion.shiftLuma(older: older, sign: Self.sign, kernels: kernels, encoder: encoder) {
            shiftActive = false
            preShiftOff = true
        }
        var made = motion.estimate(newer: newest, older: motion.luma[older], into: motion.plain, kernels: kernels, encoder: encoder)
        if made, shiftActive {
            // The plain estimate is there: without the second one the pair goes on with it alone, and so does every pair after
            // it (Tide.java:595-601)
            let chosen = motion.estimate(
                newer: newest, older: motion.shiftedLuma, into: motion.shifted, kernels: kernels, encoder: encoder)
                && kernels.dispatch(
                    "tideChoose",
                    textures: [motion.chosen, motion.plain[0], motion.shifted[0], motion.shift, motion.sharp[older],
                               motion.sharp[newest]],
                    uniforms: blockUniforms, size: (motion.motionWidth, motion.motionHeight), encoder: encoder)
            if !chosen {
                shiftActive = false
                preShiftOff = true
            }
        }
        made = made && kernels.dispatch(
            "tideMedian", textures: [motion.filtered, shiftActive ? motion.chosen : motion.plain[0]], uniforms: Float(0),
            size: (motion.motionWidth, motion.motionHeight), encoder: encoder)
        guard made else {
            encoder.endEncoding()
            if first !== last { first.commit() }
            failed = true
            return false
        }
        fieldPicture = picture
        motionReady = true
        drawBest(motion, encoder: encoder)
        // The camera (Tide.java:623-640): the statistics of this pair's field for the next pair, and on a fast pair the search
        var searched = false
        if let camera = cameraIfUsable() {
            camera.encodeStat(field: warpField(motion), encoder: encoder, commandBuffer: first)
            if first !== last {
                searched = camera.encodeSearch(olderLuma: motion.sharp[older], newerLuma: motion.sharp[newest], encoder: encoder)
            }
        }
        encoder.endEncoding()
        var fit: MetalTideCamera.Fit?
        if first !== last {
            if searched { fit = camera?.encodeFit(commandBuffer: first, sign: Self.sign) }
            first.commit()
        }
        if let fit { camera?.encodeFitWait(fit, commandBuffer: last) }
        guard let late = cache.computeEncoder(.tide, commandBuffer: last) else { return false }
        if let fit, let camera {
            let own = warpField(motion)
            fastReady = camera.encodeLadder(
                own: own, olderLuma: motion.sharp[older], newerLuma: motion.sharp[newest], fit: fit, encoder: late)
            if !fastReady {
                cameraOff = true
                self.camera = nil
            }
        }
        drawStill(motion, encoder: late)
        late.endEncoding()
        return true
    }

    /// The pre-shift for the current pair (Tide.java:728-751): the mean of the median's field when that is the field of the
    /// pair right before, held within the search window. Apple's orientation is always known.
    private func prepareShift(_ motion: TideMotion, encoder: any MTLComputeCommandEncoder) -> Bool {
        guard !preShiftOff, fieldPicture >= 0, picture - fieldPicture <= 1 else { return false }
        guard kernels.dispatch(
            "tideShift", textures: [motion.shift, motion.filtered], uniforms: SIMD2(Self.CAP_X, Self.CAP_Y), size: (1, 1),
            encoder: encoder)
        else {
            preShiftOff = true
            return false
        }
        return true
    }

    /// The best-of-nine field (Tide.java:646-666).
    private func drawBest(_ motion: TideMotion, encoder: any MTLComputeCommandEncoder) {
        guard !bestOff else { return }
        let source = warpField(motion)
        bestReady = kernels.dispatch(
            "tideBest", textures: [motion.best, source, motion.sharp[1 - newest], motion.sharp[newest]], uniforms: blockUniforms,
            size: (motion.motionWidth, motion.motionHeight), encoder: encoder)
        bestOff = !bestReady
    }

    /// The still mask (Tide.java:669-694).
    private func drawStill(_ motion: TideMotion, encoder: any MTLComputeCommandEncoder) {
        guard !stillOff else { return }
        let uniforms = TideLumaSizeUniforms(
            lumaSize: SIMD2(Float(motion.width), Float(motion.height)), scale: blockUniforms.scale)
        stillOff = !(kernels.dispatch(
            "tideStill", textures: [motion.stillRaw, motion.sharp[newest], motion.sharp[1 - newest], warpField(motion)],
            uniforms: uniforms, size: (motion.width, motion.height), encoder: encoder)
            && kernels.dispatch(
                "tideStillSoft", textures: [motion.still, motion.stillRaw], uniforms: Float(0), size: (motion.width, motion.height),
                encoder: encoder))
    }

    /// The dense field at `tau`, once per pair and time (Tide.java:939-964); false where it cannot run.
    private func drawDense(_ motion: TideMotion, tau: Float, commandBuffer: any MTLCommandBuffer) -> Bool {
        guard !denseOff else { return false }
        if tau == denseTau { return true }
        guard let encoder = cache.computeEncoder(.tide, commandBuffer: commandBuffer) else { return false }
        defer { encoder.endEncoding() }
        let uniforms = TideDenseUniforms(
            lumaSize: SIMD2(Float(motion.width), Float(motion.height)),
            blockPx: SIMD2(Float(TideMotion.block), Float(TideMotion.block)), scale: blockUniforms.scale, tau: tau)
        guard kernels.dispatch(
            "tideDense", textures: [motion.dense, warpField(motion), motion.sharp[1 - newest], motion.sharp[newest]],
            uniforms: uniforms, size: (motion.width, motion.height), encoder: encoder)
        else {
            denseOff = true
            return false
        }
        denseTau = tau
        return true
    }

    /// The frame at `tau` between the two newest pictures into `output` (Tide.java:919-936).
    private func drawInterp(_ tau: Float, into output: any MTLTexture, commandBuffer: any MTLCommandBuffer) -> Bool {
        guard let motion else { return false }
        let denseOn = drawDense(motion, tau: tau, commandBuffer: commandBuffer)
        let uniforms = TideInterpUniforms(
            viewport: placement.viewport, crop: placement.crop, scale: blockUniforms.scale, tau: tau,
            stillOn: stillOff ? 0 : 1, denseOn: denseOn ? 1 : 0)
        guard cache.draw(
            "tideInterpFragment", into: output,
            textures: [ring[1 - newest], ring[newest], warpField(motion), motion.still, motion.dense],
            uniforms: uniforms, clear: true, commandBuffer: commandBuffer)
        else {
            failed = true
            return showNewest(into: output, commandBuffer: commandBuffer)
        }
        generated = true
        return true
    }
}

/// A new picture for DELOS Tide: its number (``TidePlan/pictures``), the anchor's time when the pair interpolates,
/// whether the plan started over or saw a cut (no pre-shift from the field before), and whether its anchor waits for a
/// later refresh (``TidePlan/anchorDelay``): the drawing then only prepares the pair and shows nothing.
struct TidePicture: Equatable {
    var number: Int
    var anchor: Float?
    var startedOver = false
    var cut = false
    var deferred = false
}

/// What a drawing does with DELOS Tide (``MetalFrameDrawer``).
enum TideDrawing: Equatable {
    /// A new picture into the ring, then its anchor or itself.
    case picture(TidePicture)
    /// The newest picture drawn again (a resize, the upscaler, the scale mode or Ambient mode changed).
    case redraw
    /// A frame between the pair.
    case interpolated(Float)
    /// The newest picture itself, interpolation's last step.
    case newest

    /// A refresh between two pictures, with nothing new to convert.
    var isStep: Bool {
        switch self {
        case .interpolated, .newest: true
        case .picture, .redraw: false
        }
    }
}

/// Apple's stand-in for Android's motion estimation (`glTexEstimateMotionQCOM`, Tide.java:587): Apple has no API that
/// estimates motion, so a pyramidal Lucas-Kanade flow at the luma size gives one vector per 8 × 8 luma px block, the grid
/// of the Odin's driver (block 8 × 8, field 120 × 67 for 1920 × 1080). Also the textures of a pair's fields at that size.
final class TideMotion {
    /// The pyramid's levels: `tideLumaPyramid` reduces an 8 × 8 threadgroup to one texel of level 3.
    static let levels = 4
    /// The block (luma px) one vector stands for.
    static let block = 8
    static let flowFormat: MTLPixelFormat = .rg16Float

    /// The luma size: half the video's, rounded down to whole blocks (Tide.java:1032-1033).
    static func lumaSize(video: (width: Int, height: Int)) -> (width: Int, height: Int) {
        (max(block, video.width / 2 / block * block), max(block, video.height / 2 / block * block))
    }

    let width: Int
    let height: Int
    var motionWidth: Int { width / Self.block }
    var motionHeight: Int { height / Self.block }
    /// Per slot of the ring: the luma for the flow (filtered, with its levels) and as sampled (the window costs).
    let luma: [any MTLTexture]
    let sharp: [any MTLTexture]
    /// The older luma moved by the pre-shift, with its levels.
    let shiftedLuma: any MTLTexture
    /// The flow per level from the plain and the pre-shifted estimate; level 0 is the block field.
    let plain: [any MTLTexture]
    let shifted: [any MTLTexture]
    /// Tide.java:1036-1046 (`allocateWarp`): the pre-shift (one texel), the choice, the median's, the best-of-nine field, the still mask
    /// (raw, softened) and the dense field.
    let shift: any MTLTexture
    let chosen: any MTLTexture
    let filtered: any MTLTexture
    let best: any MTLTexture
    let stillRaw: any MTLTexture
    let still: any MTLTexture
    let dense: any MTLTexture
    /// Bound where a kernel's texture slot is not used.
    private let scratch: any MTLTexture

    init?(cache: MetalPipelineCache, width: Int, height: Int) {
        self.width = width
        self.height = height
        let usage: MTLTextureUsage = [.shaderRead, .shaderWrite]
        func make(_ format: MTLPixelFormat, _ w: Int, _ h: Int, levels: Int = 1) -> (any MTLTexture)? {
            cache.texture(format, width: w, height: h, levels: levels, usage: usage)
        }
        let motionWidth = width / Self.block, motionHeight = height / Self.block
        var luma: [any MTLTexture] = [], sharp: [any MTLTexture] = [], plain: [any MTLTexture] = [], shifted: [any MTLTexture] = []
        for _ in 0..<2 {
            guard let l = make(.r8Unorm, width, height, levels: Self.levels), let s = make(.r8Unorm, width, height) else { return nil }
            luma.append(l)
            sharp.append(s)
        }
        for level in 0..<Self.levels {
            let w = ((width >> level) + 7) / 8, h = ((height >> level) + 7) / 8
            guard let p = make(Self.flowFormat, w, h), let s = make(Self.flowFormat, w, h) else { return nil }
            plain.append(p)
            shifted.append(s)
        }
        guard let shiftedLuma = make(.r8Unorm, width, height, levels: Self.levels),
              let shift = make(.rg16Float, 1, 1), let chosen = make(.rg16Float, motionWidth, motionHeight),
              let filtered = make(.rg16Float, motionWidth, motionHeight), let best = make(.rg16Float, motionWidth, motionHeight),
              let stillRaw = make(.r8Unorm, width, height), let still = make(.r8Unorm, width, height),
              let dense = make(.rg16Float, width, height), let scratch = make(.r8Unorm, 1, 1)
        else { return nil }
        self.luma = luma
        self.sharp = sharp
        self.plain = plain
        self.shifted = shifted
        self.shiftedLuma = shiftedLuma
        self.shift = shift
        self.chosen = chosen
        self.filtered = filtered
        self.best = best
        self.stillRaw = stillRaw
        self.still = still
        self.dense = dense
        self.scratch = scratch
    }

    /// The luma of a new picture into `slot`, from the decoded plane `source` normalised by `range`.
    func luma(
        source: any MTLTexture, range: SIMD2<Float>, slot: Int, kernels: MetalComputeKernels, encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        kernels.dispatch(
            "tideLumaPyramid", textures: [luma[slot], source, sharp[slot], scratch],
            uniforms: TideLumaUniforms(range: range, sign: MetalTide.sign, shifted: 0), size: (width, height), encoder: encoder)
    }

    /// The older luma moved by the pre-shift in ``shift`` (Tide.java:777-790), with its levels, into ``shiftedLuma``.
    func shiftLuma(older: Int, sign: SIMD2<Float>, kernels: MetalComputeKernels, encoder: any MTLComputeCommandEncoder) -> Bool {
        kernels.dispatch(
            "tideLumaPyramid", textures: [shiftedLuma, sharp[older], scratch, shift],
            uniforms: TideLumaUniforms(range: SIMD2(0, 1), sign: sign, shifted: 1), size: (width, height), encoder: encoder)
    }

    /// The flow from the newer picture back to `older` (a luma with levels), per level into `output`.
    func estimate(
        newer: Int, older: any MTLTexture, into output: [any MTLTexture], kernels: MetalComputeKernels,
        encoder: any MTLComputeCommandEncoder
    ) -> Bool {
        for level in stride(from: Self.levels - 1, through: 0, by: -1) {
            let w = width >> level, h = height >> level
            // The coarsest level does not sample the coarse flow; a different texture is bound anyway
            let uniforms = TideFlowUniforms(
                level: Int32(level), coarsest: level == Self.levels - 1 ? 1 : 0, levelSize: SIMD2(Int32(w), Int32(h)))
            let coarse = level == Self.levels - 1 ? shift : output[level + 1]
            guard kernels.dispatch(
                "tideFlow", textures: [output[level], luma[newer], older, coarse], uniforms: uniforms,
                size: (output[level].width, output[level].height), encoder: encoder)
            else { return false }
        }
        return true
    }
}

/// TideShaders.metal's uniforms, laid out as there.
struct TideFlowUniforms {
    var level: Int32
    var coarsest: Int32
    var levelSize: SIMD2<Int32>
}

struct TideLumaUniforms {
    var range: SIMD2<Float>
    var sign: SIMD2<Float>
    var shifted: Int32
}

struct TideBlockUniforms {
    var block: SIMD2<Float>
    var scale: SIMD2<Float>
}

struct TideLumaSizeUniforms {
    var lumaSize: SIMD2<Float>
    var scale: SIMD2<Float>
}

struct TideDenseUniforms {
    var lumaSize: SIMD2<Float>
    var blockPx: SIMD2<Float>
    var scale: SIMD2<Float>
    var tau: Float
}

struct TideInterpUniforms {
    var viewport: SIMD4<Float>
    var crop: SIMD4<Float>
    var scale: SIMD2<Float>
    var tau: Float
    var stillOn: Int32
    var denseOn: Int32
}

struct TideSearchUniforms {
    var blk: Int32
    var stride: Int32
    var range: SIMD2<Int32>
    var useBase: Int32
    var grid: SIMD2<Int32>
}

struct TideLadderUniforms {
    var camera: simd_float3x3
    var blocks: TideBlockUniforms
    var sgn: SIMD2<Float>
    var blockPx: SIMD2<Float>
    var span: SIMD2<Float>
    var lumaSize: SIMD2<Float>
}
