import CoreGraphics
import Foundation

/// The numbers of the launch scene: `HyperspaceConfig`, `LaunchOverlay` and `StreamLoader` of DELOS for Android
/// (docs/LAUNCH_TRANSITION.md, "Timeline, activation and bounded waits"), in stage pixels and seconds.
enum LaunchLook {
    /// The tunnel is drawn at 0.6 of the size and scaled up (1152 × 648 at 1920 × 1080).
    static let renderScale = 0.6
    /// How long the shell stands before the next start's tunnel is made ready (`Shell.kt · TUNNEL_AHEAD_MS`).
    static let tunnelAheadSeconds = 2.0
    /// The exit: 2.2 s, 0.5 s with reduced motion.
    static let openingSeconds = 2.2
    static let reducedOpeningSeconds = 0.5
    /// Where the exit's first leg ends (`LaunchArrival.READY_CHECK_AT`): the second leg runs on from here.
    static let openingCheckpoint = 0.6
    /// Each connection line is told this long at least.
    static let lineSeconds = 1.2
    /// The information block fades during the first 34 % of the exit.
    static let infoFadeEnd = 0.34
    /// The progress line is full here, before it has faded.
    static let lineFullAt = 0.24
    /// The way into the stream, the same for every tunnel and its particles (`zoomOf`, `speedOf` of Tunnels.metal): the flight's speed and the zoom
    /// only ever grow.
    static let exitZoom = 2.65
    static let exitSurge = 8.0
    /// Of the exit, where the picture begins to open out of the black far end; how it grows, and half its soft edge in heights of the screen.
    static let opensAt = 0.36
    static let opensPower = 1.8
    static let openingEdge = 0.16
    /// How far the ring fills in the library's own part of the launch before the stream takes over, and how long that takes.
    static let handoffProgress = 0.3
    static let handoffSeconds = 0.7
    /// Each connection stage moves the progress by 8 % up to 92 %, over 0.6 s.
    static let stageStep = 0.08
    static let stageCap = 0.92
    static let progressSeconds = 0.6

    // The information block
    static let infoWidth = 1000.0
    static let infoBottom = 100.0
    /// The Cancel pill under the information: 64 high, 16 above the bottom edge, 12 clear of the information.
    static let cancelHeight = 64.0
    static let cancelBottom = 16.0
    static let cancelGap = 12.0
    static let logoWidth = 440.0
    static let logoHeight = 124.0
    static let titleSize = 58.0
    static let parametersSize = 17.0
    static let parametersTracking = 2.0
    static let stageSize = 23.0
    static let stageLineHeight = 1.35
    static let trackWidth = 360.0
    static let trackHeight = 3.0
    static let percentSize = 15.0
    static let percentTracking = 3.0
    /// The calm scene of reduced motion: the third accent at 16 % into the background.
    static let calmAlpha = 0.16

    /// The information block's opacity at the exit's [opening] (0…1).
    static func infoAlpha(opening: Double) -> Double {
        1 - unit(unit(opening) / infoFadeEnd)
    }

    /// The progress line goes from where the connection left it to its end as the opening begins, never before (`HyperspaceTimeline.line`).
    static func line(progress: Double, opening: Double) -> Double {
        progress + (1 - progress) * smootherstep(unit(opening) / lineFullAt)
    }

    static func smootherstep(_ value: Double) -> Double {
        let x = unit(value)
        return x * x * x * (x * (x * 6 - 15) + 10)
    }

    /// How much larger than at rest the tunnel is at [opening] (`zoomOf` of Tunnels.metal).
    static func zoom(opening: Double) -> Double { exp(exitZoom * pow(unit(opening), 2)) }

    /// How much of the tunnel still covers the stream [radius] heights from the middle of a screen of [aspect] (`picture` of Tunnels.metal).
    static func cover(opening: Double, radius: Double, aspect: Double) -> Double {
        let o = unit(opening)
        guard o < 1 else { return 0 }
        let from = -openingEdge - 0.001
        let aperture = from + (hypot(aspect, 1) / 2 + openingEdge + 0.005 - from) * pow(unit((o - opensAt) / (1 - opensAt)), opensPower)
        let x = unit((radius - aperture + openingEdge) / (2 * openingEdge))
        return x * x * (3 - 2 * x)
    }

    static func unit(_ value: Double) -> Double { value.isNaN ? 0 : min(max(value, 0), 1) }
}

/// The tunnel's travel is the integral of its speed over time, never time times the current speed: connection stages move
/// the progress in steps, and a speed that multiplied the elapsed time would make the tunnel leap at every step
/// (`HyperspaceTravel`).
enum LaunchTravel {
    /// Time constant (seconds) with which the speed's progress follows the real progress.
    static let followSeconds = 0.55
    /// Longest frame step that counts (a stalled frame must not throw the tunnel forward).
    static let maxStep = 0.1
    static let velocity = 0.9
    static let acceleration = 2.6

    static func speed(progress: Double) -> Double { velocity + progress * progress * acceleration }

    /// [smoothed] moved towards [target] over [dt] seconds (exponential approach, never overshoots).
    static func follow(_ smoothed: Double, toward target: Double, dt: Double) -> Double {
        let step = min(max(dt, 0), maxStep)
        return smoothed + (target - smoothed) * (1 - exp(-step / followSeconds))
    }

    /// [travel] advanced by one frame of [dt] seconds at the speed of [smoothed].
    static func advance(_ travel: Double, smoothed: Double, dt: Double) -> Double {
        travel + speed(progress: smoothed) * min(max(dt, 0), maxStep)
    }

    /// What the exit adds to the travel up to [opening]: the integral of its own speed, which begins at that of [smoothed] and only grows. The
    /// scenes work it out themselves; the particles, which fly in them, get it from here (`HyperspaceTravel.exit`).
    static func exit(smoothed: Double, opening: Double) -> Double {
        let o = LaunchLook.unit(opening)
        return LaunchLook.openingSeconds * (speed(progress: smoothed) * o + LaunchLook.exitSurge * o * o * o / 3)
    }
}

/// The tunnel's state between frames: the travel integral, the smoothed progress and the last frame's time (`TunnelRun`).
final class LaunchTunnelRun {
    private(set) var travel: Double
    private(set) var smoothed: Double
    private var last: Double?
    /// The tunnel was drawn and hides the picture.
    var seen = false
    /// The scene opened before a tunnel was there: none comes over the picture any more (`LaunchOverlay.kt · standsIn`).
    var standsIn = false

    init(travel: Double = 0, smoothed: Double = 0) {
        self.travel = travel
        self.smoothed = smoothed
    }

    private var place: TunnelText?

    /// One frame at [time] seconds with the real [progress] and the exit's [opening]; the travel freezes once the exit
    /// starts (the exit's own integral takes over: ``LaunchTravel/exit(smoothed:opening:)``). [text]: where the information stands, nil while it
    /// is not measured; the place follows a line or a logo that changes the block softly.
    @discardableResult
    func step(time: Double, progress: Double, opening: Double, text: TunnelText? = nil) -> TunnelFrame {
        let dt = last.map { time - $0 } ?? 0
        last = time
        smoothed = LaunchTravel.follow(smoothed, toward: min(max(progress, 0), 1), dt: dt)
        if opening <= 0 { travel = LaunchTravel.advance(travel, smoothed: smoothed, dt: dt) }
        if let text { place = place?.towards(text, TunnelText.follow(dt)) ?? text }
        return TunnelFrame(time: time, travel: travel, progress: smoothed, opening: LaunchLook.unit(opening), text: place ?? .usual)
    }
}

/// A FIFO of the connection lines in which every real stage gets its full visible time (`LaunchStageQueue`), on a
/// monotonic clock in nanoseconds.
struct LaunchStageQueue {
    private var pending: [String] = []
    private var shownAt: Int64
    private let minimumMillis: Int64

    private(set) var currentLine: String?

    init(initialLine: String? = nil, initialShownAt: Int64 = 0, minimumMillis: Int64 = Int64(LaunchLook.lineSeconds * 1000)) {
        currentLine = initialLine
        shownAt = initialShownAt
        self.minimumMillis = minimumMillis
    }

    /// Enqueuing never changes the visible line; [advance] supplies its actual presentation time.
    mutating func enqueue(_ line: String) {
        pending.append(line)
    }

    /// A late frame advances only one stage and starts that stage's own full time, without catching up.
    @discardableResult
    mutating func advance(at now: Int64) -> Bool {
        guard !pending.isEmpty, remainingMillis(at: now) <= 0 else { return false }
        currentLine = pending.removeFirst()
        shownAt = now
        return true
    }

    /// What is left of the visible line's time, rounded up to whole milliseconds.
    func remainingMillis(at now: Int64) -> Int64 {
        guard currentLine != nil else { return 0 }
        let elapsed = max(now - shownAt, 0)
        return max(minimumMillis - elapsed / 1_000_000, 0)
    }

    func isDrained(at now: Int64) -> Bool { pending.isEmpty && remainingMillis(at: now) == 0 }

    /// The game runs: the lines still queued are not told.
    mutating func dropPending() { pending.removeAll() }
}

/// The scene's one clock, in seconds, and its animations (`Animatable.animateTo` of Compose): a value that moves from where
/// it is to a target over a time with an easing.
struct LaunchTween: Equatable {
    var from: Double
    var to: Double
    var start: Double
    var duration: Double

    init(_ value: Double) {
        from = value
        to = value
        start = 0
        duration = 0
    }

    func value(at now: Double) -> Double {
        guard duration > 0 else { return to }
        return from + (to - from) * Motion.easeOut(min(max((now - start) / duration, 0), 1))
    }

    /// Starts moving towards [target] from where the value is at [now].
    mutating func move(to target: Double, at now: Double, over seconds: Double) {
        from = value(at: now)
        to = target
        start = now
        duration = seconds
    }
}

/// The launch scene's choreography (`LoaderScene` of Android's StreamLoader.kt) as a value that the tests step: the ring
/// fills to the stage's progress, the connection lines are told in turn, and once the stream really runs (``LaunchFlow``) the bar
/// fills up, the information fades and the tunnel opens over the picture in one go. A stream that never shows a picture is ended by
/// ``StreamController``, not opened.
struct LaunchTimeline {
    enum Phase: Equatable {
        /// Connecting: the progress follows the stages, the lines are told.
        case connecting
        /// The connection stands; waiting until pictures really run, while the tunnel flies on.
        case awaitingStream
        /// The exit: the tunnel opens (plain fades with reduced motion).
        case opening(since: Double)
        case done
    }

    private(set) var phase = Phase.connecting
    private(set) var queue: LaunchStageQueue
    let reducedMotion: Bool
    private var progress: LaunchTween
    private var target = LaunchLook.handoffProgress
    private var running = false

    /// - Parameters:
    ///   - now: the clock in seconds when the scene appears.
    ///   - line: the first connection line, told from the start.
    init(now: Double, line: String?, reducedMotion: Bool) {
        self.reducedMotion = reducedMotion
        queue = LaunchStageQueue(initialLine: line, initialShownAt: Self.nanos(now))
        progress = LaunchTween(0)
        // The library's part of the launch: the ring fills to 30 %
        progress.move(to: LaunchLook.handoffProgress, at: now, over: LaunchLook.handoffSeconds)
    }

    static func nanos(_ seconds: Double) -> Int64 { Int64((seconds * 1e9).rounded()) }

    var currentLine: String? { queue.currentLine }

    /// A connection stage started: [line] is told in turn, and the ring moves on by 8 % (up to 92 %).
    mutating func stage(line: String, at now: Double) {
        guard phase == .connecting else { return }
        queue.enqueue(line)
        target = min(target + LaunchLook.stageStep, LaunchLook.stageCap)
        progress.move(to: target, at: now, over: LaunchLook.progressSeconds)
    }

    /// The game runs; the lines queued behind the current one are not told.
    mutating func gameRuns(at now: Double) {
        guard phase == .connecting else { return }
        queue.dropPending()
        phase = .awaitingStream
    }

    /// Pictures run (``LaunchFlow``), or none will come (an input-only stream).
    mutating func streamRuns() {
        running = true
    }

    /// One frame at [now].
    mutating func update(at now: Double) {
        if phase == .connecting { queue.advance(at: Self.nanos(now)) }
        switch phase {
        case .awaitingStream where running:
            phase = .opening(since: now)
        case .opening(let since) where now - since >= openingSeconds:
            phase = .done
        default:
            break
        }
    }

    var openingSeconds: Double { reducedMotion ? LaunchLook.reducedOpeningSeconds : LaunchLook.openingSeconds }

    /// How long the picture's arrival lasts when the exit began since [previous], the phase before the last update: the
    /// exit's whole time, over which the renderer runs it on its own clock (`VideoRenderer.startArrival(duration:hidden:)`).
    /// Nil when the exit did not begin then, and always with reduced motion, which has no arrival (`StreamLoader` of
    /// DELOS for Android keeps the effect off and only the plain fades run).
    func arrivalSeconds(since previous: Phase) -> Double? {
        guard !reducedMotion, case .opening = phase else { return nil }
        if case .opening = previous { return nil }
        return openingSeconds
    }

    /// The ring's progress, 0…1.
    func progress(at now: Double) -> Double { LaunchLook.line(progress: progress.value(at: now), opening: opening(at: now)) }

    /// The exit's opening, 0…1: linear over its time (the two legs of Android's exit add up to it).
    func opening(at now: Double) -> Double {
        switch phase {
        case .opening(let since): min(max((now - since) / openingSeconds, 0), 1)
        case .done: 1
        default: 0
        }
    }

    var isActive: Bool { phase != .done }
}

/// The scene that leaves a stream (`StreamExit` of DELOS for Android), in seconds since it began.
enum ExitLook {
    /// The stream behind blurs up to 50 stage px over 0.45 s, and zooms in by 12 % over 2.4 s.
    static let blur = 50.0
    static let blurSeconds = 0.45
    static let zoom = 1.12
    static let zoomSeconds = 2.4
    /// The background comes in over 0.7 s (0.25 s with reduced motion).
    static let coverSeconds = 0.7
    static let reducedCoverSeconds = 0.25
    /// The last moments fade the scene into the flat background color: from 1.15 s over 0.33 s (from 0.35 s over 0.2 s).
    static let flatAt = 1.15
    static let flatSeconds = 0.33
    static let reducedFlatAt = 0.35
    static let reducedFlatSeconds = 0.2
    /// The library comes back after this long (0.7 s with reduced motion).
    static let handoffSeconds = 1.5
    static let reducedHandoffSeconds = 0.7

    static func handoff(reduced: Bool) -> Double { reduced ? reducedHandoffSeconds : handoffSeconds }

    /// From the flat fade's start until the library comes back: what is left of the scene once the PC has quit the game.
    static func fade(reduced: Bool) -> Double { handoff(reduced: reduced) - (reduced ? reducedFlatAt : flatAt) }

    /// How far the stream has zoomed in, as a scale, at [time].
    static func scale(at time: Double, reduced: Bool) -> Double {
        reduced ? 1 : 1 + (zoom - 1) * Motion.easeOut(LaunchLook.unit(time / zoomSeconds))
    }

    /// The blur radius in stage px.
    static func blurRadius(at time: Double, reduced: Bool) -> Double {
        reduced ? 0 : blur * LaunchLook.unit(time / blurSeconds)
    }

    /// How much of the stream is covered by the DELOS background (0…1).
    static func cover(at time: Double, reduced: Bool) -> Double {
        Motion.easeOut(LaunchLook.unit(time / (reduced ? reducedCoverSeconds : coverSeconds)))
    }

    /// How much of the scene is faded into the flat color (0…1). `over`: when there was nothing left to wait for (Quit game
    /// keeps the portal and its text until the PC has answered); nil while the scene still waits.
    static func flat(at time: Double, over: Double? = 0, reduced: Bool) -> Double {
        guard let over else { return 0 }
        let start = max(reduced ? reducedFlatAt : flatAt, over)
        return Motion.easeOut(LaunchLook.unit((time - start) / (reduced ? reducedFlatSeconds : flatSeconds)))
    }
}
