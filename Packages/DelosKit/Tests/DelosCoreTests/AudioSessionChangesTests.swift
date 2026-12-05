import Foundation
import Synchronization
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

    @Test func theEndIsPostedOnceWhenTheLastOfNestedChangesEnds() {
        let thread = Thread.current
        let posted = Mutex(0)
        let observer = NotificationCenter.default.addObserver(forName: AudioSessionChanges.endedNotification, object: nil,
                                                              queue: nil) { _ in if Thread.current == thread { posted.withLock { $0 += 1 } } }
        defer { NotificationCenter.default.removeObserver(observer) }
        AudioSessionChanges.during {
            AudioSessionChanges.during {}
            #expect(posted.withLock { $0 } == 0)
        }
        #expect(posted.withLock { $0 } == 1)
    }
}
