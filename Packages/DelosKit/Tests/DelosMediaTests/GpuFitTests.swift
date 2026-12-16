import Foundation
import Testing
@testable import DelosMedia

/// The rule behind DELOS Pearl's and DELOS Tide's green, yellow and red, with the Odin's measured passes (Android `GpuFitTest`).
@Suite struct GpuFitTests {
    private let odin = GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1)

    private func pearl(_ cost: GpuFit.Cost, baseMs: Double, fps: Double) -> GpuFit.Fit {
        GpuFit.fit(GpuFit.pearlLoad(cost, baseMs: baseMs, fps: fps))
    }

    private func tide(_ cost: GpuFit.Cost, fps: Double, refreshHz: Double, multiplier: Int, pearl: Bool) -> GpuFit.Fit {
        GpuFit.fit(GpuFit.tideLoad(cost, baseMs: 0, fps: fps, refreshHz: refreshHz, multiplier: multiplier, pearl: pearl))
    }

    @Test func pearlFitsSixtyButNotOneHundredTwentyFps() {
        #expect(pearl(odin, baseMs: 0, fps: 60) == .fits)
        #expect(pearl(odin, baseMs: 0, fps: 120) == .tooSlow)
    }

    @Test func workBetweenFourFifthsAndAWholeFrameIsOnTheEdge() {
        // 6 + 7.92 ms of a 16.7 ms frame is 0.84, 8 + 7.92 ms 0.96, 9 + 7.92 ms 1.02
        #expect(pearl(odin, baseMs: 6, fps: 60) == .edge)
        #expect(pearl(odin, baseMs: 8, fps: 60) == .edge)
        #expect(pearl(odin, baseMs: 9, fps: 60) == .tooSlow)
    }

    @Test func aMeasuredBaseBelowTheBenchmarksDoesNotCount() {
        #expect(abs(GpuFit.pearlLoad(odin, baseMs: 0, fps: 60) - GpuFit.pearlLoad(odin, baseMs: 0.5, fps: 60)) < 0.0001)
    }

    @Test func tideHasNoRoomAtSixtyFpsOnNinetyHz() {
        #expect(!GpuFit.tideRoom(fps: 60, refreshHz: 90))
        #expect(tide(odin, fps: 60, refreshHz: 90, multiplier: 2, pearl: false) == .tooSlow)
        #expect(GpuFit.tideRoom(fps: 45, refreshHz: 90))
        #expect(GpuFit.tideRoom(fps: 60, refreshHz: 120))
    }

    @Test func tideFitsAloneButNotWithPearlsPicture() {
        #expect(tide(odin, fps: 60, refreshHz: 120, multiplier: 2, pearl: false) == .fits)
        #expect(tide(odin, fps: 60, refreshHz: 120, multiplier: 2, pearl: true) == .tooSlow)
    }

    @Test func furtherStepsAddTheirCost() {
        let slowStep = GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 6, tideStepMs: 4, presentMs: 1)
        #expect(tide(slowStep, fps: 30, refreshHz: 120, multiplier: 2, pearl: false) == .fits)
        #expect(tide(slowStep, fps: 30, refreshHz: 120, multiplier: 4, pearl: false) == .fits)
        let slower = GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 6, tideStepMs: 12, presentMs: 1)
        #expect(tide(slower, fps: 30, refreshHz: 120, multiplier: 4, pearl: false) == .tooSlow)
    }

    @Test func tideThatCannotRunNeverFits() {
        let none = GpuFit.Cost(pearlMs: 1, tideFirstMs: -1, tideStepMs: -1, presentMs: 0.1)
        #expect(tide(none, fps: 30, refreshHz: 120, multiplier: 2, pearl: false) == .tooSlow)
    }

    @Test func aChipThatSlowsDownCostsMorePerPassButNeverLess() {
        let slowdown = GpuFit.Slowdown(full: odin, slowed: GpuFit.Cost(pearlMs: 9.9, tideFirstMs: 15, tideStepMs: 2.6, presentMs: 0.8))
        #expect(abs(slowdown.pearl - 1.25) < 0.001)
        #expect(abs(slowdown.tideFirst - 1.5) < 0.001)
        #expect(slowdown.tideStep == 1 && slowdown.present == 1)
        #expect(abs(slowdown.apply(odin).pearlMs - 9.9) < 0.001)
        // Below the noise a pass keeps its speed; Tide that cannot run stays unable
        #expect(GpuFit.Slowdown(pearl: 1.04, tideFirst: 1, tideStep: 1, present: 1).pearl == 1)
        #expect(slowdown.apply(GpuFit.Cost(pearlMs: 1, tideFirstMs: -1, tideStepMs: -1, presentMs: 0.1)).tideFirstMs == -1)
        #expect(GpuFit.Slowdown(encoded: slowdown.encoded) == slowdown)
        #expect(GpuFit.Slowdown(encoded: nil) == .none)
    }

    @Test func slowedWorkIsGreenOnlyWhenItFitsSlowedAndRedOnlyWhenNotEvenAtFullSpeed() {
        #expect(GpuFit.fit(full: 0.5, slowed: 0.8) == .fits)
        #expect(GpuFit.fit(full: 0.5, slowed: 1.4) == .edge)
        #expect(GpuFit.fit(full: 1, slowed: 2) == .edge)
        #expect(GpuFit.fit(full: 1.1, slowed: 2.4) == .tooSlow)
    }

    @Test func costsSurviveTheirStoredFormAndKeysMatchAndroid() {
        #expect(GpuFit.Cost(encoded: odin.encoded) == odin)
        #expect(GpuFit.Cost(encoded: "1,2") == nil)
        #expect(GpuFit.Cost(encoded: "a,b,c,d") == nil)
        let size = GpuFit.Size.of(stream: (1920, 1080), output: (1920, 1080), supersamplingLevel: 1, tenBit: true)
        #expect(size.key == "1920x1080-2560x1440-1920x1080-hdr")
    }

    /// The real passes on this Mac's GPU under full load: a cost for every pass, the steps in order, and a stop leaves no result.
    @Test func theBenchmarkMeasuresEveryPassAndStops() throws {
        let size = GpuFit.Size.of(stream: (1280, 720), output: (1280, 720), supersamplingLevel: 1, tenBit: false)
        let steps = Steps()
        let result = try #require(GpuBenchmark.runAll([size]) { step, _, _, _ in steps.add(step); return true })
        let cost = try #require(result.costs[size.key])
        #expect(cost.pearlMs > 0 && cost.presentMs > 0 && cost.tideFirstMs > 0 && cost.tideStepMs > 0)
        #expect(result.slowdown == .none)
        #expect(steps.all == [.warmup, .pearl, .tide, .present])
        #expect(GpuBenchmark.runAll([size]) { _, _, _, _ in false } == nil)
    }

    /// A stream that starts stops the benchmark before its next pass, inside the 3 s warm-up, not at the next step.
    @Test func aStopEndsTheBenchmarkBetweenPasses() {
        let size = GpuFit.Size.of(stream: (1280, 720), output: (1280, 720), supersamplingLevel: 1, tenBit: false)
        let asked = Steps()
        let started = Date()
        let stopped = GpuBenchmark.runAll([size], stop: {
            asked.add(.warmup)
            return asked.all.count > 4
        }, progress: nil)
        #expect(stopped == nil)
        #expect(asked.all.count == 5)
        #expect(Date().timeIntervalSince(started) < GpuBenchmark.warmupSeconds)
    }

    private final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var steps: [GpuFit.Step] = []
        func add(_ step: GpuFit.Step) { lock.withLock { steps.append(step) } }
        var all: [GpuFit.Step] { lock.withLock { steps } }
    }
}
