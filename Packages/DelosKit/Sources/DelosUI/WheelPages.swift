import Foundation

/// The media viewer's wheel paging, ported from Android's `WheelPaging` (`ui/WheelPages.kt`): one swipe of a trackpad (or a notch
/// of a mouse's tilt wheel) moves it exactly one item. The item follows the swipe a little (``follow`` of its travel), and
/// once the swipe has gone a notch's [step] (points) or ends short of it, it pages; the rest of that swipe, its momentum
/// included, moves nothing. A swipe ends when its finger lifts (the platform's scroll phases) or after a pause of
/// ``pauseMs``. Pure state; ``ViewerWheelDriver`` runs it.
struct WheelPaging {
    /// What the item does after an input.
    enum Move: Equatable {
        /// Stand [points] off the item at rest, following the swipe (positive: forward).
        case follow(Double)
        /// Glide one item forward (1), back (-1), or back to the item at rest (0).
        case page(Int)
        case none
    }

    /// How much of a swipe's travel the item follows before it pages.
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

    /// A scroll of [delta] notches sideways (positive: forward) while the finger is [held] or the scroll is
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

/// A notch of the pointer's wheel, points: Android's scroll factor (64 dp), the step ``WheelPaging`` pages after.
let wheelPageStep = 64.0

/// Runs ``WheelPaging`` for the media viewer (Android's `wheelPaging` modifier): [onFollow] while a swipe goes on (points to
/// stand off the item, forward positive), [onPage] once it pages (1 forward, -1 back, 0 back to the item).
@MainActor
final class ViewerWheelDriver {
    var onFollow: (Double) -> Void = { _ in }
    var onPage: (Int) -> Void = { _ in }
    private(set) var paging = WheelPaging(step: wheelPageStep)

    func scroll(_ delta: Double, held: Bool, coasting: Bool, touch: Int) {
        apply(paging.scroll(delta, held: held, coasting: coasting, touch: touch))
    }

    func frame(now: Double, held: Bool, coasting: Bool, touch: Int) {
        apply(paging.frame(now: now, held: held, coasting: coasting, touch: touch))
    }

    private func apply(_ move: WheelPaging.Move) {
        switch move {
        case .follow(let points): onFollow(points)
        case .page(let direction): onPage(direction)
        case .none: break
        }
    }
}

#if os(iOS)
import SwiftUI
import UIKit

/// A trackpad's two-finger swipe sideways (or a mouse's wheel) over the media viewer pages it one item at a time
/// (``ViewerWheelDriver``): each pan of scroll events is one touch of the finger, its end the lift. An upright scroll is
/// left to the rest of the viewer.
struct ViewerWheelGesture: UIGestureRecognizerRepresentable {
    let onFollow: (Double) -> Void
    let onPage: (Int) -> Void

    final class Coordinator {
        let driver: ViewerWheelDriver
        var touch = 0
        var lastX = 0.0

        @MainActor init() { driver = ViewerWheelDriver() }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> CoverScrollRecognizer { CoverScrollRecognizer() }

    func handleUIGestureRecognizerAction(_ recognizer: CoverScrollRecognizer, context: Context) {
        let state = context.coordinator
        state.driver.onFollow = onFollow
        state.driver.onPage = onPage
        let t = recognizer.translation(in: recognizer.view)
        switch recognizer.state {
        case .began, .changed:
            if recognizer.state == .began {
                state.touch += 1
                state.lastX = 0
            }
            // Decided once, at the start: a sideways swipe pages, an upright one is the page's
            guard recognizer.axis.follows(x: t.x, y: t.y) else { return }
            // Content follows the fingers: a swipe to the left moves forward
            let delta = -(t.x - state.lastX) / wheelPageStep
            state.lastX = t.x
            state.driver.scroll(delta, held: true, coasting: false, touch: state.touch)
        case .ended, .cancelled, .failed:
            state.driver.frame(now: CACurrentMediaTime() * 1000, held: false, coasting: false, touch: state.touch)
        default:
            break
        }
    }
}
#elseif os(macOS)
import AppKit
import SwiftUI

/// The Mac's scroll events over the media viewer (a local monitor, inside this view's bounds) page it one item at a time
/// (``ViewerWheelDriver``): a trackpad's phases tell the finger and the momentum after it, a mouse's wheel turns in notches.
/// A sideways scroll is swallowed; an upright one, while no swipe is going on, passes by.
struct ViewerWheelMonitor: NSViewRepresentable {
    let onFollow: (Double) -> Void
    let onPage: (Int) -> Void

    func makeNSView(context: Context) -> ViewerWheelView { ViewerWheelView() }

    func updateNSView(_ view: ViewerWheelView, context: Context) {
        view.driver.onFollow = onFollow
        view.driver.onPage = onPage
    }
}

@MainActor
final class ViewerWheelView: NSView {
    let driver = ViewerWheelDriver()
    private var monitor: Any?
    private var touch = 0
    private var held = false
    private var coasting = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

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

    /// What the driver reads of a scroll event (the event itself stays on the monitor's side).
    private struct Sample: Sendable {
        let window: Int
        let location: NSPoint
        let dx: Double
        let dy: Double
        let precise: Bool
        let phase: NSEvent.Phase
        let momentum: NSEvent.Phase
    }

    /// True when the scroll is the viewer's: it goes no further.
    private func handle(_ event: Sample) -> Bool {
        guard event.window == window?.windowNumber, bounds.contains(convert(event.location, from: nil)) else { return false }
        if !driver.paging.active, abs(event.dx) <= abs(event.dy) { return false }
        if event.phase.contains(.began) { touch += 1 }
        held = !event.phase.isEmpty && !event.phase.contains(.ended) && !event.phase.contains(.cancelled)
        coasting = !event.momentum.isEmpty && !event.momentum.contains(.ended) && !event.momentum.contains(.cancelled)
        // Content follows the fingers (a positive delta moves it right: back); a mouse's wheel turns in whole notches
        let delta = event.precise ? -event.dx / wheelPageStep : (event.dx > 0 ? -1 : event.dx < 0 ? 1 : 0)
        driver.scroll(delta, held: held, coasting: coasting, touch: touch)
        driver.frame(now: CACurrentMediaTime() * 1000, held: held, coasting: coasting, touch: touch)
        // A pause ends a swipe or its momentum without a last event
        DispatchQueue.main.asyncAfter(deadline: .now() + (WheelPaging.pauseMs + 30) / 1000) { [weak self] in
            guard let self else { return }
            self.driver.frame(now: CACurrentMediaTime() * 1000, held: self.held, coasting: self.coasting, touch: self.touch)
        }
        return true
    }
}
#endif
