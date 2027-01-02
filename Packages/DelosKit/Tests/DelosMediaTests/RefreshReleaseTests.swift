import Testing
@testable import DelosMedia

/// DELOS-android #173's presentation on Apple (``RefreshRelease`` in ``FrameQueue``), the cases of Android's
/// `RefreshReleaseTest`, and the A/B measurement's figures through the real pipeline.
@Suite struct RefreshReleaseTests {
    let refresh = 1.0 / 120

    @Test func earlyFrameWaitsAndOnlyTheBurstReplacesIt() {
        var release = RefreshRelease(policy: .newest)
        let ms: Int64 = 1_000_000
        func target(_ now: Int64) -> (time: Int64, replaces: Bool) {
            release.target(now: now, grid: 100 * ms, deadline: 94 * ms, period: 16 * ms, frameInterval: 13 * ms)
        }
        // Both early frames reach the first latch (the Android test uses a 96 ms latch).
        var queue = FrameQueue<Int>(pacing: .balanced, fps: 77)
        queue.push(1, arrival: 0.090)
        queue.push(2, arrival: 0.095)
        queue.push(3, arrival: 0.0955)
        #expect(queue.take(at: 0.1, refresh: 0.016, latest: 0.096)?.frame == 1)
        #expect(queue.take(at: 0.116, refresh: 0.016, latest: 0.112)?.frame == 3)
        #expect(queue.counters.dropped == 1)
        #expect(target(90 * ms).time == 100 * ms)
    }

    @Test(arguments: [
        [16_666_667, 16_666_667, 1, 2], [16_666_667, 16_666_667, 1, 5],
        [8_333_333, 8_333_333, 1, 3], [8_333_333, 16_666_667, 2, 5],
    ] as [[Int64]])
    func keepsCadenceWithOneFrameOfSlack(_ fixture: [Int64]) {
        let period = fixture[0], frame = fixture[1], refreshes = fixture[2], jitter = fixture[3]
        let ms: Int64 = 1_000_000
        var release = RefreshRelease(policy: .newest)
        var shown: Int64 = 0
        var restarts = 0
        for k: Int64 in 0..<600 {
            let jitterNs = Int64(Double(k * 7919 % 11 - 5) / 5 * Double(jitter * ms))
            let now = 200 * ms + k * frame + k * period / 600 + jitterNs
            let decision = release.target(now: now, grid: 100 * ms, deadline: 100 * ms - period * 6 / 10,
                                          period: period, frameInterval: frame)
            #expect(!decision.replaces)
            #expect(decision.time - now <= frame + period + period * 6 / 10 + ms)
            if shown != 0, abs(decision.time - shown - refreshes * period) > period / 2 { restarts += 1 }
            shown = decision.time
        }
        #expect(restarts <= 2)
    }

    /// 60 fps whose third frame is held up by the network until the fifth comes. `display`: refreshes a second.
    private static func burst(display: Double) -> (shown: [Int], dropped: Int, refreshes: [Int]) {
        var queue = FrameQueue<Int>(pacing: .balanced, fps: 60)
        let refresh = 1 / display
        var arrivals: [Double] = (0..<12).map { Double($0) / 60 }
        arrivals[2] = arrivals[4] - 0.002
        arrivals[3] = arrivals[2]
        var shown: [Int] = [], at: [Int] = [], next = 0
        for n in 0..<Int(display / 4) {
            let latest = Double(n) * refresh + 0.003
            while next < arrivals.count, arrivals[next] <= latest { queue.push(next, arrival: arrivals[next]); next += 1 }
            if let taken = queue.take(at: latest + refresh, refresh: refresh, latest: latest) { shown.append(taken.frame); at.append(n) }
        }
        return (shown, queue.counters.dropped, at)
    }

    @Test func aBurstLosesNoFrameWhileTheDisplayHasAFreeRefresh() {
        let fast = Self.burst(display: 120)
        #expect(fast.shown == Array(0..<12) && fast.dropped == 0)
        // And the picture is back in its own cadence: the last frames two refreshes apart, as soon as without the frame between
        let steps: [Int] = zip(fast.refreshes, fast.refreshes.dropFirst()).map { $1 - $0 }
        #expect(steps.suffix(5) == [2, 2, 2, 2, 2], "\(fast.refreshes)")
        // The stream's own rate leaves no refresh free
        #expect(Self.burst(display: 60).dropped > 0)
    }

    @Test func theInOrderModesShowEveryFrameInTurn() {
        for pacing in [FramePacing.smoothness, .capFPS] {
            var queue = FrameQueue<Int>(pacing: pacing, fps: 120, capacity: 6)
            for i in 0..<5 { queue.push(i, arrival: 1 + Double(i) * 0.0005) }
            for i in 0..<5 { #expect(queue.take(at: 2 + Double(i) * refresh, refresh: refresh)?.frame == i, "\(pacing)") }
            #expect(queue.counters.dropped == 0, "\(pacing)")
        }
    }

    @Test func aBacklogThatPersistsHalfASecondIsCutByOneFrame() {
        var queue = FrameQueue<Int>(pacing: .smoothness, fps: 120)
        queue.push(0, arrival: 1)
        var next = 1
        var cutAt: Int?
        for k in 0..<80 {
            let presentation = 1.01 + Double(k) * refresh
            queue.push(next, arrival: presentation - refresh / 2)
            next += 1
            _ = queue.take(at: presentation, refresh: refresh)
            if cutAt == nil, queue.counters.dropped > 0 { cutAt = k }
        }
        // One frame always waited behind the shown one; after half a second one frame is dropped, and then no more
        #expect(cutAt.map { Double($0) * refresh >= RefreshRelease.backlogTrim } == true)
        #expect(queue.counters.dropped == 1)
        #expect(queue.waiting == 0)
    }

    @Test func aBacklogThatClearsInTimeDropsNothing() {
        var queue = FrameQueue<Int>(pacing: .smoothness, fps: 120, capacity: 6)
        var time = 1.0, frame = 0
        for _ in 0..<2 {
            queue.push(frame, arrival: time); frame += 1
            for _ in 0..<40 {
                queue.push(frame, arrival: time); frame += 1
                time += refresh
                _ = queue.take(at: time, refresh: refresh)
            }
            // The queue runs empty; the next backlog starts its half second anew
            time += refresh
            _ = queue.take(at: time, refresh: refresh)
        }
        #expect(queue.counters.dropped == 0)
    }

    @Test func aFlushForgetsTheShownFrame() {
        var queue = FrameQueue<Int>(pacing: .balanced, fps: 60)
        queue.push(1, arrival: 1)
        #expect(queue.take(at: 1.01, refresh: refresh)?.frame == 1)
        queue.flush()
        queue.push(2, arrival: 1.012)
        // Without the flush the cadence rule would hold it a refresh
        #expect(queue.take(at: 1.01 + refresh, refresh: refresh)?.frame == 2)
    }

    @Test func theNewPresentationIsTheDefaultAndThePreviousOneStaysReachable() {
        var current = FrameQueue<Int>(pacing: .balanced, fps: 120)
        #expect(current.push(1, arrival: 1) == 1)
        #expect(!StreamAb.Config.off.legacyPacing)
        // `-ab_pacing legacy`: one frame of jitter buffer
        var legacy = FrameQueue<Int>(pacing: .balanced, fps: 120, legacy: true)
        #expect(legacy.push(1, arrival: 1) == 1 + refresh)
    }

    @Test func balancedLatchesLateAFrameDecodedAfterTheCallback() {
        // The callback comes two refreshes before the picture; a frame decoded 3 ms after it still makes that refresh
        let display = VirtualDisplay(refresh: refresh, phase: 0)
        let arrivals = (0..<120).map { 1 + Double($0) * refresh + 0.003 }
        let late = QueueReplay.run(arrivals: arrivals, pacing: .balanced, fps: 120, display: display, lead: 2, window: 0.006)
        let atCallback = QueueReplay.run(arrivals: arrivals, pacing: .balanced, fps: 120, display: display, lead: 2)
        func glass(_ run: QueueRun) -> Double {
            run.shown.reduce(0) { $0 + $1.presentation - arrivals[$1.frame] } / Double(run.shown.count)
        }
        #expect(late.counters.dropped == 0)
        #expect(abs(glass(atCallback) - glass(late) - refresh) < 1e-6)
    }

    @Test(arguments: ReplayStream.fixtures)
    func theABFiguresFollowEveryDecodedFrameThroughThePipeline(name: String, codec: VideoCodec) throws {
        guard ReplayStream.isDecodable(codec) else { return }
        let arrivals = QueueReplay.arrivals(count: 120, fps: 120, jitter: 0.002)
        let display = VirtualDisplay(refresh: refresh, phase: 0.0021)
        let ab = StreamAb.Config(armed: true, legacyPacing: false, framePacing: nil, seconds: 0)
        let run = try PipelineReplay.run(
            fixture: name, codec: codec, arrivals: arrivals, pacing: .balanced, fps: 120, display: display, ab: ab)
        let frames = try #require(run.ab)
        // The window opened as the run started (the replay's first drain) covers the whole run: every frame came back, and was drawn or skipped
        let window = try #require(frames.drain(now: 10))
        #expect(window.decoded == 120)
        #expect(window.released + window.skipped == 120)
        #expect(window.released == run.shown.count)
        #expect((window.decode?.averageMilliseconds ?? 0) >= 0)
        // Frames wait in the queue only until the next callback: less than a refresh
        #expect((window.frameWait?.maximumMilliseconds ?? .infinity) < refresh * 1000 + 1e-6)
        #expect(frames.droppedTotal == window.skipped)
    }
}

@Suite struct LegacyBalancedTests {
    /// Android's #173 fix (a held frame made the next one be held too, a steady extra refresh) does not apply to Apple's
    /// Balanced: its 0.9 rule is a continuous minimum after the previous frame's time, not a hold to a later refresh, so
    /// an early frame is moved by at most a tenth of a frame and the delay cannot build up.
    @Test func theNinetyPercentRuleAddsNoLastingDelayAt60FPSUnderJitter() {
        var pacer = FramePacer(pacing: .balanced, fps: 60)
        var random = SeededRandom(seed: 11)
        let interval = 1.0 / 60
        var added: [Double] = []
        for k in 0..<600 {
            let arrival = 1 + Double(k) * interval + random.jitter(0.005)
            let time = pacer.presentationTime(arrival: arrival) ?? arrival
            added.append(time - (arrival + interval))
        }
        #expect(added.allSatisfy { $0 >= -1e-12 && $0 <= 0.010 + 1e-9 })
        let first = added.prefix(100).reduce(0, +) / 100, last = added.suffix(100).reduce(0, +) / 100
        #expect(last <= first + 0.0005)
    }
}
