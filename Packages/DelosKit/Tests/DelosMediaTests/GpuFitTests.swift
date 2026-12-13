import Testing
@testable import DelosMedia

/// The rule behind greying DELOS Pearl and DELOS Tide out, with the Odin's measured passes (Android `GpuFitTest`).
@Suite struct GpuFitTests {
    private let odin = GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1)

    @Test func pearlFitsSixtyButNotOneHundredTwentyFps() {
        #expect(GpuFit.pearlFits(odin, baseMs: 0, fps: 60))
        #expect(!GpuFit.pearlFits(odin, baseMs: 0, fps: 120))
    }

    @Test func aMeasuredBaseAboveTheBenchmarksCountsInstead() {
        #expect(GpuFit.pearlFits(odin, baseMs: 6, fps: 60))
        #expect(!GpuFit.pearlFits(odin, baseMs: 8, fps: 60))
    }

    @Test func tideHasNoRoomAtSixtyFpsOnNinetyHz() {
        #expect(!GpuFit.tideRoom(fps: 60, refreshHz: 90))
        #expect(!GpuFit.tideFits(odin, baseMs: 0, fps: 60, refreshHz: 90, multiplier: 2, pearl: false))
        #expect(GpuFit.tideRoom(fps: 45, refreshHz: 90))
        #expect(GpuFit.tideRoom(fps: 60, refreshHz: 120))
    }

    @Test func tideFitsAloneButNotWithPearlsPicture() {
        #expect(GpuFit.tideFits(odin, baseMs: 0, fps: 60, refreshHz: 120, multiplier: 2, pearl: false))
        #expect(!GpuFit.tideFits(odin, baseMs: 0, fps: 60, refreshHz: 120, multiplier: 2, pearl: true))
    }

    @Test func furtherStepsAddTheirCost() {
        let slowStep = GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 6, tideStepMs: 4, presentMs: 1)
        #expect(GpuFit.tideFits(slowStep, baseMs: 0, fps: 30, refreshHz: 120, multiplier: 2, pearl: false))
        #expect(GpuFit.tideFits(slowStep, baseMs: 0, fps: 30, refreshHz: 120, multiplier: 4, pearl: false))
        let slower = GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 6, tideStepMs: 12, presentMs: 1)
        #expect(!GpuFit.tideFits(slower, baseMs: 0, fps: 30, refreshHz: 120, multiplier: 4, pearl: false))
    }

    @Test func tideThatCannotRunNeverFits() {
        let none = GpuFit.Cost(pearlMs: 1, tideFirstMs: -1, tideStepMs: -1, presentMs: 0.1)
        #expect(!GpuFit.tideFits(none, baseMs: 0, fps: 30, refreshHz: 120, multiplier: 2, pearl: false))
    }

    @Test func costsSurviveTheirStoredFormAndKeysMatchAndroid() {
        #expect(GpuFit.Cost(encoded: odin.encoded) == odin)
        #expect(GpuFit.Cost(encoded: "1,2") == nil)
        #expect(GpuFit.Cost(encoded: "a,b,c,d") == nil)
        let size = GpuFit.Size.of(stream: (1920, 1080), output: (1920, 1080), supersamplingLevel: 1, tenBit: true)
        #expect(size.key == "1920x1080-2560x1440-1920x1080-hdr")
    }

    /// The real passes on this Mac's GPU: a cost for every pass.
    @Test func theBenchmarkMeasuresEveryPass() throws {
        let size = GpuFit.Size.of(stream: (1280, 720), output: (1280, 720), supersamplingLevel: 1, tenBit: false)
        let cost = try #require(GpuBenchmark.run(size))
        #expect(cost.pearlMs > 0 && cost.presentMs > 0 && cost.tideFirstMs > 0 && cost.tideStepMs > 0)
    }
}
