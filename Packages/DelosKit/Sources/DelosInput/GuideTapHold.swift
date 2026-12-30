/// A controller's Home button as Guide from the press, released with the button (`GuideTapHold` of DELOS for Android): on a console, whose own button
/// it is, on a PC stream from the moment something else is used with it (Steam's Guide chords), and where the player recorded it for the stream menu. By
/// itself a PC's Home is decided by its length (``WindowsBackGesture``; owner, 2026-12-30, DELOS-android#341): a short press is a Guide pulse, a held one
/// Task View. Until then it was Guide from every press (DELOS-android#320). It never opens the stream menu: that opens with Select + Start pressed
/// together (``MenuShortcuts``).
///
/// Android's Back key of a handheld or a controller (the PC's Guide and Task View, a console's own button; owner, 2026-12-28) has no Apple
/// counterpart: GameController names Home, Menu, Options and Share (GCInputNames.h), no Back, and Options is Select. A PC's Back is
/// therefore a choice of the player's that takes Select (``WindowsBackGesture``), off until he makes it, and a console has none.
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
