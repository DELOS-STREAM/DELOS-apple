import DelosCore
import Foundation
import Observation

/// One value animated from where it was to a target on a clock in milliseconds (an Android `Animatable.animateTo` with a
/// `tween`): [delay] after [start], over [duration], on [easing] (which may overshoot).
struct StatsTween: Equatable {
    var from: Double
    var to: Double
    var start = 0.0
    var delay = 0.0
    var duration = 0.0
    var easing = Motion.easeSpring

    init(_ value: Double) {
        from = value
        to = value
    }

    func value(at time: Double) -> Double {
        guard duration > 0 else { return to }
        return from + (to - from) * Motion.progress(time - start, delay: delay, duration: duration, easing)
    }

    var end: Double { start + delay + duration }

    /// Goes to [target] from wherever it is at [now]; at once when [reduced].
    mutating func animate(to target: Double, now: Double, delay: Double, duration: Double, easing: CubicBezier, reduced: Bool) {
        from = reduced ? target : value(at: now)
        to = target
        start = now
        self.delay = delay
        self.duration = reduced ? 0 : duration
        self.easing = easing
    }

    static func == (a: StatsTween, b: StatsTween) -> Bool {
        a.from == b.from && a.to == b.to && a.start == b.start && a.delay == b.delay && a.duration == b.duration
    }
}

/// The statistics overlay's clock in milliseconds (the views' `TimelineView` dates on the same scale).
func statsClock(_ date: Date = Date()) -> Double { date.timeIntervalSinceReferenceDate * 1000 }

/// The overlay's two motions (Android `StatsRoll` and `StatsPresence`, StreamStats.kt:208-310, owner 2026-12-05), kept outside
/// the views and animated on one clock:
///
/// - Full's body under its header while the stream menu is open: [box] is how far the body is unrolled (1 whole, 0 the header
///   alone; it springs a little past both ends), [bands] how far each band of readings has risen into it (the trace, Cadence
///   with Client path, Link, Format and output). Menu closes: the box springs down, then the readings rise into it one band
///   after the other. Menu opens: the readings sink away from the bottom band up, then the box springs up to the header.
/// - The panel appearing and going: [pill] is the panel itself (Compact grows out of its centre on the popover spring,
///   scaling and fading in; Full fades), [readings] Compact's readings, which fade in once the pill has grown and out before
///   it shrinks back.
///
/// From wherever they are; at once with reduced motion. [running] is true while anything moves, so the views draw frames
/// only then.
@MainActor @Observable
final class StatsMotion {
    static let bands = 4

    private(set) var box = StatsTween(1)
    private(set) var bands = Array(repeating: StatsTween(1), count: StatsMotion.bands)
    private(set) var pill: StatsTween
    private(set) var readings: StatsTween
    /// Whether Full's body is wanted: the menu is closed.
    private(set) var unrolled = true
    /// Whether the panel is wanted on screen.
    private(set) var shown: Bool
    /// It comes or goes at its place, the plate with its readings: on iPhone Duo's clamshell, into it and out of it.
    private(set) var fades = false
    private(set) var running = false
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var until = 0.0

    init(shown: Bool) {
        self.shown = shown
        pill = StatsTween(shown ? 1 : 0)
        readings = StatsTween(shown ? 1 : 0)
    }

    /// Whether anything of the panel is on screen at [now]: wanted, or still going.
    func visible(at now: Double) -> Bool { shown || pill.value(at: now) != 0 }

    /// Whether Full's body is drawn at [now]: wanted, or still rolling up.
    func bodyDrawn(at now: Double) -> Bool { unrolled || box.value(at: now) != 0 }

    /// Menu closes ([show]) or opens (Android `StatsRoll.to`), [delay] ms later.
    func roll(_ show: Bool, reduced: Bool, delay: Double = 0, now: Double = statsClock()) {
        guard show != unrolled else { return }
        unrolled = show
        let target = show ? 1.0 : 0
        box.animate(to: target, now: now, delay: delay + (show ? 0 : Motion.rollStep), duration: Motion.popIn, easing: Motion.easeSpring, reduced: reduced)
        for i in bands.indices {
            let order = Double(show ? i : Self.bands - 1 - i)
            bands[i].animate(to: target, now: now, delay: delay + (show ? Motion.rollStep : 0) + order * Motion.staggerRow,
                             duration: Motion.rowIn, easing: Motion.easeSpring, reduced: reduced)
        }
        run(until: ([box] + bands).map(\.end).max() ?? now, now: now)
    }

    /// Shows or hides the panel (Android `StatsPresence.to`); [replay] starts the entrance again from nothing (Full became
    /// Compact). [fades]: ``fades``, [delay] ms later.
    func present(_ show: Bool, reduced: Bool, replay: Bool = false, fades: Bool = false, delay: Double = 0, now: Double = statsClock()) {
        guard show != shown || replay else { return }
        self.fades = fades
        if replay {
            pill = StatsTween(0)
            readings = StatsTween(0)
        }
        shown = show
        let target = show ? 1.0 : 0
        if fades {
            pill.animate(to: target, now: now, delay: delay, duration: Motion.fade, easing: Motion.ease, reduced: reduced)
            readings = pill
            return run(until: pill.end, now: now)
        }
        pill.animate(to: target, now: now, delay: show ? 0 : Motion.rollStep, duration: Motion.popIn, easing: Motion.easeSpring, reduced: reduced)
        readings.animate(to: target, now: now, delay: show ? Motion.rollStep : 0, duration: Motion.fade, easing: Motion.ease, reduced: reduced)
        run(until: max(pill.end, readings.end), now: now)
    }

    /// Draws frames until [end], or until a motion still running ends if that is later.
    private func run(until end: Double, now: Double) {
        until = max(until, end)
        settle?.cancel()
        guard until > now else {
            running = false
            return
        }
        running = true
        let wait = until - now
        settle = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait) + 16))
            guard !Task.isCancelled else { return }
            self?.running = false
        }
    }
}

/// Where Compact's endless row stands (Android `StatsTicker`, StreamStats.kt; owner 2026-12-10): it runs left at a steady
/// speed, a swipe moves it by hand, and after the swipe it waits before running on. In points; each frame advances it by the
/// time since the last one, so two views drawing the same frame do not move it twice.
///
/// It also keeps the notch still while its values change: each reading keeps the widest width it has had
/// (``slot(key:width:pinned:scale:)``), so a value that gets shorter and longer again from one update to the next ("9.8 ms",
/// "10.2 ms") no longer pushes everything after it back and forth, and when a reading does grow before the part of the row in
/// view, the row moves on with it, so what is in view stays where it was.
@MainActor final class StatsTicker {
    private var offset = 0.0
    private var last: Double?
    private var holdUntil = 0.0
    /// The swipe's translation so far, while a finger is down.
    private var dragged: Double?
    /// The widest each reading has been, by key, in stage pixels.
    private var widest: [Int: Double] = [:]
    /// Where each running reading ended in its copy of the row at the last layout, by key, in points.
    private var ends: [Int: Double] = [:]

    /// The swipe has moved [translation] points from where it began (right is positive).
    func drag(to translation: Double) {
        offset -= translation - (dragged ?? 0)
        dragged = translation
    }

    /// The finger is lifted at [now] (seconds): the row waits [hold] seconds before it runs on.
    func release(now: Double, hold: Double) {
        dragged = nil
        holdUntil = now + hold
    }

    /// The row's offset at [now] (seconds) at [speed] points a second, within one copy of [length] points.
    func advance(now: Double, speed: Double, length: Double) -> Double {
        if let last, dragged == nil, now >= holdUntil { offset += (now - max(last, holdUntil)) * speed }
        last = now
        if length > 0 { offset = (offset.truncatingRemainder(dividingBy: length) + length).truncatingRemainder(dividingBy: length) }
        return offset
    }

    /// The width (stage pixels) of the reading under [key] whose text is [width] stage pixels wide: the widest it has been
    /// (Android `StatsTicker.slot`). Growing wider, it moves everything after it right by the difference; when it lies before
    /// the part of the row in view ([pinned]: before the row itself; or ending before the row's left edge), the row moves on by
    /// as much ([scale] points a stage pixel) once it has run, so nothing in view moves.
    func slot(key: Int, width: Double, pinned: Bool, scale: Double) -> Double {
        let old = widest[key]
        if let old, width <= old { return old }
        widest[key] = width
        if let old, last != nil, pinned || (ends[key] ?? .infinity) <= offset { offset += (width - old) * scale }
        return width
    }

    /// The running reading under [key] ends [end] points into its copy of the row.
    func placed(key: Int, end: Double) { ends[key] = end }
}
