#if os(macOS)
import AppKit
#else
import UIKit
#endif
import DelosMercury
import Metal
import QuartzCore
import SwiftUI

/// The moving borders of one level of the screen (Android `ui/FocusWave.kt · FocusWaves`); [covered]: another level lies over it, so its
/// border stands still as it is and goes on afterwards.
@MainActor
final class FocusWaves {
    let covered: () -> Bool

    init(covered: @escaping () -> Bool = { false }) { self.covered = covered }

    func under(_ cover: @escaping () -> Bool) -> FocusWaves { FocusWaves { [covered] in covered() || cover() } }

    /// Whether focus borders move (``Mercury``) or are the still ones: with [reduced] motion, on Apple TV ([light]), in Low Power Mode.
    nonisolated static func move(reduced: Bool, light: Bool, lowPower: Bool) -> Bool { !reduced && !light && !lowPower }
}

extension EnvironmentValues {
    /// Nil: every border is the still band. So it is where ``FocusWaves/move(reduced:light:lowPower:)`` says so and wherever nobody provides
    /// it: over a running stream (its menu, keyboard and hints), which must take nothing from the video.
    @Entry var focusWaves: FocusWaves?
    /// The view around draws this one's moving borders, outside what it does to it (``LiftsBorders``).
    @Entry var liftsBorders = false
    /// The borders of the level a popover or a sheet of this screen lies on (``SwiftUI/View/wavesOver()``).
    @Entry var focusWavesOver: FocusWaves?
}

extension View {
    /// While [covered], a level lies over this view: its border stands still as it is.
    func wavesStill(under covered: Bool) -> some View { modifier(CoveredWaves(covered: covered)) }

    /// This popover or sheet lies over the screen it is in: its own border moves while the screen's stands still.
    func wavesOver() -> some View { modifier(WavesOver()) }
}

/// ``SwiftUI/View/wavesStill(under:)`` while [covered] says so, which is read here and not in the view around.
struct LevelWaves: ViewModifier {
    let covered: () -> Bool

    func body(content: Content) -> some View { content.wavesStill(under: covered()) }
}

private struct CoveredWaves: ViewModifier {
    let covered: Bool
    @State private var cover = Cover()
    @Environment(\.focusWaves) private var waves

    /// Only the border reads whether it is covered: the screen under a level that opens is not drawn again.
    @MainActor @Observable final class Cover {
        var on = false
        @ObservationIgnored private var under: (level: FocusWaves, waves: FocusWaves)?

        func over(_ level: FocusWaves) -> FocusWaves {
            if let under, under.level === level { return under.waves }
            let waves = level.under { [weak self] in self?.on == true }
            under = (level, waves)
            return waves
        }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.focusWaves, waves.map(cover.over))
            .environment(\.focusWavesOver, waves)
            .onChange(of: covered, initial: true) { _, now in if cover.on != now { cover.on = now } }
    }
}

private struct WavesOver: ViewModifier {
    @Environment(\.focusWaves) private var waves
    @Environment(\.focusWavesOver) private var over

    func body(content: Content) -> some View { content.environment(\.focusWaves, over ?? waves) }
}

/// One border's drops and when they were drawn last (Android `FocusWave`).
@MainActor
final class FocusWave {
    fileprivate(set) var motion = MercuryMotion()
    private var last: Double?
    /// The border appeared and has not been drawn yet.
    private(set) var pending = true

    /// The border appears: its drops start at the share [hit] of its outline and part.
    func arrive(_ hit: Float) {
        motion.arrive(hit)
        pending = false
    }

    /// The border glides on to another element, and its drops rush.
    func moved() { motion.rush() }

    /// Goes on exactly where [other] is: one border takes over from another.
    func takeOver(_ other: FocusWave) {
        guard other !== self else { return }
        motion = other.motion
        last = other.last
        pending = false
    }

    /// The drops at [now] (seconds) on an outline [length] long; [still]: as they are.
    func step(to now: Double, length: Float, still: Bool = false) {
        let seconds = still ? 0 : last.map { min(max(now - $0, 0), Self.longest) } ?? 0
        if !still { last = now }
        motion.advance(Float(seconds), length: length)
        motion.place(length)
    }

    /// A longer pause is none: the drops go on where they were.
    private static let longest = 0.05
    /// Where the very first border starts: on its upper edge.
    static let first: Float = 0.12
}

/// What all borders share, as only one is drawn at a time: the mesh, Metal, the layers, and the border drawn last.
@MainActor
final class FocusWaveHub {
    static let shared = FocusWaveHub()

    var shape = MercuryShape()

    /// The border drawn last, whose drops another one can take over, its middle in the window and when that was.
    private(set) var latest: (wave: FocusWave, middle: CGPoint, at: Double)?
    /// The cover's flight between a card and the game's page while it draws the border: its card goes on with the same drops. Only as long as
    /// it is drawn: one that ends without a word must not hold the other borders.
    func flight(at now: Double) -> FocusWave? { now - flownAt < Self.flightHold ? flying : nil }
    private weak var flying: FocusWave?
    private var flownAt = 0.0
    /// A card may be drawn a frame or two after the flight that hands over to it.
    private static let flightHold = 0.05

    /// [wave] is the flight's and drawn at [now]; true when it takes off.
    func fly(_ wave: FocusWave, at now: Double) -> Bool {
        let off = flight(at: now) !== wave
        flying = wave
        flownAt = now
        return off
    }

    func land(_ wave: FocusWave) { if flying === wave { flying = nil } }

    func drew(_ wave: FocusWave, middle: CGPoint, at now: Double) { latest = (wave, middle, now) }

    /// The border that just was where one appears now ([middle]), if any: the same element's, drawn by another view (an element that comes in
    /// with its screen carries its own until its host's ring takes over).
    func predecessor(at middle: CGPoint, now: Double) -> FocusWave? {
        guard let latest, now - latest.at < 0.2, abs(latest.middle.x - middle.x) < 2, abs(latest.middle.y - middle.y) < 2 else { return nil }
        return latest.wave
    }

    // MARK: Metal

    let device = MTLCreateSystemDefaultDevice()
    private(set) lazy var queue = device?.makeCommandQueue()
    static let format = MTLPixelFormat.bgra8Unorm

    private(set) lazy var pipeline: MTLRenderPipelineState? = {
        guard let device, let library = try? device.makeDefaultLibrary(bundle: .module) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "delosMercuryVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "delosMercuryFragment")
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = Self.format
        // The glow's inner end lies over the metal of a sharp corner's other side at times
        target.isBlendingEnabled = true
        target.sourceRGBBlendFactor = .one
        target.sourceAlphaBlendFactor = .one
        target.destinationRGBBlendFactor = .oneMinusSourceAlpha
        target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }()

    /// Kept for the next border: a new layer needs new drawables, and the focus goes from cover to cover many times a second.
    private var layers: [CAMetalLayer] = []

    func takeLayer() -> CAMetalLayer {
        if let layer = layers.popLast() { return layer }
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = Self.format
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.contentsGravity = .topLeft
        return layer
    }

    func giveBack(_ layer: CAMetalLayer) {
        layer.removeFromSuperlayer()
        if layers.count < 2 { layers.append(layer) }
    }

    /// Two borders (one going, one coming) with two drawings on their way each, and one to write.
    private var buffers = [MTLBuffer?](repeating: nil, count: 5)
    private var next = 0
    private var indices: (buffer: MTLBuffer, count: Int)?

    /// The mesh as it is now, for the GPU.
    func upload() -> (vertices: MTLBuffer, indices: MTLBuffer)? {
        let bytes = shape.vertexCount * MemoryLayout<MercuryShape.Vertex>.stride
        next = (next + 1) % buffers.count
        if buffers[next].map({ $0.length < bytes }) ?? true { buffers[next] = device?.makeBuffer(length: max(bytes, 64 << 10), options: .storageModeShared) }
        guard let vertices = buffers[next] else { return nil }
        shape.vertices.withUnsafeBytes { vertices.contents().copyMemory(from: $0.baseAddress!, byteCount: bytes) }
        if indices.map({ $0.count < shape.indices.count }) ?? true {
            indices = device?.makeBuffer(bytes: shape.indices, length: shape.indices.count * MemoryLayout<UInt16>.stride, options: .storageModeShared)
                .map { ($0, shape.indices.count) }
        }
        return indices.map { (vertices, $0.buffer) }
    }
}

/// One moving border in its own `CAMetalLayer` on its own display link, outside SwiftUI, as the animated background is
/// (``AmbientMetalBackground``): its drops redraw it alone, never the element nor SwiftUI's graph. It lies ``room`` beyond the centre line of
/// the band on every side. The link runs only while the border is on the screen and its level is not covered.
struct MercurySurface {
    /// The centre line's corner, points.
    let corner: Double
    /// Stage px.
    let band: Double
    /// The share of a whole drop.
    let drops: Double
    let color: RGBA
    /// Points per stage px.
    let unit: Double
    /// Another element has the border: its drops rush.
    let key: AnyHashable?
    /// How large SwiftUI draws the view (the element's focus scale): the picture is made that much finer.
    let magnify: Double
    let still: Bool
    let rushes: Bool
    /// The cover's flight: it takes the last border's drops along and hands them back.
    let flies: Bool

    /// The border's reach over its centre line, points: the glow round the highest drop.
    var room: Double { ((0.2 * band + (0.7 * Double(Mercury.drop) + 18.7) * drops + 2) * unit).rounded(.up) }
}

#if os(macOS)
extension MercurySurface: NSViewRepresentable {
    func makeNSView(context: Context) -> MercuryView { MercuryView() }
    func updateNSView(_ view: MercuryView, context: Context) { view.renderer.inputs = self }
    static func dismantleNSView(_ view: MercuryView, coordinator: ()) { view.renderer.stop() }
}

final class MercuryView: NSView {
    let renderer = MercuryRenderer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        renderer.view = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    fileprivate var backing: CALayer? { layer }
    fileprivate var density: Double { Double(window?.backingScaleFactor ?? 1) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { renderer.start(link: displayLink(target: renderer, selector: #selector(MercuryRenderer.tick(_:)))) } else { renderer.stop() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderer.laidOut()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        renderer.laidOut()
    }
}
#else
extension MercurySurface: UIViewRepresentable {
    func makeUIView(context: Context) -> MercuryView { MercuryView() }
    func updateUIView(_ view: MercuryView, context: Context) { view.renderer.inputs = self }
    static func dismantleUIView(_ view: MercuryView, coordinator: ()) { view.renderer.stop() }
}

final class MercuryView: UIView {
    let renderer = MercuryRenderer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        renderer.view = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    fileprivate var backing: CALayer? { layer }
    fileprivate var density: Double { Double(window?.interfaceDisplayScale ?? 1) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { renderer.start(link: CADisplayLink(target: renderer, selector: #selector(MercuryRenderer.tick(_:)))) } else { renderer.stop() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderer.laidOut()
    }
}
#endif

/// Draws a ``MercurySurface``: at the effects' rate while its drops run, and with the interface's own frame when its size changes.
@MainActor
final class MercuryRenderer: NSObject {
    weak var view: MercuryView?
    let wave = FocusWave()
    private let hub = FocusWaveHub.shared
    private var layer: CAMetalLayer?
    private var link: CADisplayLink?
    private var queued = AmbientQueue()
    private var laidOutAt = 0.0
    private var size = CGSize.zero
    /// The colour the border shows, on its way to its row's (a red row of a menu).
    private var colors: MercuryColors?
    private var shown: RGBA?
    private var turn: (from: RGBA, to: RGBA, at: Double)?

    /// The border is on the screen as it is now.
    private(set) var drawn = false
    /// The link sleeps only once a border that stands still is drawn: the GPU may be busy or the app in the background just then. It wakes
    /// with the inputs, never by itself.
    var rests: Bool { inputs.map { $0.still && drawn } ?? false }
    /// Its link stands still.
    var sleeps: Bool { link?.isPaused ?? true }

    var inputs: MercurySurface? {
        didSet {
            guard let inputs else { return }
            if !inputs.still { drawn = false }
            defer { link?.isPaused = rests }
            guard let oldValue else { return }
            if oldValue.key != inputs.key {
                wave.moved()
                if oldValue.color != inputs.color { turn = (shown ?? oldValue.color, inputs.color, CACurrentMediaTime()) }
            }
            let same = oldValue.color == inputs.color && oldValue.corner == inputs.corner && oldValue.band == inputs.band && oldValue.drops == inputs.drops
            // Nothing else draws a border that stands still
            if !same { drawn = false }
        }
    }

    func start(link: CADisplayLink) {
        stop()
        self.link = link
        link.preferredFrameRateRange = .effect()
        drawn = false
        link.isPaused = false
        link.add(to: .main, forMode: .common)
        layer = hub.takeLayer()
        size = .zero
        view?.backing?.addSublayer(layer!)
        laidOut()
    }

    func stop() {
        link?.invalidate()
        link = nil
        if let layer { hub.giveBack(layer) }
        layer = nil
        hub.land(wave)
    }

    func laidOut() {
        guard let view, view.bounds.size != size else { return }
        size = view.bounds.size
        drawn = false
        link?.isPaused = false
        let now = CACurrentMediaTime()
        laidOutAt = now
        draw(now, together: true)
    }

    @objc func tick(_ link: CADisplayLink) { frame(CACurrentMediaTime()) }

    func frame(_ now: Double) {
        // While its size changes the border is drawn with each of the interface's frames already
        if now - laidOutAt > 0.03 { draw(now, together: false) }
    }

    /// [together]: on the screen with the interface's own frame, as the view's new size is.
    private func draw(_ now: Double, together: Bool) {
        guard let view, let layer, let inputs, !AppBackground.now, queued.mayDraw(at: now) else { return }
        let room = inputs.room, unit = inputs.unit
        let width = (size.width - 2 * room) / unit, height = (size.height - 2 * room) / unit
        guard width > 0, height > 0, let queue = hub.queue, let pipeline = hub.pipeline else { return }
        // Pixels per point; the layer in steps, so that a border that changes its size keeps its drawables
        let density = view.density * inputs.magnify
        let whole = CGSize(width: (size.width / 32).rounded(.up) * 32, height: (size.height / 32).rounded(.up) * 32)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.frame.size != whole || layer.contentsScale != density {
            layer.contentsScale = density
            layer.frame = CGRect(origin: .zero, size: whole)
            layer.drawableSize = CGSize(width: (whole.width * density).rounded(), height: (whole.height * density).rounded())
        }
        CATransaction.commit()

        hub.shape.outline(width: Float(width), height: Float(height), corner: Float(inputs.corner / unit))
        let middle = view.convert(CGPoint(x: size.width / 2, y: size.height / 2), to: nil)
        begin(at: middle, now: now, view: view, room: room, unit: unit)
        wave.step(to: now, length: hub.shape.length, still: inputs.still)
        hub.drew(wave, middle: middle, at: now)
        hub.shape.build(wave.motion, band: Float(inputs.band), drops: Float(inputs.drops), unit: Float(unit * density),
                        origin: SIMD2(repeating: Float(room * density)), colors: palette(inputs.color, now))

        guard let (vertices, indices) = hub.upload(), let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        var pixels = SIMD2(Float(drawable.texture.width), Float(drawable.texture.height))
        encoder.setVertexBytes(&pixels, length: MemoryLayout.size(ofValue: pixels), index: 1)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: hub.shape.indexCount, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0)
        encoder.endEncoding()
        queued.drew(at: now)
        buffer.addCompletedHandler { [weak self] _ in Task { @MainActor in self?.queued.finished() } }
        if layer.presentsWithTransaction != together { layer.presentsWithTransaction = together }
        if !together { buffer.present(drawable) }
        buffer.commit()
        if together {
            buffer.waitUntilScheduled()
            drawable.present()
        }
        drawn = true
        link?.isPaused = rests
    }

    /// Where the drops of a border that appears come from: the last border's on a flight, the one that was here just now, else the side the
    /// focus came from.
    private func begin(at middle: CGPoint, now: Double, view: MercuryView, room: Double, unit: Double) {
        if inputs?.flies == true {
            guard hub.fly(wave, at: now) else { return }
            if let latest = hub.latest { wave.takeOver(latest.wave) } else { wave.arrive(FocusWave.first) }
            wave.moved()
        } else if let flight = hub.flight(at: now) {
            wave.takeOver(flight)
        } else if wave.pending {
            if let before = hub.predecessor(at: middle, now: now) {
                wave.takeOver(before)
                if inputs?.rushes == true { wave.moved() }
                return
            }
            guard let from = hub.latest.map({ view.convert($0.middle, from: nil) }) else { return wave.arrive(FocusWave.first) }
            wave.arrive(hub.shape.nearest(Float((from.x - room) / unit), Float((from.y - room) / unit)))
        }
    }

    private func palette(_ color: RGBA, _ now: Double) -> MercuryColors {
        var color = color
        if let turn, turn.to == color {
            let share = (now - turn.at) * 1000 / Motion.rowFocus
            if share < 1 { color = turn.from.mixed(turn.to, max(share, 0)) } else { self.turn = nil }
        }
        if let colors, shown == color { return colors }
        let next = MercuryColors(SIMD3(color.red, color.green, color.blue))
        colors = next
        shown = color
        return next
    }
}

/// The focus border of an element or of a host whose border glides, in the frame of its outer edge: the liquid one (``Mercury``) where borders
/// move (``EnvironmentValues/focusWaves``), else the still band. Every focus border of the shell is drawn by this one.
struct FocusBorder: View {
    /// A border that casts a glow is drawn in two: what casts it, ``under``, lies still with the element, and the ``metal`` runs over it.
    /// The shadow of the drops themselves would be drawn anew with every frame.
    enum Part { case whole, under, metal }

    /// The outer edge's corner in points; nil: a pill or a circle.
    var corner: Double?
    /// Stage px.
    let band: Double
    /// The share of a whole drop's height; nil: the largest that keeps ``Mercury/air`` of the focus air.
    var drops: Double?
    /// Nil: the accent.
    var color: RGBA?
    /// A border that is not shown takes nothing; it comes and goes with the animation around it.
    var shown = true
    /// The element a gliding border is on: the drops rush with another one.
    var key: AnyHashable?
    /// The focus scale of the element whose layer the border is drawn in: its drops keep their size as the element grows.
    var scale = 1.0
    /// The border's glide goes on in another view (Play and App settings): its drops rush there.
    var rushes = false
    var flies = false
    var part = Part.whole
    @Environment(\.focusWaves) private var waves
    @Environment(\.inDissolveLayer) private var inLayer
    @Environment(\.liftsBorders) private var lifts
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if let waves {
            ZStack {
                if part == .under {
                    // As wide as the metal's film, which covers it
                    let hidden = stage.px(band * (0.5 - Double(Mercury.film)))
                    band(color ?? colors.accent, less: hidden).padding(hidden).opacity(shown ? 1 : 0)
                } else if shown {
                    if inLayer || lifts {
                        // A layer effect draws no platform view, and would be drawn anew with every frame of the drops: the item's dissolve
                        // draws the border over its layer (``LiftsBorders``)
                        Color.clear.anchorPreference(key: LiftedBorders.self, value: .bounds) { [LiftedBorder(border: self, bounds: $0)] }
                    } else {
                        Running(border: self, waves: waves, color: color ?? colors.accent).transition(.opacity)
                    }
                }
            }
        } else if part != .metal {
            band(color ?? colors.accent).opacity(shown ? 1 : 0)
        }
    }

    @ViewBuilder private func band(_ color: RGBA, less: CGFloat = 0) -> some View {
        if let corner { RoundedRectangle(cornerRadius: max(corner - less, 0)).strokeBorder(color.color, lineWidth: stage.px(band) - less) }
        else { Capsule().strokeBorder(color.color, lineWidth: stage.px(band) - less) }
    }

    /// Only this follows whether the level is covered.
    private struct Running: View {
        let border: FocusBorder
        let waves: FocusWaves
        let color: RGBA
        @Environment(\.stage) private var stage

        var body: some View {
            let half = Double(stage.px(border.band)) / 2
            let surface = MercurySurface(
                corner: border.corner.map { max($0 - half, 0) } ?? .greatestFiniteMagnitude, band: border.band,
                drops: (border.drops ?? Mercury.fitting(border.band)) / border.scale, color: color, unit: stage.scale, key: border.key,
                magnify: border.scale, still: waves.covered(), rushes: border.rushes, flies: border.flies)
            surface
                .padding(half - surface.room)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A ``FocusBorder`` with a soft glow round it in the palette's glow colour, [glow] stage px of blur.
struct GlowingBorder: View {
    /// The outer edge's corner in points; nil: a pill.
    var corner: Double?
    let band: Double
    var drops: Double?
    var color: RGBA?
    let glow: Double
    var glowColor: RGBA?
    var key: AnyHashable?
    var scale = 1.0
    var rushes = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        border(.under)
            .softShadow(color: (glowColor ?? colors.glow).color, radius: stage.px(glow))
            .overlay { border(.metal) }
    }

    private func border(_ part: FocusBorder.Part) -> FocusBorder {
        FocusBorder(corner: corner, band: band, drops: drops, color: color, key: key, scale: scale, rushes: rushes, part: part)
    }
}

/// A border whose element is drawn into a layer of the edge dissolve, and where it lies.
struct LiftedBorder {
    var border: FocusBorder
    var bounds: Anchor<CGRect>
}

struct LiftedBorders: PreferenceKey {
    static var defaultValue: [LiftedBorder] { [] }
    static func reduce(value: inout [LiftedBorder], nextValue: () -> [LiftedBorder]) { value += nextValue() }
}

/// Over an item's dissolve layer: draws the moving borders in it, outside the layer, where they are shown (``FocusBorder``). They fade at the
/// scroll view's edge and do not blur there.
struct LiftsBorders: ViewModifier {
    @Environment(\.focusWaves) private var waves

    @ViewBuilder func body(content: Content) -> some View {
        if waves == nil { content } else {
            content
                .overlayPreferenceValue(LiftedBorders.self) { borders in
                    GeometryReader { proxy in
                        ForEach(borders.indices, id: \.self) { i in
                            let frame = proxy[borders[i].bounds]
                            lifted(borders[i].border).frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                        }
                    }
                    .animation(.focusRing(focused: !borders.isEmpty), value: borders.isEmpty)
                    .allowsHitTesting(false)
                }
                .transformPreference(LiftedBorders.self) { $0 = [] }
        }
    }

    /// Made anew: a view kept from its own body keeps the surroundings it had there. Its bounds have grown with the element already.
    private func lifted(_ border: FocusBorder) -> FocusBorder {
        FocusBorder(corner: border.corner.map { $0 * border.scale }, band: border.band, drops: border.drops, color: border.color, key: border.key,
                    rushes: border.rushes, flies: border.flies, part: border.part)
    }
}
