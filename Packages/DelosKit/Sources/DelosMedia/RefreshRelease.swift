import Foundation

/// The presentation of Balanced, Smoothest video and Balanced with FPS limit (DELOS-android #173, Android
/// `RefreshRelease.java` and `MediaCodecDecoderRenderer.releaseAtRefresh`), for the display link's refreshes: the newest
/// decoded frame wins at each refresh and no frame waits in the app behind another.
///
/// Android releases each frame to SurfaceFlinger as it leaves the codec, aimed at a refresh by its render timestamp; here
/// the display link asks for a frame at each refresh, so the same rules decide at the refresh instead. A frame decoded
/// before a refresh's callback (its latch deadline) is due for that refresh at once: no jitter buffer delays it.
///
/// On Apple it runs only when the debug A/B measurement asks for it (``StreamAb``, `-ab_pacing new`): in Apple's iPad
/// jitter model (`DeviceJitterReplayTests`) Balanced's newest-frame-wins shows about 110 of 120 frames a second, the
/// look the owner rejected on the iPad Pro M5 (DELOS-apple #9), so the default changes only after an iPad A/B.
///
/// - ``Policy/newest`` (Balanced): of the due frames the newest is shown and the older ones are dropped (Android: a newer
///   frame takes the refresh of the one still waiting, and the compositor shows only the newer). At most one new frame is
///   shown per 80 % of a stream frame (Android's old Choreographer rule), so a 60 FPS stream on a 120 Hz display keeps an
///   even cadence: a frame that would come too early waits for the refresh the rule allows. The rule never holds two
///   frames in a row: after a held frame the next one is shown at the first refresh it can make, so a hold cannot settle
///   into a steady extra refresh of delay.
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
    /// Timing noise between two refreshes that the 80 % rule ignores (Android `RefreshRelease.GRID_JITTER_NS`).
    static let gridJitter = 0.000_25
    /// Balanced shows at most one new frame per this share of a stream frame (Android `releaseAtRefresh`:
    /// `800_000_000L / refreshRate`).
    static let cadenceShare = 0.8

    let policy: Policy
    /// The presentation of the refresh that showed the last frame, nil after a reset.
    private var lastShown: Double?
    /// The last frame shown was held for a later refresh than the first it could make (the cadence rule).
    private var lastHeld = false
    /// A due frame is being held by the cadence rule (a newer one that arrives meanwhile takes its place and its hold).
    private var holding = false
    /// Since when every frame shown had another waiting behind it (``Policy/inOrder``); nil when the last one did not.
    private var backlogSince: Double?

    init(policy: Policy) {
        self.policy = policy
    }

    /// The policy of a pacing mode; nil for the modes this presentation does not cover (Phase lock, Warp).
    static func policy(for pacing: FramePacing) -> Policy? {
        switch pacing {
        case .balanced: .newest
        case .smoothness, .capFPS: .inOrder
        case .phaseLock, .warp, .warp2: nil
        }
    }

    /// `due` frames (oldest first, at least one) wait at the refresh shown at `presentation`: how many of the oldest to
    /// drop before the one shown, or nil when the cadence rule holds them for a later refresh. `minInterval` is Balanced's
    /// smallest step between two shown frames (``cadenceShare`` of a stream frame; 0: none).
    mutating func select(due: Int, at presentation: Double, minInterval: Double) -> Int? {
        switch policy {
        case .newest:
            if let lastShown, !lastHeld, minInterval > 0, presentation - lastShown < minInterval - Self.gridJitter {
                holding = true
                return nil
            }
            lastHeld = holding
            holding = false
            lastShown = presentation
            return due - 1
        case .inOrder:
            let backlog = due - 1
            guard backlog > 0 else {
                backlogSince = nil
                return 0
            }
            let since = backlogSince ?? presentation
            backlogSince = since
            guard presentation - since >= Self.backlogTrim else { return 0 }
            // One frame is dropped (the oldest: it is the one the display would show next); the next backlog starts its
            // half second anew
            backlogSince = nil
            return 1
        }
    }

    /// A flush or a new stream: no frame shown before counts any more.
    mutating func reset() {
        lastShown = nil
        lastHeld = false
        holding = false
        backlogSince = nil
    }
}
