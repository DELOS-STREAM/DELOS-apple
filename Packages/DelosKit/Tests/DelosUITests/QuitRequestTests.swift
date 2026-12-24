import Foundation
import Synchronization
import Testing
@testable import DelosUI

@Suite struct QuitRequestTests {
    private struct Refused: Error {}

    @Test func thePCIsAskedAgainUntilItAccepts() async {
        let asked = Mutex(0)
        let quit = await QuitRequest.send(pause: .milliseconds(1)) {
            if asked.withLock({ $0 += 1; return $0 }) < 3 { throw Refused() }
        }
        #expect(quit)
        #expect(asked.withLock { $0 } == 3)
    }

    @Test func aPCThatKeepsRefusingIsAskedTwelveTimes() async {
        let asked = Mutex(0)
        let quit = await QuitRequest.send(pause: .milliseconds(1)) {
            asked.withLock { $0 += 1 }
            throw Refused()
        }
        #expect(!quit)
        #expect(asked.withLock { $0 } == 12)
    }

    /// The next stream waits for this one: no request starts after the limit.
    @Test func noRequestStartsAfterTheLimit() async {
        let asked = Mutex(0)
        let quit = await QuitRequest.send(pause: .milliseconds(1), limit: .zero) {
            asked.withLock { $0 += 1 }
            throw Refused()
        }
        #expect(!quit)
        #expect(asked.withLock { $0 } == 1)
        #expect(QuitRequest.limit < StreamStops.patience)
    }
}
