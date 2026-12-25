#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// A small looping move of a still view (the Game info hint's bob) played by Core Animation (DELOS-apple#102): the content is
/// drawn once by a hosting view of its own and only that view's layer moves, in the render server. As a SwiftUI timeline every
/// tick was a transaction of the whole screen. [motion] gives the offset (points, down positive) and the opacity at each phase of
/// [period] seconds; it is sampled densely and played in phase with the shared clock, so it moves exactly as the timeline did.
/// The content gets no environment from the screen: pass what it reads.
struct LayerBob<Content: View> {
    let period: Double
    let motion: (_ phase: Double) -> (offset: Double, opacity: Double)
    let content: Content
}

@MainActor
final class LayerBobDriver {
    private var key: Double = -1

    func animate(_ layer: CALayer, period: Double, motion: (Double) -> (offset: Double, opacity: Double), flipped: Bool) {
        let poses = (0...120).map { motion(Double($0) / 120) }
        let key = period + poses.reduce(0) { $0 + $1.offset * 7 + $1.opacity * 3 }
        guard key != self.key || layer.animation(forKey: "bob") == nil else { return }
        self.key = key
        let times = (0...120).map { NSNumber(value: Double($0) / 120) }
        let move = CAKeyframeAnimation(keyPath: "transform.translation.y")
        move.values = poses.map { NSNumber(value: flipped ? $0.offset : -$0.offset) }
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = poses.map { NSNumber(value: $0.opacity) }
        for animation in [move, fade] {
            animation.keyTimes = times
            animation.calculationMode = .linear
            animation.preferredFrameRateRange = .effect()
        }
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = period
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        group.preferredFrameRateRange = .effect()
        let phase = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - phase
        layer.removeAnimation(forKey: "bob")
        layer.add(group, forKey: "bob")
    }
}

#if os(macOS)
extension LayerBob: NSViewRepresentable {
    func makeNSView(context: Context) -> LayerBobView<Content> { LayerBobView(content) }
    func updateNSView(_ view: LayerBobView<Content>, context: Context) {
        view.hosting.rootView = content
        view.animate(period: period, motion: motion)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LayerBobView<Content>, context: Context) -> CGSize? {
        nsView.hosting.fittingSize
    }
}

final class LayerBobView<Content: View>: NSView {
    let hosting: NSHostingView<Content>
    private let driver = LayerBobDriver()
    private var period = 1.0
    private var motion: ((Double) -> (offset: Double, opacity: Double))?

    init(_ content: Content) {
        hosting = NSHostingView(rootView: content)
        super.init(frame: .zero)
        wantsLayer = true
        hosting.wantsLayer = true
        addSubview(hosting)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        hosting.frame = bounds
        replay()
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); replay() }

    func animate(period: Double, motion: @escaping (Double) -> (offset: Double, opacity: Double)) {
        self.period = period
        self.motion = motion
        replay()
    }

    private func replay() {
        guard let motion, let layer = hosting.layer, window != nil else { return }
        driver.animate(layer, period: period, motion: motion, flipped: isFlipped)
    }
}
#else
extension LayerBob: UIViewRepresentable {
    func makeUIView(context: Context) -> LayerBobView<Content> { LayerBobView(content) }
    func updateUIView(_ view: LayerBobView<Content>, context: Context) {
        view.hosting.rootView = content
        view.animate(period: period, motion: motion)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LayerBobView<Content>, context: Context) -> CGSize? {
        uiView.hosting.view.intrinsicContentSize
    }
}

final class LayerBobView<Content: View>: UIView {
    let hosting: UIHostingController<Content>
    private let driver = LayerBobDriver()
    private var period = 1.0
    private var motion: ((Double) -> (offset: Double, opacity: Double))?

    init(_ content: Content) {
        hosting = UIHostingController(rootView: content)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        hosting.view.backgroundColor = .clear
        addSubview(hosting.view)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        hosting.view.frame = bounds
        replay()
    }

    override func didMoveToWindow() { super.didMoveToWindow(); replay() }

    func animate(period: Double, motion: @escaping (Double) -> (offset: Double, opacity: Double)) {
        self.period = period
        self.motion = motion
        replay()
    }

    private func replay() {
        guard let motion, window != nil else { return }
        driver.animate(hosting.view.layer, period: period, motion: motion, flipped: true)
    }
}
#endif
