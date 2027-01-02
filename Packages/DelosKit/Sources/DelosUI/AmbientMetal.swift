#if os(macOS)
import AppKit
#else
import UIKit
#endif
import DelosCore
import DelosData
import Metal
import QuartzCore
import SwiftUI
import simd

/// The animated background as the backdrop's pass draws it (``BackdropPicture``), outside SwiftUI (DELOS-apple#102). As a `TimelineView` with
/// `colorEffect` every tick re-ran SwiftUI's graph and rendered the shader on the main thread inside the window's commit: about 10 ms a tick,
/// more than a 144 Hz refresh, so every tick was late and the covers' glide dropped frames. Here a tick is a few draw calls: the same Metal
/// functions (`delosContour`, `delosNebula`, …) with the same inputs, composited exactly as the SwiftUI layers did (the base gradient at
/// its opacity, the glow and the lines or lights over it with plus-lighter in the dark theme, source-over in the light one);
/// the result is premultiplied and blended over the game background ("screen" in the dark theme). Aurora, Tide and
/// Silk, a SwiftUI `Canvas` before, have fragment functions of their own that draw the same shapes (AmbientCanvas.metal): their
/// `TimelineView` kept an Apple TV 4K (2nd generation) busy for 77 % of the time with the library at rest (DELOS-apple#93).
struct AmbientMetalBackground {
    var colors: DelosColors
    var style: BackgroundStyle
    var gameColors: GameColors?
    var pending: Bool
    var heroActive: Bool
    var slow: Bool
    var start: Date
    var tints: BackdropTintClock
    /// Stands still on the frame it shows.
    var paused = false
    /// One still picture (``LightLook``): at ``stillTime``, in the colours the moving one settles in, drawn once and only recoloured for
    /// another game or palette (``AmbientPattern``); a kind that has no pattern is drawn again for it.
    var still = false
    /// The still picture's place on the background's clock (`Backdrop.kt · STILL_BACKGROUND_T`).
    static let stillTime = 14.0

    /// The base gradient's opacity, faint over a game background.
    var baseTarget: Double { heroActive ? 0.12 : 1 }

    /// Whether a still picture of [other] is this one's.
    func looksLike(_ other: AmbientMetalBackground) -> Bool {
        sameColors(other) && style == other.style && gameColors == other.gameColors && pending == other.pending
            && heroActive == other.heroActive && still == other.still
    }

    /// Whether the background's own colors are [other]'s: it reads the hues and light or dark, not the tokens, which change at every frame of
    /// the theme's cross-fade (``ThemeFade``).
    func sameColors(_ other: AmbientMetalBackground) -> Bool {
        let a = colors, b = other.colors
        return a.dark == b.dark && a.baseHue == b.baseHue && a.accentHue == b.accentHue && a.accent2Hue == b.accent2Hue && a.accent3Hue == b.accent3Hue
    }

    /// How many times smaller than the screen the still background's pattern is; nil: it has none (``AmbientPattern/share(_:dark:)``).
    var patternShare: Double? { still ? AmbientPattern.share(style, dark: colors.dark) : nil }
    /// How many times smaller than the screen the background is drawn: a still one of soft gradients alone, a moving one whose shader costs
    /// about three times the others' and looks the same at half the size (`Backdrop.kt:580 · SMALL_CANVAS`).
    var canvasShare: Double {
        if still { return AmbientPattern.canvasShare(style) }
        return switch style {
        case .shader("delosNebula"), .shader("delosBokeh"): 2
        default: 1
        }
    }
}

/// Draws the backdrop (``BackdropPicture``) on its display link: at the effects' rate while something of it moves (``AmbientSchedule/period(fps:refresh:)``),
/// 30 times a second when that is only the faint animated background over a game background, and not at all at rest.
@MainActor
final class AmbientRenderer: NSObject {
    let layer = CAMetalLayer()
    let scene: HeroScene
    var inputs: BackdropPicture? {
        didSet {
            guard let inputs else { return }
            let now = Date.now
            if !(oldValue?.looksLike(inputs) ?? false) { stale = true }
            scene.want(inputs.hero, at: now)
            let ambient = inputs.ambient, before = oldValue?.ambient
            if let ambient, !(before?.looksLike(ambient) ?? false) { smallDrawn = nil }
            let recolored = ambient.map { !(before?.sameColors($0) ?? false) } ?? false
            if let ambient, let before, ThemeFade.runs, ambient.colors.dark != before.colors.dark { fadeIn(ambient, at: now) }
            let tinted = oldValue.map { $0.bg != inputs.bg || $0.scrim != inputs.scrim } ?? false
            if oldValue != nil, recolored || tinted { inStep = CACurrentMediaTime() + (recolored ? Motion.theme / 1000 : 0.1) }
            rest(at: now)
            // A change (another game, the theme) shows at once, not at the next tick
            if recolored || tinted || ambient?.style != before?.style || (ambient?.still == true && stale) { draw() }
        }
    }

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var library = device.flatMap { try? $0.makeDefaultLibrary(bundle: .module) }
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    /// Those this GPU cannot make: asked for once, not at every frame.
    private var failed: Set<String> = []
    private var link: CADisplayLink?
    private var fps = AmbientSchedule.rate
    private var size = CGSize.zero
    /// The share of the screen's resolution the backdrop is drawn at (``AmbientResolution``): with soft pictures alone, and with one whose
    /// details a smaller drawing would lose, which only gives way to a GPU that could not keep the frame rate.
    private var soft = AmbientResolution(), sharp = AmbientResolution()
    private var isSharp = false
    /// How many times smaller than the screen everything is drawn while the animated background, drawn that small anyway
    /// (``AmbientMetalBackground/canvasShare``), has no game background under it: the vignette loses nothing there either.
    private var canvas = 1.0
    private var queued = AmbientQueue()
    /// Until when a drawing reaches the screen with the rest of the interface (``draw(together:)``).
    private var inStep = 0.0
    /// When the last drawing was made.
    private var drawnAt = 0.0
    /// The still background's pattern in code colours, a texture for each part, kept until its kind, theme or size changes.
    private var pattern: (key: AmbientPattern.Key, textures: [MTLTexture])?
    /// How often a pattern was drawn: a change of colours draws none.
    private(set) var patternsDrawn = 0
    /// A background drawn smaller than the screen (``AmbientMetalBackground/canvasShare``), and when.
    private var small: MTLTexture?
    private var smallDrawn: Date?
    /// The place on the clock where a paused background stands.
    private var ambientDate: Date?
    /// The animated background of a new theme fades in over the theme color.
    private var ambientIn = BackdropFade(1)
    /// The base gradient's colors before the theme changed, for the background that is nothing else: it glides from them.
    private var ambientBase: [Float]?, ambientFrom: [Float]?
    /// Something changed that is not on the layer yet; until it is (the GPU was busy, no size yet) the link asks again.
    private var stale = true
    var idle: Bool { inputs.map { !stale && !moves($0, at: .now) } ?? false }

    /// Light or dark, the animated background is another one from the first frame: it fades in over the backdrop's own color, which is on its
    /// way with the tokens (``ThemeFade``), instead of turning the whole screen bright under texts that are still the dark theme's.
    private func fadeIn(_ ambient: AmbientMetalBackground, at date: Date) {
        ambientFrom = ambient.style == .still ? ambientBase : nil
        ambientIn = BackdropFade(0)
        ambientIn.go(to: 1, at: date, Motion.theme)
    }

    init(scene: HeroScene? = nil) {
        self.scene = scene ?? HeroScene()
        super.init()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = true
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        layer.magnificationFilter = .linear
        self.scene.changed = { [weak self] in self?.redraw() }
    }

    func start(link: CADisplayLink) {
        stop()
        self.link = link
        // The window's screen may have another scale than the layer was made for
        applyResolution()
        stale = true
        link.preferredFrameRateRange = .effect(fps: fps)
        link.isPaused = idle
        link.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func resize(_ size: CGSize) {
        guard size != self.size else { return }
        self.size = size
        resized()
    }

    /// The window is on another screen.
    func rescale(_ scale: CGFloat) {
        guard scale != layer.contentsScale else { return }
        layer.contentsScale = scale
        resized()
    }

    private func resized() {
        applyResolution()
        redraw()
        // With the layer's new size, never stretched to it for a frame
        draw(together: true)
    }

    /// Everything is drawn again at the next tick.
    func redraw() {
        stale = true
        link?.isPaused = idle
    }

    /// The drawable at the backdrop's resolution; Core Animation scales it up to the layer, so everything keeps its place.
    private func applyResolution() {
        let scale = drawScale
        layer.drawableSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        smallDrawn = nil
    }

    /// The share of the screen's resolution the backdrop is drawn at.
    private var drawShare: Double { min(isSharp ? sharp.scale : soft.scale, 1 / canvas) }
    /// Drawable pixels per point: the screen's, times the backdrop's share.
    private var drawScale: Double { Double(layer.contentsScale) * drawShare }

    /// Whether the picture is another one a moment after [date].
    private func moves(_ inputs: BackdropPicture, at date: Date) -> Bool {
        quick(inputs, at: date) || (inputs.ambient.map { !$0.paused && !$0.still && ($0.style != .still || !$0.tints.settled(baseTarget: $0.baseTarget)) } ?? false)
    }

    /// Whether something moves that needs the effects' whole rate: a fade, the tilt, an animated game background.
    private func quick(_ inputs: BackdropPicture, at date: Date) -> Bool {
        scene.moves(at: date) || (inputs.tilts && scene.tilts(at: date)) || ambientIn.moves(at: date)
    }

    /// The link's rate for what moves now; it stands while nothing does.
    private func rest(at date: Date) {
        guard let inputs else { return }
        let fps = inputs.ambient?.heroActive == true && !quick(inputs, at: date) ? 30 : AmbientSchedule.rate
        if fps != self.fps {
            self.fps = fps
            link?.preferredFrameRateRange = .effect(fps: fps)
        }
        link?.isPaused = idle
    }

    @objc func tick(_ link: CADisplayLink) {
        // A change of the interface drew in this frame already
        guard drawnAt < link.timestamp else { return }
        draw(for: link.targetTimestamp)
    }

    /// [together]: the drawing reaches the screen with the interface's own commit. [time]: when a picture of the link's is due on it.
    private func draw(together: Bool = false, for time: Double? = nil) {
        // A theme that changes in the background is drawn on the way back (``Returning/shows(_:in:covered:)``)
        guard !AppBackground.now else { return redraw() }
        guard let inputs, size.width > 0, size.height > 0, let queue else { return }
        // A GPU that is behind has no drawable free: asking for one would hold the main thread until it has
        let now = CACurrentMediaTime(), date = Date.now
        guard queued.mayDraw(at: now) else { return }
        let sharp = scene.sharp(at: date), before = drawShare
        isSharp = sharp
        canvas = inputs.hero == nil && !scene.shows(at: date) ? inputs.ambient?.canvasShare ?? 1 : 1
        if drawShare != before { applyResolution() }
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer(),
              encode(inputs, size: size, scale: drawScale, canvas: canvas, into: drawable.texture, buffer, at: date) else { return }
        queued.drew(at: now)
        drawnAt = now
        // A drawable overtakes the interface's own commit. When the theme changes that showed one frame of the new background under the old
        // interface, a bright flash: the system holds that commit back until it covers the screen for its own change of mode
        let together = together || now < inStep
        if layer.presentsWithTransaction != together { layer.presentsWithTransaction = together }
        // Shown as soon as the GPU is done with it, a picture takes one frame of a 120 Hz display or two, as the GPU happens to be fast: 60 a second
        // then came 8, 16 and 24 ms apart on an iPad. Each has its time, which the GPU has until then to meet
        if !together {
            if let time { buffer.present(drawable, atTime: time) } else { buffer.present(drawable) }
        }
        // The GPU time of each frame steers the backdrop's resolution (``AmbientResolution``)
        let budget = AmbientResolution.budget(refresh: AmbientSchedule.displayRefresh) * (sharp ? 2 : 1), share = drawShare, whole = canvas == 1
        buffer.addCompletedHandler { [weak self] done in
            let ms = (done.gpuEndTime - done.gpuStartTime) * 1000
            Task { @MainActor in
                guard let self else { return }
                self.queued.finished()
                guard ms > 0 else { return }
                InterfaceTestSignals.note(.background, value: ms, extra: share)
                // A picture drawn once has no frame rate to keep, and one drawn small already is no measure of the whole size
                guard whole, self.inputs?.ambient?.still != true, sharp == self.isSharp else { return }
                guard sharp ? self.sharp.record(gpuMs: ms, budgetMs: budget) : self.soft.record(gpuMs: ms, budgetMs: budget) else { return }
                self.applyResolution()
            }
        }
        buffer.commit()
        if together {
            buffer.waitUntilScheduled()
            drawable.present()
        }
        stale = false
        rest(at: date)
    }

    /// How a drawing of the pass lies over those before it; the target stays opaque.
    enum Blend { case none, over, screen }

    /// Draws all of [inputs] at [date] into [target], a picture of [size] points at [scale] pixels each, [canvas] times fewer than the screen has.
    func encode(_ inputs: BackdropPicture, size: CGSize, scale: Double, canvas: Double = 1, into target: any MTLTexture, _ buffer: any MTLCommandBuffer, at date: Date) -> Bool {
        guard let library else { return false }
        scene.advance(to: date)
        let ambient = inputs.ambient.flatMap { ambientDrawing($0, size: size, scale: scale, canvas: canvas, library: library, buffer: buffer, at: date) }
        if inputs.ambient != nil, ambient == nil { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: inputs.bg.red, green: inputs.bg.green, blue: inputs.bg.blue, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        defer { encoder.endEncoding() }
        let pixels = CGSize(width: size.width * scale, height: size.height * scale), vector = MemoryLayout<SIMD4<Float>>.stride
        func cover(_ name: String, _ blend: Blend, bytes: UnsafeRawPointer, length: Int, textures: [any MTLTexture] = []) {
            guard let pipeline = pipeline(name, format: target.pixelFormat, blend: blend, library: library) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(bytes, length: length, index: 0)
            // A pattern of one part is bound in both places: the function names two
            if let first = textures.first { encoder.setFragmentTextures([first, textures.last], range: 0..<2) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        let shown = scene.presence.value(at: date)
        if shown > 0 {
            heroes(inputs, opacity: inputs.heroOpacity * shown, size: size, pixels: pixels, format: target.pixelFormat, library: library, encoder: encoder, at: date)
            let fade = BackdropUniforms.fade(inputs, shown: shown, pixels: pixels)
            cover("delosHeroFade", .over, bytes: fade, length: vector * fade.count)
        }
        if let ambient {
            cover(ambient.name, inputs.ambient?.colors.dark == true ? .screen : .over, bytes: ambient.values,
                  length: MemoryLayout<Float>.stride * ambient.values.count, textures: ambient.textures)
        }
        if inputs.scrim.alpha > 0 {
            let vignette = BackdropUniforms.vignette(inputs, height: size.height, pixels: pixels)
            cover("delosVignette", .over, bytes: vignette, length: vector * vignette.count)
        }
        return true
    }

    private func heroes(_ inputs: BackdropPicture, opacity: Double, size: CGSize, pixels: CGSize, format: MTLPixelFormat, library: MTLLibrary,
                        encoder: any MTLRenderCommandEncoder, at date: Date) {
        let games = scene.games
        guard !games.isEmpty, opacity > 0, let blank,
              let pipeline = pipeline("delosHero", vertex: "delosHeroVertex", format: format, blend: .over, library: library) else { return }
        let values = BackdropUniforms.hero(games, opacity: opacity, pixels: pixels, at: date)
        var pose = BackdropUniforms.pose(inputs, at: date)
        var sizes = SIMD4(Float(inputs.heroSize.width), Float(inputs.heroSize.height), Float(size.width), Float(size.height))
        var pictures: [(any MTLTexture)?] = games.flatMap { [$0.still?.texture ?? blank, $0.loop?.drawn?.bottom.texture ?? blank, $0.loop?.drawn?.top?.texture ?? blank] }
        while pictures.count < HeroScene.most * 3 { pictures.append(blank) }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&sizes, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setVertexBytes(&pose, length: MemoryLayout<float4x4>.stride, index: 1)
        encoder.setFragmentBytes(values, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 0)
        encoder.setFragmentTextures(pictures, range: 0..<pictures.count)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// Stands where a game has no such picture: the function names a texture for each.
    private lazy var blank: (any MTLTexture)? = {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        descriptor.usage = .shaderRead
        let texture = device?.makeTexture(descriptor: descriptor)
        texture?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4)
        return texture
    }()

    /// What the pass draws the animated background with: its own function, or the picture of it drawn smaller before (into [buffer]).
    private func ambientDrawing(_ ambient: AmbientMetalBackground, size: CGSize, scale: Double, canvas: Double, library: MTLLibrary,
                                buffer: any MTLCommandBuffer, at date: Date)
        -> (name: String, values: [Float], textures: [any MTLTexture])? {
        let clock = ambient.paused ? ambientDate ?? date : date, share = ambient.canvasShare / canvas
        ambientDate = clock
        func drawing(_ scale: Double) -> (name: String, values: [Float], textures: [any MTLTexture]) {
            var (name, values) = Self.uniforms(ambient, size: size, scale: scale, date: clock)
            let shown = ambientIn.value(at: date)
            if ambient.style == .still {
                let base = Array(values[12..<20])
                if let from = ambientFrom, shown < 1 { for i in 0..<8 { values[12 + i] = from[i] + (base[i] - from[i]) * Float(shown) } }
                ambientBase = Array(values[12..<20])
            } else {
                values[15] = Float(shown)
            }
            return (name, values, ambient.patternShare.map { patternTextures(ambient, size: size, scale: scale / $0, library: library, buffer: buffer) } ?? [])
        }
        guard share > 1 else { return drawing(scale) }
        let width = max(1, Int((size.width * scale / share).rounded())), height = max(1, Int((size.height * scale / share).rounded()))
        if small?.width != width || small?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            small = device?.makeTexture(descriptor: descriptor)
            smallDrawn = nil
        }
        guard let small else { return nil }
        // Under a game background the animated one is a faint light: 30 pictures a second are enough
        let due = smallDrawn.map { ambientIn.moves(at: date) || (!ambient.paused && !ambient.still && date.timeIntervalSince($0) > (ambient.heroActive ? 0.03 : 0)) } ?? true
        if due {
            let drawing = drawing(scale / share)
            guard render(drawing.name, drawing.values, into: small, library: library, buffer: buffer) else { return nil }
            smallDrawn = date
        }
        return ("delosAmbientPicture", [Float(size.width * scale), Float(size.height * scale), 0, 0], [small])
    }

    /// One background function alone, over all of [texture].
    private func render(_ name: String, _ uniforms: [Float], into texture: any MTLTexture, library: MTLLibrary, buffer: any MTLCommandBuffer) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let pipeline = pipeline(name, format: texture.pixelFormat, blend: .none, library: library),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(uniforms, length: MemoryLayout<Float>.stride * uniforms.count, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    /// The textures of the still background's pattern (``AmbientPattern``), drawn into [buffer] when there are none for its kind, theme and
    /// size yet.
    private func patternTextures(_ inputs: AmbientMetalBackground, size: CGSize, scale: Double, library: MTLLibrary, buffer: any MTLCommandBuffer) -> [any MTLTexture] {
        let key = AmbientPattern.Key(style: inputs.style, dark: inputs.colors.dark, size: size, scale: scale)
        if let pattern, pattern.key == key { return pattern.textures }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.patternFormat, width: max(1, Int((size.width * key.scale).rounded())), height: max(1, Int((size.height * key.scale).rounded())),
            mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        var textures: [any MTLTexture] = []
        for (name, uniforms) in AmbientPattern.parts(key) {
            guard let texture = device?.makeTexture(descriptor: descriptor), render(name, uniforms, into: texture, library: library, buffer: buffer) else { return [] }
            textures.append(texture)
        }
        pattern = (key, textures)
        patternsDrawn += 1
        return textures
    }

    static let patternFormat = MTLPixelFormat.rgba8Unorm

    private func pipeline(_ name: String, vertex: String = "delosAmbientVertex", format: MTLPixelFormat, blend: Blend, library: MTLLibrary) -> MTLRenderPipelineState? {
        let key = "\(name)/\(format.rawValue)/\(blend)"
        if let pipeline = pipelines[key] { return pipeline }
        guard let device, !failed.contains(key) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: name)
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = format
        target.isBlendingEnabled = blend != .none
        target.sourceRGBBlendFactor = .one
        target.destinationRGBBlendFactor = blend == .screen ? .oneMinusSourceColor : .oneMinusSourceAlpha
        target.sourceAlphaBlendFactor = .zero
        target.destinationAlphaBlendFactor = .one
        // The SwiftUI shaders are `[[stitchable]]` (visible) functions: the fragment calls them, so they are linked in
        let shaders = switch name {
        case "delosAmbientContour": ["delosContour"]
        case "delosAmbientLights": Array(Self.shaderIndex.keys)
        default: [String]()
        }
        if !shaders.isEmpty {
            let linked = MTLLinkedFunctions()
            linked.functions = shaders.compactMap { library.makeFunction(name: $0) }
            descriptor.fragmentLinkedFunctions = linked
        }
        do {
            let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            pipelines[key] = pipeline
            return pipeline
        } catch {
            failed.insert(key)
            DiagLog.w("Backdrop", "\(name) is not drawn on \(device.name): \(error.localizedDescription)")
            return nil
        }
    }

    /// The shader kinds' index in `delosAmbientLights` (Backgrounds.metal).
    static let shaderIndex = ["delosNebula": 0, "delosPlasma": 1, "delosLava": 2, "delosCaustics": 3, "delosBokeh": 4, "delosOrbit": 5]

    /// The fragment function and its uniforms (their layout is in Contour.metal) for [inputs] at [date]:
    /// the same values the SwiftUI layers take (``BackdropInEffect``).
    static func uniforms(_ inputs: AmbientMetalBackground, size: CGSize, scale: Double, date: Date) -> (name: String, values: [Float]) {
        let colors = inputs.colors
        // The prototype advances its clock by 0.016 per 60 Hz frame (0.96 per second); reduced motion slows it down
        let t = inputs.still ? AmbientMetalBackground.stillTime : date.timeIntervalSince(inputs.start) * 0.96 * (inputs.slow ? 0.15 : 1)
        let state = inputs.still ? inputs.tints.settle(target: inputs.gameColors, baseTarget: inputs.baseTarget)
            : inputs.tints.advance(to: date, target: inputs.gameColors, baseTarget: inputs.baseTarget)
        let (unit, canvas) = BackgroundParams.canvas(for: size)
        let game = (inputs.gameColors != nil || inputs.pending) ? state.game : nil
        let p = game.map { BackgroundParams(colors: colors, canvas: canvas, t: t, game: $0) }
            ?? BackgroundParams(colors: colors, canvas: canvas, t: t)
        if inputs.patternShare != nil {
            return ("delosAmbientRecolour", AmbientPattern.recolour(inputs.style, p, size: size, scale: scale, unit: unit, baseAlpha: state.baseAlpha))
        }
        var head = head(p, size: size, scale: scale, unit: unit, baseAlpha: state.baseAlpha)
        switch inputs.style {
        case .contour:
            let lightness = p.dark ? 68.0 : 40.0
            // The lowest level in the main color, the highest in the secondary one; the glow under the lines
            let c1 = hsl(p.acc, 80 * p.s(p.acc), lightness)
            let c2 = hsl(p.tint, 80 * p.s(p.tint), lightness)
            head[9] = Float(size.width * 0.55)
            for c in [c1, c2] + contourGlow(p) { head += rgba(c) }
            return ("delosAmbientContour", head)
        case let .shader(name):
            let index = shaderIndex[name] ?? 0
            let (c1, c2, c3) = p.lights
            head[9] = Float(p.glow)
            head[10] = Float(index)
            for c in [c1, c2, c3, RGBA(red: 0, green: 0, blue: 0, alpha: 0)] { head += rgba(c) }
            return ("delosAmbientLights", head)
        case .canvas(let kind):
            let (name, shapes) = AmbientCanvas.shapes(kind, p)
            return (name, head + shapes)
        case .still:
            return ("delosAmbientStill", head)
        }
    }

    /// The uniforms every background begins with: the size, the scale and the canvas, the clock, the theme and the base gradient.
    static func head(_ p: BackgroundParams, size: CGSize, scale: Double, unit: Double, baseAlpha: Double) -> [Float] {
        let top = p.dark ? hsl(p.base, 40, 8) : hsl(p.base, 45, 96)
        let bottom = p.dark ? hsl(p.base, 38, 5) : hsl(p.base, 38, 90)
        let head = [size.width, size.height, scale, unit, p.w, p.h, p.t, p.dark ? 1 : 0, baseAlpha, 0, 0, 0].map { Float($0) }
        return head + rgba(top) + rgba(bottom)
    }

    /// The glow under Contour's lines: its colour in the middle and at its end.
    static func contourGlow(_ p: BackgroundParams) -> [RGBA] {
        [hsl(p.acc, 80 * p.sat1, p.dark ? 50 : 70, p.dark ? 0.14 : 0.2), hsl(p.acc, 80, 50, 0)]
    }

    private static func rgba(_ c: RGBA) -> [Float] { [Float(c.red), Float(c.green), Float(c.blue), Float(c.alpha)] }
}

/// The background's drawings on their way: at most ``limit`` of the layer's three drawables wait for the GPU, so the next one is there
/// without a wait. A drawing whose end is never reported counts for ``patience`` only.
struct AmbientQueue: Equatable {
    static let limit = 2
    static let patience = 0.5

    private var waiting = 0
    private var last = 0.0

    mutating func mayDraw(at now: Double) -> Bool {
        if waiting >= Self.limit, now - last > Self.patience { waiting = 0 }
        return waiting < Self.limit
    }

    mutating func drew(at now: Double) {
        waiting += 1
        last = now
    }

    mutating func finished() { waiting = max(waiting - 1, 0) }
}

/// The shapes of Aurora, Tide and Silk as AmbientCanvas.metal takes them: the values ``CanvasBackgrounds`` draws them from. The
/// clock's part of every sine is taken here, in double precision and within one turn: a float loses its steps after some hours.
enum AmbientCanvas {
    static func shapes(_ kind: BackgroundKind, _ p: BackgroundParams) -> (name: String, values: [Float]) {
        switch kind {
        case .tide: ("delosAmbientTide", tide(CanvasBackgrounds.tideWaves(p)))
        case .silk: ("delosAmbientSilk", silk(CanvasBackgrounds.silkRibbons(p), t: p.t))
        default: ("delosAmbientAurora", aurora(p))
        }
    }

    private static func color(_ c: RGBA) -> [Double] { [c.red, c.green, c.blue, c.alpha] }
    private static func phase(_ angle: Double) -> Double { angle.remainder(dividingBy: 2 * .pi) }

    private static func aurora(_ p: BackgroundParams) -> [Float] {
        CanvasBackgrounds.auroraLights(p).flatMap { light -> [Double] in
            [Double(light.center.x), Double(light.center.y), light.radius, 0] + color(light.color)
        }.map(Float.init)
    }

    static func tide(_ waves: [CanvasBackgrounds.Wave]) -> [Float] {
        waves.flatMap { wave -> [Double] in
            [wave.y, wave.amplitude, wave.amplitude * 0.35, wave.frequency, wave.frequency * 2.3,
             phase(wave.phase), phase(wave.phase2), 0] + color(wave.color)
        }.map(Float.init)
    }

    static func silk(_ ribbons: [CanvasBackgrounds.Ribbon], t: Double) -> [Float] {
        ribbons.flatMap { ribbon -> [Double] in
            [ribbon.y, 0.006, phase(ribbon.phase), 0.013, phase(ribbon.phase2), 0.0042, phase(ribbon.width), phase(t)]
                + color(ribbon.start) + color(ribbon.end) + color(ribbon.sheen)
        }.map(Float.init)
    }
}

/// The backdrop's dynamic resolution (owner, 2026-12-21, DELOS-apple#102): it is drawn at a share of the screen's
/// resolution that keeps its GPU time per frame within its part of the interface's frame budget (``budget(refresh:)``), and Core
/// Animation scales it up to the screen. A soft background loses little below full resolution, and a slower GPU (Apple TV, a 4K
/// TV) keeps the interface's frame rate. The share falls fast when a frame costs too much and climbs back slowly when there is
/// room, one ``step`` at a time so a change is never seen at once and the drawable is not remade at every frame; the drawable
/// is scaled up with linear filtering, which keeps a soft background smooth.
struct AmbientResolution: Equatable {
    static let minimum = 0.5
    static let maximum = 1.0
    static let step = 0.05
    /// Frames in a row with room to spare before the share climbs a step.
    static let climbAfter = 90
    /// Frames measured after a change before the next step down.
    static let settle = 6
    /// The background's part of a frame's time.
    static let share = 0.25

    private(set) var scale = maximum
    private var average: Double?
    private var roomy = 0
    private var samples = 0

    /// The background's GPU time per frame, in ms, at the interface's rate on a [refresh] Hz display (60 fps at most:
    /// ``AmbientSchedule/rate``).
    static func budget(refresh: Int) -> Double {
        AmbientSchedule.period(fps: AmbientSchedule.rate, refresh: refresh) * 1000 * share
    }

    /// Takes one frame's GPU time ([gpuMs]) against [budgetMs]; true when the share changed.
    mutating func record(gpuMs: Double, budgetMs: Double) -> Bool {
        let average = self.average.map { $0 * 0.8 + gpuMs * 0.2 } ?? gpuMs
        self.average = average
        samples += 1
        if average > budgetMs, scale > Self.minimum, samples >= Self.settle {
            // One step at a time, so the change is never seen at once
            scale = Self.snap(max(Self.minimum, scale - Self.step))
            self.average = nil
            samples = 0
            roomy = 0
            return true
        }
        guard average < budgetMs * 0.5, scale < Self.maximum else { roomy = 0; return false }
        roomy += 1
        guard roomy >= Self.climbAfter else { return false }
        scale = Self.snap(min(Self.maximum, scale + Self.step))
        self.average = nil
        samples = 0
        roomy = 0
        return true
    }

    private static func snap(_ value: Double) -> Double { (value / step).rounded() * step }
}
