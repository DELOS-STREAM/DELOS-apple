import Testing
@testable import DelosCore

/// The app's own audio session changes, which the volume dial does not take for a volume key.
@Suite struct AudioSessionChangesTests {
    @Test func theLastChangeIsNowWhileOneRunsAndItsEndAfterIt() throws {
        let later = ContinuousClock.now + .seconds(60)
        #expect(AudioSessionChanges.during { AudioSessionChanges.lastChange(at: later) } == later)
        let ended = try #require(AudioSessionChanges.lastChange(at: later))
        #expect(ended < later && ended <= ContinuousClock.now)
        // A change that fails ends too
        struct Failed: Error {}
        #expect(throws: Failed.self) { try AudioSessionChanges.during { throw Failed() } }
        #expect(AudioSessionChanges.lastChange(at: later).map { $0 >= ended && $0 < later } == true)
    }
}
