import Foundation
import Synchronization
import Testing
@testable import DelosCore

/// The app's own audio session changes, which the volume dial does not take for a volume key. Serialized: the changes are
/// one shared state, and a change of one test would end inside another's.
@Suite(.serialized) struct AudioSessionChangesTests {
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
        let posted = Mutex(0)
        let observer = NotificationCenter.default.addObserver(forName: AudioSessionChanges.endedNotification, object: nil,
                                                              queue: nil) { _ in posted.withLock { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        AudioSessionChanges.during {
            AudioSessionChanges.during {}
            AudioSessionChanges.notifications.sync {}
            #expect(posted.withLock { $0 } == 0)
        }
        AudioSessionChanges.notifications.sync {}
        #expect(posted.withLock { $0 } == 1)
    }

    /// The owner's iPad, 2026-12-12: the audio restarter activated the session under its lock while the main thread,
    /// stopping a console stream, waited for that lock; the end of the change waited for the volume dial's observer on the
    /// main queue, and the Disconnect hung until the system killed the app. Here the observer's queue is busy as the main
    /// thread was: the change must end without waiting for it.
    @Test func aChangeEndsWithoutWaitingForAnObserversQueue() {
        let busy = OperationQueue()
        busy.maxConcurrentOperationCount = 1
        let release = DispatchSemaphore(value: 0)
        // Bounded, so a regression fails the test after 5 s instead of hanging it
        busy.addOperation { _ = release.wait(timeout: .now() + 5) }
        let observer = NotificationCenter.default.addObserver(forName: AudioSessionChanges.endedNotification, object: nil,
                                                              queue: busy) { _ in }
        defer { NotificationCenter.default.removeObserver(observer) }
        let started = ContinuousClock.now
        AudioSessionChanges.during {}
        let waited = started.duration(to: .now)
        release.signal()
        #expect(waited < .seconds(1))
        // The end reaches the observer once its queue is free
        AudioSessionChanges.notifications.sync {}
    }
}
