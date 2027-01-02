#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// A playing animated cover drawn by a layer whose contents its own display link swaps (DELOS-apple#102), not by a SwiftUI
/// timeline: every tick of the timeline was a transaction that re-evaluated and re-rendered the screen (the main thread idle 0–1 %
/// in a library with animated covers on a Mac mini). The frames are the same (``AnimationPlayer/frame(at:)`` at the ambient clock's
/// rate), cropped to fill like `aspectRatio(.fill)` and clipped. A layer effect cannot draw a platform view, so a cover's copy
/// (its dissolve mirror, its hint-lifted copy) keeps the timeline (``AnimatedArtLayer``).
struct AnimatedFramesLayer {
    let player: AnimationPlayer
    /// The source's key, for ``AnimatedFrames/shown(_:_:)``.
    let key: String?
    /// Held on the frame it shows (the app in the background), as the paused timeline was.
    let paused: Bool
    /// The item of a row it plays in.
    @Environment(\.scrollSpot) private var spot

    @MainActor private func update(_ driver: AnimatedFramesDriver) {
        driver.key = key
        driver.paused = paused
        if driver.spot !== spot {
            driver.spot = spot
            spot?.player = driver
        }
        driver.player = player
    }
}

@MainActor
final class AnimatedFramesDriver: NSObject {
    let layer = CALayer()
    var player: AnimationPlayer? {
        didSet { if player !== oldValue { show() } }
    }
    var key: String?
    var paused = false {
        didSet { link?.isPaused = paused || held }
    }
    /// The row it plays in moves: it stands on its frame.
    var held = false {
        didSet { if held != oldValue { link?.isPaused = paused || held } }
    }
    /// While a picture stands for the item, the frames go there (``ScrollSpot/sink``) and not onto this layer, which nobody sees.
    weak var spot: ScrollSpot?
    private var link: CADisplayLink?
    private var last: CGImage?

    override init() {
        super.init()
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
    }

    func start(link: CADisplayLink) {
        stop()
        link.preferredFrameRateRange = .effect()
        link.isPaused = paused || held
        link.add(to: .main, forMode: .common)
        self.link = link
        show()
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func resize(_ bounds: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = bounds
        CATransaction.commit()
    }

    @objc func tick(_ link: CADisplayLink) { show() }

    /// Somebody else shows the frames now: the one that is due goes there at once.
    func again() {
        last = nil
        show()
    }

    /// Its view is gone.
    func end() {
        stop()
        guard spot?.player === self else { return }
        spot?.player = nil
        spot?.sink?(nil)
    }

    private func show() {
        guard let player else { return }
        let frame = player.frame(at: .now)
        if let key { AnimatedFrames.shown(key, frame) }
        guard frame !== last else { return }
        last = frame
        if let sink = spot?.sink { return sink(frame) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = frame
        CATransaction.commit()
    }
}

#if os(macOS)
extension AnimatedFramesLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> AnimatedFramesView { AnimatedFramesView() }
    func updateNSView(_ view: AnimatedFramesView, context: Context) { update(view.driver) }
    static func dismantleNSView(_ view: AnimatedFramesView, coordinator: ()) { view.driver.end() }
}

final class AnimatedFramesView: NSView {
    let driver = AnimatedFramesDriver()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); driver.resize(bounds) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { driver.start(link: displayLink(target: driver, selector: #selector(AnimatedFramesDriver.tick(_:)))) } else { driver.stop() }
    }
}
#else
extension AnimatedFramesLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> AnimatedFramesView { AnimatedFramesView() }
    func updateUIView(_ view: AnimatedFramesView, context: Context) { update(view.driver) }
    static func dismantleUIView(_ view: AnimatedFramesView, coordinator: ()) { view.driver.end() }
}

final class AnimatedFramesView: UIView {
    let driver = AnimatedFramesDriver()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); driver.resize(bounds) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { driver.start(link: CADisplayLink(target: driver, selector: #selector(AnimatedFramesDriver.tick(_:)))) } else { driver.stop() }
    }
}
#endif
