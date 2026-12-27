#if os(macOS)
import AppKit
#else
import UIKit
#endif
import DelosData
import Metal
import QuartzCore
import SwiftUI

/// The animated background drawn into its own `CAMetalLayer` on its own display link, outside
/// SwiftUI (DELOS-apple#102). As a `TimelineView` with `colorEffect` every tick re-ran SwiftUI's graph and rendered the
/// shader on the main thread inside the window's commit: about 10 ms a tick, more than a 144 Hz refresh, so every tick was
/// late and the covers' glide dropped frames. Here a tick is one draw call: the same Metal functions
/// (`delosContour`, `delosNebula`, …) with the same inputs, composited exactly as the SwiftUI layers did (the base gradient at
/// its opacity, the glow and the lines or lights over it with plus-lighter in the dark theme, source-over in the light one);
/// the result is premultiplied and blended over the game background by the caller (`.screen` in the dark theme). Aurora, Tide and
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

    /// Whether this style is drawn here (the still one stays in SwiftUI).
    static func draws(_ style: BackgroundStyle) -> Bool { style != .still }
}

#if os(macOS)
extension AmbientMetalBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> AmbientMetalView { AmbientMetalView() }
    func updateNSView(_ view: AmbientMetalView, context: Context) { view.renderer.inputs = self }
    static func dismantleNSView(_ view: AmbientMetalView, coordinator: ()) { view.renderer.stop() }
}

final class AmbientMetalView: NSView {
    let renderer = AmbientRenderer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { renderer.layer }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        renderer.layer.contentsScale = window?.backingScaleFactor ?? 1
        if window != nil { renderer.start(link: displayLink(target: renderer, selector: #selector(AmbientRenderer.tick(_:)))) } else { renderer.stop() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderer.layer.contentsScale = window?.backingScaleFactor ?? 1
        renderer.resize(bounds.size)
    }

    override func layout() {
        super.layout()
        renderer.resize(bounds.size)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        renderer.resize(newSize)
    }
}
#else
extension AmbientMetalBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> AmbientMetalView { AmbientMetalView() }
    func updateUIView(_ view: AmbientMetalView, context: Context) { view.renderer.inputs = self }
    static func dismantleUIView(_ view: AmbientMetalView, coordinator: ()) { view.renderer.stop() }
}

final class AmbientMetalView: UIView {
    let renderer = AmbientRenderer()
    private var foreground: (any NSObjectProtocol)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(renderer.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        renderer.layer.contentsScale = window?.interfaceDisplayScale ?? 1
        if window != nil { renderer.start(link: CADisplayLink(target: renderer, selector: #selector(AmbientRenderer.tick(_:)))) } else { renderer.stop() }
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
        // Nothing may be drawn in the background: a still picture that changed there is drawn on the way back
        foreground = window == nil ? nil : NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak renderer] _ in
                MainActor.assumeIsolated { renderer?.redrawStill() }
            }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.layer.frame = bounds
        CATransaction.commit()
        renderer.resize(bounds.size)
    }
}
#endif

/// Draws ``AmbientMetalBackground`` on its display link at the ambient clock's rate (``AmbientSchedule/period(fps:refresh:)``).
@MainActor
final class AmbientRenderer: NSObject {
    let layer = CAMetalLayer()
    var inputs: AmbientMetalBackground? {
        didSet {
            guard let inputs else { return }
            let fps = inputs.heroActive ? 30 : AmbientSchedule.rate
            if fps != self.fps { self.fps = fps; applyRate() }
            let changed = oldValue.map { !inputs.looksLike($0) } ?? true
            if changed { stillDrawn = false }
            if inputs.canvasShare != oldValue?.canvasShare { applyResolution() }
            link?.isPaused = idle
            let recolored = oldValue.map { !inputs.sameColors($0) } ?? true
            if let oldValue, recolored {
                inStep = CACurrentMediaTime() + Motion.theme / 1000
                if ThemeFade.runs, inputs.colors.dark != oldValue.colors.dark { fadeIn() }
            }
            if recolored, inBackground { return redrawStill() }
            // A change (another game, the theme) shows at once, not at the next tick
            if recolored || inputs.style != oldValue?.style || (inputs.still && changed) { draw() }
        }
    }

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var library = device.flatMap { try? $0.makeDefaultLibrary(bundle: .module) }
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var link: CADisplayLink?
    private var fps = AmbientSchedule.rate
    private var size = CGSize.zero
    /// The share of the screen's resolution the background is drawn at (``AmbientResolution``).
    private var resolution = AmbientResolution()
    private var queued = AmbientQueue()
    /// Until when a drawing reaches the screen with the rest of the interface (``draw()``).
    private var inStep = 0.0
    /// The still background's pattern in code colours, a texture for each part, kept until its kind, theme or size changes.
    private var pattern: (key: AmbientPattern.Key, textures: [MTLTexture])?
    /// How often a pattern was drawn: a change of colours draws none.
    private(set) var patternsDrawn = 0
    /// The layer shows the inputs' still picture; until it does (the GPU was busy, no size yet) the link asks again.
    private var stillDrawn = false
    var idle: Bool { inputs.map { $0.paused || ($0.still && stillDrawn) } ?? false }

    /// Light or dark, the picture is another one from the first frame: it fades in over the backdrop's own color, which is on its way with the
    /// tokens (``ThemeFade``), instead of turning the whole screen bright under texts that are still the dark theme's.
    private func fadeIn() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = Motion.theme / 1000
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        layer.add(fade, forKey: "theme")
    }

    /// Nothing may be drawn there: a theme that changes in the background is drawn on the way back (``Returning/shows(_:in:covered:)``).
    private var inBackground: Bool {
        #if os(macOS)
        false
        #else
        UIApplication.shared.applicationState == .background
        #endif
    }

    override init() {
        super.init()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        layer.magnificationFilter = .linear
    }

    func start(link: CADisplayLink) {
        stop()
        self.link = link
        applyRate()
        stillDrawn = false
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
        applyResolution()
        redrawStill()
        draw()
    }

    /// The still picture is drawn again at the next tick.
    func redrawStill() {
        stillDrawn = false
        link?.isPaused = idle
    }

    /// The drawable at the background's resolution; Core Animation scales it up to the layer, so the background keeps its place.
    private func applyResolution() {
        let scale = drawScale
        layer.drawableSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    /// The share of the screen's resolution the background is drawn at: its kind's, or a smaller one that keeps the frame rate.
    private var drawShare: Double { min(resolution.scale, 1 / (inputs?.canvasShare ?? 1)) }
    /// Drawable pixels per point: the screen's, times the background's share.
    private var drawScale: Double { Double(layer.contentsScale) * drawShare }

    private func applyRate() {
        link?.preferredFrameRateRange = .effect(fps: fps)
    }

    @objc func tick(_ link: CADisplayLink) { draw() }

    private func draw() {
        guard let inputs, size.width > 0, size.height > 0, let queue, let library,
              let (name, uniforms) = Self.uniforms(inputs, size: size, scale: drawScale, date: .now),
              let pipeline = pipeline(name, format: layer.pixelFormat, library: library) else { return }
        // A GPU that is behind has no drawable free: asking for one would hold the main thread until it has
        let now = CACurrentMediaTime()
        guard queued.mayDraw(at: now), let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        queued.drew(at: now)
        let textures = inputs.patternShare.map { patternTextures(inputs, share: $0, library: library, buffer: buffer) } ?? []
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        var values = uniforms
        encoder.setFragmentBytes(&values, length: MemoryLayout<Float>.stride * values.count, index: 0)
        // A pattern of one part is bound in both places: the function names two
        if let first = textures.first { encoder.setFragmentTextures([first, textures.last], range: 0..<2) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        // A drawable overtakes the interface's own commit. When the theme changes that showed one frame of the new background under the old
        // interface, a bright flash: the system holds that commit back until it covers the screen for its own change of mode
        let together = now < inStep
        if layer.presentsWithTransaction != together { layer.presentsWithTransaction = together }
        if !together { buffer.present(drawable) }
        // The GPU time of each frame steers the background's resolution (``AmbientResolution``)
        let budget = AmbientResolution.budget(refresh: AmbientSchedule.displayRefresh)
        buffer.addCompletedHandler { [weak self] done in
            let ms = (done.gpuEndTime - done.gpuStartTime) * 1000
            Task { @MainActor in
                guard let self else { return }
                self.queued.finished()
                guard ms > 0 else { return }
                InterfaceTestSignals.note(.background, value: ms, extra: self.drawShare)
                // A picture drawn once has no frame rate to keep, and one drawn small already is no measure of the whole size
                guard let inputs = self.inputs, !inputs.still, inputs.canvasShare == 1 else { return }
                guard self.resolution.record(gpuMs: ms, budgetMs: budget) else { return }
                self.applyResolution()
            }
        }
        buffer.commit()
        if together {
            buffer.waitUntilScheduled()
            drawable.present()
        }
        stillDrawn = true
        link?.isPaused = idle
    }

    /// The textures of the still background's pattern (``AmbientPattern``), drawn into [buffer] when there are none for its kind, theme and
    /// size yet; [share]: how many times smaller than the screen.
    private func patternTextures(_ inputs: AmbientMetalBackground, share: Double, library: MTLLibrary, buffer: MTLCommandBuffer) -> [MTLTexture] {
        let key = AmbientPattern.Key(style: inputs.style, dark: inputs.colors.dark, size: size, scale: drawScale / share)
        if let pattern, pattern.key == key { return pattern.textures }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.patternFormat, width: max(1, Int((size.width * key.scale).rounded())), height: max(1, Int((size.height * key.scale).rounded())),
            mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        var textures: [MTLTexture] = []
        for (name, uniforms) in AmbientPattern.parts(key) {
            guard let pipeline = pipeline(name, format: Self.patternFormat, library: library), let texture = device?.makeTexture(descriptor: descriptor) else { return [] }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return [] }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(uniforms, length: MemoryLayout<Float>.stride * uniforms.count, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            textures.append(texture)
        }
        pattern = (key, textures)
        patternsDrawn += 1
        return textures
    }

    static let patternFormat = MTLPixelFormat.rgba8Unorm

    private func pipeline(_ name: String, format: MTLPixelFormat, library: MTLLibrary) -> MTLRenderPipelineState? {
        let key = "\(name)/\(format.rawValue)"
        if let pipeline = pipelines[key] { return pipeline }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "delosAmbientVertex")
        descriptor.fragmentFunction = library.makeFunction(name: name)
        descriptor.colorAttachments[0].pixelFormat = format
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
        guard let device, let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        pipelines[key] = pipeline
        return pipeline
    }

    /// The shader kinds' index in `delosAmbientLights` (Backgrounds.metal).
    static let shaderIndex = ["delosNebula": 0, "delosPlasma": 1, "delosLava": 2, "delosCaustics": 3, "delosBokeh": 4, "delosOrbit": 5]

    /// The fragment function and its uniforms (the layout `AmbientUniforms` in Contour.metal reads) for [inputs] at [date]:
    /// the same values the SwiftUI layers took (`Backdrop.animated`).
    static func uniforms(_ inputs: AmbientMetalBackground, size: CGSize, scale: Double, date: Date)
        -> (name: String, values: [Float])? {
        let colors = inputs.colors
        // The prototype advances its clock by 0.016 per 60 Hz frame (0.96 per second); reduced motion slows it down
        let t = inputs.still ? AmbientMetalBackground.stillTime : date.timeIntervalSince(inputs.start) * 0.96 * (inputs.slow ? 0.15 : 1)
        let state = inputs.still ? inputs.tints.settle(target: inputs.gameColors, baseTarget: inputs.heroActive ? 0.12 : 1)
            : inputs.tints.advance(to: date, target: inputs.gameColors, baseTarget: inputs.heroActive ? 0.12 : 1)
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
            guard let index = shaderIndex[name] else { return nil }
            let (c1, c2, c3) = p.lights
            head[9] = Float(p.glow)
            head[10] = Float(index)
            for c in [c1, c2, c3, RGBA(red: 0, green: 0, blue: 0, alpha: 0)] { head += rgba(c) }
            return ("delosAmbientLights", head)
        case .canvas(let kind):
            let (name, shapes) = AmbientCanvas.shapes(kind, p)
            return (name, head + shapes)
        case .still:
            return nil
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

/// The animated background's dynamic resolution (owner, 2026-12-21, DELOS-apple#102): it is drawn at a share of the screen's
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
