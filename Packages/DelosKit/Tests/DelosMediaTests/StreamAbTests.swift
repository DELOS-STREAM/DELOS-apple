import Synchronization
import Testing
@testable import DelosMedia

/// The A/B measurement's switch and lines (Android `StreamAbTest`, `AbFramesTest`, `AbStatsTest`).
@Suite struct StreamAbTests {
    let off = StreamAb.Config.off

    @Test func noSwitchesChangeNothing() {
        #expect(StreamAb.parse(off, pacing: nil, framePacing: nil, seconds: nil) == nil)
    }

    @Test func aPacingModeAloneArmsTheMeasurementWithTheCurrentPresentation() {
        #expect(StreamAb.parse(off, pacing: nil, framePacing: "balanced", seconds: nil)
            == StreamAb.Config(armed: true, legacyPacing: false, framePacing: .balanced, seconds: 0))
    }

    @Test func theNewPresentationArmsTheMeasurementWithTheStoredPacing() {
        #expect(StreamAb.parse(off, pacing: "new", framePacing: nil, seconds: 60)
            == StreamAb.Config(armed: true, legacyPacing: false, framePacing: nil, seconds: 60))
    }

    @Test func aLaterLinkKeepsWhatItDoesNotName() throws {
        let new = try #require(StreamAb.parse(off, pacing: "new", framePacing: "smoothness", seconds: 30))
        #expect(StreamAb.parse(new, pacing: "legacy", framePacing: nil, seconds: nil)
            == StreamAb.Config(armed: true, legacyPacing: true, framePacing: .smoothness, seconds: 30))
    }

    @Test func offDisarmsEverything() throws {
        let armed = try #require(StreamAb.parse(off, pacing: "new", framePacing: "smoothness", seconds: 30))
        #expect(StreamAb.parse(armed, pacing: "off", framePacing: nil, seconds: nil) == off)
    }

    @Test func anUnknownValueIsIgnoredAsAWhole() {
        #expect(StreamAb.parse(off, pacing: "older", framePacing: nil, seconds: 30) == nil)
        #expect(StreamAb.parse(off, pacing: "new", framePacing: "fastest", seconds: 30) == nil)
    }

    @Test func storedPacingNamesAreRead() {
        #expect(StreamAb.parse(off, pacing: nil, framePacing: "latency", seconds: nil)?.framePacing == .lowestLatency)
        for pacing in FramePacing.allCases {
            #expect(StreamAb.parse(off, pacing: nil, framePacing: pacing.rawValue, seconds: nil)?.framePacing == pacing)
        }
    }

    @Test func aNegativeLengthMeansUntilTheUserEndsIt() {
        #expect(StreamAb.parse(off, pacing: "new", framePacing: nil, seconds: -5)?.seconds == 0)
    }

    @Test func theMeasurementIsOffUntilAsked() {
        // The test runner passes no ab_* switches
        #expect(StreamAb.current == off)
    }
}

@Suite struct AbFramesTests {
    func frames() -> AbFrames { AbFrames(pacing: .balanced, legacyPacing: false, fps: 60) }

    @Test func theFirstDrainOnlyStartsTheWindow() throws {
        let frames = frames()
        frames.onDecoded(decodeSeconds: 0.004)
        #expect(frames.drain(now: 0.01) == nil)
        let window = try #require(frames.drain(now: 1.01))
        #expect(abs(window.seconds - 1) < 1e-12)
        #expect(window.decoded == 0)
        #expect(window.decode == nil)
    }

    @Test func aDecodeTimeThatIsUnknownIsCountedNotMeasured() throws {
        let frames = frames()
        _ = frames.drain(now: 0)
        frames.onDecoded(decodeSeconds: 0.004)
        frames.onDecoded(decodeSeconds: 0.002)
        frames.onDecoded(decodeSeconds: nil)
        // A clock mix-up is no decode
        frames.onDecoded(decodeSeconds: 2)
        let window = try #require(frames.drain(now: 1))
        #expect(window.decoded == 4)
        #expect(window.decode?.count == 2)
        #expect(abs((window.decode?.averageMilliseconds ?? 0) - 3) < 1e-9)
    }

    @Test func aPresentationEndsTheFrameAndCountsTheUnshownOnesBeforeIt() throws {
        let frames = frames()
        _ = frames.drain(now: 0)
        frames.onReleased(sequence: 1, decodedAt: 0.014, releaseStart: 0.015, releaseEnd: 0.0155)
        frames.onReleased(sequence: 2, decodedAt: 0.020, releaseStart: 0.028, releaseEnd: 0.029)
        frames.onSkipped()
        frames.onPresented(sequence: 2, at: 0.036)
        // A presentation the window never drew is ignored
        frames.onPresented(sequence: 99, at: 0.040)
        let window = try #require(frames.drain(now: 1))
        #expect(window.released == 2)
        #expect(window.presented == 1)
        #expect(window.unshown == 1)
        #expect(window.skipped == 1)
        #expect(abs((window.frameWait?.averageMilliseconds ?? 0) - 4.5) < 1e-9)
        #expect(abs((window.handOff?.averageMilliseconds ?? 0) - 0.75) < 1e-9)
        #expect(abs((window.present?.averageMilliseconds ?? 0) - 8) < 1e-9)
        #expect(abs((window.toPresent?.averageMilliseconds ?? 0) - 16) < 1e-9)
        #expect(frames.droppedTotal == 2)
    }

    @Test func aFlushForgetsTheDrawnFrames() throws {
        let frames = frames()
        _ = frames.drain(now: 0)
        frames.onReleased(sequence: 1, decodedAt: 0.014, releaseStart: 0.015, releaseEnd: 0.015)
        frames.forgetPending()
        frames.onPresented(sequence: 1, at: 0.030)
        #expect(try #require(frames.drain(now: 1)).presented == 0)
    }

    @Test func aPresentedTimeAtTheHandOverIsNoPresentation() throws {
        let frames = frames()
        _ = frames.drain(now: 0)
        frames.onReleased(sequence: 1, decodedAt: 0.014, releaseStart: 0.015, releaseEnd: 0.015)
        frames.onPresented(sequence: 1, at: 0.0155)
        let window = try #require(frames.drain(now: 1))
        #expect(window.presented == 1)
        // Unavailable, so left out of the A/B lines, never written as 0
        #expect(window.present == nil)
        #expect(window.toPresent == nil)
        let values = AbRecorder.values(
            window, network: AbRecorder.Network(receivedFPS: 60), onePercentLowFPS: frames.onePercentLowFPS)
        #expect(values["presentMs"] == nil)
        #expect(values["toPresentMs"] == nil)
        #expect(values["onePercentLowFps"] == nil)
    }
}

@Suite struct AbStatsTests {
    func window(released: Int, frameWait: Double?, present: Double?) -> AbFrames.Window {
        AbFrames.Window(
            seconds: 1, decoded: released, released: released, skipped: 0, presented: present != nil ? released : 0, unshown: 0,
            decode: StageSummary(count: released, averageMilliseconds: 2, p95Milliseconds: 3, maximumMilliseconds: 4),
            handOff: StageSummary(count: released, averageMilliseconds: 0.1, p95Milliseconds: 0.2, maximumMilliseconds: 0.3),
            frameWait: frameWait.map { StageSummary(count: released, averageMilliseconds: $0, p95Milliseconds: $0 * 2, maximumMilliseconds: $0 * 3) },
            present: present.map { StageSummary(count: released, averageMilliseconds: $0, p95Milliseconds: $0, maximumMilliseconds: $0) },
            toPresent: present.map { StageSummary(count: released, averageMilliseconds: $0 + 5, p95Milliseconds: $0 + 6, maximumMilliseconds: $0 + 7) })
    }

    let network = AbRecorder.Network(receivedFPS: 60)

    @Test func aSampleEveryFiveWindowsLeavesOutWhatWasNotMeasured() {
        let lines = LineSink()
        let recorder = AbRecorder(streamFPS: 60, cpu: nil, log: lines.add)
        for i in 1...4 { recorder.window(window(released: 60, frameWait: 1, present: nil), network: network, onePercentLowFPS: 55, now: Double(i)) }
        #expect(lines.all.isEmpty)
        recorder.window(window(released: 60, frameWait: 3, present: nil), network: network, onePercentLowFPS: 55, now: 5)
        let line = lines.all.joined()
        #expect(lines.all.count == 1)
        #expect(line.hasPrefix("sample receivedFps=60.0 decodedFps=60.0 drawnFps=60.0 onePercentLowFps=55.0"))
        #expect(line.contains("frameWaitMs=1.40 frameWaitP95Ms=2.80"))
        for absent in ["presentMs", "rttMs", "lossPct", "cpuPct"] { #expect(!line.contains(absent), "\(absent)") }
        #expect(AbMetrics.line("x") == "[A/B apple] x")
    }

    @Test func theSummaryComesOnceWithDropsAndStalls() {
        let lines = LineSink()
        let recorder = AbRecorder(streamFPS: 60, cpu: nil, log: lines.add)
        recorder.summary(drops: 3, now: 1)
        #expect(lines.all.isEmpty, "nothing to summarise before a window")
        // One window draws under half the stream's rate: a stall
        recorder.window(window(released: 20, frameWait: 1, present: 8), network: network, onePercentLowFPS: nil, now: 2)
        for i in 3...6 { recorder.window(window(released: 60, frameWait: 1, present: 8), network: network, onePercentLowFPS: nil, now: Double(i)) }
        recorder.summary(drops: 3, now: 11)
        recorder.summary(drops: 4, now: 12)
        #expect(lines.all.count == 2)
        let summary = lines.all.last ?? ""
        #expect(summary.hasPrefix("summary duration=10.0s samples=1 drops=3 stalls=1"))
        #expect(summary.contains("presentMs.avg=8.00 presentMs.worst=8.00 toPresentMs.avg=13.0"))
        #expect(!summary.contains("onePercentLowFps"), "an unknown 1 % low is left out")
    }

    @Test func theNetworkFiguresAreKeptWhenKnown() {
        let values = AbRecorder.values(
            window(released: 60, frameWait: nil, present: nil),
            network: AbRecorder.Network(lossPercent: 0.5, rttMilliseconds: 4, rttVarianceMilliseconds: 1, hostMilliseconds: 2.5),
            onePercentLowFPS: 58)
        #expect(values["receivedFps"] == nil)
        #expect(values["frameWaitMs"] == nil)
        #expect(values["lossPct"] == 0.5)
        #expect(values["rttMs"] == 4)
        #expect(values["rttVarMs"] == 1)
        #expect(values["hostMs"] == 2.5)
    }

    @Test func theWorstSampleIsTheLowestRateAndTheHighestTime() {
        var summary = AbSummary()
        summary.add(["drawnFps": 60, "frameWaitMs": 1])
        summary.add(["drawnFps": 50, "frameWaitMs": 3])
        #expect(summary.worst("drawnFps") == 50)
        #expect(summary.worst("frameWaitMs") == 3)
        #expect(summary.average("frameWaitMs") == 2)
    }

    @Test func cpuUseIsTheProcessTimeOverTheWallTime() {
        #expect(ProcessCpu.percent(fromCPU: 0, toCPU: 1, from: 0, to: 2) == 50)
        #expect(ProcessCpu.percent(fromCPU: 0, toCPU: 1, from: 5, to: 5) == nil)
        var cpu = ProcessCpu(cpuSeconds: { 3 })
        #expect(cpu.sample(now: 1) == nil)
        #expect(cpu.sample(now: 2) == 0)
        #expect(ProcessCpu.ownCPUSeconds() ?? 0 > 0)
    }
}

/// Collects the recorder's lines.
final class LineSink: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    var add: @Sendable (String) -> Void { { [self] line in lines.withLock { $0.append(line) } } }
}
