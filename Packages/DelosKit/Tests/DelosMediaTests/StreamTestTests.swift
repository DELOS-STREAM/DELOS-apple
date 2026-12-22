import CoreMedia
import CoreVideo
import DelosCore
import Foundation
import QuartzCore
import Synchronization
import Testing
@testable import DelosMedia

/// The stream test's phases (Debug info's Stream test).
@Suite struct StreamTestPlanTests {
    let own = StreamTestSetup(framePacing: .lowestLatency, asyncDecode: false, renderer: .automatic)

    @Test func theFivePhasesChangeOneChoiceEachAndEndWithThePlayersOwn() {
        let phases = StreamTestPlan.phases(own: own)
        #expect(phases.map(\.kind) == [.own, .decoding, .pacing, .system, .again])
        #expect(phases[0].setup == own)
        #expect(phases[1].setup == StreamTestSetup(framePacing: .lowestLatency, asyncDecode: true, renderer: .automatic))
        #expect(phases[2].setup == StreamTestSetup(framePacing: .balanced, asyncDecode: false, renderer: .automatic))
        #expect(phases[3].setup == StreamTestSetup(framePacing: .lowestLatency, asyncDecode: false, renderer: .layer))
        #expect(phases[4].setup == own)
    }

    @Test func aPlayerWithBalancedComparesLowestLatency() {
        let phases = StreamTestPlan.phases(own: StreamTestSetup(framePacing: .balanced, asyncDecode: true, renderer: .metal))
        #expect(phases[1].setup.asyncDecode == false)
        #expect(phases[2].setup.framePacing == .lowestLatency)
    }

    @Test func aPhaseThatWouldRunLikeAnEarlierOneIsLeftOut() {
        // The system decodes already: neither asynchronous decoding nor the system phase would change anything
        let layer = StreamTestPlan.phases(own: StreamTestSetup(framePacing: .lowestLatency, asyncDecode: false, renderer: .layer))
        #expect(layer.map(\.kind) == [.own, .pacing, .again])
        // PyroWave has a decoder of its own
        #expect(StreamTestPlan.phases(own: own, pyroWave: true).map(\.kind) == [.own, .pacing, .system, .again])
    }
}

@Suite struct StreamTestProbeTests {
    /// A 60 fps stream through `probe` from `start` for `seconds`: each frame decodes in 8 ms and is shown 4 ms later, but
    /// for what `late` adds to frame i.
    func play(_ probe: StreamTestProbe, from start: Double, seconds: Double, late: (Int) -> Double = { _ in 0 }) {
        for i in 0..<Int(seconds * 60) {
            let time = start + Double(i) / 60
            probe.received(number: i + 1, hostUs: UInt64(i) * 16_667, complete: time, handed: time, bytes: 100_000, keyFrame: i == 0)
            let source = Double(UInt64(i) * 16_667) / 1_000_000
            probe.decoded(sourceTime: source, seconds: 0.008, at: time + 0.008)
            probe.displayed(sourceTime: source, at: time + 0.012 + late(i))
        }
    }

    @Test func aWindowCountsThePicturesAndTheirLongestIntervals() throws {
        let probe = StreamTestProbe(fps: 60)
        play(probe, from: 10, seconds: 1) { $0 == 30 ? 0.040 : 0 }
        probe.waiting(1)
        probe.waiting(3)
        probe.decodeFailed()
        probe.drawn(gpuSeconds: 0.002)
        probe.drawn(gpuSeconds: 0.004)
        let window = probe.drain()
        #expect(window.displayed == 60)
        #expect(window.stutters == 1)
        #expect(abs(try #require(window.longestGap) - (1.0 / 60 + 0.040)) < 1e-9)
        #expect(abs(try #require(window.longestArrival) - 1.0 / 60) < 1e-9)
        #expect(window.waiting == StreamTestProbe.Count(average: 2, maximum: 3))
        #expect(window.decoding == StreamTestProbe.Count(average: 1, maximum: 1))
        #expect(window.failures == 1)
        #expect(abs(try #require(window.gpuSeconds) - 0.003) < 1e-12)
        #expect(probe.drain() == StreamTestProbe.Window())
    }

    @Test func aDecoderThatFallsBehindShowsAGrowingBacklog() {
        let probe = StreamTestProbe(fps: 60)
        for i in 0..<10 { probe.received(number: i, hostUs: UInt64(i), complete: nil, handed: Double(i), bytes: 1, keyFrame: false) }
        #expect(probe.drain().decoding == nil, "nothing came back yet: a system renderer never says")
        probe.decoded(sourceTime: 0, seconds: 0.01, at: 10)
        probe.received(number: 10, hostUs: 10, complete: nil, handed: 10, bytes: 1, keyFrame: false)
        #expect(probe.drain().decoding == StreamTestProbe.Count(average: 10, maximum: 10))
    }

    @Test func anIntervalUnderTheLimitAndAnEvenHalvedRateAreNoStutter() {
        let probe = StreamTestProbe(fps: 60)
        probe.dump(from: 0)
        for i in 0..<30 { probe.displayed(sourceTime: nil, at: Double(i) / 30) }
        probe.displayed(sourceTime: nil, at: 29.0 / 30 + 2.49 / 60)
        #expect(probe.drain().stutters == 0)
        #expect(probe.takeDump(now: 100) == nil)
    }

    @Test func aStutterIsWrittenDownWithTheFramesAroundItOnceTheyHaveCome() throws {
        let probe = StreamTestProbe(fps: 60)
        probe.dump(from: 0)
        play(probe, from: 10, seconds: 3) { $0 == 90 ? 0.050 : 0 }
        let stutter = 10 + 90.0 / 60 + 0.062
        #expect(probe.takeDump(now: stutter + 0.4) == nil)
        let dump = try #require(probe.takeDump(now: stutter + 0.6))
        guard case .gap(let gap) = dump.reason else {
            Issue.record("not a gap: \(dump.reason)")
            return
        }
        #expect(abs(gap - (1.0 / 60 + 0.050)) < 1e-9)
        #expect(dump.frames[dump.trigger].number == 91)
        let first = try #require(dump.frames.first), last = try #require(dump.frames.last)
        #expect(first.handed >= stutter - 1 && first.handed < stutter - 0.9)
        #expect(last.handed <= stutter + 0.5 && last.handed > stutter + 0.4)
        #expect(probe.takeDump(now: stutter + 1) == nil, "once")
    }

    @Test func aFastStreamHasNoLongerDumps() throws {
        let probe = StreamTestProbe(fps: 120)
        probe.dump(from: 0)
        for i in 0..<360 {
            let time = Double(i) / 120
            probe.received(number: i, hostUs: UInt64(i), complete: time, handed: time, bytes: 1, keyFrame: false)
            probe.displayed(sourceTime: Double(i) / 1_000_000, at: time + (i == 200 ? 0.03 : 0))
        }
        let dump = try #require(probe.takeDump(now: 3))
        #expect(dump.frames.count == StreamTestProbe.framesBefore + 1 + StreamTestProbe.framesAfter)
        #expect(dump.trigger == StreamTestProbe.framesBefore)
    }

    @Test func aSlowDecodeTriggersToo() throws {
        let probe = StreamTestProbe(fps: 60)
        probe.dump(from: 0)
        probe.received(number: 7, hostUs: 5, complete: 1, handed: 1, bytes: 1, keyFrame: false)
        probe.decoded(sourceTime: 0.000005, seconds: 0.050, at: 1.050)
        #expect(probe.takeDump(now: 9) == nil, "50 ms is the limit, not over it")
        probe.received(number: 8, hostUs: 6, complete: 2, handed: 2, bytes: 1, keyFrame: false)
        probe.decoded(sourceTime: 0.000006, seconds: 0.081, at: 2.081)
        #expect(try #require(probe.takeDump(now: 9)).reason == .decode(0.081))
    }

    @Test func atMostThreeDumpsFiveSecondsApartAndNoneBeforeTheStart() {
        let probe = StreamTestProbe(fps: 60)
        probe.received(number: 0, hostUs: 0, complete: 0, handed: 0, bytes: 1, keyFrame: true)
        var dumps: [Double] = []
        probe.dump(from: 4)
        // A stutter every second
        for second in 0..<40 {
            probe.displayed(sourceTime: nil, at: Double(second))
            if let dump = probe.takeDump(now: Double(second) + 0.9) { dumps.append(dump.at) }
        }
        #expect(dumps == [4, 9, 14])
    }

    @Test func aProbeThatStoppedRecordsNothing() {
        let probe = StreamTestProbe(fps: 60)
        probe.dump(from: 0)
        probe.stop()
        play(probe, from: 1, seconds: 1) { $0 == 30 ? 0.040 : 0 }
        probe.waiting(1)
        probe.decodeFailed()
        probe.drawn(gpuSeconds: 1)
        #expect(probe.drain() == StreamTestProbe.Window())
        #expect(probe.takeDump(now: 10) == nil)
    }
}

@Suite struct StreamTestRecorderTests {
    let phase = StreamTestPhase(
        kind: .decoding, setup: StreamTestSetup(framePacing: .lowestLatency, asyncDecode: true, renderer: .automatic))

    func recorder(_ lines: LineSink) -> StreamTestRecorder {
        StreamTestRecorder(
            phase: phase, number: 2, of: 5, fps: 60, cpu: nil, memory: { 312.4 }, heat: { .fair }, write: lines.add)
    }

    func reading(rendering: Double? = nil) -> StreamStatistics {
        var reading = StreamStatistics(
            width: 3840, height: 2160, codec: "HEVC", hdr: true, incomingFPS: 59.94, renderingFPS: rendering,
            bandwidthKiBPerSecond: 12_000, lostFramesPercent: 0, networkMilliseconds: 3, networkVarianceMilliseconds: 1,
            hostMinimumMilliseconds: 3, hostMaximumMilliseconds: 6, hostAverageMilliseconds: 4.25, presentationDelayMilliseconds: nil,
            videoPackets: 0, fecPackets: 0)
        reading.receiveMbps = 98.31
        reading.repeatedRefreshesPerSecond = 2
        reading.lateRefreshesPerSecond = 1
        reading.audio = AudioPlaybackState(channels: 6, path: .engine, spatial: false, delayMilliseconds: 52)
        return reading
    }

    func frames(released: Int = 58) -> AbFrames.Window {
        AbFrames.Window(
            seconds: 1, decoded: 60, released: released, skipped: 2, presented: 57, unshown: 0,
            decode: StageSummary(count: 60, averageMilliseconds: 8.12, p95Milliseconds: 12, maximumMilliseconds: 30.4), handOff: nil,
            frameWait: StageSummary(count: 58, averageMilliseconds: 4, p95Milliseconds: 9.06, maximumMilliseconds: 11), present: nil,
            toPresent: StageSummary(count: 57, averageMilliseconds: 21, p95Milliseconds: 25, maximumMilliseconds: 30))
    }

    @Test func aLineASecondFromThePhasesBeginOn() {
        let lines = LineSink()
        let recorder = recorder(lines)
        recorder.window(reading(), frames: frames(), presents: true, audio: nil, now: 99)
        #expect(lines.all.isEmpty, "the phase has not begun")
        recorder.begin(facts: "codec=HEVC", now: 100)
        recorder.begin(facts: "again", now: 101)
        #expect(lines.all == ["phase 2/5 decoding pacing=latency async=on choice=automatic codec=HEVC"])
        recorder.window(reading(), frames: frames(), presents: true, audio: (3, 100, 0), now: 100.4)
        #expect(lines.all.count == 1, "this window began before the phase")
        recorder.window(reading(), frames: frames(), presents: true, audio: (5, 148, 0), now: 101.4)
        #expect(lines.all.last == "2/5 t=1 rx=60 mbps=98 loss=0 rtt=3/1 host=4.2 dec=60 decms=8.1/12/30 fail=0 draw=58 show=57 "
            + "skip=2 late=1 rep=2 fw=4/9.1 stut=0 heat=1 mem=312 au=2/48/0 lead=52")
    }

    @Test func aStillPictureIsCountedSoThePhasesAreNotCompared() throws {
        let lines = LineSink()
        let recorder = recorder(lines)
        recorder.begin(facts: "", bitrateKbps: 100_000, now: 0)
        for second in 1...10 {
            var reading = reading()
            if second > 7 { reading.receiveMbps = 4 }
            recorder.window(reading, frames: frames(), presents: true, audio: nil, now: Double(second))
        }
        let result = try #require(recorder.finish(now: 10))
        #expect(result.contains(" still=3 "), "\(result)")
    }

    @Test func whatTheVideoLayerCannotTellIsLeftOut() throws {
        let lines = LineSink()
        let recorder = recorder(lines)
        recorder.begin(facts: "", now: 0)
        for second in 1...2 { recorder.window(reading(), frames: frames(), presents: false, audio: nil, now: Double(second)) }
        let line = try #require(lines.all.last)
        for absent in [" show=", " late=", " gpu=", " cpu=", " au=", " wait=", " busy=", " gap="] {
            #expect(!line.contains(absent), "\(absent)")
        }
        #expect(line.contains(" draw=58 skip=2 rep=2 "))
    }

    @Test func theSystemsRendererSaysWhatItWasHandedAndWhatItShowed() throws {
        let lines = LineSink()
        let recorder = recorder(lines)
        recorder.begin(facts: "", now: 0)
        recorder.window(reading(), frames: nil, presents: false, audio: nil, now: 1)
        for i in 0..<60 { recorder.probe.displayed(sourceTime: nil, at: 1 + Double(i) / 60) }
        recorder.window(reading(rendering: 59), frames: nil, presents: false, audio: nil, now: 2)
        let line = try #require(lines.all.last)
        #expect(line.contains(" draw=60 show=59 "))
        for absent in [" dec=", " decms=", " fail=", " fw=", " skip="] { #expect(!line.contains(absent), "\(absent)") }
    }

    @Test func theSummaryLeavesTheFirstSecondsOutAndCountsTheStalls() throws {
        let lines = LineSink()
        let recorder = recorder(lines)
        recorder.begin(facts: "", now: 0)
        for second in 1...10 {
            // The launch scene's arrival disturbs the first seconds; second 7 stalls
            recorder.window(
                reading(), frames: frames(released: second < 5 ? 10 : second == 7 ? 20 : 60), presents: true, audio: (second, 0, 0),
                now: Double(second))
        }
        let result = try #require(recorder.finish(now: 10))
        let summary = try #require(lines.all.last)
        #expect(summary.hasPrefix("summary 2/5 decoding seconds=10 windows=6 stalls=1 dumps=0 rx=59.9(59.9) mbps=98.3(98.3) "))
        // Rates and times are averages with the worst second, events are totals
        #expect(summary.contains(" draw=53.3(20) ") && summary.contains(" skip=12(2) ") && summary.contains(" au=6(1)/0(0)/0(0) "))
        #expect(result.hasPrefix("result 2/5 decoding pacing=latency async=on choice=automatic windows=6 stalls=1 rx=59.9 "))
        #expect(!result.contains("rtt="))
        #expect(recorder.finish(now: 11) == nil)
        let count = lines.all.count
        recorder.window(reading(), frames: frames(), presents: true, audio: nil, now: 12)
        #expect(lines.all.count == count, "the phase is over")
    }

    @Test func aPhaseThatNeverBeganHasNoLines() {
        let lines = LineSink()
        #expect(recorder(lines).finish() == nil)
        #expect(lines.all.isEmpty)
    }

    @Test func aDumpTellsEachFramesWay() {
        func frame(_ number: Int, host: UInt64, at time: Double, decoded: Double?, shown: Double?, key: Bool = false) -> StreamTestProbe.Frame {
            StreamTestProbe.Frame(
                number: number, hostUs: host, complete: time, handed: time + 0.001, decoded: decoded.map { time + $0 },
                displayed: shown.map { time + $0 }, bytes: 204_800, keyFrame: key)
        }
        let dump = StreamTestProbe.Dump(reason: .gap(0.0583), at: 1, frames: [
            frame(10, host: 1_000_000, at: 5, decoded: 0.009, shown: 0.012, key: true),
            frame(11, host: 1_016_667, at: 5.0164, decoded: 0.009, shown: nil),
            frame(14, host: 1_066_667, at: 5.0664, decoded: 0.071, shown: 0.075),
            frame(15, host: 1_083_333, at: 5.0830, decoded: nil, shown: nil),
        ], trigger: 2)
        #expect(StreamTestRecorder.text(dump) == "gap=58.3 first=10 frames=4 host,rx,hand,dec,show,KiB: "
            + "0,0,1,8,3,200K;17,16,1,8,-,200;!2 50,50,1,70,4,200*;16,17,1,-,-,200")
    }

    @Test func numbersAreShort() {
        #expect([0, 0.004, 0.25, 9.96, 60, 59.94, 149.6].map { StreamTestRecorder.number($0) } == ["0", "0", "0.25", "10", "60", "59.9", "150"])
        #expect([0.25, 9.94, 59.94].map { StreamTestRecorder.number($0, wholeFrom: 10) } == ["0.25", "9.9", "60"])
    }

    @Test func theAppsMemoryIsKnown() throws {
        #expect(try #require(ProcessMemory.megabytes()) > 1)
    }
}

/// The renderer that is replaced between the phases.
@MainActor
@Suite struct SwitchableVideoRendererTests {
    @Test func theNextRendererTakesOverTheDisplayTheSizeAndTheMenusChanges() throws {
        let first = DisplayLayerRenderer(pacing: .lowestLatency, fps: 60), second = DisplayLayerRenderer(pacing: .balanced, fps: 60)
        let renderer = SwitchableVideoRenderer(first)
        let layer = renderer.hostLayer
        #expect(first.hostLayer.superlayer === layer)
        #expect(renderer.displayText == nil)
        renderer.resize(to: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2)
        _ = renderer.attached(to: .builtIn(width: 3840, height: 2160, maxFramesPerSecond: 60, television: true))
        renderer.setUpscaler(UpscalerSettings(enabled: true, sharpness: 40))
        renderer.replace(with: second)
        #expect(renderer.hostLayer === layer, "the video view keeps its layer")
        #expect(first.hostLayer.superlayer == nil && second.hostLayer.superlayer === layer)
        #expect(second.hostLayer.frame == CGRect(x: 0, y: 0, width: 1920, height: 1080))
        #expect(second.upscalerSettings == UpscalerSettings(enabled: true, sharpness: 40))
        #expect(renderer.displayText == "3840x2160/60Hz")
    }

    @Test func thePicturesGoToTheRendererThatIsThereNow() {
        let first = CountingFlushes(), second = CountingFlushes()
        let renderer = SwitchableVideoRenderer(first)
        renderer.flush()
        renderer.replace(with: second)
        renderer.flush()
        renderer.flush()
        #expect(first.flushes.load(ordering: .relaxed) == 1 && second.flushes.load(ordering: .relaxed) == 2)
    }

    /// The whole way of a frame: ``VideoOutput``'s hand-over, VideoToolbox, the refresh that draws it.
    @Test func aPipelineRecordsItsFramesOnlyWithAProbe() throws {
        let probe = StreamTestProbe(fps: 60)
        for probe in [probe, nil] {
            guard let pipeline = MetalPipeline(pacing: .lowestLatency, fps: 60, perf: nil, ab: .off, probe: probe) else { return }
            for i in 0..<3 {
                let source = Double(i) / 60, now = CACurrentMediaTime()
                probe?.received(
                    number: i, hostUs: UInt64((source * 1_000_000).rounded()), complete: now, handed: now, bytes: 1000, keyFrame: true)
                #expect(pipeline.enqueue(decoded: try picture(), sourceTime: source, decodeSeconds: 0.002, completeAt: now))
                pipeline.tick(RefreshTick(presentation: CACurrentMediaTime() + 0.016, refresh: 1.0 / 60, drawable: nil))
            }
            pipeline.invalidate()
        }
        let window = probe.drain()
        #expect(window.displayed == 3)
        #expect(window.decoding == StreamTestProbe.Count(average: 1, maximum: 1))
        #expect((window.gpuSeconds ?? 0) > 0)
    }

    private func picture() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any](), kCVPixelBufferMetalCompatibilityKey: true] as [CFString: Any]
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes as CFDictionary, &buffer)
        return try #require(buffer)
    }
}

private final class CountingFlushes: VideoRenderer {
    let flushes = Atomic<Int>(0)
    private nonisolated(unsafe) let layer = CALayer()
    var name: String { "counting" }
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { true }
    func flush() { flushes.wrappingAdd(1, ordering: .relaxed) }
    func presentationCounters() async -> VideoPresentationCounters? { nil }
    @MainActor var hostLayer: CALayer { layer }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}
