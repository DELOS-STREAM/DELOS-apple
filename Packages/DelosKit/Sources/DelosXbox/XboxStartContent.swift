#if DELOS_XBOX
/// What the start screen's XBOX side has to show (XboxStartContent.kt). The row holds the consoles (and "Add console") alone; the cloud, once the
/// app offers it, has a place of its own (`cloud`), which takes no room without it.
package struct XboxStartContent: Equatable, Sendable {
    package enum Phase: Sendable {
        /// No account: the way to the sign-in.
        case setup
        /// Nothing to show yet: the kept sign-in is being read, or the first list is on its way.
        case loading
        /// The consoles, which may be none.
        case ready
    }

    package let phase: Phase
    package let consoles: [XboxEntry]
    package let cloud: Bool

    package init(_ state: XboxAccountState, kept: [XboxKept], cloud: Bool) {
        phase = if state.signedIn == false {
            // A sign-in that Microsoft ended leaves the consoles where they are, until the player signs in again or out
            state.failure == .signedOut && !kept.isEmpty ? .ready : .setup
        } else if kept.isEmpty, state.signedIn == nil || state.loading && state.listed == nil {
            .loading
        } else {
            // Consoles that are known are there at once, their states follow
            .ready
        }
        consoles = phase == .ready ? xboxEntries(kept, listed: state.listed, unreachable: state.unreachable) : []
        self.cloud = cloud
    }
}
#endif
