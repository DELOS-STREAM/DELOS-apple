#if os(macOS)
import AppKit
import QuartzCore
import Synchronization

/// How the Mac's pictures reach the display. `CAMetalDisplayLink` hands its drawable out two refreshes before the glass in full
/// screen and four in a window; a drawable taken with `nextDrawable()` at a refresh in full screen is on the glass at the next one
/// (measured, docs/ARCHITECTURE.md, "The Mac's shorter way to the glass").
enum MacPresentation: Equatable {
    /// ``MetalDisplayLinkTicker``.
    case displayLink
    /// ``DrawableTicker``; `synced`: `displaySyncEnabled`.
    case drawable(synced: Bool)

    /// `-mac_present` (debug builds): `link` keeps the display link everywhere, `drawable` leaves it everywhere, and `unsynced`
    /// does too, with a window's pictures shown without waiting for the display's refresh.
    enum Asked: String { case link, drawable, unsynced }

    static var asked: Asked? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "mac_present").flatMap(Asked.init)
        #else
        nil
        #endif
    }

    /// Lowest latency only. Not with DELOS Tide: it needs the display link's even grid and its longer lead (``TideAnchorPacer``).
    /// Not in a window: with the display's sync the gain there stayed under a refresh for 120 and 144 fps. Full screen always
    /// keeps the sync.
    static func choose(pacing: FramePacing, frameGeneration: Bool, fullScreen: Bool, asked: Asked?) -> MacPresentation {
        guard pacing == .lowestLatency, !frameGeneration, asked != .link else { return .displayLink }
        if fullScreen { return .drawable(synced: true) }
        return switch asked {
        case .drawable: .drawable(synced: true)
        case .unsynced: .drawable(synced: false)
        case .link, nil: .displayLink
        }
    }
}

/// Refreshes from the screen's `CADisplayLink`, each with a drawable of its own from `nextDrawable()`.
///
/// An adaptive display in full screen follows the presents: the link's callback then comes with the picture on the glass, up to
/// 10 ms after the one before, which locked a 120 fps stream at 110 refreshes a second on a 144 Hz display (three to four frames
/// a second skipped). The display is waiting for a picture at that point, so a refresh is asked for as soon as the link is
/// ``overdue`` (none skipped, and 2 ms sooner on the glass).
final class DrawableTicker: NSObject, RefreshTicking, @unchecked Sendable {
    /// How long after its time the link's callback is taken for a waiting display's, seconds.
    private static let overdue = 0.0005

    private let handler: @Sendable (RefreshTick) -> Void
    private let nominal: Double
    private let synced: Bool
    private let adaptive: Bool
    private let layer: CAMetalLayer
    private let thread = RefreshThread()
    /// The display's feedback: seconds from the refresh a drawable was asked for (the link's target) to its glass.
    private let offsets = Mutex(RunningPercentile(capacity: 60, fraction: 0.5))
    /// Holds this ticker as its target until it is invalidated.
    private var link: CADisplayLink?
    // Below: the link's thread only
    private var timer: (any DispatchSourceTimer)?
    private var refresh: Double
    private var asked = 0.0

    /// Nil when the display is gone.
    @MainActor
    init?(layer: CAMetalLayer, display: VideoDisplay, frameRate: Double, synced: Bool, handler: @escaping @Sendable (RefreshTick) -> Void) {
        let number = NSDeviceDescriptionKey("NSScreenNumber")
        guard let id = display.displayID,
              let screen = NSScreen.screens.first(where: { ($0.deviceDescription[number] as? NSNumber)?.uint32Value == id })
        else { return nil }
        self.layer = layer
        self.handler = handler
        self.synced = synced
        adaptive = synced && display.reportsVariableRefreshRate
        nominal = 1 / max(frameRate, 1)
        refresh = nominal
        super.init()
        let link = screen.displayLink(target: self, selector: #selector(refreshed(_:)))
        let rate = Float(max(frameRate, 1))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        self.link = link
    }

    func start() {
        thread.start { [self] runLoop in
            // A third drawable would queue behind the second: a refresh more
            layer.maximumDrawableCount = synced ? 2 : 3
            layer.displaySyncEnabled = synced
            link?.add(to: runLoop, forMode: .default)
            if adaptive { watchForOverdue(on: runLoop.getCFRunLoop()) }
            return { [self] in dropLink() }
        }
    }

    func stop(then: @escaping @Sendable () -> Void) {
        // Also when it never started: the link would keep this ticker
        thread.stop { [self] in
            dropLink()
            then()
        }
    }

    private func dropLink() {
        timer?.cancel()
        timer = nil
        link?.invalidate()
        link = nil
    }

    @objc private func refreshed(_ link: CADisplayLink) {
        let measured = link.targetTimestamp - link.timestamp
        refresh = measured > 0.5 * nominal && measured < 1.5 * nominal ? measured : nominal
        ask(target: link.targetTimestamp)
    }

    /// The timer that ``ask(target:)`` sets again and again. A dispatch timer that hands over to the link's thread: a timer of
    /// that run loop did not fire between two callbacks.
    private func watchForOverdue(on loop: CFRunLoop) {
        nonisolated(unsafe) let loop = loop
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: DispatchQueue(label: "DELOS display link", qos: .userInteractive))
        timer.setEventHandler { [weak self] in
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                guard let self, self.timer != nil else { return }
                let now = CACurrentMediaTime()
                // The callback came after all while this was on its way
                if now - self.asked >= self.refresh { self.ask(target: now + self.refresh) }
            }
            CFRunLoopWakeUp(loop)
        }
        timer.schedule(deadline: .distantFuture)
        timer.resume()
        self.timer = timer
    }

    /// One refresh, whose picture is on the glass at `target` at the earliest.
    private func ask(target: Double) {
        asked = CACurrentMediaTime()
        timer?.schedule(deadline: .now() + max(0, target - asked) + Self.overdue, leeway: .microseconds(50))
        // Outside the callback's lock: it may wait, up to a second for a window that is not visible
        guard let drawable = layer.nextDrawable() else { return }
        drawable.addPresentedHandler { [self] shown in
            if shown.presentedTime > 0 { offsets.withLock { $0.add(shown.presentedTime - target) } }
        }
        let offset = offsets.withLock { $0.value } ?? 0
        thread.callback {
            handler(RefreshTick(presentation: target + max(0, offset), refresh: refresh, drawable: drawable, deadline: target))
        }
    }
}
#endif
