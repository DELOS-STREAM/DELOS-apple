import CoreMedia
import CoreVideo
import Foundation
import Synchronization
import Testing
@testable import DelosMedia

/// The replay harness: the fixtures' frames go into the Metal renderer's pipeline at times given by a list of arrival
/// times, on a virtual clock, against a virtual display. VideoToolbox really decodes every frame and Metal really draws
/// every refresh's picture (into an offscreen texture); only the clock and the display's refreshes are made up, so the
/// result does not depend on how busy the machine is.
struct PipelineRun {
    var shown: [MetalPipeline.PresentedFrame] = []
    var counters: VideoPresentationCounters?
    var pixels: (width: Int, height: Int, bytes: [UInt8])?
    /// The A/B measurement's figures when the run armed it.
    var ab: AbFrames?
    var intervals: [Double] { zip(shown, shown.dropFirst()).map { $1.presentation - $0.presentation } }
}

/// A clock the replay moves by hand.
final class VirtualClock: Sendable {
    private let value = Mutex(0.0)

    func set(_ time: Double) { value.withLock { $0 = time } }

    var reading: MetalPipeline.Clock { { [self] in value.withLock { $0 } } }
}

enum PipelineReplay {
    /// The display link calls back `lead` refreshes before the picture appears. `sources`: the frames' host times
    /// (seconds, whole microseconds) carried as the samples' presentation times; `deadline`: the display link's CPU
    /// deadline, seconds after the callback (none: the offscreen ticks have no deadline); `ab`: the debug A/B measurement;
    /// `options`: the stream's render options (frame generation); `switchTide`: DELOS Tide set to new settings while the
    /// stream runs, before the first callback at or after `at`.
    static func run(
        fixture: String, codec: VideoCodec, arrivals: [Double], pacing: FramePacing, fps: Int, display: VirtualDisplay,
        lead: Double = 1, sources: [Double]? = nil, deadline: Double? = nil, ab: StreamAb.Config = .off,
        options: VideoRenderOptions = VideoRenderOptions(), switchTide: (at: Double, to: FrameGenerationSettings)? = nil
    ) throws -> PipelineRun {
        let clock = VirtualClock()
        let pipeline = try #require(MetalPipeline(pacing: pacing, fps: fps, options: options, clock: clock.reading, ab: ab))
        defer { pipeline.invalidate() }
        // The per-frame figures' first window opens with the run
        _ = pipeline.abFrames.drain(now: 0)
        let shown = Mutex<[MetalPipeline.PresentedFrame]>([])
        pipeline.observePresented { frame in shown.withLock { $0.append(frame) } }
        var stream = try ReplayStream(fixture: fixture, codec: codec)
        var next = 0
        var tideSwitch = switchTide
        for tick in display.refreshes(in: (arrivals.first ?? 0)...((arrivals.last ?? 0) + 0.1)) {
            let callback = tick - lead * display.refresh
            if let change = tideSwitch, callback >= change.at {
                pipeline.setFrameGeneration(change.to)
                tideSwitch = nil
            }
            while next < arrivals.count, arrivals[next] <= callback {
                clock.set(arrivals[next])
                let hostTimeUs = sources.map { ModeledDeviceEnvelope.hostTimeUs($0[next]) }
                #expect(pipeline.enqueue(try stream.sample(next, hostTimeUs: hostTimeUs), completeAt: nil))
                // The decoded picture arrives on the virtual clock's time, not after it moved on
                pipeline.waitForDecodes()
                next += 1
            }
            clock.set(callback)
            pipeline.tick(RefreshTick(
                presentation: tick, refresh: display.refresh, drawable: nil, deadline: deadline.map { callback + $0 }))
        }
        return PipelineRun(
            shown: shown.withLock { $0 }, counters: pipeline.counters(), pixels: pipeline.offscreenPixels(), ab: pipeline.abFrames)
    }
}

/// The display layer as `AVSampleBufferDisplayLayer` documents itself, for the comparison: each frame gets the time
/// ``FramePacer`` gives it, the layer shows it at the first refresh at or after that time, and when the times of several
/// frames have passed it shows the newest and drops the others. A model, not a measurement: the layer's own presentation
/// cannot be observed without a display (a headless layer takes every frame and reports no lateness).
enum DisplayLayerModel {
    static func run(arrivals: [Double], pacing: FramePacing, fps: Int, display: VirtualDisplay) -> QueueRun {
        var pacer = FramePacer(pacing: pacing, fps: fps)
        var waiting: [(frame: Int, time: Double)] = []
        var run = QueueRun()
        var next = 0
        var shownOnce = false
        for tick in display.refreshes(in: (arrivals.first ?? 0)...((arrivals.last ?? 0) + 0.1)) {
            while next < arrivals.count, arrivals[next] <= tick - display.refresh {
                waiting.append((next, pacer.presentationTime(arrival: arrivals[next]) ?? arrivals[next]))
                run.counters.pushed += 1
                next += 1
            }
            run.counters.refreshes += 1
            guard let last = waiting.lastIndex(where: { $0.time <= tick }) else {
                if shownOnce { run.counters.repeatedRefreshes += 1 }
                continue
            }
            run.counters.dropped += last
            let frame = waiting[last]
            waiting.removeSubrange(0...last)
            run.counters.presented += 1
            run.counters.accumulatedLateness += tick - frame.time
            run.shown.append((frame.frame, frame.time, tick))
            shownOnce = true
        }
        return run
    }
}

@Suite struct MetalReplayTests {
    let refresh = 1.0 / 120

    /// Smoothest video shows every frame in turn (DELOS-android #173), so the pipeline's every decoded frame is on screen.
    @Test(arguments: ReplayStream.fixtures)
    func everyFixtureReplaysAt120FPSWithJitterThroughRealDecodingAndDrawing(name: String, codec: VideoCodec) throws {
        guard ReplayStream.isDecodable(codec) else { return }
        let arrivals = QueueReplay.arrivals(count: 240, fps: 120, jitter: 0.003)
        let display = VirtualDisplay(refresh: refresh, phase: 0.0021)
        let run = try PipelineReplay.run(
            fixture: name, codec: codec, arrivals: arrivals, pacing: .smoothness, fps: 120, display: display)
        // The pipeline shows what the queue alone would: decoding and drawing change nothing about the pacing
        let model = QueueReplay.run(arrivals: arrivals, pacing: .smoothness, fps: 120, display: display)
        #expect(run.shown.map(\.sequence) == model.shown.map(\.frame))
        #expect(zip(run.shown, model.shown).allSatisfy { abs($0.presentation - $1.presentation) < 1e-9 })
        // Everything was decoded and every frame is accounted for as shown or dropped
        let counters = try #require(run.counters)
        #expect(counters.decodedFrames == 240)
        #expect(counters.totalFrames == run.shown.count + counters.droppedFrames)
        #expect(counters.totalFrames == 240)
        #expect((counters.accumulatedDecodeSeconds ?? 0) > 0)
        // A picture was drawn: the pattern is not black
        let pixels = try #require(run.pixels)
        #expect(pixels.width == 64 && pixels.height == 64)
        #expect(pixels.bytes.reduce(0) { $0 + Int($1) } > 64 * 64 * 20)
        // Order is kept, and the intervals are one refresh for nearly every frame
        #expect(run.shown.map(\.sequence) == run.shown.map(\.sequence).sorted())
        let exact = run.intervals.filter { abs($0 - refresh) < 1e-9 }.count
        #expect(Double(exact) / Double(run.intervals.count) > 0.9)
    }

    @Test func aPictureThatIsNotAKeyFrameWaitsForOne() throws {
        let pipeline = try #require(MetalPipeline(pacing: .phaseLock, fps: 60))
        defer { pipeline.invalidate() }
        var stream = try ReplayStream(fixture: "frames.h264", codec: .h264)
        // The first sample of a stream sets its format, so it is made first
        let key = try stream.sample(0)
        let delta = try stream.sample(1)
        // Nothing to decode a P frame against yet: refused, so the host is asked for a key frame
        #expect(!pipeline.enqueue(delta, completeAt: nil))
        #expect(pipeline.enqueue(key, completeAt: nil))
        #expect(pipeline.enqueue(delta, completeAt: nil))
        pipeline.waitForDecodes()
        #expect(pipeline.counters().decodedFrames == 2)
        // After a flush (a new stream) it waits for a key frame again
        pipeline.flush()
        #expect(!pipeline.enqueue(delta, completeAt: nil))
    }

    @Test func aRefreshWithoutANewPictureDrawsNothing() throws {
        let clock = VirtualClock()
        let pipeline = try #require(MetalPipeline(pacing: .phaseLock, fps: 60, clock: clock.reading))
        defer { pipeline.invalidate() }
        let drawn = Mutex(0)
        pipeline.observePresented { _ in drawn.withLock { $0 += 1 } }
        var stream = try ReplayStream(fixture: "frames.h264", codec: .h264)
        clock.set(1)
        #expect(pipeline.enqueue(try stream.sample(0), completeAt: nil))
        pipeline.waitForDecodes()
        pipeline.tick(RefreshTick(presentation: 1.02, refresh: refresh, drawable: nil))
        pipeline.tick(RefreshTick(presentation: 1.03, refresh: refresh, drawable: nil))
        pipeline.tick(RefreshTick(presentation: 1.04, refresh: refresh, drawable: nil))
        #expect(drawn.withLock { $0 } == 1)
        let counters = pipeline.counters()
        #expect(counters.refreshes == 3)
        #expect(counters.repeatedRefreshes == 2)
        // The watchdog's reading (`presentationCounters`): one picture shown, none dropped
        #expect(counters.totalFrames == 1 && counters.droppedFrames == 0 && counters.decodedFrames == 1)
    }

    /// Leaving a stream whose decoder hangs (DELOS-apple#112): the stop's flush waits for the decoder, and the view that
    /// leaves its window meanwhile (`MetalRenderer.detached()` on the main thread) and the display link's callback it stops
    /// must not wait with it.
    @Test func aFlushThatWaitsForTheDecoderHoldsNeitherTheViewNorTheDisplayLink() throws {
        let pipeline = try #require(MetalPipeline(pacing: .phaseLock, fps: 60))
        var stream = try ReplayStream(fixture: "frames.h264", codec: .h264)
        let decoding = DispatchSemaphore(value: 0)
        let released = DispatchSemaphore(value: 0)
        pipeline.observeDecoded { _ in
            decoding.signal()
            released.wait()
        }
        #expect(pipeline.enqueue(try stream.sample(0), completeAt: nil))
        try #require(decoding.wait(timeout: .now() + 10) == .success)

        let flushed = DispatchSemaphore(value: 0)
        Thread {
            pipeline.flush()
            flushed.signal()
        }.start()
        #expect(flushed.wait(timeout: .now() + 0.2) == .timedOut, "the flush waits for the picture still decoding")

        let left = DispatchSemaphore(value: 0)
        let refresh = refresh
        Thread {
            pipeline.tick(RefreshTick(presentation: 1.02, refresh: refresh, drawable: nil))
            pipeline.endWaitingRefresh()
            left.signal()
        }.start()
        #expect(left.wait(timeout: .now() + 10) == .success, "the view waits for the decoder")

        released.signal()
        #expect(flushed.wait(timeout: .now() + 10) == .success)
        pipeline.observeDecoded(nil)
        pipeline.invalidate()
    }

    /// The total latency's client part (#191, Moonlight's way): from the frame complete until the drawing that shows it was
    /// committed for the display, no presentation estimate added; a refresh that shows the same picture again adds nothing.
    @Test func theClientTimeEndsWhenThePicturesDrawingIsCommitted() throws {
        let clock = VirtualClock()
        let pipeline = try #require(MetalPipeline(pacing: .phaseLock, fps: 60, clock: clock.reading))
        defer { pipeline.invalidate() }
        var stream = try ReplayStream(fixture: "frames.h264", codec: .h264)
        clock.set(1)
        #expect(pipeline.enqueue(try stream.sample(0), completeAt: 0.996))
        pipeline.waitForDecodes()
        clock.set(1.01)
        pipeline.tick(RefreshTick(presentation: 1.02, refresh: refresh, drawable: nil))
        clock.set(1.025)
        pipeline.tick(RefreshTick(presentation: 1.03, refresh: refresh, drawable: nil))
        let client = try #require(pipeline.counters().client)
        #expect(client.frames == 1)
        #expect(abs(client.seconds - 0.014) < 1e-9)
    }

    /// The owner's iPad: frame generation showed no generated frame with the late latch (Lowest latency, the default, and
    /// Balanced): every refresh without a new picture waited for the next one instead of drawing DELOS Tide's step. A 60 fps
    /// stream on a 120 Hz display gets one step between every two pictures, in every mode, and keeps all its pictures.
    @Test(arguments: [FramePacing.lowestLatency, .balanced, .smoothness])
    func frameGenerationFillsTheRefreshBetweenTwoPictures(pacing: FramePacing) throws {
        let arrivals = QueueReplay.arrivals(count: 120, fps: 60, jitter: 0.001)
        let display = VirtualDisplay(refresh: refresh, phase: 0.0021)
        let run = try PipelineReplay.run(
            fixture: "frames.h264", codec: .h264, arrivals: arrivals, pacing: pacing, fps: 60, display: display, deadline: refresh,
            options: VideoRenderOptions(frameGeneration: FrameGenerationSettings(enabled: true, multiplier: 2)))
        let counters = try #require(run.counters)
        #expect(counters.frameGeneration)
        #expect(counters.decodedFrames == 120)
        #expect(counters.droppedFrames <= 2)
        // Each generated step stands between two pictures: up to one per picture after the first
        #expect(counters.generatedFrames >= 110)
        #expect(counters.generatedFrames <= 119)
    }

    /// DELOS Tide switched while the stream runs takes effect at the next drawing without the switch waiting for the
    /// drawing thread: switched on half way, the second half gets its generated steps; switched off half way, the second
    /// half gets none. Every picture is still shown.
    @Test(arguments: [true, false])
    func frameGenerationSwitchedWhileStreamingTakesEffect(on: Bool) throws {
        let arrivals = QueueReplay.arrivals(count: 120, fps: 60, jitter: 0.001)
        let display = VirtualDisplay(refresh: refresh, phase: 0.0021)
        let run = try PipelineReplay.run(
            fixture: "frames.h264", codec: .h264, arrivals: arrivals, pacing: .lowestLatency, fps: 60, display: display,
            deadline: refresh, options: VideoRenderOptions(frameGeneration: FrameGenerationSettings(enabled: !on, multiplier: 2)),
            switchTide: (at: arrivals[60], to: FrameGenerationSettings(enabled: on, multiplier: 2)))
        let counters = try #require(run.counters)
        #expect(counters.decodedFrames == 120)
        #expect(counters.droppedFrames <= 2)
        // About one step between every two pictures of the half with DELOS Tide on (60 pictures)
        #expect(counters.generatedFrames >= 50)
        #expect(counters.generatedFrames <= 60)
    }

    // MARK: Comparison with the display layer

    /// The Metal renderer's queue against the display layer as modelled, for the same arrivals, over eight phases of the
    /// stream's clock against the display's (the two clocks drift, so every phase comes round). The numbers are printed;
    /// the assertions are the design's promises: no more dropped frames, no more judder (an interval that is not one
    /// refresh) and a frame on the glass no later than a refresh after the layer would show it. A frame can still be
    /// drawn half a refresh after the callback (Phase lock's and Balanced's late latch; the app measures that time).
    @Test(arguments: [0.001, 0.002, 0.003, 0.004], FramePacing.allCases)
    func theQueueDropsAndJuddersLessThanTheDisplayLayerModelOn120HzDisplays(jitter: Double, pacing: FramePacing) {
        let arrivals = QueueReplay.arrivals(count: 1200, fps: 120, jitter: jitter, seed: 11)
        let result = Self.compare(arrivals: arrivals, pacing: pacing, fps: 120, refresh: refresh, window: refresh / 2)
        print(result.row("120 fps on 120 Hz, jitter ±\(Int(jitter * 1000)) ms, \(pacing)"))
        #expect(result.metal.dropped <= result.layer.dropped)
        #expect(result.metal.judder <= result.layer.judder + 8)
        #expect(result.metal.glassMilliseconds <= result.layer.glassMilliseconds + refresh * 1000 + 0.01)
    }

    @Test(arguments: FramePacing.allCases)
    func aStreamWithStallsAndCatchUpBurstsIsNoWorseThanTheLayerModel(pacing: FramePacing) {
        var arrivals = QueueReplay.arrivals(count: 1200, fps: 120, jitter: 0.001, seed: 5)
        // Every 40th frame is held back 25 ms and delivered with the next two (a bunching router)
        for i in stride(from: 40, to: 1190, by: 40) {
            let release = arrivals[i + 2]
            for j in i...(i + 2) { arrivals[j] = release + Double(j - i) * 0.0001 }
        }
        let result = Self.compare(arrivals: arrivals, pacing: pacing, fps: 120, refresh: refresh, window: refresh / 2)
        print(result.row("120 fps on 120 Hz, bursts every 40 frames, \(pacing)"))
        #expect(result.metal.dropped <= result.layer.dropped + 8)
        #expect(result.metal.judder <= result.layer.judder + 8)
    }

    @Test(arguments: FramePacing.allCases)
    func a120FPSStreamOnA60HzDisplayShowsTheDisplaysRateAsTheLayerModelDoes(pacing: FramePacing) {
        let arrivals = QueueReplay.arrivals(count: 1200, fps: 120, jitter: 0.002, seed: 3)
        let result = Self.compare(arrivals: arrivals, pacing: pacing, fps: 120, refresh: 1.0 / 60, window: 1.0 / 120)
        print(result.row("120 fps on 60 Hz, jitter ±2 ms, \(pacing)"))
        // About half of the frames are shown, and a frame reaches the glass within a refresh of the model; Smoothest video
        // and Balanced with FPS limit show their frames in turn, so the faster stream keeps their queue (four frames) full
        #expect(abs(Double(result.metal.shown) - Double(result.layer.shown)) <= 8 * 24)
        let inTurn = pacing == .smoothness || pacing == .capFPS
        #expect(result.metal.glassMilliseconds <= result.layer.glassMilliseconds + (inTurn ? 4 : 1) * 1000.0 / 60 + 0.01)
    }

    struct Totals {
        var shown = 0
        var dropped = 0
        var judder = 0
        var lateSum = 0.0
        var glassSum = 0.0
        var intervals = 0
        var lateMilliseconds: Double { shown > 0 ? lateSum * 1000 / Double(shown) : 0 }
        /// From a frame's arrival (decoded) to the refresh that showed it, on average.
        var glassMilliseconds: Double { shown > 0 ? glassSum * 1000 / Double(shown) : 0 }

        mutating func add(_ run: QueueRun, arrivals: [Double], refresh: Double, fps: Int) {
            shown += run.counters.presented
            dropped += run.counters.dropped
            lateSum += run.counters.accumulatedLateness
            glassSum += run.shown.reduce(0) { $0 + $1.presentation - arrivals[$1.frame] }
            // Judder: an interval a refresh or more away from the cadence the stream and the display allow (the slower of
            // the two), a frame that stayed on screen too long or too short
            let ideal = max(refresh, 1.0 / Double(fps))
            judder += run.intervals.filter { abs($0 - ideal) > 0.5 * refresh }.count
            intervals += run.intervals.count
        }
    }

    struct Comparison {
        var metal = Totals()
        var layer = Totals()

        func row(_ label: String) -> String {
            func line(_ name: String, _ t: Totals) -> String {
                String(
                    format: "  %@ shown %5d dropped %4d judder %4d of %5d intervals, delay past its time %5.2f ms, arrival to glass %5.2f ms",
                    name, t.shown, t.dropped, t.judder, t.intervals, t.lateMilliseconds, t.glassMilliseconds)
            }
            return "REPLAY \(label)\n\(line("metal", metal))\n\(line("layer", layer))"
        }
    }

    /// `window`: how long after the callback a frame can still be drawn for its refresh (Balanced's late latch).
    static func compare(arrivals: [Double], pacing: FramePacing, fps: Int, refresh: Double, window: Double = 0) -> Comparison {
        var comparison = Comparison()
        for phase in 0..<8 {
            let display = VirtualDisplay(refresh: refresh, phase: Double(phase) * refresh / 8)
            comparison.metal.add(
                QueueReplay.run(arrivals: arrivals, pacing: pacing, fps: fps, display: display, window: window), arrivals: arrivals,
                refresh: refresh, fps: fps)
            comparison.layer.add(
                DisplayLayerModel.run(arrivals: arrivals, pacing: pacing, fps: fps, display: display), arrivals: arrivals,
                refresh: refresh, fps: fps)
        }
        return comparison
    }
}

/// Presentation receipts, not scheduled refreshes, drive the counters consumed by the FPS overlay and watchdog.
@Suite struct FramePresentationLedgerTests {
    @Test func submittedAndGPUCompletedAreNotPresented() throws {
        var ledger = FramePresentationLedger()
        let submitted = ledger.submitted(sequence: 7, due: 1.001, decodedAt: 1)
        let ticket = try #require(submitted)
        #expect(ledger.shown == 0)
        ledger.gpuCompleted(ticket: ticket, succeeded: true)
        #expect(ledger.shown == 0 && ledger.dropped == 0)
        let presented = ledger.complete(ticket: ticket, at: 1.025)
        let confirmed = try #require(presented)
        #expect(confirmed.sequence == 7 && confirmed.decodedAt == 1)
        #expect(ledger.shown == 1)
        #expect(abs(ledger.accumulatedDelay - 0.024) < 1e-12)
        #expect(ledger.complete(ticket: ticket, at: 1.03) == nil)
        #expect(ledger.shown == 1)
    }

    @Test(arguments: [false, true])
    func GPUErrorAndSkippedFeedbackResolveOneFrameOnly(feedbackFirst: Bool) throws {
        var ledger = FramePresentationLedger()
        let submitted = ledger.submitted(sequence: 0, due: 1, decodedAt: 1)
        let ticket = try #require(submitted)
        if feedbackFirst { #expect(ledger.complete(ticket: ticket, at: 0) == nil) }
        ledger.gpuCompleted(ticket: ticket, succeeded: false)
        #expect(ledger.complete(ticket: ticket, at: nil) == nil)
        #expect(ledger.shown == 0 && ledger.dropped == 1)
        #expect(ledger.inFlight == 0)
    }

    @Test func encodingFailuresAndAnimationRedrawsAreNotNewPictures() throws {
        var ledger = FramePresentationLedger()
        ledger.failedToEncode(newFrame: true)
        ledger.failedToEncode(newFrame: false)
        #expect(ledger.dropped == 1 && ledger.shown == 0)
        let ticket = ledger.submitted(sequence: 0, due: nil, decodedAt: 1)
        #expect(ticket == nil)
        ledger.gpuCompleted(ticket: ticket, succeeded: true)
        #expect(ledger.shown == 0 && ledger.dropped == 1)
    }

    @Test func aFlushDoesNotPretendOutstandingGPUWorkFinished() throws {
        var ledger = FramePresentationLedger()
        let firstTicket = ledger.submitted(sequence: 0, due: 1, decodedAt: 1)
        let first = try #require(firstTicket)
        let secondTicket = ledger.submitted(sequence: 1, due: 1.008, decodedAt: 1.008)
        let second = try #require(secondTicket)
        #expect(!ledger.canDraw)
        ledger.flush()
        #expect(!ledger.canDraw)
        #expect(ledger.complete(ticket: first, at: 1.025) == nil)
        ledger.gpuCompleted(ticket: first, succeeded: true)
        #expect(ledger.canDraw && ledger.inFlight == 1)
        ledger.gpuCompleted(ticket: second, succeeded: false)
        #expect(ledger.shown == 0 && ledger.dropped == 0 && ledger.inFlight == 0)
        let freshTicket = ledger.submitted(sequence: 2, due: 2, decodedAt: 2)
        let fresh = try #require(freshTicket)
        #expect(fresh != first && fresh != second)
        #expect(ledger.complete(ticket: fresh, at: 2.016)?.sequence == 2)
        #expect(ledger.shown == 1)
    }
}

@Suite struct FrameDrawingTimingTests {
    @Test func GPUCanFinishAfterTheCPUDeadlineWithoutMissingPresentation() {
        let timing = FrameDrawingTiming(callback: 1, presentation: 1.016, submissionDeadline: 1.008)
        #expect(!timing.submittedLate(at: 1.001))
        #expect(!timing.gpuFinishedLate(at: 1.012))
        #expect(timing.gpuFinishedLate(at: 1.017))
    }

    @Test func CPUSubmissionCanBeLateWhileGPUCompletionIsOnTime() {
        let timing = FrameDrawingTiming(callback: 1, presentation: 1.016, submissionDeadline: 1.008)
        #expect(timing.submittedLate(at: 1.009))
        #expect(!timing.gpuFinishedLate(at: 1.014))
        #expect(!timing.submittedLate(at: 1.008))
        #expect(!timing.gpuFinishedLate(at: 1.016))
        let unknown = FrameDrawingTiming(callback: 1, presentation: 1.016, submissionDeadline: nil)
        #expect(!unknown.submittedLate(at: 1.02))
        #expect(unknown.gpuFinishedLate(at: 1.02))
    }
}

@Suite struct MetalPresentationLifecycleTests {
    @Test(arguments: [false, true])
    func aFlushDiscardsOldPicturesAndInvalidationRefusesNewOnes(asynchronous: Bool) throws {
        let clock = VirtualClock()
        let pipeline = try #require(MetalPipeline(
            pacing: .phaseLock, fps: 120, options: VideoRenderOptions(asyncDecode: asynchronous), clock: clock.reading))
        defer { pipeline.invalidate() }
        var stream = try ReplayStream(fixture: "frames.hevc", codec: .hevc)
        let key = try stream.sample(0)
        let shown = Mutex<[Int]>([])
        pipeline.observePresented { frame in shown.withLock { $0.append(frame.sequence) } }
        clock.set(1)
        #expect(pipeline.enqueue(key, completeAt: nil))
        pipeline.waitForDecodes()
        pipeline.flush()
        pipeline.tick(RefreshTick(presentation: 1.016, refresh: 1.0 / 120, drawable: nil))
        #expect(pipeline.counters().totalFrames == 0)
        #expect(shown.withLock { $0 }.isEmpty)

        clock.set(2)
        #expect(pipeline.enqueue(key, completeAt: nil))
        pipeline.waitForDecodes()
        pipeline.tick(RefreshTick(presentation: 2.016, refresh: 1.0 / 120, drawable: nil))
        #expect(shown.withLock { $0 } == [1])
        let before = pipeline.counters()
        #expect(before.totalFrames == 1 && before.decodedFrames == 2)
        #expect(before.renderLatency == nil, "offscreen completion is not physical display latency")
        pipeline.invalidate()
        #expect(!pipeline.enqueue(key, completeAt: nil))
        pipeline.tick(RefreshTick(presentation: 2.024, refresh: 1.0 / 120, drawable: nil))
        #expect(pipeline.counters().totalFrames == before.totalFrames)
        #expect(shown.withLock { $0 } == [1])
    }
}
