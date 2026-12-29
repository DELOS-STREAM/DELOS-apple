@testable import DelosMedia
import Testing

/// The rate a console's frames arrive at (Android `ArrivalRateTest`).
@Suite struct ArrivalRateTests {
    private struct Lehmer: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    /// A console's frames: they come at a rate, each up to `jitter` seconds early or late, and what the estimate says is watched.
    private struct Stream {
        var rate: ArrivalRate
        var jitter = 0.005
        var time = 1.0, last = 0.0
        var changes = 0
        var random = Lehmer(state: 62)

        init(_ setting: Int, jitter: Double = 0.005) { (rate, self.jitter) = (ArrivalRate(setting: setting), jitter) }

        mutating func play(_ fps: Double, _ seconds: Double) {
            let until = time + seconds
            while time < until {
                // Frames never overtake each other
                last = max(last + 0.000001, time + .random(in: -1...1, using: &random) * jitter)
                if rate.arrived(last) { changes += 1 }
                time += 1 / fps
            }
        }
    }

    private func plays(_ setting: Int, _ parts: (Double, Double)..., jitter: Double = 0.005) -> [Int] {
        var stream = Stream(setting, jitter: jitter)
        // Nothing comes at a rate of 0
        for (fps, seconds) in parts { if fps == 0 { stream.time += seconds } else { stream.play(fps, seconds) } }
        return [stream.rate.fps, stream.changes]
    }

    @Test func aSteadyRateThatIsTheSettingNeverChanges() {
        #expect(plays(60, (29.8, 3)) == [60, 0], "before enough frames came nothing is known")
        for rate in [60, 59.94] { #expect(plays(60, (rate, 600)) == [60, 0]) }
        for rate in [30, 29.8] { #expect(plays(30, (rate, 600)) == [30, 0]) }
    }

    @Test func aThirtyFPSGameUnderSixtyIsFoundOnceAndKept() {
        #expect(plays(60, (29.8, 12)) == [30, 1])
        #expect(plays(60, (29.8, 600)) == [30, 1])
        #expect(plays(60, (29.8, 600), jitter: 0.015) == [30, 1])
    }

    @Test func aLoadingScreenOrADipDoesNotCount() {
        #expect(plays(60, (60, 30), (30, 8), (60, 30)) == [60, 0])
        #expect(plays(60, (60, 10), (12, 60), (60, 10), (0, 20), (60, 10)) == [60, 0], "a slow loading screen, however long, and a stream that stands still")
        var dips = Stream(60)
        for _ in 0..<40 { dips.play(60, 3); dips.play(30, 3) }
        #expect(dips.rate.fps == 60 && dips.changes == 0, "short dips one after another do not add up")
        // And the other way: a stall in a 30 fps game, whose frames then come at once
        var stalls = Stream(60)
        stalls.play(29.8, 15)
        for _ in 0..<40 { stalls.play(29.8, 5.3); stalls.time += 0.3; stalls.play(300, 0.03) }
        #expect(stalls.rate.fps == 30 && stalls.changes == 1)
    }

    @Test func aGameBetweenTheTwoRatesIsPacedAsSixtyWhichDropsNothing() {
        for rate in [40.0, 50] { #expect(plays(60, (rate, 120)) == [60, 0]) }
        #expect(plays(60, (29.8, 15), (45, 3)) == [60, 2])
    }

    @Test func aChangeInTheMiddleIsFollowedUpFastAndDownSlowly() {
        #expect(plays(60, (60, 60), (29.8, 9)) == [60, 0])
        #expect(plays(60, (60, 60), (29.8, 12), (60, 1.6)) == [60, 2])
        #expect(plays(30, (60, 1.6)) == [60, 1], "more than the setting may come as well")
    }

    /// A 30 fps game under the setting of 60 on a 60 Hz display: Fast V-Sync locks on what arrives, and a PC's stream keeps what it asked for.
    @Test func theQueuePacesAConsoleByWhatArrives() {
        var console = FrameQueue<Int>(pacing: .fastVSync, fps: 60, followsArrivalRate: true), pc = FrameQueue<Int>(pacing: .fastVSync, fps: 60)
        for i in 0..<450 {
            let now = 1 + Double(i) / 29.8
            console.push(i, arrival: now)
            pc.push(i, arrival: now)
            _ = console.take(at: now + 1 / 60, refresh: 1 / 60, latest: now + 0.01)
            _ = pc.take(at: now + 1 / 60, refresh: 1 / 60, latest: now + 0.01)
        }
        #expect(console.pacedFPS == 30 && pc.pacedFPS == 60)
        console.retime(fps: 60)
        #expect(console.pacedFPS == 30, "the display's plan knows only the setting")
    }
}
