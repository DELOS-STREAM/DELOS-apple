#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// The turning arc of ``RingSpinner``, played by Core Animation in the render server (DELOS-apple#88): the library's progress pill turned
/// while the player moved through the games, and every step of its timeline was an update of the whole window.
struct SpinnerLayer {
    let color: RGBA
    let lineWidth: Double
}

@MainActor
final class SpinnerLayerDriver {
    let layer = CAShapeLayer()

    func update(_ spinner: SpinnerLayer, size: CGSize, scale: Double) {
        guard size.width > 0, size.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsScale = scale
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.position = CGPoint(x: size.width / 2, y: size.height / 2)
        layer.fillColor = nil
        layer.strokeColor = CGColor(srgbRed: spinner.color.red, green: spinner.color.green, blue: spinner.color.blue, alpha: spinner.color.alpha)
        layer.lineWidth = spinner.lineWidth
        layer.lineCap = .round
        layer.path = Circle().inset(by: spinner.lineWidth / 2).trim(from: 0, to: RingSpinner.arc).path(in: layer.bounds).cgPath
        CATransaction.commit()
        guard layer.animation(forKey: "turn") == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = 2 * Double.pi
        turn.duration = RingSpinner.period
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.preferredFrameRateRange = .effect()
        // In phase with the timeline's spinners
        let phase = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: RingSpinner.period)
        turn.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - phase
        layer.add(turn, forKey: "turn")
    }
}

#if os(macOS)
extension SpinnerLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> SpinnerLayerView { SpinnerLayerView() }
    func updateNSView(_ view: SpinnerLayerView, context: Context) {
        view.spinner = self
        view.refresh()
    }
}

final class SpinnerLayerView: NSView {
    private let driver = SpinnerLayerDriver()
    var spinner: SpinnerLayer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }

    func refresh() {
        guard let spinner, window != nil else { return }
        driver.update(spinner, size: bounds.size, scale: Double(window?.backingScaleFactor ?? 1))
    }
}
#else
extension SpinnerLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> SpinnerLayerView { SpinnerLayerView() }
    func updateUIView(_ view: SpinnerLayerView, context: Context) {
        view.spinner = self
        view.refresh()
    }
}

final class SpinnerLayerView: UIView {
    private let driver = SpinnerLayerDriver()
    var spinner: SpinnerLayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); refresh() }
    // Core Animation drops a layer's animations when its window goes away
    override func didMoveToWindow() { super.didMoveToWindow(); refresh() }

    func refresh() {
        guard let spinner, window != nil else { return }
        driver.update(spinner, size: bounds.size, scale: window?.interfaceDisplayScale ?? 1)
    }
}
#endif
