import DelosInput

/// Who gets a swipe from the bottom edge of iPhone and iPad during a stream. The stream defers the system's edge gestures, so
/// the first swipe is the stream's (it opens the stream menu, ``StreamMenuSwipe``) and only a second one goes Home. But the
/// system defers nothing at the bottom edge while the home indicator hides itself (`prefersHomeIndicatorAutoHidden`): with it
/// hidden, a swipe up "from the bottom edge", as the hint says, left the stream for the Home Screen.
enum StreamEdgeGestures {
    /// Whether the home indicator hides itself: always outside a stream, and in a stream while a controller, a keyboard or the
    /// pointer plays. In a stream played by touch it stays, dimmed by the system (as Moonlight for iOS does).
    static func hidesHomeIndicator(streaming: Bool, kind: InputKind) -> Bool { !(streaming && kind == .touch) }
}
