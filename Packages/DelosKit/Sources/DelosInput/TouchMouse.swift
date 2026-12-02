import DelosCore
import Foundation

/// The part of the window's height (top inclusive, bottom exclusive, pixels) where the open-the-menu swipe may start.
public struct SwipeZone: Equatable, Sendable {
    public var top: CGFloat
    public var bottom: CGFloat

    public init(top: CGFloat, bottom: CGFloat) {
        self.top = top
        self.bottom = bottom
    }
}

/// The swipe up that opens the stream menu (`StreamMenuSwipe` of DELOS for Android). It starts in a band above the bottom
/// edge, not at the edge itself: the strip the system keeps there for its own gesture (the home indicator) stays out of it.
public enum StreamMenuSwipe {
    /// The band's share of the window's height, and how far up from the start the swipe has to go.
    public static let band = 0.18
    public static let distance = 0.12
    /// A flat minimum for the strip at the edge, in points: a screen without a home indicator reports no inset.
    public static let minDeadEdge = 24.0

    /// The band in a window [height] pixels high whose bottom [gestureInset] pixels are the system's, with the strip at least
    /// [minDeadEdge] pixels.
    public static func zone(height: CGFloat, gestureInset: CGFloat, minDeadEdge: CGFloat) -> SwipeZone {
        let bottom = max(height - max(gestureInset, minDeadEdge), 0)
        return SwipeZone(top: min(height * (1 - band), bottom), bottom: bottom)
    }

    public static func starts(_ zone: SwipeZone, y: CGFloat) -> Bool { y >= zone.top && y < zone.bottom }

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

    /// A touch went down at [point].
    public mutating func began(_ id: Int, at point: CGPoint, zone: SwipeZone) -> Decision {
        down.insert(id)
        if down.count > 1 {
            candidate = nil
            return .pass
        }
        candidate = StreamMenuSwipe.starts(zone, y: point.y) ? id : nil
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
