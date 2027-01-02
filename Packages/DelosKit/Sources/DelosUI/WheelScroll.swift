import SwiftUI

/// Smooth mouse-wheel scrolling on the Mac (owner, 2026-12-14; the DELOS website's inertial wheel scrolling, DELOS-web `app.js`
/// "Custom scrolling"): a wheel moves a scroll view in steps of lines, so each notch instead adds ``Motion/wheelLine`` points to a
/// target the content follows on a spring (``Motion/wheelStiffness``, ``Motion/wheelDamping``). Notches that come fast add up
/// while it moves, so a fast spin runs further and faster (the system's own wheel acceleration comes on top). A trackpad's
/// precise scrolling and its momentum stay the system's, and so does every scroll with reduced motion. One mechanism for every
/// scroll view of the window (Settings, lists, the library, the tutorial, the benchmark page): it moves the scroll view under
/// the pointer, so no screen does anything for it.
struct WheelSpring: Equatable {
    /// Where the content is (points from its start) and how fast it moves.
    var position: Double
    var velocity = 0.0
    var target: Double

    init(at position: Double) {
        self.position = position
        target = position
    }

    /// A notch of `lines` (positive: towards the content's end), within `0...limit` points.
    mutating func add(lines: Double, limit: Double) {
        target = min(max(target + lines * Motion.wheelLine, 0), max(limit, 0))
    }

    /// The spring `dt` seconds on (at most 34 ms, so a stalled frame does not throw it), in two semi-implicit Euler steps
    /// that keep it stable at low frame rates; true when it has settled on its target.
    mutating func step(_ dt: Double, limit: Double) -> Bool {
        let dt = min(dt, 0.034)
        for _ in 0..<2 {
            velocity += (Motion.wheelStiffness * (target - position) - Motion.wheelDamping * velocity) * dt / 2
            position += velocity * dt / 2
        }
        if position < 0 || position > limit {
            position = min(max(position, 0), max(limit, 0))
            velocity = 0
        }
        if abs(target - position) < 0.4, abs(velocity) < 4 {
            position = target
            velocity = 0
            return true
        }
        return false
    }
}

/// The wheel's own acceleration (owner, 2026-12-14; Android shell-desktop `WheelSpring.kt` `WheelBoost`): it follows how fast the
/// wheel turns, smoothed, not how many events came (a smooth-scrolling mouse driver splits a notch into many), so it grows evenly
/// with the speed. Up to ``Motion/wheelBoostFrom`` lines a second a notch is a plain notch; every ``Motion/wheelBoostPer`` lines a
/// second more add one notch's worth, up to ``Motion/wheelBoostMax`` times. A pause of ``Motion/wheelBoostReset`` or a turn of
/// direction starts again at one, so a single notch stays a fine step.
struct WheelBoost: Equatable {
    private(set) var factor = 1.0
    private var last: Double?
    private var direction = 0.0
    /// The wheel's speed, lines a second, smoothed over the last notches.
    private var rate = 0.0
    /// How much a new notch's speed counts against the earlier ones.
    private static let rateWeight = 0.3
    /// Events closer than this (a driver's split notch) count as this far apart.
    private static let minGap = 0.008

    /// The multiplier for a notch of `lines` at `time` seconds.
    mutating func notch(_ lines: Double, at time: Double) -> Double {
        let sign: Double = lines < 0 ? -1 : 1
        if let last, sign == direction, time - last < Motion.wheelBoostReset {
            rate = rate * (1 - Self.rateWeight) + abs(lines) / max(time - last, Self.minGap) * Self.rateWeight
        } else {
            rate = 0
        }
        factor = 1 + min(max((rate - Motion.wheelBoostFrom) / Motion.wheelBoostPer, 0), Motion.wheelBoostMax - 1)
        last = time
        direction = sign
        return factor
    }
}

extension View {
    /// Smooth wheel scrolling for the window (``WheelSpring``), off with [reduced] motion. Put once at the root of the shell.
    func smoothWheelScrolling(reduced: Bool) -> some View {
        #if os(macOS)
        background(WheelScrollMonitor(reduced: reduced))
        #else
        self
        #endif
    }
}

#if os(macOS)
import AppKit
import QuartzCore

private struct WheelScrollMonitor: NSViewRepresentable {
    let reduced: Bool

    func makeNSView(context: Context) -> WheelScrollView { WheelScrollView() }

    func updateNSView(_ view: WheelScrollView, context: Context) {
        view.reduced = reduced
        if reduced { view.stop() }
    }
}

/// Takes the wheel's notches (not a trackpad's precise scrolling) over a scroll view of its window and moves that scroll view
/// on a ``WheelSpring``; anything else that moves it meanwhile (a trackpad, the focus's own glide) takes over at once.
final class WheelScrollView: NSView {
    var reduced = false
    private var monitor: Any?
    private weak var scrollView: NSScrollView?
    private var vertical = true
    private var spring = WheelSpring(at: 0)
    private var boost = WheelBoost()
    /// Where this last put the content: a different position means something else moved it.
    private var expected = 0.0
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    /// When the last notch this took came and whether it was sideways (Shift): what a spin goes on with.
    private var lastNotch: CFTimeInterval = 0
    private var lastSideways = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // A trackpad's (and a Magic Mouse's) scrolling always has a gesture or momentum phase; any other mouse's wheel has
            // none, whether it reports lines or, through its driver (Logitech Options+, a smooth-scroll utility), points
            // (owner, 2026-12-14: every mouse, not only Apple's)
            let gesture = !event.phase.isEmpty || !event.momentumPhase.isEmpty
            let wheel = Wheel(window: event.windowNumber, location: event.locationInWindow, dx: event.scrollingDeltaX,
                              dy: event.scrollingDeltaY, gesture: gesture, points: event.hasPreciseScrollingDeltas,
                              modified: !event.modifierFlags.isDisjoint(with: [.command, .control, .option]))
            let taken = MainActor.assumeIsolated { self?.handle(wheel) == true }
            return taken ? nil : event
        }
    }

    /// What the monitor reads of a scroll event.
    fileprivate struct Wheel: Sendable {
        let window: Int
        let location: NSPoint
        let dx: Double, dy: Double
        /// A trackpad's or Magic Mouse's gesture or its momentum: the system's own.
        let gesture: Bool
        /// The deltas are points (a precise wheel), not lines.
        let points: Bool
        let modified: Bool
    }

    /// True when the notch is this one's: it goes no further.
    private func handle(_ wheel: Wheel) -> Bool {
        guard !reduced, !wheel.gesture, !wheel.modified, let window, let content = window.contentView else { return false }
        // An event sent to the app without a window (a posted one) has its location on the screen
        let location: NSPoint
        if wheel.window == window.windowNumber {
            location = wheel.location
        } else if wheel.window == 0 {
            location = window.convertPoint(fromScreen: wheel.location)
            guard content.bounds.contains(content.convert(location, from: nil)) else { return false }
        } else {
            return false
        }
        // The event's main axis (Shift turns a wheel sideways); a scroll the content scrolls along, nearest the pointer first
        let sideways = abs(wheel.dx) > abs(wheel.dy)
        let delta = sideways ? wheel.dx : wheel.dy
        let lines = wheel.points ? delta / Motion.wheelLine : delta
        guard lines != 0 else { return false }
        let now = CACurrentMediaTime()
        // A spin goes on where it began (a browser's wheel latching): while its notches follow one another
        // (a pause of ``Motion/wheelBoostReset`` starts a new one) and its spring still moves that scroll view, a row the page
        // brings under the pointer does not take the rest of the page's spin
        let found: (scroll: NSScrollView, vertical: Bool)?
        if let latched = scrollView, link != nil, sideways == lastSideways, now - lastNotch < Motion.wheelBoostReset,
           abs(Self.offset(latched, vertical: vertical) - expected) <= 2 {
            found = (latched, vertical)
        } else {
            found = Self.target(at: location, in: content, sideways: sideways)
        }
        guard let found else { return false }
        let target = found.scroll, down = found.vertical
        lastNotch = now
        lastSideways = sideways
        if target !== scrollView || vertical != down || link == nil || abs(Self.offset(target, vertical: down) - expected) > 2 {
            begin(target, vertical: down)
        }
        // A positive delta scrolls back towards the content's start (the system's direction setting is in it already)
        spring.add(lines: -lines * boost.notch(-lines, at: now), limit: Self.limit(target, vertical: vertical))
        return true
    }

    /// The scroll view a notch at [location] (window coordinates) moves and whether along its vertical axis: one the content
    /// scrolls along, nearest the pointer first.
    static func target(at location: NSPoint, in content: NSView, sideways: Bool) -> (scroll: NSScrollView, vertical: Bool)? {
        // The scroll views under the pointer, nearest first, by where they are, not by hit testing alone: SwiftUI's hosting view
        // takes the hit over a scroll view whose content draws outside its clip (the home screen's cover row: none found there),
        // a row whose clip is off is hit far above and below it (Game info's carousel, owner 2026-12-16: the wheel scrolled it
        // sideways over the heading above it), and a row nested in the page is now and then missed over its items. So: the
        // scroll views hit testing finds whose own frame holds the pointer, the nearest first, after those nested in the nearest
        // of them whose frame holds the pointer; with none hit, those of the window whose frame holds it. A row scrolls only
        // over its items, anywhere else the page.
        var hit: [NSScrollView] = []
        // hitTest takes a point of the superview: the content's own coordinates run down, so there the point was mirrored
        var view = content.hitTest(content.superview?.convert(location, from: nil) ?? location)
        while let current = view {
            if let scroll = current as? NSScrollView, scroll.convert(scroll.bounds, to: nil).contains(location) { hit.append(scroll) }
            // A screen that stays under another one (``KeptScreen``) is found too: nothing of it is seen
            if current.alphaValue == 0 { hit = [] }
            view = current.superview
        }
        let nested = hit.first?.documentView.map { scrollViews(under: location, in: $0) } ?? []
        for scroll in hit.isEmpty ? scrollViews(under: location, in: content) : nested + hit {
            // A scroll view scrolls along its longer axis only: the home screen's cover row is a little taller than its clip
            // (the focus ring's room) but scrolls sideways, so its few vertical points are no vertical scroll
            let along = limit(scroll, vertical: !sideways), across = limit(scroll, vertical: sideways)
            if along > 0.5 && along >= across { return (scroll, !sideways) }
            // A plain wheel over a row that only scrolls sideways (the home screen's covers) scrolls it sideways (owner,
            // 2026-12-14: a mouse has no sideways wheel). Only a row at least half the window wide: a small sideways scroller
            // inside a list (a running text) must not take the list's wheel
            if !sideways, across > 0.5, across > along, scroll.frame.width >= content.bounds.width / 2 { return (scroll, false) }
        }
        return nil
    }

    /// The visible scroll views of [root] whose frame holds [location] (window coordinates), the smallest first.
    private static func scrollViews(under location: NSPoint, in root: NSView) -> [NSScrollView] {
        var found: [NSScrollView] = []
        func visit(_ view: NSView) {
            if view.isHidden || view.alphaValue == 0 { return }
            if let scroll = view as? NSScrollView, scroll.convert(scroll.bounds, to: nil).contains(location) { found.append(scroll) }
            view.subviews.forEach(visit)
        }
        visit(root)
        return found.sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    private func begin(_ scroll: NSScrollView, vertical: Bool) {
        stop()
        scrollView = scroll
        self.vertical = vertical
        spring = WheelSpring(at: Self.offset(scroll, vertical: vertical))
        expected = spring.position
        last = 0
        let link = scroll.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll = scrollView else { return stop() }
        // Something else moved the content (a trackpad, the focus's glide, a key): it takes over
        if abs(Self.offset(scroll, vertical: vertical) - expected) > 2 { return stop() }
        let now = link.timestamp
        let dt = last == 0 ? 1.0 / 60 : now - last
        last = now
        let settled = spring.step(dt, limit: Self.limit(scroll, vertical: vertical))
        Self.move(scroll, to: spring.position, vertical: vertical)
        expected = Self.offset(scroll, vertical: vertical)
        if settled { stop() }
    }

    /// The bounds origins at the content's start and at its far end along the axis (the document's frame and the scroll view's
    /// insets; SwiftUI's clip view does not constrain a far-away rect, so this does not rely on it).
    private static func range(_ scroll: NSScrollView, vertical: Bool) -> (start: Double, end: Double) {
        let clip = scroll.contentView, insets = scroll.contentInsets
        let document = scroll.documentView?.frame ?? clip.bounds
        if vertical {
            let low = document.minY - insets.top, high = document.maxY - clip.bounds.height + insets.bottom
            // A flipped document starts at the top (the lowest y); an unflipped one at the top of its coordinates (the highest)
            return (scroll.documentView?.isFlipped ?? true) ? (low, max(high, low)) : (max(high, low), low)
        }
        let low = document.minX - insets.left, high = document.maxX - clip.bounds.width + insets.right
        return (low, max(high, low))
    }

    /// The content's offset from its start along the axis, in points.
    private static func offset(_ scroll: NSScrollView, vertical: Bool) -> Double {
        let origin = scroll.contentView.bounds.origin, r = range(scroll, vertical: vertical)
        return abs((vertical ? origin.y : origin.x) - r.start)
    }

    /// How far the content can scroll along the axis, in points.
    private static func limit(_ scroll: NSScrollView, vertical: Bool) -> Double {
        let r = range(scroll, vertical: vertical)
        return abs(r.end - r.start)
    }

    private static func move(_ scroll: NSScrollView, to position: Double, vertical: Bool) {
        let clip = scroll.contentView, r = range(scroll, vertical: vertical)
        let value = r.start + (r.end >= r.start ? position : -position)
        var origin = clip.bounds.origin
        if vertical { origin.y = value } else { origin.x = value }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }
}
#endif
