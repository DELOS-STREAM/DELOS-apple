#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// The still game background with its slow tilt (`HeroTilt`) played by Core Animation in the render server (DELOS-apple#102):
/// as a SwiftUI timeline every tick of the tilt was a transaction that re-evaluated every glass container on the screen, about
/// 50 a second while the library rested. The transform at each phase is ``HeroTiltLayer/transform(turn:size:)``, the very
/// matrix of `HeroTiltEffect`, sampled densely over the orbit's period and in phase with the shared clock, so it moves exactly as
/// the timeline drew it. The animated background (``HeroLive``) is drawn the same way: its frames ([looped]) are swapped into
/// the layer by a display link of its own at the ambient clock's rate, the newer pass fading in over the older one as before.
struct HeroTiltLayer {
    /// The still render; nil for an animated background.
    var image: CGImage?
    /// The animated background's frames, played while not [paused].
    var looped: LoopedAnimation?
    var paused = false

    /// Samples over the period: 40 a second, linear between them.
    static let samples = Int(HeroMotion.period * 40)

    /// `HeroTiltEffect`'s matrix about the layer's centre (its anchor point) for [size].
    static func transform(turn: Double, size: CGSize) -> CATransform3D {
        let pitch = HeroMotion.pitch(turn, reduced: false) * .pi / 180
        let yaw = HeroMotion.yaw(turn, reduced: false) * .pi / 180
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / (max(size.width, size.height) * HeroMotion.cameraDistanceFactor)
        var t = CATransform3DMakeScale(HeroMotion.overscan, HeroMotion.overscan, 1)
        t = CATransform3DConcat(t, CATransform3DMakeRotation(yaw, 0, 1, 0))
        t = CATransform3DConcat(t, CATransform3DMakeRotation(pitch, 1, 0, 0))
        return CATransform3DConcat(t, perspective)
    }
}

@MainActor
final class HeroTiltDriver: NSObject {
    let layer = CALayer()
    /// The animated background's newer pass, fading in over the older one (in [layer]'s contents).
    private let top = CALayer()
    private var size = CGSize.zero
    private var image: CGImage?
    private var looped: LoopedAnimation?
    private var link: CADisplayLink?
    var paused = false {
        didSet { link?.isPaused = idle }
    }
    /// No frames to swap: a still, or a paused animation.
    private var idle: Bool { paused || looped == nil }

    override init() {
        super.init()
        for layer in [layer, top] {
            layer.contentsGravity = .resize
            layer.magnificationFilter = .linear
            layer.minificationFilter = .linear
        }
        top.opacity = 0
        layer.addSublayer(top)
    }

    func play(_ looped: LoopedAnimation?) {
        guard looped !== self.looped else { return }
        self.looped = looped
        link?.isPaused = idle
        tick()
    }

    func start(link: CADisplayLink?) {
        stop()
        guard let link else { return }
        let rate = Float(1 / AmbientSchedule.period(fps: AmbientSchedule.rate, refresh: AmbientSchedule.displayRefresh))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.isPaused = idle
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc func tick(_ link: CADisplayLink) { tick() }

    private func tick() {
        guard let looped else { return }
        let frame = looped.frame(at: .now)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if (layer.contents as AnyObject?) !== frame.bottom { layer.contents = frame.bottom }
        if let next = frame.top {
            if (top.contents as AnyObject?) !== next { top.contents = next }
            top.opacity = Float(frame.mix)
        } else if top.opacity != 0 {
            top.opacity = 0
            top.contents = nil
        }
        CATransaction.commit()
    }

    func update(image: CGImage?, size: CGSize, flipped: Bool) {
        if let image, image !== self.image {
            self.image = image
            layer.contents = image
        }
        guard size.width > 0, size.height > 0, size != self.size || layer.animation(forKey: "tilt") == nil else { return }
        self.size = size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.position = CGPoint(x: size.width / 2, y: size.height / 2)
        top.frame = layer.bounds
        // A y-up layer (AppKit) turns the pitch the other way round: its matrix is mirrored about the x axis
        let mirror = flipped ? CATransform3DIdentity : CATransform3DMakeScale(1, -1, 1)
        func pose(_ turn: Double) -> CATransform3D {
            CATransform3DConcat(CATransform3DConcat(mirror, HeroTiltLayer.transform(turn: turn, size: size)), mirror)
        }
        let samples = HeroTiltLayer.samples
        let tilt = CAKeyframeAnimation(keyPath: "transform")
        tilt.values = (0...samples).map { NSValue(caTransform3D: pose(Double($0) / Double(samples))) }
        tilt.calculationMode = .linear
        tilt.duration = HeroMotion.period
        tilt.repeatCount = .infinity
        tilt.isRemovedOnCompletion = false
        let turn = HeroMotion.turn(at: Date.now.timeIntervalSinceReferenceDate)
        tilt.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - turn * HeroMotion.period
        layer.transform = pose(turn)
        layer.removeAnimation(forKey: "tilt")
        layer.add(tilt, forKey: "tilt")
        CATransaction.commit()
    }
}

#if os(macOS)
extension HeroTiltLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> HeroTiltView { HeroTiltView() }
    func updateNSView(_ view: HeroTiltView, context: Context) {
        view.image = image
        view.driver.paused = paused
        view.driver.play(looped)
        view.refresh()
    }
    static func dismantleNSView(_ view: HeroTiltView, coordinator: ()) { view.driver.stop() }
}

final class HeroTiltView: NSView {
    let driver = HeroTiltDriver()
    var image: CGImage?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); refresh() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        driver.start(link: window == nil ? nil : displayLink(target: driver, selector: #selector(HeroTiltDriver.tick(_:))))
        refresh()
    }

    func refresh() {
        driver.update(image: image, size: bounds.size, flipped: layer?.contentsAreFlipped() ?? false)
    }
}
#else
extension HeroTiltLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> HeroTiltView { HeroTiltView() }
    func updateUIView(_ view: HeroTiltView, context: Context) {
        view.image = image
        view.driver.paused = paused
        view.driver.play(looped)
        view.refresh()
    }
    static func dismantleUIView(_ view: HeroTiltView, coordinator: ()) { view.driver.stop() }
}

final class HeroTiltView: UIView {
    let driver = HeroTiltDriver()
    var image: CGImage?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); refresh() }
    // Core Animation drops a layer's animations when its window goes away
    override func didMoveToWindow() {
        super.didMoveToWindow()
        driver.start(link: window == nil ? nil : CADisplayLink(target: driver, selector: #selector(HeroTiltDriver.tick(_:))))
        refresh()
    }

    func refresh() {
        driver.update(image: image, size: bounds.size, flipped: true)
    }
}
#endif
