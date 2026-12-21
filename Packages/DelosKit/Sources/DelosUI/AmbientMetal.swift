#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Metal
import QuartzCore
import SwiftUI

/// The animated background's Contour and shader kinds drawn into their own `CAMetalLayer` on their own display link, outside
/// SwiftUI (DELOS-apple#102). As a `TimelineView` with `colorEffect` every tick re-ran SwiftUI's graph and rendered the
/// shader on the main thread inside the window's commit: about 10 ms a tick, more than a 144 Hz refresh, so every tick was
/// late and the covers' glide dropped frames. Here a tick is one draw call: the same Metal functions
/// (`delosContour`, `delosNebula`, …) with the same inputs, composited exactly as the SwiftUI layers did (the base gradient at
/// its opacity, the glow and the lines or lights over it with plus-lighter in the dark theme, source-over in the light one);
/// the result is premultiplied and blended over the game background by the caller (`.screen` in the dark theme).
struct AmbientMetalBackground {
    var colors: DelosColors
    var style: BackgroundStyle
    var gameColors: GameColors?
    var pending: Bool
    var heroActive: Bool
    var slow: Bool
    var start: Date
    var tints: BackdropTintClock

    /// Whether this style is drawn here (the canvas kinds and the still one stay in SwiftUI).
    static func draws(_ style: BackgroundStyle) -> Bool {
        switch style {
        case .contour, .shader: true
        case .still, .canvas: false
        }
    }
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(renderer.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        renderer.layer.contentsScale = window?.screen.scale ?? 1
        if window != nil { renderer.start(link: CADisplayLink(target: renderer, selector: #selector(AmbientRenderer.tick(_:)))) } else { renderer.stop() }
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
            // A change (another game, the theme) shows at once, not at the next tick
            if inputs.colors != oldValue?.colors || inputs.style != oldValue?.style { draw() }
        }
    }

    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var library = device.flatMap { try? $0.makeDefaultLibrary(bundle: .module) }
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var link: CADisplayLink?
    private var fps = AmbientSchedule.rate
    private var size = CGSize.zero

    override init() {
        super.init()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
    }

    func start(link: CADisplayLink) {
        stop()
        self.link = link
        applyRate()
        link.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func resize(_ size: CGSize) {
        guard size != self.size else { return }
        self.size = size
        let scale = layer.contentsScale
        layer.drawableSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        draw()
    }

    private func applyRate() {
        let rate = Float(1 / AmbientSchedule.period(fps: fps, refresh: AmbientSchedule.displayRefresh))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    @objc func tick(_ link: CADisplayLink) { draw() }

    private func draw() {
        guard let inputs, size.width > 0, size.height > 0, let queue, let library,
              let (name, uniforms) = Self.uniforms(inputs, size: size, scale: layer.contentsScale, date: .now),
              let pipeline = pipeline(name, library: library), let drawable = layer.nextDrawable(),
              let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        var values = uniforms
        encoder.setFragmentBytes(&values, length: MemoryLayout<Float>.stride * values.count, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private func pipeline(_ name: String, library: MTLLibrary) -> MTLRenderPipelineState? {
        if let pipeline = pipelines[name] { return pipeline }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "delosAmbientVertex")
        descriptor.fragmentFunction = library.makeFunction(name: name)
        descriptor.colorAttachments[0].pixelFormat = layer.pixelFormat
        // The SwiftUI shaders are `[[stitchable]]` (visible) functions: the fragment calls them, so they are linked in
        let linked = MTLLinkedFunctions()
        linked.functions = (name == "delosAmbientContour" ? ["delosContour"] : Array(Self.shaderIndex.keys))
            .compactMap { library.makeFunction(name: $0) }
        descriptor.fragmentLinkedFunctions = linked
        guard let device, let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        pipelines[name] = pipeline
        return pipeline
    }

    /// The shader kinds' index in `delosAmbientLights` (Backgrounds.metal).
    private static let shaderIndex = ["delosNebula": 0, "delosPlasma": 1, "delosLava": 2, "delosCaustics": 3, "delosBokeh": 4, "delosOrbit": 5]

    /// The fragment function and its uniforms (the layout `AmbientUniforms` in Contour.metal reads) for [inputs] at [date]:
    /// the same values the SwiftUI layers took (`Backdrop.animated`).
    static func uniforms(_ inputs: AmbientMetalBackground, size: CGSize, scale: Double, date: Date)
        -> (name: String, values: [Float])? {
        let colors = inputs.colors
        // The prototype advances its clock by 0.016 per 60 Hz frame (0.96 per second); reduced motion slows it down
        let t = date.timeIntervalSince(inputs.start) * 0.96 * (inputs.slow ? 0.15 : 1)
        let state = inputs.tints.advance(to: date, target: inputs.gameColors, baseTarget: inputs.heroActive ? 0.12 : 1)
        let (unit, canvas) = BackgroundParams.canvas(for: size)
        let game = (inputs.gameColors != nil || inputs.pending) ? state.game : nil
        let p = game.map { BackgroundParams(colors: colors, canvas: canvas, t: t, game: $0) }
            ?? BackgroundParams(colors: colors, canvas: canvas, t: t)
        let top = p.dark ? hsl(p.base, 40, 8) : hsl(p.base, 45, 96)
        let bottom = p.dark ? hsl(p.base, 38, 5) : hsl(p.base, 38, 90)
        func rgba(_ c: RGBA) -> [Float] { [Float(c.red), Float(c.green), Float(c.blue), Float(c.alpha)] }
        var head = [Float](repeating: 0, count: 12)
        head[0] = Float(size.width)
        head[1] = Float(size.height)
        head[2] = Float(scale)
        head[3] = Float(unit)
        head[4] = Float(p.w)
        head[5] = Float(p.h)
        head[6] = Float(p.t)
        head[7] = p.dark ? 1 : 0
        head[8] = Float(state.baseAlpha)
        head += rgba(top)
        head += rgba(bottom)
        switch inputs.style {
        case .contour:
            let lightness = p.dark ? 68.0 : 40.0
            // The lowest level in the main color, the highest in the secondary one; the glow under the lines
            let c1 = hsl(p.acc, 80 * p.s(p.acc), lightness)
            let c2 = hsl(p.tint, 80 * p.s(p.tint), lightness)
            let glowIn = hsl(p.acc, 80 * p.sat1, p.dark ? 50 : 70, p.dark ? 0.14 : 0.2)
            let glowOut = hsl(p.acc, 80, 50, 0)
            head[9] = Float(size.width * 0.55)
            for c in [c1, c2, glowIn, glowOut] { head += rgba(c) }
            return ("delosAmbientContour", head)
        case let .shader(name):
            guard let index = shaderIndex[name] else { return nil }
            let (c1, c2, c3) = p.lights
            head[9] = Float(p.glow)
            head[10] = Float(index)
            for c in [c1, c2, c3, RGBA(red: 0, green: 0, blue: 0, alpha: 0)] { head += rgba(c) }
            return ("delosAmbientLights", head)
        case .still, .canvas:
            return nil
        }
    }
}
