import Foundation

/// A carousel's wheel paging, ported from Android's `WheelPaging` (`ui/WheelPages.kt`): one swipe of a trackpad (or a notch
/// of a mouse's tilt wheel) moves it exactly one item. The row follows the swipe a little (``follow`` of its travel), and
/// once the swipe has gone a notch's [step] (points) or ends short of it, it pages; the rest of that swipe, its momentum
/// included, moves nothing. A swipe ends when its finger lifts (the platform's scroll phases) or after a pause of
/// ``pauseMs``. Pure state; ``CarouselWheelPager`` runs it on a row.
struct WheelPaging {
    /// What the row does after an input.
    enum Move: Equatable {
        /// Stand [points] off the item at rest, following the swipe (positive: forward).
        case follow(Double)
        /// Glide one item forward (1), back (-1), or back to the item at rest (0).
        case page(Int)
        case none
    }

    /// How much of a swipe's travel the row follows before it pages.
    static let follow = 0.5
    /// A swipe that ends shorter than this share of a notch goes back instead of paging.
    static let minimum = 0.2
    /// A pause in the scrolling this long ends a swipe whose finger is not reported (milliseconds).
    static let pauseMs = 120.0

    private enum Phase { case idle, swipe, spent }

    let step: Double
    private var phase = Phase.idle
    private var sum = 0.0
    private var held = false
    private var touch = 0
    private var last = 0.0
    private var fresh = false

    init(step: Double) { self.step = step }

    /// A swipe is going on or its rest is still being swallowed: every scroll belongs to it.
    var active: Bool { phase != .idle }

    /// A scroll of [delta] notches along the row (positive: forward) while the finger is [held] or the scroll is
    /// [coasting] on (its momentum), in the finger's touch number [touch].
    mutating func scroll(_ delta: Double, held: Bool, coasting: Bool, touch: Int) -> Move {
        fresh = true
        switch phase {
        case .idle:
            // The momentum of a swipe made elsewhere
            if coasting { return spend(touch) }
            // A mouse's tilt-wheel notch pages on its own
            if !held, delta != 0, delta == delta.rounded() { return .page(delta > 0 ? 1 : -1) }
            return start(delta, held: held, touch: touch)
        case .swipe:
            if self.held, !held || touch != self.touch { return release() }
            return add(delta)
        case .spent:
            if held, touch != self.touch { return start(delta, held: true, touch: touch) }
            return .none
        }
    }

    /// A frame at [now] (milliseconds) with the finger as in ``scroll(_:held:coasting:touch:)``: ends a swipe whose
    /// finger lifted or that paused.
    mutating func frame(now: Double, held: Bool, coasting: Bool, touch: Int) -> Move {
        if fresh {
            fresh = false
            last = now
        }
        let quiet = now - last >= Self.pauseMs
        switch phase {
        case .idle:
            return .none
        case .swipe:
            if self.held, !held || touch != self.touch { return release() }
            if !self.held, quiet { return release() }
            return .none
        case .spent:
            if quiet, !coasting, !(held && touch == self.touch) { phase = .idle }
            return .none
        }
    }

    private mutating func start(_ delta: Double, held: Bool, touch: Int) -> Move {
        phase = .swipe
        self.held = held
        self.touch = touch
        sum = 0
        return add(delta)
    }

    private mutating func add(_ delta: Double) -> Move {
        sum += delta * step
        if abs(sum) >= step {
            let direction = sum > 0 ? 1 : -1
            _ = spend(touch)
            return .page(direction)
        }
        return .follow(sum * Self.follow)
    }

    private mutating func release() -> Move {
        let direction = abs(sum) >= step * Self.minimum ? (sum > 0 ? 1 : -1) : 0
        _ = spend(touch)
        return .page(direction)
    }

    private mutating func spend(_ touch: Int) -> Move {
        phase = .spent
        self.touch = touch
        sum = 0
        return .none
    }
}

/// Moves a carousel of [count] items [stride] points apart for ``WheelPaging``, as Android's `RowPager` moves a lazy row:
/// follows a swipe and glides an item to the anchor (offset `index × stride`). The row stops hard at both ends: its
/// offset stays within 0 ... [maxOffset]. [offset] reads the row's offset, [setOffset] moves it at once and [glide] moves it
/// with the anchor's glide (``OverviewAnchorRow``), calling back when it lands.
@MainActor
final class CarouselWheelPager {
    var count: Int
    var stride: Double
    var maxOffset: Double
    private(set) var paging: WheelPaging
    private let offset: () -> Double
    private let setOffset: (Double) -> Void
    private let glide: (Double, @escaping @MainActor @Sendable () -> Void) -> Void
    /// How far the row stands off its rest, following a swipe (points).
    private var followed = 0.0
    /// The item a glide brings to the anchor, while it runs; the glides started so far.
    private var target: Int?
    private var glides = 0

    init(step: Double, count: Int, stride: Double, maxOffset: Double, offset: @escaping () -> Double,
         setOffset: @escaping (Double) -> Void, glide: @escaping (Double, @escaping @MainActor @Sendable () -> Void) -> Void) {
        paging = WheelPaging(step: step)
        self.count = count
        self.stride = stride
        self.maxOffset = maxOffset
        self.offset = offset
        self.setOffset = setOffset
        self.glide = glide
    }

    /// A scroll of [delta] notches along the row (positive: forward), as ``WheelPaging/scroll(_:held:coasting:touch:)``.
    func scroll(_ delta: Double, held: Bool, coasting: Bool, touch: Int) {
        apply(paging.scroll(delta, held: held, coasting: coasting, touch: touch))
    }

    /// A frame at [now] (milliseconds), as ``WheelPaging/frame(now:held:coasting:touch:)``.
    func frame(now: Double, held: Bool, coasting: Bool, touch: Int) {
        apply(paging.frame(now: now, held: held, coasting: coasting, touch: touch))
    }

    private func apply(_ move: WheelPaging.Move) {
        switch move {
        case .follow(let points): follow(points)
        case .page(let direction): page(direction)
        case .none: break
        }
    }

    private func follow(_ points: Double) {
        let now = offset()
        // The row clamps the move: it never follows past its first or last item
        let to = min(max(now - followed + points, 0), maxOffset)
        setOffset(to)
        followed += to - now
    }

    private func page(_ direction: Int) {
        guard count > 0, stride > 0 else { return }
        let rest = offset() - followed
        let running = target
        // The item at rest at the anchor (at the end: the one nearest to it); a glide still going counts from its item
        let current = running ?? min(max(Int((rest / stride).rounded()), 0), count - 1)
        let index: Int? = direction == 0 && running == nil ? nil : min(max(current + direction, 0), count - 1)
        followed = 0
        let to: Double
        if let index {
            let anchor = Double(index) * stride
            // At the end the row stops with the last item before the end padding
            to = min(anchor, maxOffset)
            target = anchor <= maxOffset ? index : nil
        } else {
            to = rest
            target = nil
        }
        glides += 1
        let run = glides
        glide(to) { [weak self] in
            guard let self, self.glides == run else { return }
            self.target = nil
        }
    }
}

#if canImport(SwiftUI)
import SwiftUI

/// A notch of the pointer's wheel, points: Android's scroll factor (64 dp), the step ``WheelPaging`` pages after.
let wheelPageStep = 64.0

extension View {
    /// Put on the *content* of a carousel's scroll view (the overview's Screenshots and videos, Similar games): the pointer's
    /// sideways scrolling pages it (``CarouselWheelPager``), one item per trackpad swipe or tilt-wheel notch, with hard
    /// stops at both ends; a finger still drags it freely. [count] items [stride] points apart; with [reduced] a page
    /// moves at once. No effect on tvOS.
    func wheelPages(count: Int, stride: Double, reduced: Bool) -> some View {
        #if os(iOS) || os(macOS)
        background(WheelPagesHost(count: count, stride: stride, reduced: reduced))
        #else
        self
        #endif
    }
}
#endif

#if os(iOS)
import UIKit

private struct WheelPagesHost: UIViewRepresentable {
    let count: Int
    let stride: Double
    let reduced: Bool

    func makeUIView(context: Context) -> WheelPagesView {
        let view = WheelPagesView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: WheelPagesView, context: Context) {
        view.update(count: count, stride: stride, reduced: reduced)
    }
}

/// Finds the carousel's scroll view and takes the pointer's scrolling from it: the scroll view keeps fingers only, and a
/// pan that only scroll events start (``CoverScrollRecognizer``) drives a ``CarouselWheelPager`` instead. A sideways
/// scroll is the swipe of the touch it began in; an upright one is left to the page.
@MainActor
final class WheelPagesView: UIView {
    private weak var scroll: UIScrollView?
    private let recognizer = CoverScrollRecognizer()
    private var pager: CarouselWheelPager?
    private var count = 0
    private var stride = 0.0
    private var reduced = false
    private var touch = 0
    private var lastX = 0.0
    private var animator: UIViewPropertyAnimator?

    func update(count: Int, stride: Double, reduced: Bool) {
        self.count = count
        self.stride = stride
        self.reduced = reduced
        pager?.count = count
        pager?.stride = stride
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        attach()
    }

    private func attach() {
        var next = superview
        while let current = next, !(current is UIScrollView) { next = current.superview }
        guard let found = next as? UIScrollView else { return }
        // The scroll view takes fingers only: the pointer's scrolling is the pager's
        if found.panGestureRecognizer.allowedScrollTypesMask != [] { found.panGestureRecognizer.allowedScrollTypesMask = [] }
        guard found !== scroll else { return }
        scroll?.removeGestureRecognizer(recognizer)
        scroll = found
        recognizer.addTarget(self, action: #selector(pan(_:)))
        found.addGestureRecognizer(recognizer)
        pager = CarouselWheelPager(
            step: wheelPageStep, count: count, stride: stride, maxOffset: 0,
            offset: { [weak found] in Double(found?.contentOffset.x ?? 0) },
            setOffset: { [weak self, weak found] x in
                self?.animator?.stopAnimation(true)
                found?.contentOffset.x = x
            },
            glide: { [weak self, weak found] x, done in
                guard let self, let found else { return done() }
                self.animator?.stopAnimation(true)
                if self.reduced {
                    found.contentOffset.x = x
                    return done()
                }
                // OverviewAnchorRow's glide: 200 ms, cubic-bezier(.33, 1, .68, 1)
                let curve = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.33, y: 1), controlPoint2: CGPoint(x: 0.68, y: 1))
                let animator = UIViewPropertyAnimator(duration: 0.2, timingParameters: curve)
                animator.addAnimations { found.contentOffset.x = x }
                animator.addCompletion { _ in done() }
                self.animator = animator
                animator.startAnimation()
            })
    }

    @objc private func pan(_ recognizer: CoverScrollRecognizer) {
        guard let scroll, let pager else { return }
        pager.maxOffset = max(scroll.contentSize.width + scroll.adjustedContentInset.left + scroll.adjustedContentInset.right - scroll.bounds.width, 0)
        let t = recognizer.translation(in: scroll)
        switch recognizer.state {
        case .began, .changed:
            if recognizer.state == .began {
                touch += 1
                lastX = 0
            }
            guard recognizer.axis.follows(x: t.x, y: t.y) else { return }
            // Content follows the fingers: a swipe to the left moves the row forward
            let delta = -(t.x - lastX) / wheelPageStep
            lastX = t.x
            pager.scroll(delta, held: true, coasting: false, touch: touch)
        case .ended, .cancelled, .failed:
            pager.frame(now: CACurrentMediaTime() * 1000, held: false, coasting: false, touch: touch)
        default:
            break
        }
    }
}
#elseif os(macOS)
import AppKit

private struct WheelPagesHost: NSViewRepresentable {
    let count: Int
    let stride: Double
    let reduced: Bool

    func makeNSView(context: Context) -> WheelPagesView { WheelPagesView() }

    func updateNSView(_ view: WheelPagesView, context: Context) {
        view.update(count: count, stride: stride, reduced: reduced)
    }
}

/// Takes the pointer's scrolling over the carousel's scroll view (a local monitor of AppKit's scroll events) and drives a
/// ``CarouselWheelPager`` with it: a trackpad's phases tell the finger and the momentum after it, a mouse's wheel turns in
/// notches. A sideways scroll is swallowed; an upright one, while no swipe is going on, is left to the page.
@MainActor
final class WheelPagesView: NSView {
    private var monitor: Any?
    private var pager: CarouselWheelPager?
    private var count = 0
    private var stride = 0.0
    private var reduced = false
    private var touch = 0
    private var held = false
    private var coasting = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(count: Int, stride: Double, reduced: Bool) {
        self.count = count
        self.stride = stride
        self.reduced = reduced
        pager?.count = count
        pager?.stride = stride
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let sample = Sample(window: event.windowNumber, location: event.locationInWindow, dx: event.scrollingDeltaX,
                                dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, phase: event.phase,
                                momentum: event.momentumPhase)
            let taken = MainActor.assumeIsolated { self?.handle(sample) == true }
            return taken ? nil : event
        }
    }

    /// What the pager reads of a scroll event (the event itself stays on the monitor's side).
    private struct Sample: Sendable {
        let window: Int
        let location: NSPoint
        let dx: Double
        let dy: Double
        let precise: Bool
        let phase: NSEvent.Phase
        let momentum: NSEvent.Phase
    }

    /// True when the scroll is the carousel's: it goes no further.
    private func handle(_ event: Sample) -> Bool {
        guard event.window == window?.windowNumber, let scroll = enclosingScrollView,
              scroll.bounds.contains(scroll.convert(event.location, from: nil)) else { return false }
        let pager = pager(for: scroll)
        pager.maxOffset = max(Double(scroll.documentView?.frame.width ?? 0) - scroll.contentView.bounds.width, 0)
        let dx = event.dx, dy = event.dy
        if !pager.paging.active, abs(dx) <= abs(dy) { return false }
        if event.phase.contains(.began) { touch += 1 }
        held = !event.phase.isEmpty && !event.phase.contains(.ended) && !event.phase.contains(.cancelled)
        coasting = !event.momentum.isEmpty && !event.momentum.contains(.ended) && !event.momentum.contains(.cancelled)
        // Content follows the fingers (a positive delta moves it right: back); a mouse's wheel turns in whole notches
        let delta = event.precise ? -dx / wheelPageStep : (dx > 0 ? -1 : dx < 0 ? 1 : 0)
        pager.scroll(delta, held: held, coasting: coasting, touch: touch)
        // A pause ends a swipe or its momentum without a last event
        DispatchQueue.main.asyncAfter(deadline: .now() + (WheelPaging.pauseMs + 30) / 1000) { [weak self] in
            guard let self else { return }
            self.pager?.frame(now: CACurrentMediaTime() * 1000, held: self.held, coasting: self.coasting, touch: self.touch)
        }
        pager.frame(now: CACurrentMediaTime() * 1000, held: held, coasting: coasting, touch: touch)
        return true
    }

    private func pager(for scroll: NSScrollView) -> CarouselWheelPager {
        if let pager { return pager }
        let clip = scroll.contentView
        let made = CarouselWheelPager(
            step: wheelPageStep, count: count, stride: stride, maxOffset: 0,
            offset: { [weak clip] in Double(clip?.bounds.origin.x ?? 0) },
            setOffset: { [weak scroll, weak clip] x in
                guard let scroll, let clip else { return }
                clip.setBoundsOrigin(NSPoint(x: x, y: clip.bounds.origin.y))
                scroll.reflectScrolledClipView(clip)
            },
            glide: { [weak self, weak scroll, weak clip] x, done in
                guard let self, let scroll, let clip else { return done() }
                let to = NSPoint(x: x, y: clip.bounds.origin.y)
                if self.reduced {
                    clip.setBoundsOrigin(to)
                    scroll.reflectScrolledClipView(clip)
                    return done()
                }
                // OverviewAnchorRow's glide: 200 ms, cubic-bezier(.33, 1, .68, 1)
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.2
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.33, 1, 0.68, 1)
                    clip.animator().setBoundsOrigin(to)
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        scroll.reflectScrolledClipView(clip)
                        done()
                    }
                })
            })
        pager = made
        return made
    }
}
#endif
