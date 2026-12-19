import SwiftUI

#if os(iOS)
import UIKit

/// The edge dissolve of a scrolling row drawn by the compositor (``EdgeDissolve/compositorStrips``): over each faded end of the
/// row, from where the fade starts to where it is clear, lies a strip of UIKit's backdrop blur (``EdgeBlurStripView``),
/// feathered at its sides, its blur the edge's σ scaled with the edge's strength (``FadeDissolve/strengthStart``), so it comes
/// and goes with the fade. Nothing in the row is drawn again for it: a glide only moves the scroll view, as without any
/// dissolve. The per-item shader (``View/edgeDissolveItem(room:)``) made every cover a SwiftUI layer drawn again on the main
/// thread at every frame of a glide (the iPad Pro's Home row: 60–80 hitches per 2 s D-pad hold, 18–22 with the strips, 19–27
/// without any blur; 2026-12-19). The strip also blurs a little of the page behind the row's ends, where the fade shows it.
struct EdgeBlurStrips: View {
    let fade: FadeDissolve
    /// How far the strips reach beyond the row's sides across its axis, points (a ring or glow drawn there).
    var across = 0.0
    @Environment(\.stage) private var stage

    var body: some View {
        GeometryReader { proxy in
            let horizontal = fade.axis == .horizontal
            let length = Double(horizontal ? proxy.size.width : proxy.size.height)
            let side = Double(horizontal ? proxy.size.height : proxy.size.width) + 2 * across
            let strips = EdgeDissolve.blurStrips(fade, length: length)
            ZStack(alignment: .topLeading) {
                strip(strips.start, outerAtStart: true, side: side, horizontal: horizontal)
                strip(strips.end, outerAtStart: false, side: side, horizontal: horizontal)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func strip(_ strip: BlurStrip, outerAtStart: Bool, side: Double, horizontal: Bool) -> some View {
        EdgeBlurStrip(sigma: strip.sigma, horizontal: horizontal, outerAtStart: outerAtStart, feather: stage.px(EdgeDissolve.stripFeather))
            .frame(width: horizontal ? strip.length : side, height: horizontal ? side : strip.length)
            .offset(x: horizontal ? strip.from : -across, y: horizontal ? -across : strip.from)
    }
}

/// One strip of ``EdgeBlurStrips``: a `UIVisualEffectView` whose blur is held part of the way in by a paused property animator
/// (a system material blurs far more than an edge's σ; a share of the animation is that share of its blur), masked along the
/// strip (``EdgeBlurStripView/rise``) and feathered over [feather] points at its sides.
struct EdgeBlurStrip: UIViewRepresentable {
    /// The blur at the strip's outer end, points (σ); 0 draws nothing.
    let sigma: Double
    let horizontal: Bool
    /// The strip's outer end, the row's end it lies at, is its start (leading or top).
    let outerAtStart: Bool
    let feather: Double

    func makeUIView(context: Context) -> EdgeBlurStripView { EdgeBlurStripView() }

    func updateUIView(_ view: EdgeBlurStripView, context: Context) {
        view.update(sigma: sigma, horizontal: horizontal, outerAtStart: outerAtStart, feather: feather)
    }

    static func dismantleUIView(_ view: EdgeBlurStripView, coordinator: ()) { view.release() }
}

final class EdgeBlurStripView: UIView {
    /// The material whose blur the strip holds part of the way in: the thinnest, which adds no tint layer, only a slight
    /// saturation and luminance curve that its share scales down with the blur.
    private static let style = UIBlurEffect.Style.systemUltraThinMaterialDark
    /// The blur radius of [style] (UIKit's, about a σ in points): the share of the animation held is the edge's σ over this.
    static let styleSigma = 22.5
    /// The strip's blur against the edge's σ, and where along the strip (0 its inner end, 1 its outer end) its mask is whole:
    /// rising from nothing to [rise], whole to [hold], back to nothing at the outer end. A material's blur is one radius
    /// faded in, not the shader's σ growing pixel by pixel; content faded in under a half-faded blur still shows sharp, so
    /// the blur is whole early. At the outer end the row's content has faded out and only the page behind is left: there the
    /// blur goes too, so the page shows no seam where the strip ends (tuned against the shader's crops, 2026-12-19).
    static let sigmaShare = 0.75, rise = 0.4, hold = 0.8

    private let effect = UIVisualEffectView(effect: nil)
    /// The mask along the axis; its own mask feathers the sides.
    private let shade = GradientView()
    private let sides = CAGradientLayer()
    private var animator: UIViewPropertyAnimator?
    private var sigma = 0.0
    private var horizontal = true
    private var feather = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(effect)
        effect.mask = shade
        shade.gradient.colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.cgColor, UIColor.black.cgColor,
                                 UIColor.black.withAlphaComponent(0).cgColor]
        shade.gradient.locations = [0, NSNumber(value: Self.rise), NSNumber(value: Self.hold), 1]
        sides.colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.cgColor, UIColor.black.cgColor,
                        UIColor.black.withAlphaComponent(0).cgColor]
        shade.layer.mask = sides
        // Back from the background the system may have let the paused animator go: it is held again
        NotificationCenter.default.addObserver(self, selector: #selector(enteredForeground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func enteredForeground() { hold() }

    override func layoutSubviews() {
        super.layoutSubviews()
        effect.frame = bounds
        shade.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sides.frame = bounds
        placeSides()
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { release() } else { hold() }
    }

    func update(sigma: Double, horizontal: Bool, outerAtStart: Bool, feather: Double) {
        let gradient = shade.gradient
        // From the inner end (no blur) to the outer end
        let inner = horizontal ? CGPoint(x: outerAtStart ? 1 : 0, y: 0.5) : CGPoint(x: 0.5, y: outerAtStart ? 1 : 0)
        let outer = horizontal ? CGPoint(x: outerAtStart ? 0 : 1, y: 0.5) : CGPoint(x: 0.5, y: outerAtStart ? 0 : 1)
        if gradient.startPoint != inner || gradient.endPoint != outer {
            gradient.startPoint = inner
            gradient.endPoint = outer
        }
        if horizontal != self.horizontal || feather != self.feather {
            self.horizontal = horizontal
            self.feather = feather
            placeSides()
        }
        guard sigma != self.sigma else { return }
        self.sigma = sigma
        if let animator { animator.fractionComplete = share } else { hold() }
    }

    /// The feather across the axis: from nothing at each side to whole [feather] points in.
    private func placeSides() {
        let side = Double(horizontal ? bounds.height : bounds.width)
        let edge = side > 0 ? min(feather / side, 0.5) : 0
        sides.startPoint = horizontal ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
        sides.endPoint = horizontal ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
        sides.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
    }

    /// The share of the material's blur that is this strip's blur.
    private var share: CGFloat { CGFloat(min(max(sigma * Self.sigmaShare / Self.styleSigma, 0), 1)) }

    /// Holds the blur at [sigma]'s share of the material's (only in a window: the animator is let go outside one).
    private func hold() {
        guard window != nil else { return }
        release()
        guard sigma > 0 else { return }
        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [effect] in effect.effect = UIBlurEffect(style: Self.style) }
        animator.pausesOnCompletion = true
        animator.fractionComplete = share
        self.animator = animator
    }

    /// Lets the animator go (a paused one must be stopped before it is released) and clears the blur.
    func release() {
        animator?.stopAnimation(true)
        animator = nil
        effect.effect = nil
    }

    /// A ramp of opacity.
    private final class GradientView: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
        var gradient: CAGradientLayer { unsafeDowncast(layer, to: CAGradientLayer.self) }
    }
}
#endif
