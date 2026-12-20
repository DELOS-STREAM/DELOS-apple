/// A controller's Home (Guide) button during a stream (`GuideTapHold` of DELOS for Android): Guide on the PC from the press,
/// a short press too, released with the button (``pressGuide(_:)``; owner, 2026-12-20, DELOS-android#320). It never opens
/// the stream menu: that opens with the stream menu buttons pressed together (``MenuShortcut``, Select + Start by default).
/// Android's tap/hold of Back has no Apple counterpart (no Apple controller reports Back apart from Select); the Windows Back
/// mode is ``WindowsBackGesture``.
///
/// Pure state with the caller's clock: ``GameInput`` feeds it the button's edges (one instance per controller) and does
/// what it returns.
public struct GuideTapHold: Sendable {
    /// How long a press must last to be a hold (Android `GuideTapHold.HOLD_MS`; the tutorial times the Deck's L4 with it).
    public static let holdMilliseconds: Int64 = 500

    /// What the caller does for an edge.
    public enum Action: Sendable, Equatable {
        /// Nothing now (the edge belongs to no press).
        case none
        /// Release Guide on the PC: the button came up.
        case guideUp
    }

    private var down = false
    private var guide = false

    public init() {}

    /// Whether Guide is pressed on the PC now.
    public var isGuideDown: Bool { guide }

    /// The button went down at [now] (milliseconds): returns whether Guide went down now (a repeat changes nothing).
    public mutating func pressGuide(_ now: Int64) -> Bool {
        guard !down else { return false }
        down = true
        guide = true
        return true
    }

    /// The button came up.
    public mutating func onUp() -> Action {
        guard down else { return .none }
        down = false
        guard guide else { return .none }
        guide = false
        return .guideUp
    }

    /// Forgets a press in progress (the controller went away, the stream stopped, the menu took the input); returns
    /// whether Guide was down.
    @discardableResult
    public mutating func reset() -> Bool {
        let wasGuide = guide
        down = false
        guide = false
        return wasGuide
    }
}
