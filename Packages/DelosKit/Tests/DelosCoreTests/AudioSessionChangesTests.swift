import Testing
@testable import DelosCore

/// The app's own audio session changes, which the volume dial does not take for a volume key.
@Suite struct AudioSessionChangesTests {
    @Test func aVolumeReportBelongsToAChangeWhileItRunsAndHalfASecondAfter() throws {
        let inside = AudioSessionChanges.during { AudioSessionChanges.settling() }
        #expect(inside)
        let ended = ContinuousClock.now
        #expect(AudioSessionChanges.settling(at: ended + .milliseconds(400)))
        #expect(!AudioSessionChanges.settling(at: ended + .milliseconds(600)))
        // A change that fails ends too
        struct Failed: Error {}
        #expect(throws: Failed.self) { try AudioSessionChanges.during { throw Failed() } }
        #expect(!AudioSessionChanges.settling(at: ContinuousClock.now + .seconds(1)))
    }
}
