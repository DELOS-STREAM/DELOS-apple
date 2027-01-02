import Foundation

/// The presentation of Balanced, Smoothest video and Balanced with FPS limit (DELOS-android #173, Android
/// `RefreshRelease.java` and `MediaCodecDecoderRenderer.releaseAtRefresh`), for the display link's refreshes: the newest
/// decoded frame wins at each refresh and no frame waits in the app behind another.
///
/// Android releases each frame to SurfaceFlinger as it leaves the codec, aimed at a refresh by its render timestamp; here
/// the display link asks for a frame at each refresh, so the same rules decide at the refresh instead. A frame decoded
/// before a refresh is drawn is due for that refresh at once: no jitter buffer delays it.
///
/// Late latch: Android's compositor takes the newest frame just before the refresh, but the display link calls back one
/// or two refreshes earlier. Choosing at the callback made a frame that came a few milliseconds after it miss its refresh
/// and land next to the following frame: one skipped, one repeated (about 110 of 120 frames a second in Apple's iPad
/// jitter model, the look of DELOS-apple #9). So a Balanced refresh with no frame waiting at its callback keeps its
/// drawable and takes the next frame decoded before its latest drawing time (``FrameQueue/waitsForFrame(before:)``,
/// ``MetalPipeline``): 119.9 to 120 frames a second in the same model, 18 to 19 ms from arrival to the glass at the
/// median against 25 to 27 ms with the jitter buffer before #173.
///
/// - ``Policy/newest`` (Balanced): keep the stream cadence with one frame of slack (Android `RefreshRelease.java:97`,
///   DELOS-android #324). Early frames wait for their own refresh; only a burst more than one stream frame ahead
///   takes the waiting frame's refresh, and the waiting frame the free refresh before it, if the display has one
///   (``FrameQueue``; on Android it is dropped, the compositor already has it).
/// - ``Policy/inOrder`` (Smoothest video, Balanced with FPS limit): every frame is shown in turn, one per refresh, never
///   dropped (Android: timestamp 0). A backlog that persisted for ``backlogTrim`` (every frame shown had another waiting
///   behind it) is cut by one frame (Moonlight Qt's pacer drops a queue that never fell back the same way).
///
/// A struct without a clock: the caller passes the refresh's presentation time (seconds) and serializes the calls.
struct RefreshRelease: Sendable {
    enum Policy: Sendable {
        case newest
        case inOrder
    }

    /// How long every frame must have waited behind another before ``Policy/inOrder`` drops one (Android
    /// `RefreshRelease.BACKLOG_TRIM_NS`).
    static let backlogTrim = 0.5
    let policy: Policy
    private var lastTarget: Int64?
    private var cadence: Int64 = 0
    /// Since when every frame shown had another waiting behind it (``Policy/inOrder``); nil when the last one did not.
    private var backlogSince: Double?

    init(policy: Policy) {
        self.policy = policy
    }

    /// The policy of a pacing mode; nil for the modes this presentation does not cover (Phase lock, Fast V-Sync, Lowest
    /// latency, Warp).
    static func policy(for pacing: FramePacing) -> Policy? {
        switch pacing {
        case .balanced: .newest
        case .smoothness, .capFPS: .inOrder
        case .phaseLock, .fastVSync, .lowestLatency, .warp, .warp2: nil
        }
    }

    /// Android `RefreshRelease.java:93–129`: retain the exact cadence between refresh slots. `arrived`: when the frame really came,
    /// if `now` was moved to the refresh that decides; how far ahead it is counts from the first refresh it could have made, as on
    /// Android, which decides at the arrival. Counted from the later one, a burst left the picture a refresh late for good.
    mutating func target(now: Int64, grid: Int64, deadline: Int64, period: Int64, frameInterval: Int64, arrived: Int64? = nil)
        -> (time: Int64, replaces: Bool) {
        func floorDiv(_ value: Int64) -> Int64 {
            let quotient = value / period
            return value % period < 0 ? quotient - 1 : quotient
        }
        let next = grid - floorDiv(min(deadline, grid) - now) * period
        let first = arrived.map { min(next, grid - floorDiv(min(deadline, grid) - $0) * period) } ?? next
        let waiting = lastTarget.map { $0 > next - period / 2 } ?? false
        let target: Int64
        let desired = cadence + frameInterval
        if let lastTarget, frameInterval > 0 {
            let slot = grid + floorDiv(desired - grid + period / 2) * period
            if slot < next {
                target = next
            } else if slot - first > frameInterval + period / 2 {
                target = waiting ? lastTarget : next
            } else {
                target = slot
            }
        } else {
            target = waiting ? lastTarget ?? next : next
        }
        cadence = lastTarget != nil && frameInterval > 0 && abs(target - desired) <= period / 2 ? desired : target
        let replaces = waiting && target == lastTarget
        lastTarget = target
        return (target, replaces)
    }

    /// The in-order modes trim one frame after a standing half-second backlog.
    mutating func inOrderSkip(due: Int, at presentation: Double) -> Int {
        let backlog = due - 1
        guard backlog > 0 else {
            backlogSince = nil
            return 0
        }
        let since = backlogSince ?? presentation
        backlogSince = since
        guard presentation - since >= Self.backlogTrim else { return 0 }
        backlogSince = nil
        return 1
    }

    /// A flush or a new stream: no frame shown before counts any more.
    mutating func reset() {
        lastTarget = nil
        cadence = 0
        backlogSince = nil
    }
}
