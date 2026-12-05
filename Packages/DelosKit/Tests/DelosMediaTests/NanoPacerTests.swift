import Testing
@testable import DelosMedia

/// Fast V-Sync's pacer (Android `NanoPacerPolicyTest`, `NanoPacerLateFrameTest`) and its frames in ``FrameQueue``.
@Suite struct NanoPacerTests {
    @Test func locksOnAMatchingHighRateAndResetsWithoutARefreshRate() {
        var pacer = NanoPacer()
        var now = 1.0
        for _ in 0..<20 {
            now += 1.0 / 120
            pacer.update(streamFPS: 120, refreshHz: 119.88, now: now)
        }
        #expect(pacer.oneToOne)
        pacer.update(streamFPS: 120, refreshHz: 0, now: now + 1.0 / 120)
        #expect(!pacer.oneToOne)
    }

    @Test func aLowerFrameRateLocksAtTheStreamsRateOnAFasterDisplay() {
        var pacer = NanoPacer()
        var now = 1.0
        for _ in 0..<20 {
            now += 1.0 / 30
            pacer.update(streamFPS: 30, refreshHz: 120, now: now)
        }
        #expect(pacer.oneToOne)
        pacer.update(streamFPS: 30, refreshHz: .nan, now: now + 1.0 / 30)
        #expect(!pacer.oneToOne)
    }

    @Test func fastIrregularArrivalsDoNotEnablePacing() {
        var pacer = NanoPacer()
        var now = 1.0
        for _ in 0..<20 {
            now += 0.007
            pacer.update(streamFPS: 30, refreshHz: 120, now: now)
        }
        #expect(!pacer.oneToOne)
    }

    @Test func aFrameAFramePeriodLateIsShownAtOnceAfterAHitch() throws {
        let period = 1.0 / 60
        var pacer = NanoPacer()
        var now = 1.0
        for _ in 0..<20 {
            now += period
            pacer.update(streamFPS: 60, refreshHz: 60, now: now)
        }
        #expect(pacer.oneToOne)
        // A frame on time starts the time stamp to clock mapping
        now += 2 * period
        _ = pacer.target(timestamp: 0, now: now, replacesWaiting: false)
        // The next frame comes after a hitch of several periods
        now += 6 * period
        #expect(pacer.target(timestamp: period, now: now, replacesWaiting: false) == now)
    }

    @Test func lockedTargetsKeepAnEvenGridUnderJitter() throws {
        let period = 1.0 / 60
        var pacer = NanoPacer()
        var random = SeededRandom(seed: 3)
        var targets: [Double] = []
        for k in 0..<300 {
            let timestamp = 1 + Double(k) * period
            // Received with up to 1 ms of jitter, about as steady as the cadence detector needs at 60 Hz
            let now = timestamp + 0.002 + random.jitter(0.001)
            pacer.update(streamFPS: 60, refreshHz: 120, now: now)
            if let target = pacer.target(timestamp: timestamp, now: now, replacesWaiting: false) { targets.append(target) }
        }
        #expect(targets.count > 250)
        // Never two frames closer than a frame apart (phase stabilization)
        #expect(zip(targets, targets.dropFirst()).allSatisfy { $1 - $0 >= period - 1e-9 })
    }

    @Test func fastVSyncShowsAFrameThatStillWaitsReplacedByTheNewerOne() {
        var queue = FrameQueue<Int>(pacing: .fastVSync, fps: 60)
        let refresh = 1.0 / 60
        // The display's rate is learned from the refreshes; then a steady 60 FPS stream locks
        _ = queue.take(at: 0.5, refresh: refresh)
        var time = 1.0
        for frame in 0..<20 {
            time += refresh
            queue.push(frame, arrival: time)
            _ = queue.take(at: time + refresh, refresh: refresh, latest: time + refresh / 2)
        }
        // The last frame is shown, so nothing waits
        _ = queue.take(at: time + 2 * refresh, refresh: refresh, latest: time + 1)
        #expect(queue.waiting == 0)
        let dropped = queue.counters.dropped
        // Two frames before the next target: the older one is replaced, not shown late
        let first = queue.push(100, arrival: time + 0.001)
        let second = queue.push(101, arrival: time + 0.002)
        // Locked: the first one waits for its grid step, so the second takes its place and the same step
        #expect(first > time + 0.001)
        #expect(queue.counters.dropped == dropped + 1)
        #expect(queue.waiting == 1)
        #expect(second >= first)
        #expect(queue.take(at: second + refresh, refresh: refresh, latest: second)?.frame == 101)
    }

    @Test func fastVSyncIsOfferedInAndroidsPlace() {
        #expect(FramePacing(rawValue: "fast-vsync") == .fastVSync)
        #expect(RefreshRelease.policy(for: .fastVSync) == nil)
    }
}
