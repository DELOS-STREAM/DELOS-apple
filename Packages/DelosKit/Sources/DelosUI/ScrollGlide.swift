import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The spring of a scroll that follows the focus (`ListScrollDriver` and `ListScrollMotion` of DELOS for Android): the
/// distance still to go and the speed it closes at, stepped frame by frame. A new target changes the distance and keeps the
/// speed, so the steps of a held arrow join into one glide at a steady pace; SwiftUI's own animated scroll starts every
/// new target from rest after a frame without movement, which a held arrow turns into a hop per step (R2-15). Critically
/// damped: it never overshoots. Distances are points; the settle times are in stage pixels ([unit] points each). Every
/// focus-driven list and row has the lists' pace: a step of a row settles in 600 ms, a jump of 700 px or more in 950 ms
/// (``SettingsScrollMotion``).
struct GlideSpring: Equatable {
    /// Points per stage pixel.
    var unit: Double
    /// The points still to go (positive: forward).
    private(set) var remaining = 0.0
    /// How fast [remaining] changes, points per second (negative while a forward distance closes).
    private(set) var velocity = 0.0

    /// `ωt` at which a critically damped spring `(1 + ωt)·e^(−ωt)` is within 2 % of its target.
    static let settleTurns = 5.83
    /// The fastest rate, 1/s, a retarget that arrives fast and close brakes at (`MAX_OMEGA`).
    static let maxOmega = 60.0
    /// Within this many points of the target and slower than [restSpeed] stage pixels a second the glide lands exactly.
    static let restPoints = 0.5
    static let restSpeed = 20.0
    /// A long frame (a hitch) advances the spring by at most this much, seconds.
    static let maxFrame = 0.05

    init(unit: Double = 1) {
        self.unit = unit
    }

    var active: Bool { remaining != 0 || velocity != 0 }

    /// The glide's target is now [distance] points away (positive: forward); the speed carries on.
    mutating func retarget(distance: Double) {
        remaining = distance
    }

    mutating func stop() {
        remaining = 0
        velocity = 0
    }

    /// The rate ω (1/s) for [distance] stage pixels still to go at [speed] stage pixels a second toward the target: the
    /// pace's, or for a retarget that arrives fast and close `speed / distance`, so the speed it has cannot overshoot.
    func omega(distance: Double, speed: Double) -> Double {
        let base = Self.settleTurns / (SettingsScrollMotion.settleMillis(distance: distance) / 1000)
        guard distance >= 0.5, speed > 0 else { return base }
        return max(base, min(speed / distance, Self.maxOmega))
    }

    /// Advances the glide by [seconds] and returns how far the scroll moves (points, positive: forward). At rest it lands
    /// exactly on the target and stops.
    mutating func step(_ seconds: Double) -> Double {
        let t = min(max(seconds, 0), Self.maxFrame)
        let x0 = remaining, v0 = velocity
        let toward = x0 > 0 ? -v0 : v0
        let w = omega(distance: abs(x0) / unit, speed: toward / unit)
        let a = v0 + w * x0
        let decay = exp(-w * t)
        let x1 = (x0 + a * t) * decay
        let v1 = (a - w * (x0 + a * t)) * decay
        if abs(x1) < Self.restPoints, abs(v1) < Self.restSpeed * unit {
            stop()
            return x0
        }
        remaining = x1
        velocity = v1
        return x0 - x1
    }
}

/// A glide of a set length on a curve (the wrap round Home's row): where it is, frame by frame, points.
struct GlideRun {
    let from: Double, to: Double
    /// Seconds.
    let duration: Double
    let curve: UnitCurve
    private(set) var elapsed = 0.0

    init(from: Double, to: Double, duration: Double, curve: UnitCurve) {
        self.from = from
        self.to = to
        self.duration = duration
        self.curve = curve
    }

    var done: Bool { elapsed >= duration }
    var offset: Double { done ? to : from + (to - from) * curve.value(at: elapsed / duration) }

    /// A long frame advances it by at most ``GlideSpring/maxFrame``, as the spring.
    mutating func step(_ seconds: Double) { elapsed += min(max(seconds, 0), GlideSpring.maxFrame) }
}

/// Where a scroll view is along its axis, in the units of `ScrollPosition.scrollTo(x:)` / `scrollTo(y:)` (points from the
/// start of the content), and how far it can go.
struct GlideGeometry: Equatable {
    var offset = 0.0
    var maxOffset = 0.0

    init(offset: Double = 0, maxOffset: Double = 0) {
        self.offset = offset
        self.maxOffset = maxOffset
    }

    init(_ geometry: ScrollGeometry, axis: Axis) {
        if axis == .horizontal {
            offset = geometry.contentOffset.x + geometry.contentInsets.leading
            maxOffset = max(geometry.contentSize.width + geometry.contentInsets.leading + geometry.contentInsets.trailing
                - geometry.containerSize.width, 0)
        } else {
            offset = geometry.contentOffset.y + geometry.contentInsets.top
            maxOffset = max(geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                - geometry.containerSize.height, 0)
        }
    }

    /// The offset that centers an item spanning [itemStart]…[itemEnd] in a viewport spanning [viewStart]…[viewEnd] (the same
    /// coordinates, measured at this offset), kept within the content.
    func centering(itemStart: Double, itemEnd: Double, viewStart: Double, viewEnd: Double) -> Double {
        min(max(offset + (itemStart + itemEnd) / 2 - (viewStart + viewEnd) / 2, 0), maxOffset)
    }

    /// The offset that puts an item's start [itemStart] at [viewStart] (an anchor inside the viewport; the same coordinates,
    /// measured at this offset), kept within the content.
    func anchoring(itemStart: Double, viewStart: Double) -> Double {
        min(max(offset + itemStart - viewStart, 0), maxOffset)
    }
}

/// Moves a scroll view along a ``GlideSpring``, one frame at a time on a display link that asks for up to 120 frames a
/// second (ProMotion): every target retargets the running glide, which keeps its speed. [apply] sets the scroll view's
/// offset without an animation; [geometry] is where the scroll view is (its `onScrollGeometryChange`). A touch that drags
/// the scroll view stops the glide (``stop()``), as does anything else that scrolls it.
@MainActor
final class ScrollGlide: NSObject {
    private var spring: GlideSpring
    /// The timed glide that runs instead of the spring (``run(to:duration:curve:)``).
    private var timed: GlideRun?
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    /// Where the glide has put the scroll view.
    private var offset = 0.0
    /// Where the page and the platform scroll view were as a finger beside the scroll view took hold (``grab()``).
    private var held: (offset: Double, native: Double)?
    /// Sets the scroll view's offset (points, along its axis) without an animation.
    var apply: (Double) -> Void = { _ in }
    /// The platform scroll view under the SwiftUI one (``View/nativeScroll(_:)``), when its content reported it: a glide frame
    /// moves it directly. Setting the SwiftUI scroll position instead is a transaction of the whole interface on every frame
    /// (every ForEach, transform and animation of the app is visited), which took the Mac's main thread while the dashboard
    /// row glided at 144 Hz (#102). The SwiftUI position is set once when the glide ends.
    weak var native: PlatformScrollView?
    /// The axis [native] scrolls along.
    var axis = Axis.horizontal
    /// The native scroll view's own offset minus the SwiftUI one, measured when the glide starts.
    private var nativeShift = 0.0
    /// The glide moves only the platform scroll view's layer (Core Animation), and the platform scroll view and SwiftUI learn
    /// where it left the content when it stops (DELOS-apple#102, owner 2026-12-21). Every scroll SwiftUI hears of re-runs the
    /// layout of the whole content: half of the late frames of the Mac's dashboard row at 144 Hz. What follows the scroll on
    /// every frame takes it from [onFrame] and [shift] instead of SwiftUI's scroll geometry. Without the platform scroll view
    /// the SwiftUI position is set as before.
    var layered = false
    /// The content offset of every frame of a layered glide (points along the axis, as ``GlideGeometry/offset``).
    var onFrame: ((Double) -> Void)?
    /// Where a layered glide shows the content now, for the edge fade (``View/scrollEdgeFade(_:_:growth:bleed:outset:dissolve:shift:)``).
    let shift = GlideShift()
    /// The offset SwiftUI knows while a layered glide runs: where it began.
    private var known = 0.0
    /// Where the scroll view is: as it last reported, or asked now (``asks``).
    var geometry: GlideGeometry {
        get {
            guard asks, let native else { return reported }
            return GlideGeometry(offset: native.shown(axis), maxOffset: reported.maxOffset)
        }
        set { reported = newValue }
    }
    private var reported = GlideGeometry()
    /// The scroll view does not report where it is at every frame of a scroll: the platform scroll view is asked when it is needed, so a
    /// finger's scroll costs the main thread nothing here. Needs ``native``; until there is one the content stands at its start.
    var asks = false
    /// The scroll view's frame in the global space, for centering an item reported there.
    var viewport = CGRect.zero

    override init() {
        spring = GlideSpring()
    }

    var isGliding: Bool { link != nil }

    /// How far a layered glide has moved the content past where SwiftUI last saw it (points along the axis), 0 otherwise:
    /// frames SwiftUI measured in the global space are this far off while it runs.
    var travel: Double { link != nil && layered && native != nil ? offset - known : 0 }

    /// Points the running glide still has to go (positive: forward): where the scroll view comes to rest, relative to where the
    /// glide has put it (Android `FocusScroller.remaining`).
    var remaining: Double { link == nil ? 0 : timed.map { $0.to - offset } ?? spring.remaining }

    /// Whether the player scrolls the scroll view in [phase]: a finger drags or flicks it, or the trackpad's two fingers or a
    /// wheel move it with their momentum. The player's scroll owns the scroll view: the glide stops for it.
    /// Never on tvOS: only the focus scrolls there, and each focus step puts the scroll view into the same phases, which ended the
    /// row's glide in its first frames, so the focused cover ran off the screen (DELOS-apple#93).
    nonisolated static func isPlayers(_ phase: ScrollPhase, focusOnly: Bool = focusScrolls) -> Bool {
        !focusOnly && (phase == .tracking || phase == .interacting || phase == .decelerating)
    }

    #if os(tvOS)
    nonisolated static let focusScrolls = true
    #else
    nonisolated static let focusScrolls = false
    #endif

    /// Glides to [target] (clamped to the content), from where the scroll view is or, while gliding, from where the glide is.
    func glide(to target: Double, unit: Double) {
        let target = min(max(target, 0), geometry.maxOffset)
        spring.unit = unit
        begin()
        timed = nil
        spring.retarget(distance: target - offset)
        guard spring.active else { return stop() }
        start()
    }

    /// Glides to [target] (clamped to the content) in [duration] seconds on [curve]. A focus step on the way takes over from where the
    /// row is: an animated scroll of SwiftUI's says it is at its target already, and the row jumped there for a frame (#97).
    /// [limit]: how far the content will go in a layout that is only on its way.
    func run(to target: Double, duration: Double, curve: UnitCurve, limit: Double = 0) {
        begin()
        spring.stop()
        let target = min(max(target, 0), max(geometry.maxOffset, limit))
        guard target != offset else { return stop() }
        timed = GlideRun(from: offset, to: target, duration: duration, curve: curve)
        start()
    }

    /// A glide from rest starts where the scroll view is.
    private func begin() {
        guard link == nil else { return }
        offset = geometry.offset
        known = offset
        spring.stop()
    }

    /// iPhone Duo's pose gives the scroll view another length: to [target] with the picture's own movement, at once where that is.
    func turn(to target: Double) {
        guard DuoMotion.rebuilds else { return jump(to: target) }
        if let timed, abs(timed.to - target) < 1 { return }
        run(to: target, duration: DuoMotion.turn.seconds, curve: DuoMotion.turn.curve, limit: target)
    }

    /// Puts the scroll view at [target] at once.
    func jump(to target: Double) {
        stop()
        offset = target
        apply(target)
    }

    /// Puts the platform scroll view at [target], where the SwiftUI position is already, after a change of its content or insets moved it.
    func reach(_ target: Double) {
        if link == nil { native?[axis] += target - geometry.offset }
    }

    /// A finger that is not on the scroll view takes hold of the page (``PagePanGesture``).
    func grab() {
        stop()
        held = (geometry.offset, native?[axis] ?? geometry.offset)
    }

    /// The finger has moved the page [distance] points on since ``grab()``.
    func drag(by distance: Double) {
        guard let held else { return }
        offset = min(max(held.offset + distance, 0), geometry.maxOffset)
        if let native { native[axis] = held.native + offset - held.offset } else { apply(offset) }
    }

    /// The finger lets go at [velocity] points a second: the page runs out as a scroll view's does.
    func release(velocity: Double) {
        guard held != nil else { return }
        held = nil
        // The SwiftUI position learns where the finger left the page
        apply(offset)
        geometry.offset = offset
        guard let out = Self.runOut(velocity) else { return }
        run(to: offset + out.distance, duration: out.seconds, curve: Self.runOutCurve)
    }

    /// How far and how long a page let go at [velocity] runs (`UIScrollView.DecelerationRate.normal`: a thousandth of a second leaves 0.998 of the speed);
    /// nil when it stands.
    nonisolated static func runOut(_ velocity: Double) -> (distance: Double, seconds: Double)? {
        let rate = 2.0, rest = 20.0
        guard abs(velocity) > 5 * rest else { return nil }
        return (velocity / rate, log(abs(velocity) / rest) / rate)
    }
    /// The exponential run-out, as a curve that starts with the finger's speed.
    private static let runOutCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.16, y: 0.72), endControlPoint: UnitPoint(x: 0.42, y: 1))

    func stop() {
        if link != nil, let native {
            // A layered glide puts the platform scroll view where its layer is; the SwiftUI position learns where the glide left
            // it, else a later scroll to the position it last had would do nothing
            if layered { native[axis] = offset + nativeShift }
            apply(offset)
        }
        shift.end()
        link?.invalidate()
        link = nil
        lastFrame = nil
        timed = nil
        spring.stop()
    }

    /// Puts the scroll view at [offset]: its layer on a layered glide, else the platform scroll view directly while it is known,
    /// else the SwiftUI position.
    private func place(_ offset: Double) {
        guard let native else { return apply(offset) }
        if layered {
            native.moveLayer(to: offset + nativeShift)
            shift.move(to: offset, maxOffset: geometry.maxOffset)
            onFrame?(offset)
        } else {
            native[axis] = offset + nativeShift
        }
    }

    private func start() {
        guard link == nil else { return }
        #if os(macOS)
        guard let link = NSScreen.main?.displayLink(target: self, selector: #selector(frame(_:))) else {
            jump(to: timed?.to ?? offset + spring.remaining)
            return
        }
        #else
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        #endif
        // The row's glide takes every refresh of the display (owner, 2026-12-21: unlocked from the interface's 60 fps), the
        // smoothest the covers can move
        let refresh = Float(max(AmbientSchedule.displayRefresh, 60))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: refresh, preferred: refresh)
        link.add(to: .main, forMode: .common)
        self.link = link
        if let native { nativeShift = native[axis] - geometry.offset }
    }

    /// One frame: the glide advances to the time the frame is shown, the first one by one frame's length.
    @objc private func frame(_ link: CADisplayLink) {
        let shown = link.targetTimestamp
        let seconds = lastFrame.map { shown - $0 } ?? (link.targetTimestamp - link.timestamp)
        lastFrame = shown
        if var run = timed {
            run.step(seconds)
            timed = run
            offset = run.offset
        } else {
            offset += spring.step(seconds)
        }
        place(offset)
        if timed?.done ?? !spring.active { stop() }
    }
}

/// Where a layered glide (``ScrollGlide/layered``) shows the content while SwiftUI's scroll geometry stays where it began.
@MainActor @Observable
final class GlideShift {
    /// A layered glide runs.
    private(set) var active = false
    /// The content offset it shows (points along the axis) and the furthest the content goes.
    private(set) var offset = 0.0
    private(set) var maxOffset = 0.0

    func move(to offset: Double, maxOffset: Double) {
        if !active { active = true }
        self.offset = offset
        if self.maxOffset != maxOffset { self.maxOffset = maxOffset }
    }

    func end() {
        if active { active = false }
    }
}

#if os(macOS)
typealias PlatformScrollView = NSScrollView

extension NSScrollView {
    /// Shows the content from [x] by moving the clip view's layer alone: AppKit and SwiftUI do not hear of it (``ScrollGlide/layered``).
    func moveLayer(to x: Double) {
        guard let layer = contentView.layer else { return glideOffset = x }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds.origin.x = x
        CATransaction.commit()
    }

    /// Moves the content by [way] points down its vertical axis, at once.
    func scroll(down way: Double) {
        contentView.scroll(to: NSPoint(x: contentView.bounds.origin.x, y: contentView.bounds.origin.y + way))
        reflectScrolledClipView(contentView)
    }

    /// The horizontal offset of the clip view's bounds, which is where the content shows from.
    var glideOffset: Double {
        get { contentView.bounds.origin.x }
        set {
            contentView.scroll(to: NSPoint(x: newValue, y: contentView.bounds.origin.y))
            reflectScrolledClipView(contentView)
        }
    }
}

/// Reports the platform scroll view the content it is put in lies in.
private struct NativeScrollProbe: NSViewRepresentable {
    let found: (NSScrollView?) -> Void

    func makeNSView(context: Context) -> ProbeView { ProbeView(found: found) }
    func updateNSView(_ view: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        let found: (NSScrollView?) -> Void

        init(found: @escaping (NSScrollView?) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found(window == nil ? nil : enclosingScrollView)
        }
    }
}
#else
typealias PlatformScrollView = UIScrollView

extension UIScrollView {
    /// Shows the content from [x] by moving the scroll view's layer alone: UIKit and SwiftUI do not hear of it (``ScrollGlide/layered``).
    func moveLayer(to x: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds.origin.x = x
        CATransaction.commit()
    }

    /// Moves the content by [way] points down its vertical axis, at once.
    func scroll(down way: Double) { contentOffset.y += way }

    /// The horizontal content offset.
    var glideOffset: Double {
        get { contentOffset.x }
        set { contentOffset.x = newValue }
    }
}

/// Reports the platform scroll view the content it is put in lies in.
private struct NativeScrollProbe: UIViewRepresentable {
    let found: (UIScrollView?) -> Void

    func makeUIView(context: Context) -> ProbeView { ProbeView(found: found) }
    func updateUIView(_ view: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        let found: (UIScrollView?) -> Void

        init(found: @escaping (UIScrollView?) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return found(nil) }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            found(view as? UIScrollView)
        }
    }
}
#endif

extension PlatformScrollView {
    /// The content offset along [axis] as SwiftUI counts it (``GlideGeometry/offset``): 0 at the content's start, its insets counted.
    func shown(_ axis: Axis) -> Double {
        #if os(macOS)
        self[axis] + (axis == .horizontal ? contentInsets.left : contentInsets.top)
        #else
        self[axis] + (axis == .horizontal ? adjustedContentInset.left : adjustedContentInset.top)
        #endif
    }

    /// Where the content shows from along [axis].
    fileprivate subscript(axis: Axis) -> Double {
        get {
            #if os(macOS)
            axis == .horizontal ? glideOffset : contentView.bounds.origin.y
            #else
            axis == .horizontal ? glideOffset : contentOffset.y
            #endif
        }
        set {
            guard axis == .vertical else { return glideOffset = newValue }
            #if os(macOS)
            scroll(down: newValue - contentView.bounds.origin.y)
            #else
            contentOffset.y = newValue
            #endif
        }
    }
}

extension View {
    /// Inside the content of a scroll view along [glide]'s axis: [glide] moves the platform scroll view under it directly (``ScrollGlide/native``).
    func nativeScroll(_ glide: ScrollGlide) -> some View {
        nativeScroll { [weak glide] in glide?.native = $0 }
    }

    /// Inside a scroll view's content: tells the platform scroll view it lies in, nil once it has left the window.
    func nativeScroll(found: @escaping (PlatformScrollView?) -> Void) -> some View {
        background(NativeScrollProbe(found: found).allowsHitTesting(false).accessibilityHidden(true))
    }
}

extension View {
    /// Connects [glide] to the scroll view this is put on: it reads where the scroll view is and stops when a touch or
    /// anything but the glide scrolls it. [position] is the scroll view's `scrollPosition`, which the glide sets.
    func scrollGlide(_ glide: ScrollGlide, axis: Axis, position: Binding<ScrollPosition>) -> some View {
        modifier(ScrollGlideHost(glide: glide, axis: axis, position: position))
    }
}

private struct ScrollGlideHost: ViewModifier {
    let glide: ScrollGlide
    let axis: Axis
    @Binding var position: ScrollPosition

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: GlideGeometry.self) { [axis, asks = glide.asks] in
                let now = GlideGeometry($0, axis: axis)
                return asks ? GlideGeometry(maxOffset: now.maxOffset) : now
            } action: { _, now in glide.geometry = now }
            .onScrollPhaseChange { _, phase in if ScrollGlide.isPlayers(phase) { glide.stop() } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { glide.viewport = $0 }
            .onAppear {
                let position = $position, horizontal = axis == .horizontal
                glide.apply = { offset in
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        if horizontal { position.wrappedValue.scrollTo(x: offset) } else { position.wrappedValue.scrollTo(y: offset) }
                    }
                }
            }
            .onDisappear { glide.stop() }
    }
}
