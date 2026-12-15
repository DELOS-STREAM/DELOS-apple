import Foundation
import QuartzCore

/// The media viewer's wheel paging, ported from Android's `WheelPaging` (`ui/WheelPages.kt`, f36bb7b8a): one swipe of a trackpad
/// (or one turn of a mouse's tilt wheel) moves it at most one item, however fast it goes and however many scroll events it sends
/// (owner, 2026-12-15: the Steam Deck's left trackpad skipped two or more pictures per swipe). A swipe is a run of scrolls without a
/// pause of ``quietMs``: the item follows it a little (``follow`` of its travel), it pages once its scrolls add up to ``pageAt``
/// notches, and the rest of it, its momentum included, moves nothing; a swipe that ends shorter (a stray touch) moves nothing
/// either. The next swipe after the pause pages again. The pause alone ends a swipe, on every platform (a Mac trackpad's momentum
/// follows its fingers without a pause, so it belongs to the same swipe). Pure state; ``ViewerWheelDriver`` runs it.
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
    /// The travel that pages, notches: one wheel notch, so a tilt wheel's notch pages at once, while a trackpad's smooth scrolling
    /// (fractions of a notch) needs a deliberate swipe and stray noise under it moves nothing.
    static let pageAt = 1.0
    /// A pause in the scrolling this long ends a swipe (milliseconds): longer than the gaps inside one swipe and its momentum,
    /// shorter than the lift and the new touch of the next swipe.
    static let quietMs = 250.0

    private enum Phase { case idle, swipe, spent }

    let step: Double
    private var phase = Phase.idle
    /// The swipe's travel so far, notches (positive: forward).
    private var sum = 0.0
    private var last = 0.0
    private var fresh = false

    init(step: Double) { self.step = step }

    /// A swipe is going on or its rest is still being swallowed: every scroll belongs to it.
    var active: Bool { phase != .idle }

    /// A scroll of [delta] notches sideways (positive: forward).
    mutating func scroll(_ delta: Double) -> Move {
        fresh = true
        switch phase {
        case .idle:
            phase = .swipe
            sum = 0
            return add(delta)
        case .swipe:
            return add(delta)
        case .spent:
            return .none
        }
    }

    /// A frame at [now] (milliseconds): a swipe that has paused for ``quietMs`` ends; one that never paged goes back to rest.
    mutating func frame(now: Double) -> Move {
        if fresh {
            fresh = false
            last = now
        }
        if phase == .idle || now - last < Self.quietMs { return .none }
        let short = phase == .swipe
        phase = .idle
        sum = 0
        return short ? .page(0) : .none
    }

    private mutating func add(_ delta: Double) -> Move {
        sum += delta
        if abs(sum) < Self.pageAt { return .follow(sum * step * Self.follow) }
        phase = .spent
        return .page(sum > 0 ? 1 : -1)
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

    func scroll(_ delta: Double) {
        apply(paging.scroll(delta))
    }

    func frame(now: Double) {
        apply(paging.frame(now: now))
    }

    /// Ends a swipe after the pause (``WheelPaging/quietMs``) without another event: a frame just past it.
    func watchPause() {
        DispatchQueue.main.asyncAfter(deadline: .now() + (WheelPaging.quietMs + 30) / 1000) { [weak self] in
            self?.frame(now: CACurrentMediaTime() * 1000)
        }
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

/// A trackpad's two-finger swipe sideways (or a mouse's wheel) over the media viewer pages it at most one item per swipe
/// (``ViewerWheelDriver``); a pause ends the swipe. An upright scroll is left to the rest of the viewer.
struct ViewerWheelGesture: UIGestureRecognizerRepresentable {
    let onFollow: (Double) -> Void
    let onPage: (Int) -> Void

    final class Coordinator {
        let driver: ViewerWheelDriver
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
            if recognizer.state == .began { state.lastX = 0 }
            // Decided once, at the start: a sideways swipe pages, an upright one is the page's
            guard recognizer.axis.follows(x: t.x, y: t.y) else { return }
            // Content follows the fingers: a swipe to the left moves forward
            let delta = -(t.x - state.lastX) / wheelPageStep
            state.lastX = t.x
            state.driver.scroll(delta)
            state.driver.frame(now: CACurrentMediaTime() * 1000)
            state.driver.watchPause()
        case .ended, .cancelled, .failed:
            state.driver.watchPause()
        default:
            break
        }
    }
}
#elseif os(macOS)
import AppKit
import SwiftUI

/// The Mac's scroll events over the media viewer (a local monitor, inside this view's bounds) page it at most one item per swipe
/// (``ViewerWheelDriver``): a trackpad's scrolls and their momentum, or a mouse's wheel in notches; a pause ends the swipe.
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

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let sample = Sample(window: event.windowNumber, location: event.locationInWindow, dx: event.scrollingDeltaX,
                                dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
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
    }

    /// True when the scroll is the viewer's: it goes no further.
    private func handle(_ event: Sample) -> Bool {
        guard event.window == window?.windowNumber, bounds.contains(convert(event.location, from: nil)) else { return false }
        if !driver.paging.active, abs(event.dx) <= abs(event.dy) { return false }
        // Content follows the fingers (a positive delta moves it right: back); a mouse's wheel turns in whole notches
        let delta = event.precise ? -event.dx / wheelPageStep : (event.dx > 0 ? -1 : event.dx < 0 ? 1 : 0)
        driver.scroll(delta)
        driver.frame(now: CACurrentMediaTime() * 1000)
        // A pause ends a swipe or its momentum without a last event
        driver.watchPause()
        return true
    }
}
#endif
