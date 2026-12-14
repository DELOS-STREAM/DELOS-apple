import DelosCore
import Darwin
import Foundation
import Synchronization
import Testing
@testable import DelosMedia

/// 1 % low, the render latency's average / p95 / maximum, the Sharpen only cost and their rows (Android FrameTimesTest,
/// LatencyStagesTest, StreamStats.kt).
@Suite struct StreamStatisticsWindowsTests {
    @Test func theSlowestOnePercentSetsTheLow() {
        var times = FrameTimes()
        var now = 0.000001
        times.add(now)
        // 990 frames at 8 ms and 10 hitches of 50 ms: the slowest 1 % are the hitches
        for i in 0..<1000 {
            now += i % 100 == 0 ? 0.050 : 0.008
            times.add(now)
        }
        #expect(abs((times.onePercentLowFPS ?? 0) - 20) < 0.01)
    }

    @Test func stillPicturesAndFewFramesAreNoHitch() {
        var times = FrameTimes()
        #expect(times.onePercentLowFPS == nil)
        var now = 0.000001
        times.add(now)
        for i in 0..<200 {
            now += i == 100 ? 3 : 0.010
            times.add(now)
        }
        #expect(abs((times.onePercentLowFPS ?? 0) - 100) < 0.01)
    }

    @Test func theStageSummaryIsAverageNearestRankP95AndMaximum() {
        var stage = StageWindow()
        #expect(stage.summarize() == nil)
        for ms in 1...100 { stage.record(Double(ms) / 1000) }
        stage.record(-1)
        let summary = stage.summarize()
        #expect(summary?.count == 100)
        #expect(summary.map { abs($0.averageMilliseconds - 50.5) < 1e-9 } == true)
        #expect(summary.map { abs($0.p95Milliseconds - 95) < 1e-9 } == true)
        #expect(summary.map { abs($0.maximumMilliseconds - 100) < 1e-9 } == true)
        // The window starts empty again
        #expect(stage.summarize() == nil)
        #expect(StageWindow.percentileIndex(size: 1, fraction: 0.95) == 0)
        #expect(StageWindow.percentileIndex(size: 20, fraction: 0.95) == 18)
    }

    @Test func theSharpenMeterReportsThePassAndThePreparation() {
        var meter = SharpenMeter()
        #expect(meter.summarize() == nil)
        meter.record(passSeconds: 0.001, prepareSeconds: 0.0005)
        meter.record(passSeconds: 0.003, prepareSeconds: nil)
        let cost = meter.summarize()
        #expect(cost?.samples == 2)
        #expect(cost.map { abs($0.passAverageMilliseconds - 2) < 1e-9 && abs($0.passMaximumMilliseconds - 3) < 1e-9 } == true)
        #expect(cost.map { abs(($0.prepareAverageMilliseconds ?? 0) - 0.5) < 1e-9 } == true)
    }

    /// Android `StreamStatsMeasurementTest.receiveRateUsesVideoBytesAndJitterUsesCompleteFrameSpacing`.
    @Test func theReceiveRateCountsVideoBytesAndJitterTheSpacingOfCompleteFrames() throws {
        let video = VideoStatistics()
        video.configure(width: 1920, height: 1080, codec: "HEVC", now: 0)
        for (number, complete) in [(1, 100_000), (2, 110_000), (3, 122_000)] {
            video.record(frameNumber: UInt32(number), bytes: 10_000, hostLatencyTenths: 0, hdr: false, completeUs: UInt64(complete))
        }
        let s = try #require(video.sample(renderer: nil, roundTrip: nil, now: 1_000_000_000))
        #expect(abs(try #require(s.receiveMbps) - 0.24) < 1e-9)
        #expect(abs(try #require(s.jitterMilliseconds) - 1) < 1e-9)
        // A window without a complete frame has no rate and no jitter, not 0
        let empty = try #require(video.sample(renderer: nil, roundTrip: nil, now: 2_000_000_000))
        #expect(empty.receiveMbps == nil && empty.jitterMilliseconds == nil)
    }

    /// Android `StreamStatsMeasurementTest.anEchoedRenderTimeUsesTheCompositorEstimateOrNothing`, with Apple's real presented
    /// times: a time right at the hand-over is no presentation; a real one gives render and sync, and the trace's intervals.
    @Test func onlyARealPresentationReachesTheOverlaysStagesAndTrace() throws {
        let frames = AbFrames(pacing: .balanced, legacyPacing: false, fps: 60)
        _ = frames.drain(now: 0)
        frames.onReleased(sequence: 0, decodedAt: 0.011, releaseStart: 0.012, releaseEnd: 0.013)
        frames.onPresented(sequence: 0, at: 0.0125)
        let echoed = try #require(frames.drain(now: 0.1))
        #expect(echoed.renderSync == nil)
        #expect(abs(try #require(echoed.queue?.averageMilliseconds) - 1) < 1e-9)

        frames.onReleased(sequence: 1, decodedAt: 0.101, releaseStart: 0.102, releaseEnd: 0.103)
        frames.onPresented(sequence: 1, at: 0.106)
        frames.onReleased(sequence: 2, decodedAt: 0.181, releaseStart: 0.182, releaseEnd: 0.183)
        frames.onPresented(sequence: 2, at: 0.192)
        let shown = try #require(frames.drain(now: 0.2))
        #expect(abs(try #require(shown.renderSync?.averageMilliseconds) - 7) < 1e-9)
        #expect(frames.presentIntervals.count == 1)
        #expect(abs(frames.presentIntervals[0] - 86) < 1e-9)
        // A flush forgets the cadence: the next presentation starts a new trace
        frames.forgetPending()
        #expect(frames.presentIntervals.isEmpty)
    }

    /// The total latency's client part (#191): only a picture with a known complete time before its hand-over is a sample,
    /// and a window is the average per picture between two readings.
    @Test func theClientTimeCountsOnlyPicturesWithAKnownCompleteTime() throws {
        var client = ClientTime()
        client.record(complete: nil, handedOver: 1)
        // A complete time after the hand-over comes from another clock
        client.record(complete: 2, handedOver: 1.5)
        #expect(client.frames == 0)
        #expect(client.averageMilliseconds(since: ClientTime()) == nil)
        client.record(complete: 1, handedOver: 1.004)
        let earlier = client
        client.record(complete: 2, handedOver: 2.012)
        #expect(abs(try #require(client.averageMilliseconds(since: ClientTime())) - 8) < 1e-9)
        #expect(abs(try #require(client.averageMilliseconds(since: earlier)) - 12) < 1e-9)
        // No new picture, or a reading from another renderer (Picture in Picture switched), is no window
        #expect(client.averageMilliseconds(since: client) == nil)
        #expect(earlier.averageMilliseconds(since: client) == nil)
    }

    /// Android `statsJudder`: an interval of n frame times missed n − 1 opportunities.
    @Test func judderCountsMissedFrameOpportunitiesPerSecond() throws {
        let judder = try #require(StreamMeasurements.judder([16.7, 33.3, 16.7], fps: 60))
        #expect(abs(judder - 1000 / 66.7) < 1e-9)
        #expect(StreamMeasurements.judder([16.7], fps: 60) == nil)
        #expect(StreamMeasurements.judder([16.7, 16.7], fps: 0) == nil)
    }

    @Test func theRendererWindowsReachTheStatistics() {
        let video = VideoStatistics()
        video.configure(width: 1920, height: 1080, codec: "HEVC", now: 0)
        var counters = VideoPresentationCounters(totalFrames: 0, droppedFrames: 0, accumulatedDelaySeconds: 0)
        counters.gpuBusySkipped = 0
        _ = video.sample(renderer: counters, roundTrip: nil, now: 1_000_000_000)
        counters.totalFrames = 60
        counters.onePercentLowFPS = 55
        counters.renderLatency = StageSummary(count: 60, averageMilliseconds: 10, p95Milliseconds: 12, maximumMilliseconds: 14)
        counters.upscale = UpscalerSizes(mode: .pearl, internalWidth: 2560, internalHeight: 1440, presentationWidth: 2560, presentationHeight: 1440)
        counters.upscalingMilliseconds = 2
        counters.gpuBusySkipped = 6
        counters.vrr = true
        let stats = video.sample(renderer: counters, roundTrip: nil, now: 2_000_000_000)
        #expect(stats?.onePercentLowFPS == 55)
        #expect(stats?.renderLatency?.p95Milliseconds == 12)
        #expect(stats?.upscale?.internalWidth == 2560)
        #expect(stats?.upscalingMilliseconds == 2)
        #expect(stats?.gpuBusySkippedPerSecond == 6)
        #expect(stats?.vrr == true)
    }

    private func sampled() -> StreamStatistics {
        let video = VideoStatistics()
        video.configure(width: 1920, height: 1080, codec: "HEVC", now: 0)
        return video.sample(renderer: nil, roundTrip: nil, now: 1_000_000_000)!
    }
}

/// Reference frame invalidation and the receive thread's quality of service (Android MediaCodecHelper, latency_threads.c).
@Suite struct VideoOutputCapabilityTests {
    @Test func hevcAndAV1AskForReferenceFrameInvalidationLikeAndroid() async {
        let renderer = await DisplayLayerRenderer()
        let output = VideoOutput(renderer: renderer, supportedFormats: .h264)
        #expect(output.capabilities.contains(.directSubmit))
        #expect(output.capabilities.contains(.referenceFrameInvalidationHEVC))
        #expect(output.capabilities.contains(.referenceFrameInvalidationAV1))
        #expect(!output.capabilities.contains(.referenceFrameInvalidationAVC))
    }

    @Test func theReceiveThreadRunsUserInteractive() {
        // The core's receive thread is a plain thread (not one of a dispatch pool), as this one
        let qos = Mutex(QOS_CLASS_UNSPECIFIED)
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            VideoOutput.raiseCurrentThread()
            qos.withLock { $0 = qos_class_self() }
            done.signal()
        }
        thread.qualityOfService = .utility
        thread.start()
        done.wait()
        #expect(qos.withLock { $0 } == QOS_CLASS_USER_INTERACTIVE)
    }
}
