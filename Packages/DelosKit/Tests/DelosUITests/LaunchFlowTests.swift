import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// When a stream that starts really runs: the starts measured on the owner's devices, and the others there are (`LaunchFlowTest.kt`).
@Suite struct LaunchFlowTests {
    /// The renderer threw the first frames away before one was drawn: there is no picture to open into.
    @Test func droppedFramesAreNoPicture() {
        let dropped = VideoPresentationCounters(totalFrames: 3, droppedFrames: 3, accumulatedDelaySeconds: 0)
        #expect(!LaunchVideo(dropped, since: 0, source: .pc, size: .init(), asked: .init()).presented)
        let one = VideoPresentationCounters(totalFrames: 4, droppedFrames: 3, accumulatedDelaySeconds: 0)
        #expect(LaunchVideo(one, since: 0, source: .pc, size: .init(), asked: .init()).presented)
    }

    /// Handed to the display, and then its drawing failed or the drawable was skipped.
    @Test func aPictureHandedOverAndNotShownIsNoPicture() {
        var counters = VideoPresentationCounters(totalFrames: 1, droppedFrames: 1, accumulatedDelaySeconds: 0)
        var client = ClientTime()
        client.record(complete: 1, handedOver: 2)
        counters.client = client
        #expect(!LaunchVideo(counters, since: 0, source: .pc, size: .init(), asked: .init()).presented)
    }

    /// Asks as the launch scene does; when the tunnel may open, in ms, or nil.
    private func opens(_ video: (Int64) -> LaunchVideo) -> Int64? {
        var flow = LaunchFlow()
        return stride(from: Int64(0), through: 20_000, by: 8).first { flow.runs(at: $0, video($0)) }
    }

    private func shown(_ times: [Int64], _ now: Int64) -> Int { times.count { $0 <= now } }

    /// Pictures at [fps] from [from] until [to].
    private func run(_ from: Int64, _ fps: Int64, to: Int64 = 20_000) -> [Int64] {
        (0...).lazy.map { from + $0 * 1000 / fps }.prefix { $0 < to }
    }

    private func steady(_ times: [Int64], _ source: LaunchSource) -> Int64? {
        opens { now in LaunchVideo(presented: shown(times, now) > 0, shown: shown(times, now), source: source) }
    }

    /// One asked for 1080p that sends [first] lines and 1080 from [change] on.
    private func restarting(_ times: [Int64], first: Int = 1080, change: Int64 = 0) -> Int64? {
        opens { now in
            let lines = now < change ? first : 1080
            return LaunchVideo(presented: shown(times, now) > 0, shown: shown(times, now), source: .restarting,
                               size: .init(width: lines * 16 / 9, height: lines), asked: .init(width: 1920, height: 1080))
        }
    }

    private func expect(_ range: ClosedRange<Int64>, _ at: Int64?, _ location: SourceLocation = #_sourceLocation) {
        #expect(at.map(range.contains) == true, "\(String(describing: at)) is not in \(range)", sourceLocation: location)
    }

    @Test func oneThatRestartsOpensOnThePicturesAfterIt() {
        // 2560 × 1440, nothing for three seconds, then 1920 × 1080
        expect(3500...3780, restarting(run(0, 60, to: 65) + run(3500, 60), first: 1440, change: 3480))
        expect(3250...3530, restarting(run(3250, 60)))
        expect(3250...3530, restarting([0] + run(3250, 60)))
    }

    @Test func oneThatRunsAtOnceWaitsAQuarterOfASecond() {
        expect(250...280, restarting(run(0, 60)))
        // The size asked for came after 180 ms, without a gap
        expect(430...460, restarting(run(0, 60), first: 1440, change: 180))
        // It keeps a size of its own
        expect(1000...1040, restarting(run(0, 60), first: 1440, change: .max))
    }

    @Test func aBadNetworkOpensOnAFreshPictureAfterTheBound() {
        // A picture every 200 ms: never two without a gap
        expect(4000...4020, restarting(run(0, 5)))
        expect(1600...1620, steady(run(0, 5), .console))
        // Nothing fresh at the bound: the next one opens it
        expect(4700...4710, restarting([0, 700, 1500, 4700, 5600]))
    }

    @Test func aPCOpensWithItsThirdPictureOrATenthOfASecondLater() {
        expect(16...24, steady(run(0, 120), .pc))
        expect(33...40, steady(run(0, 60), .pc))
        expect(66...72, steady(run(0, 30), .pc))
        expect(100...104, steady([0], .pc))
    }

    @Test func aConsoleOpensWithItsThirdPictureInARow() {
        expect(33...40, steady(run(0, 60), .console))
        // Paused in the middle
        expect(700...740, steady([0, 16] + run(700, 60), .console))
    }

    @Test func withoutAPictureNothingOpensAndOneAloneIsNotWaitedForEver() {
        for source in [LaunchSource.pc, .console, .restarting] { #expect(steady([], source) == nil) }
        #expect(restarting([0]) == LaunchFlow.lastMs && steady([0], .console) == LaunchFlow.lastMs)
    }

    @Test func aCountReadInTheMiddleOfAChangeIsNoGap() {
        let times = run(0, 60)
        expect(250...280, opens { now in LaunchVideo(presented: true, shown: shown(times, now) + (now == 96 ? 60 : 0), source: .restarting) })
    }
}
