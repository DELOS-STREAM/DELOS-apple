import Foundation
import Synchronization
import Testing
@testable import DelosMedia

/// A display link that ends when the test says so.
private final class FakeTicker: RefreshTicking, Sendable {
    private let name: String
    private let log: Log
    private let ended = Mutex<(@Sendable () -> Void)?>(nil)

    final class Log: Sendable {
        private let lines = Mutex<[String]>([])
        func add(_ line: String) { lines.withLock { $0.append(line) } }
        var all: [String] { lines.withLock { $0 } }
    }

    init(_ name: String, _ log: Log) {
        self.name = name
        self.log = log
    }

    func start() { log.add("start \(name)") }
    func stop(then: @escaping @Sendable () -> Void) {
        log.add("stop \(name)")
        ended.withLock { $0 = then }
    }
    func end() {
        log.add("end \(name)")
        ended.withLock { $0.take() }?()
    }
}

@Suite struct RefreshTickerTests {
    @Test func theNextDisplayLinkStartsOnlyAfterTheOldOneIsGone() {
        let log = FakeTicker.Log(), slot = RefreshTickerSlot()
        let first = FakeTicker("a", log), second = FakeTicker("b", log)
        slot.replace(with: first)
        slot.replace(with: second)
        #expect(log.all == ["start a", "stop a"])
        first.end()
        #expect(log.all == ["start a", "stop a", "end a", "start b"])
    }

    @Test func aReplacementThatNeverRanIsLetGo() {
        let log = FakeTicker.Log(), slot = RefreshTickerSlot()
        let first = FakeTicker("a", log), second = FakeTicker("b", log), third = FakeTicker("c", log)
        slot.replace(with: first)
        slot.replace(with: second)
        slot.replace(with: third)
        first.end()
        #expect(log.all == ["start a", "stop a", "stop b", "end a", "start c"])
    }

    @Test func detachingWhileALinkLeavesStartsNothing() {
        let log = FakeTicker.Log(), slot = RefreshTickerSlot()
        let first = FakeTicker("a", log), second = FakeTicker("b", log), third = FakeTicker("c", log)
        slot.replace(with: first)
        slot.replace(with: second)
        slot.replace(with: nil)
        first.end()
        slot.replace(with: third)
        #expect(log.all == ["start a", "stop a", "stop b", "end a", "start c"])
    }

    /// The thread ends its link soon after the stop (it used to sleep up to 0.25 s first), and `then` comes after that.
    @Test func aStoppedThreadEndsItsLinkAtOnce() async {
        // The fastest of twenty: a busy Mac delays single ones, the sleep delayed all but the luckiest
        var fastest = Duration.seconds(9)
        for _ in 0..<20 {
            let thread = RefreshThread(), log = FakeTicker.Log()
            await withCheckedContinuation { attached in
                thread.start { _ in
                    attached.resume()
                    return { log.add("detached") }
                }
            }
            let asked = ContinuousClock.now
            await withCheckedContinuation { gone in
                thread.stop {
                    log.add("gone")
                    gone.resume()
                }
            }
            #expect(log.all == ["detached", "gone"])
            fastest = min(fastest, ContinuousClock.now - asked)
            thread.callback { log.add("callback after stop") }
            #expect(log.all.count == 2)
        }
        #expect(fastest < .milliseconds(5))
    }

    @Test func aThreadStoppedBeforeItStartsNeverRuns() async {
        let thread = RefreshThread(), log = FakeTicker.Log()
        thread.stop { log.add("gone") }
        thread.start { _ in
            log.add("attached")
            return {}
        }
        #expect(log.all == ["gone"])
    }

    #if os(macOS)
    @Test func theMacKeepsTheDisplayLinkUnlessDrawablesAreAskedFor() {
        func choose(_ pacing: FramePacing, tide: Bool = false, asked: Bool) -> MacPresentation {
            MacPresentation.choose(pacing: pacing, frameGeneration: tide, asksForDrawables: asked)
        }
        for pacing in FramePacing.allCases { #expect(choose(pacing, asked: false) == .displayLink) }
        #expect(choose(.lowestLatency, asked: true) == .drawable)
        #expect(choose(.lowestLatency, tide: true, asked: true) == .displayLink)
        #expect(choose(.balanced, asked: true) == .displayLink)
    }
    #endif
}
