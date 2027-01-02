import CoreGraphics
import SwiftUI
import simd
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Everything the backdrop shows, drawn by ``AmbientRenderer`` in one pass into one opaque layer: the theme color, the game background
/// (``HeroScene``) at its opacity, its fade into the theme color, the animated background and the vignette. As layers of their own, blended,
/// grouped and turned by Core Animation, they were drawn offscreen over the whole screen at every frame, and again for every glass over them.
struct BackdropPicture {
    var bg: RGBA
    var scrim: RGBA
    var ambient: AmbientMetalBackground?
    /// The game whose background shows (``HeroArt/key(_:)``), nil for none.
    var hero: String?
    /// The game background's opacity, 0 to 1.
    var heroOpacity = 0.0
    /// The hero area in points.
    var heroSize = CGSize.zero
    /// The game background tilts.
    var tilts = false
    /// The fade is iPhone Duo's (``HeroFade``).
    var duo = false
    /// How the layer is zoomed round its middle and how far it is moved down (points) for the game overview: the vignette stays in place.
    var zoom = 1.0, drift = 0.0

    /// Whether [other] is this picture, apart from what moves by itself.
    func looksLike(_ other: BackdropPicture) -> Bool {
        let same = switch (ambient, other.ambient) {
        case (nil, nil): true
        case let (a?, b?): a.looksLike(b) && a.paused == b.paused
        default: false
        }
        return same && bg == other.bg && scrim == other.scrim && hero == other.hero && heroOpacity == other.heroOpacity && heroSize == other.heroSize
            && tilts == other.tilts && duo == other.duo && zoom == other.zoom && drift == other.drift
    }
}

/// What the backdrop's fragment and vertex functions take (Backdrop.metal), for a target of [pixels].
@MainActor enum BackdropUniforms {
    static func hero(_ games: [HeroScene.Game], opacity: Double, pixels: CGSize, at date: Date) -> [SIMD4<Float>] {
        var values = [SIMD4(Float(pixels.width), Float(pixels.height), Float(opacity), Float(games.count))]
        for game in games {
            let live = game.loop?.drawn
            values.append(SIMD4(Float(game.presence.value(at: date)), game.still == nil ? 0 : Float(game.stillShare.value(at: date)),
                                live == nil ? 0 : Float(game.loop?.shown.value(at: date) ?? 0), live?.top == nil ? 0 : Float(live?.mix ?? 0)))
            values.append(SIMD4(game.still?.covers == true ? 1 : 0, 0, 0, 0))
        }
        return values
    }

    /// The hero area's matrix at [date], for columns; Core Animation's are for rows.
    static func pose(_ picture: BackdropPicture, at date: Date) -> float4x4 {
        guard picture.tilts else { return matrix_identity_float4x4 }
        let m = HeroTilt.transform(turn: HeroMotion.turn(at: date.timeIntervalSinceReferenceDate), size: picture.heroSize)
        return float4x4(columns: (SIMD4(Float(m.m11), Float(m.m12), Float(m.m13), Float(m.m14)), SIMD4(Float(m.m21), Float(m.m22), Float(m.m23), Float(m.m24)),
                                  SIMD4(Float(m.m31), Float(m.m32), Float(m.m33), Float(m.m34)), SIMD4(Float(m.m41), Float(m.m42), Float(m.m43), Float(m.m44))))
    }

    static func fade(_ picture: BackdropPicture, shown: Double, pixels: CGSize) -> [SIMD4<Float>] {
        var stops = HeroFade.stops(duo: picture.duo)
        while stops.count < 4 { stops.append((at: 1, share: stops[stops.count - 1].share)) }
        return [SIMD4(Float(pixels.width), Float(pixels.height), Float(shown), Float(HeroFade.strength)), picture.bg.opaque, SIMD4(Float(HeroFade.lower), 0, 0, 0),
                SIMD4(Float(stops[0].at), Float(stops[0].share), Float(stops[1].at), Float(stops[1].share)),
                SIMD4(Float(stops[2].at), Float(stops[2].share), Float(stops[3].at), Float(stops[3].share))]
    }

    static func vignette(_ picture: BackdropPicture, height: Double, pixels: CGSize) -> [SIMD4<Float>] {
        [SIMD4(Float(pixels.width), Float(pixels.height), Float(picture.zoom), Float(picture.drift / height)), picture.scrim.vector(picture.scrim.alpha)]
    }
}

private extension RGBA {
    var opaque: SIMD4<Float> { vector(1) }
}

/// The layer ``AmbientRenderer`` draws [picture] into, outside SwiftUI.
struct BackdropLayer {
    let picture: BackdropPicture
    var scene: HeroScene?
}

#if os(macOS)
extension BackdropLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> AmbientMetalView { AmbientMetalView(scene: scene ?? HeroScene()) }
    func updateNSView(_ view: AmbientMetalView, context: Context) { view.renderer.inputs = picture }
    static func dismantleNSView(_ view: AmbientMetalView, coordinator: ()) { view.renderer.stop() }
}

final class AmbientMetalView: NSView {
    let renderer: AmbientRenderer

    init(scene: HeroScene) {
        renderer = AmbientRenderer(scene: scene)
        super.init(frame: .zero)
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
        renderer.rescale(window?.backingScaleFactor ?? 1)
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
extension BackdropLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> AmbientMetalView { AmbientMetalView(scene: scene ?? HeroScene()) }
    func updateUIView(_ view: AmbientMetalView, context: Context) { view.renderer.inputs = picture }
    static func dismantleUIView(_ view: AmbientMetalView, coordinator: ()) { view.renderer.stop() }
}

final class AmbientMetalView: UIView {
    let renderer: AmbientRenderer
    private var foreground: (any NSObjectProtocol)?

    init(scene: HeroScene) {
        renderer = AmbientRenderer(scene: scene)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(renderer.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        renderer.layer.contentsScale = window?.interfaceDisplayScale ?? 1
        if window != nil { renderer.start(link: CADisplayLink(target: renderer, selector: #selector(AmbientRenderer.tick(_:)))) } else { renderer.stop() }
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
        // Nothing may be drawn in the background: what changed there is drawn on the way back
        foreground = window == nil ? nil : NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak renderer] _ in
                MainActor.assumeIsolated { renderer?.redraw() }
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
