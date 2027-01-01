import Metal
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The PlayStation side's own background in the player's theme (`ps/PsBackground.kt · PlayStationBackground`): [dark], navy with slow blue
/// ribbons and depth-layered dust (``PlayStationNavy``, ``PlayStationDust``); light, the same places and motion as a pale ``PlayStationVeil``. When
/// the theme changes, the old picture fades out over the new one in the time of the colors (``ThemeFade``).
///
/// Reduced motion and the light look show one still picture. The light one has no dust then, the dark one only under reduced motion (the light
/// look's has none, as on a TV on Android).
struct PlayStationBackground: View {
    let dark: Bool

    var body: some View {
        Pictures(dark: dark, darkness: dark ? 1 : 0).animation(ThemeFade.animation, value: dark)
    }

    /// How much of the dark picture shows ([darkness]) lies between 0 and 1 only while the theme changes.
    private struct Pictures: View, Animatable {
        let dark: Bool
        var darkness: Double
        @Environment(\.reducedMotion) private var reducedMotion

        nonisolated var animatableData: Double {
            get { darkness }
            set { darkness = newValue }
        }

        var body: some View {
            let share = min(max(darkness, 0), 1), moves = LightLook.loops(reduced: reducedMotion)
            ZStack {
                if dark || share > 0 { PlayStationLayer(dark: true, moves: moves).ignoresSafeArea().opacity(dark ? 1 : share).zIndex(dark ? 0 : 1) }
                if !dark || share < 1 { PlayStationLayer(dark: false, moves: moves).ignoresSafeArea().opacity(dark ? 1 - share : 1).zIndex(dark ? 1 : 0) }
            }
            .ignoresSafeArea().allowsHitTesting(false)
        }
    }
}

/// One theme's picture in a layer of its own on its own display link, outside SwiftUI's graph: a picture costs the main thread its uniforms and a
/// few draw calls.
private struct PlayStationLayer {
    let dark: Bool
    let moves: Bool

    var dusty: Bool { moves || dark && !LightLook.on }
}

#if os(macOS)
extension PlayStationLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> PlayStationLayerView { PlayStationLayerView(self) }
    func updateNSView(_ view: PlayStationLayerView, context: Context) { view.renderer.inputs = self }
    static func dismantleNSView(_ view: PlayStationLayerView, coordinator: ()) { view.renderer.stop() }
}

private final class PlayStationLayerView: NSView {
    let renderer: PlayStationRenderer

    init(_ inputs: PlayStationLayer) {
        renderer = PlayStationRenderer(inputs)
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { renderer.layer }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return renderer.stop() }
        renderer.start(displayLink(target: renderer, selector: #selector(PlayStationRenderer.tick(_:))), scale: window.backingScaleFactor)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderer.rescale(window?.backingScaleFactor ?? 1)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        renderer.resize(newSize)
    }
}
#else
extension PlayStationLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayStationLayerView { PlayStationLayerView(self) }
    func updateUIView(_ view: PlayStationLayerView, context: Context) { view.renderer.inputs = self }
    static func dismantleUIView(_ view: PlayStationLayerView, coordinator: ()) { view.renderer.stop() }
}

private final class PlayStationLayerView: UIView {
    let renderer: PlayStationRenderer

    init(_ inputs: PlayStationLayer) {
        renderer = PlayStationRenderer(inputs)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(renderer.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return renderer.stop() }
        renderer.start(CADisplayLink(target: renderer, selector: #selector(PlayStationRenderer.tick(_:))), scale: window.interfaceDisplayScale)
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

@MainActor private final class PlayStationRenderer: NSObject {
    let layer = CAMetalLayer()
    var inputs: PlayStationLayer {
        didSet {
            guard inputs.moves != oldValue.moves else { return }
            drawn = false
            rest()
        }
    }

    private var program = PlayStationProgram.made
    private var link: CADisplayLink?
    private var size = CGSize.zero
    private var queued = AmbientQueue()
    /// The still picture is on the layer, with its dust.
    private var drawn = false
    private var dust: PlayStationDust?
    /// The picture size whose dust is being made.
    private var requested: CGSize?
    /// The background's clock runs on from here as long as the app does, whatever shows it.
    private static let epoch = CACurrentMediaTime()

    init(_ inputs: PlayStationLayer) {
        self.inputs = inputs
        super.init()
        layer.pixelFormat = PlayStationProgram.format
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = true
        // Shows until the first picture
        let ground = inputs.dark ? PlayStationNavy.ground : PlayStationVeil.bottom
        layer.backgroundColor = CGColor(srgbRed: ground.red, green: ground.green, blue: ground.blue, alpha: 1)
        layer.maximumDrawableCount = 3
        layer.device = program?.device
        guard program == nil else { return }
        Task { [weak self] in
            guard let program = await PlayStationProgram.load(), let self else { return }
            self.program = program
            layer.device = program.device
            draw(at: CACurrentMediaTime())
        }
    }

    func start(_ link: CADisplayLink, scale: CGFloat) {
        stop()
        self.link = link
        link.preferredFrameRateRange = .effect(fps: 30)
        link.add(to: .main, forMode: .common)
        rescale(scale)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func resize(_ size: CGSize) {
        guard size != self.size else { return }
        self.size = size
        remake()
    }

    /// The window is on another screen.
    func rescale(_ scale: CGFloat) {
        layer.contentsScale = scale
        remake()
    }

    /// Draws the picture at a new size within the interface's commit: shown by itself it would come a frame after it.
    private func remake() {
        let scale = layer.contentsScale
        layer.drawableSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        drawn = false
        rest()
        draw(at: CACurrentMediaTime(), inStep: true)
    }

    /// The still picture is drawn once; the link asks again until it is.
    private func rest() { link?.isPaused = !inputs.moves && drawn }

    @objc func tick(_ link: CADisplayLink) { draw(at: link.timestamp) }

    /// [inStep]: the picture reaches the screen with the interface's commit.
    private func draw(at now: Double, inStep: Bool = false) {
        guard let program, link != nil, size.width > 0, size.height > 0, !AppBackground.now else { return }
        let picture = PlayStationPicture(dark: inputs.dark, time: inputs.moves ? max(now - Self.epoch, 0) : 0, size: size, density: layer.contentsScale)
        let dust = inputs.dusty ? dust(of: picture, program) : nil
        // A GPU that is behind has no drawable free: asking for one would hold the main thread until it has
        guard queued.mayDraw(at: now), let drawable = layer.nextDrawable(), let buffer = program.queue.makeCommandBuffer() else { return }
        queued.drew(at: now)
        program.draw(picture, dust: dust, into: drawable.texture, buffer)
        if layer.presentsWithTransaction != inStep { layer.presentsWithTransaction = inStep }
        if !inStep { buffer.present(drawable) }
        buffer.addCompletedHandler { [weak self] _ in Task { @MainActor in self?.queued.finished() } }
        buffer.commit()
        if inStep {
            buffer.waitUntilScheduled()
            drawable.present()
        }
        drawn = true
        rest()
    }

    /// The dust of [picture]'s size; nil while it is being made, which the first picture of a size begins.
    private func dust(of picture: PlayStationPicture, _ program: PlayStationProgram) -> PlayStationDust? {
        let width = picture.width, height = picture.height, size = CGSize(width: width, height: height)
        if let dust, dust.width == width, dust.height == height { return dust }
        dust = PlayStationDust.cached(width: width, height: height)
        guard dust == nil, requested != size else { return dust }
        requested = size
        Task { [weak self] in
            let made = await PlayStationDust.shared(width: width, height: height, device: program.device)
            guard let self, requested == size else { return }
            requested = nil
            guard let made else { return }
            dust = made
            // A still picture is drawn again with it
            drawn = false
            rest()
        }
        return nil
    }
}
