import CoreMedia
import QuartzCore
import Synchronization
import Testing
@testable import DelosMedia

/// Counts the flushes the watchdog asks for; every frame is taken.
private final class FlushCountingRenderer: VideoRenderer {
    let flushes = Mutex(0)
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { true }
    func flush() { flushes.withLock { $0 += 1 } }
    var name: String { "FlushCounting" }
    func presentationCounters() async -> VideoPresentationCounters? { nil }
    @MainActor var hostLayer: CALayer { CALayer() }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}

/// A PlayStation stream at 60 fps in a still scene with DELOS Tide on (DELOS-android #276, iPad log 2026-12-13): every
/// second 60 frames arrive and are decoded, but each repeats the last picture, so Tide queues none and the shown count
/// stays put. `decodes`: whether the decoder still puts pictures out. Returns how many frames the watchdog refused (each
/// one a flush and a keyframe request) over `seconds`.
private func stillScene(seconds: Int, decodes: Bool) throws -> (refused: Int, flushes: Int) {
    let inner = FlushCountingRenderer()
    let watchdog = WatchdogVideoRenderer(renderer: inner)
    var sample: CMSampleBuffer?
    #expect(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
                                 formatDescription: nil, sampleCount: 0, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                 sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr)
    let frame = try #require(sample)
    var counters = VideoPresentationCounters(totalFrames: 301, droppedFrames: 0, accumulatedDelaySeconds: 0, decodedFrames: 301)
    var refused = 0
    for second in 0...seconds {
        for _ in 0..<60 where !watchdog.enqueue(frame, completeAt: nil) { refused += 1 }
        if decodes { counters.decodedFrames! += 60 }
        watchdog.observe(counters, now: UInt64(second) * 1_000_000_000)
    }
    return (refused, inner.flushes.withLock { $0 })
}

struct DecoderWatchdogTests {
    private struct Clock {
        var now: UInt64 = 0
        mutating func second() { now += 1_000_000_000 }
    }
    @Test func arrivingFramesWithoutAnyPresentationRequestRecoveryAfterFiveSeconds() {
        var clock = Clock(); var watchdog = DecoderWatchdog()
        #expect(watchdog.observe(arrivedFrames: 1, presentedFrames: 0, now: clock.now) == false)
        for i in 1...4 {
            clock.second()
            #expect(watchdog.observe(arrivedFrames: UInt64(i + 1), presentedFrames: 0, now: clock.now) == false)
        }
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 6, presentedFrames: 0, now: clock.now) == true)
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 7, presentedFrames: 0, now: clock.now) == false)
    }
    @Test func networkSilenceAndLaterFirstArrivalDoNotCountAsDecoderStall() {
        var clock = Clock(); var watchdog = DecoderWatchdog()
        #expect(watchdog.observe(arrivedFrames: 0, presentedFrames: 0, now: clock.now) == false)
        for _ in 0..<20 {
            clock.second()
            #expect(watchdog.observe(arrivedFrames: 0, presentedFrames: 0, now: clock.now) == false)
        }
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 1, presentedFrames: 0, now: clock.now) == false)
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 2, presentedFrames: 0, now: clock.now) == false)
    }
    @Test func actualPresentationProgressRestartsTheStallWindow() {
        var clock = Clock(); var watchdog = DecoderWatchdog()
        _ = watchdog.observe(arrivedFrames: 1, presentedFrames: 0, now: clock.now)
        for i in 1...4 {
            clock.second()
            #expect(watchdog.observe(arrivedFrames: UInt64(i + 1), presentedFrames: 0, now: clock.now) == false)
        }
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 6, presentedFrames: 1, now: clock.now) == false)
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 7, presentedFrames: 1, now: clock.now) == false)
        for i in 1...4 {
            clock.second()
            #expect(watchdog.observe(arrivedFrames: UInt64(i + 7), presentedFrames: 1, now: clock.now) == false)
        }
        clock.second()
        #expect(watchdog.observe(arrivedFrames: 12, presentedFrames: 1, now: clock.now) == true)
    }
    @Test func missingMetricsCounterResetAndClockRewindNeverInventProgressOrFailure() {
        var watchdog = DecoderWatchdog()
        _ = watchdog.observe(arrivedFrames: 1, presentedFrames: 0, now: 0)
        #expect(watchdog.observe(arrivedFrames: 100, presentedFrames: nil, now: 10_000_000_000) == false)
        #expect(watchdog.observe(arrivedFrames: 101, presentedFrames: 5, now: 11_000_000_000) == false)
        #expect(watchdog.observe(arrivedFrames: 102, presentedFrames: 0, now: 12_000_000_000) == false)
        #expect(watchdog.observe(arrivedFrames: 103, presentedFrames: 0, now: 1) == false)
        watchdog.reset()
        #expect(watchdog.observe(arrivedFrames: 1, presentedFrames: 0, now: 2) == false)
    }
    @Test func aStillSceneUnderFrameGenerationIsNotADecoderStall() throws {
        let still = try stillScene(seconds: 30, decodes: true)
        #expect(still.refused == 0)
        #expect(still.flushes == 0)
    }
    @Test func aDecoderThatPutsNothingOutIsStillFlushedForAKeyframe() throws {
        // Five seconds without progress, then the next frame is refused: the flush and one keyframe request
        let stuck = try stillScene(seconds: 7, decodes: false)
        #expect(stuck.refused == 1)
        #expect(stuck.flushes == 1)
    }
    @Test func progressCountsDecodedPicturesOnlyWhenTheRendererReportsThem() {
        #expect(DecoderWatchdog.progress(VideoPresentationCounters(totalFrames: 10, droppedFrames: 2, accumulatedDelaySeconds: 0)) == 8)
        #expect(DecoderWatchdog.progress(
            VideoPresentationCounters(totalFrames: 10, droppedFrames: 2, accumulatedDelaySeconds: 0, decodedFrames: 30)) == 38)
        #expect(DecoderWatchdog.progress(VideoPresentationCounters(totalFrames: 1, droppedFrames: 2, accumulatedDelaySeconds: 0)) == nil)
        #expect(DecoderWatchdog.progress(nil) == nil)
    }
    @Test func warpModesNeverAddClientPacingDelay() {
        for mode in [FramePacing.warp, .warp2] {
            var pacer = FramePacer(pacing: mode, fps: 480)
            #expect(pacer.presentationTime(arrival: 1) == nil)
            #expect(pacer.presentationTime(arrival: 1.0001) == nil)
        }
    }
}
