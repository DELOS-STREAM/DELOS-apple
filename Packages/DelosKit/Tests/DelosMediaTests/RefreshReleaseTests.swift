import Testing
@testable import DelosMedia

/// DELOS-android #173's presentation on Apple (``RefreshRelease`` in ``FrameQueue``), the cases of Android's
/// `RefreshReleaseTest`, and the A/B measurement's figures through the real pipeline.
@Suite struct RefreshReleaseTests {
    let refresh = 1.0 / 120

    @Test func balancedShowsTheNewestDueFrameWithoutAJitterBuffer() {
        var queue = FrameQueue<Int>(pacing: .balanced, fps: 120)
        // Due at once, not a frame later
        #expect(queue.push(1, arrival: 1.000) == 1.000)
        queue.push(2, arrival: 1.003)
        // Both are due at the refresh: the newer one wins and nothing queues behind it
        #expect(queue.take(at: 1.003 + refresh, refresh: refresh)?.frame == 2)
        #expect(queue.counters.dropped == 1)
        #expect(queue.waiting == 0)
    }

    @Test func theCadenceRuleNeverHoldsTwoFramesInARow() {
        // 60 FPS on a 120 Hz display: at most one new frame per 80 % of 16.7 ms
        let minInterval = RefreshRelease.cadenceShare / 60
        var release = RefreshRelease(policy: .newest)
        #expect(release.select(due: 1, at: 1, minInterval: minInterval) == 0)
        // One refresh later is too early: held for the next refresh, the previous picture stays
        #expect(release.select(due: 1, at: 1 + refresh, minInterval: minInterval) == nil)
        // A newer frame that came meanwhile takes the held one's place
        #expect(release.select(due: 2, at: 1 + 2 * refresh, minInterval: minInterval) == 1)
        // After a held frame the next one is shown at the first refresh it makes: no steady extra refresh of delay
        #expect(release.select(due: 1, at: 1 + 3 * refresh, minInterval: minInterval) == 0)
        // Then the rule applies again
        #expect(release.select(due: 1, at: 1 + 4 * refresh, minInterval: minInterval) == nil)
    }

    @Test func sixtyFramesOnA120HzDisplayStayEvenUnderJitter() {
        // +-5 ms of jitter on 16.7 ms frames: without the rule two frames often land one refresh apart
        let arrivals = QueueReplay.arrivals(count: 600, fps: 60, jitter: 0.005)
        let display = VirtualDisplay(refresh: refresh, phase: 0.0013)
        let run = QueueReplay.run(arrivals: arrivals, pacing: .balanced, fps: 60, display: display)
        let newest = NewestWinsModel.run(arrivals: arrivals, display: display, lead: 1)
        func oneRefreshApart(_ intervals: [Double]) -> Int { intervals.filter { $0 < 1.5 * refresh }.count }
        #expect(oneRefreshApart(newest.intervals) > 40)
        // 91 against 124 in this run: the rule removes every one-refresh step but the one that ends a hold
        #expect(oneRefreshApart(run.intervals) < oneRefreshApart(newest.intervals))
        #expect(run.counters.dropped == 0)
        // A one-refresh step only ends a hold: never two in a row
        let steps = run.intervals.map { $0 < 1.5 * refresh }
        #expect(!zip(steps, steps.dropFirst()).contains { $0 && $1 })
        #expect(run.shown.map(\.frame) == run.shown.map(\.frame).sorted())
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
