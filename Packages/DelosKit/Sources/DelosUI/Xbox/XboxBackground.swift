#if DELOS_XBOX
import DelosCore
import Metal
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The XBOX side's background (``XboxWave``; `XboxBackground.kt`), at most about 30 times a second. The light look and reduced motion show one still
/// picture of it. The shell's vignette does not darken it (`PlatformSide.kt · overVignette`). When the theme changes, the old picture fades out over
/// the new one in the time of the colors, as the PlayStation side's does.
struct XboxBackground: View {
    let dark: Bool
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        let moves = LightLook.loops(reduced: reducedMotion)
        #if DELOS_XBOX_CLOUD
        XboxCloudGround(dark: dark, moves: moves) { greens in
            Pictures(dark: dark, moves: moves, darkness: dark ? 1 : 0, greens: greens).animation(greens == nil ? ThemeFade.animation : nil, value: dark)
        }
        #else
        Pictures(dark: dark, moves: moves, darkness: dark ? 1 : 0).animation(ThemeFade.animation, value: dark)
        #endif
    }

    /// How much of the dark picture shows ([darkness]) lies between 0 and 1 only while the theme changes.
    private struct Pictures: View, Animatable {
        let dark: Bool
        let moves: Bool
        var darkness: Double
        /// Other colours than the theme's own (the cloud's page).
        var greens: XboxWave.Greens?
        @Environment(\.stage) private var stage

        nonisolated var animatableData: Double {
            get { darkness }
            set { darkness = newValue }
        }

        var body: some View {
            let share = min(max(darkness, 0), 1)
            ZStack {
                if dark || share > 0 { picture(dark: true).opacity(dark ? 1 : share).zIndex(dark ? 0 : 1) }
                if !dark || share < 1 { picture(dark: false).opacity(dark ? 1 - share : 1).zIndex(dark ? 1 : 0) }
            }
            .ignoresSafeArea().allowsHitTesting(false)
        }

        private func picture(dark: Bool) -> some View {
            let base = greens.map { RGBA(red: Double($0.base.x), green: Double($0.base.y), blue: Double($0.base.z)) } ?? XboxWave.base(dark: dark)
            return XboxWaveLayer(dark: dark, moves: moves, unit: stage.scale, greens: greens ?? XboxWave.greens(dark: dark)).background(base.color).ignoresSafeArea()
        }
    }
}

/// The wave's clock while the shell runs: it never starts over, and stands while no picture moves.
@MainActor enum XboxWaveClock {
    private(set) static var seconds = 0.0
    private static var last = 0.0

    static func tick(_ now: Double) {
        if last != 0, now > last { seconds += min(now - last, 0.1) * XboxWave.pace }
        last = now
    }
}

/// ``XboxWave/program`` on the GPU, compiled once, off the main thread; until then, or where that fails, the base colour shows.
final class XboxWaveProgram: Sendable {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    static let format = MTLPixelFormat.bgra8Unorm

    static let shared = Task.detached(priority: .userInitiated) { () -> XboxWaveProgram? in
        do { return try await XboxWaveProgram() } catch {
            DiagLog.w("Background", "The XBOX background does not compile: \(error)")
            return nil
        }
    }

    init?() async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let library = try await device.makeLibrary(source: XboxWave.program, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "waveVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "waveFragment")
        descriptor.colorAttachments[0].pixelFormat = Self.format
        pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)
        self.device = device
        self.queue = queue
    }

    /// Draws the picture of [uniforms] (``XboxWave/uniforms(_:dark:width:height:scale:)``) into [texture].
    func draw(_ uniforms: [SIMD4<Float>], into texture: any MTLTexture, _ buffer: any MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(uniforms, length: MemoryLayout<SIMD4<Float>>.stride * uniforms.count, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

/// One theme's picture in a layer of its own on its own display link: a frame of the interface between two of its frames, and every glass over it,
/// takes the finished picture. [unit]: points of a stage px.
private struct XboxWaveLayer {
    let dark: Bool
    let moves: Bool
    let unit: Double
    let greens: XboxWave.Greens
}

#if os(macOS)
extension XboxWaveLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> XboxWaveView { XboxWaveView() }
    func updateNSView(_ view: XboxWaveView, context: Context) { view.renderer.show(self) }
    static func dismantleNSView(_ view: XboxWaveView, coordinator: ()) { view.renderer.stop() }
}

private final class XboxWaveView: NSView {
    let renderer = XboxWaveRenderer()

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
        if window != nil { renderer.start(displayLink(target: renderer, selector: #selector(XboxWaveRenderer.tick(_:)))) } else { renderer.stop() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderer.layer.contentsScale = window?.backingScaleFactor ?? 1
        renderer.resize(bounds.size)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        renderer.resize(newSize)
    }
}
#else
extension XboxWaveLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> XboxWaveView { XboxWaveView() }
    func updateUIView(_ view: XboxWaveView, context: Context) { view.renderer.show(self) }
    static func dismantleUIView(_ view: XboxWaveView, coordinator: ()) { view.renderer.stop() }
}

private final class XboxWaveView: UIView {
    let renderer = XboxWaveRenderer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(renderer.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        renderer.layer.contentsScale = window?.interfaceDisplayScale ?? 1
        if window != nil { renderer.start(CADisplayLink(target: renderer, selector: #selector(XboxWaveRenderer.tick(_:)))) } else { renderer.stop() }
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

@MainActor private final class XboxWaveRenderer: NSObject {
    let layer = CAMetalLayer()
    private var picture: XboxWaveLayer?
    private var program: XboxWaveProgram?
    private var link: CADisplayLink?
    private var size = CGSize.zero
    private var queued = AmbientQueue()
    /// The colours the wave turns from, and since when (seconds); nil: it has the picture's.
    private var turn: (from: XboxWave.Greens, since: Double)?
    /// How long another game's hues take, seconds (`XboxCloudBackdrop.TURNS`).
    static let turns = 0.9
    /// The still picture is on the layer.
    private var drawn = false
    /// The most pixels a stage px is drawn with: the lines are soft, so more would show nothing more.
    private static let sharpest = 1.5

    override init() {
        super.init()
        layer.pixelFormat = XboxWaveProgram.format
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Clear until the first picture: the base colour stands behind it
        layer.isOpaque = false
        layer.maximumDrawableCount = 3
        layer.magnificationFilter = .linear
        Task { [weak self] in
            guard let program = await XboxWaveProgram.shared.value, let self else { return }
            self.program = program
            layer.device = program.device
            draw()
        }
    }

    func show(_ picture: XboxWaveLayer) {
        let old = self.picture
        self.picture = picture
        if old?.unit != picture.unit { applySize() }
        if let old, old.greens != picture.greens {
            turn = picture.moves && old.dark == picture.dark ? (greens(of: old), CACurrentMediaTime()) : nil
            drawn = false
        }
        if old?.dark != picture.dark || old?.moves != picture.moves || old?.unit != picture.unit { drawn = false }
        rest()
    }

    private func greens(of picture: XboxWaveLayer) -> XboxWave.Greens {
        guard let turn else { return picture.greens }
        let share = (CACurrentMediaTime() - turn.since) / Self.turns
        return share >= 1 ? picture.greens : turn.from.towards(picture.greens, Float(max(share, 0)))
    }

    func start(_ link: CADisplayLink) {
        stop()
        self.link = link
        link.preferredFrameRateRange = .effect(fps: XboxWave.fps)
        drawn = false
        rest()
        link.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func resize(_ size: CGSize) {
        guard size != self.size else { return }
        self.size = size
        applySize()
        drawn = false
        rest()
        draw()
    }

    /// The drawable's pixels of one stage px.
    private var scale: Double { min((picture?.unit ?? 1) * Double(layer.contentsScale), Self.sharpest) }

    private func applySize() {
        guard let unit = picture?.unit, unit > 0 else { return }
        layer.drawableSize = CGSize(width: max(1, (size.width / unit * scale).rounded()), height: max(1, (size.height / unit * scale).rounded()))
    }

    /// The still picture is drawn once; the link asks again until it is.
    private func rest() { link?.isPaused = picture?.moves == false && drawn }

    @objc func tick(_ link: CADisplayLink) {
        if picture?.moves == true { XboxWaveClock.tick(link.timestamp) }
        draw()
    }

    private func draw() {
        guard let picture, let program, size.width > 0, size.height > 0, picture.unit > 0 else { return }
        // A GPU that is behind has no drawable free: asking for one would hold the main thread until it has
        let now = CACurrentMediaTime()
        guard queued.mayDraw(at: now), let drawable = layer.nextDrawable(), let buffer = program.queue.makeCommandBuffer() else { return }
        queued.drew(at: now)
        program.draw(XboxWave.uniforms(picture.moves ? XboxWaveClock.seconds : XboxWave.still, dark: picture.dark, greens: greens(of: picture), width: size.width / picture.unit,
                                       height: size.height / picture.unit, scale: scale), into: drawable.texture, buffer)
        buffer.present(drawable)
        buffer.addCompletedHandler { [weak self] _ in Task { @MainActor in self?.queued.finished() } }
        buffer.commit()
        drawn = true
        rest()
    }
}
#endif
