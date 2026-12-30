import DelosCore
import Foundation

/// The swipe up that opens the stream menu (`StreamMenuSwipe` of DELOS for Android). It starts in the band at the bottom of
/// the window, down to the edge itself. Android keeps a strip at the edge out of it, because its system takes a swipe that
/// starts there. iOS and iPadOS hand it to a stream that defers the system's gestures (``StreamEdgeGestures`` in DelosUI), and
/// "from the bottom edge" is what the hint says: with Android's strip such a swipe did nothing, and iPhone Duo's strip was
/// 34 points high.
public enum StreamMenuSwipe {
    /// The band's share of the window's height, and how far up from the start the swipe has to go.
    public static let band = 0.18
    public static let distance = 0.12

    /// Whether a touch that goes down at [y] of a window [height] pixels high starts in the band.
    public static func starts(y: CGFloat, height: CGFloat) -> Bool { height > 0 && y >= height * (1 - band) }

    /// Up by ``distance`` of the height from the start, and more up than sideways.
    public static func opens(start: CGPoint, now: CGPoint, height: CGFloat) -> Bool {
        let up = start.y - now.y
        return up >= height * distance && up > abs(now.x - start.x)
    }
}

/// The swipe up that opens the stream menu, as a gesture (`StreamMenuSwipeGesture` of DELOS for Android, issue #159): a touch
/// starting in the band still reaches the game in the chosen touchscreen mode; only a clear single-finger swipe up
/// ([StreamMenuSwipe.opens]) takes it over, opens the menu once and keeps the rest of that touch from the game. A second
/// finger ends the candidate, so a pinch or a two-finger gesture in the band is the game's.
public struct MenuSwipe: Sendable {
    public enum Decision: Sendable, Equatable {
        /// The touch goes to the game.
        case pass
        /// The swipe is recognized now: open the menu and cancel the touch at the game.
        case capture
        /// The touch belongs to the recognized swipe: nothing reaches the game.
        case consume
    }

    private var candidate: Int?
    private var start = CGPoint.zero
    private var captured: Int?
    private var down: Set<Int> = []

    public init() {}

    /// A touch went down at [point] of a window [height] pixels high. [starts]: whether the swipe may begin there, asked for the first finger only; nil:
    /// in the band (``StreamMenuSwipe/starts(y:height:)``).
    public mutating func began(_ id: Int, at point: CGPoint, height: CGFloat, starts: () -> Bool? = { nil }) -> Decision {
        down.insert(id)
        if down.count > 1 {
            candidate = nil
            return .pass
        }
        candidate = starts() ?? StreamMenuSwipe.starts(y: point.y, height: height) ? id : nil
        start = point
        return .pass
    }

    /// The touch moved to [point].
    public mutating func moved(_ id: Int, to point: CGPoint, height: CGFloat) -> Decision {
        if captured == id { return .consume }
        guard candidate == id, StreamMenuSwipe.opens(start: start, now: point, height: height) else { return .pass }
        candidate = nil
        captured = id
        return .capture
    }

    /// The touch ended or was cancelled.
    public mutating func ended(_ id: Int) -> Decision {
        down.remove(id)
        if candidate == id { candidate = nil }
        guard captured == id else { return .pass }
        captured = nil
        return .consume
    }
}
