#if os(macOS)
import Testing
@testable import DelosUI

@MainActor @Suite struct IdleTimerTests {
    /// Try again under a game's new id: the new stream's screen begins before the failed one's ends.
    @Test func aStreamThatReplacesAnotherKeepsTheScreenOn() {
        let failed = IdleTimer.hold()
        let next = IdleTimer.hold()
        IdleTimer.release(failed)
        #expect(IdleTimer.disabled)
        // Given back once
        IdleTimer.release(failed)
        #expect(IdleTimer.disabled)
        IdleTimer.release(next)
        #expect(!IdleTimer.disabled)
    }
}
#endif
