import DelosData
import DelosMedia
import Testing

/// What the device benchmark measures, in which order, and how its result reads per stream size (Android `DeviceBenchmarkTest`).
@Suite struct DeviceBenchmarkTests {
    private let ipad = GpuDisplay(width: 2752, height: 2064, refreshHz: 120, hdr: true)
    private let odin = GpuDisplay(width: 1920, height: 1080, refreshHz: 60)

    private func stream(_ w: Int, _ h: Int, fps: Double = 60) -> GpuStream {
        GpuStream(width: w, height: h, fps: fps, hdr: false, pearl: true, supersamplingLevel: 1, frameGenerationMultiplier: 2)
    }

    private func names(_ sizes: [GpuFit.Size]) -> [String] { sizes.map { "\($0.streamWidth)x\($0.streamHeight)" } }

    @Test func thePlayersOwnStreamRunsFirstThenTheScreenShapedClassesUpToTheDisplayThenFullHDInHDR() throws {
        let plan = DeviceBenchmark.plan(display: ipad, own: stream(1920, 1200), others: [], aspect: "16:10")
        #expect(names([plan.sizes[0]]) == ["1920x1200"])
        #expect(names(plan.table) == ["1280x800", "1920x1200", "2560x1600"])
        #expect(plan.table.allSatisfy { !$0.tenBit })
        let hdr = try #require(plan.hdr)
        #expect(names([hdr]) == ["1920x1200"])
        #expect(hdr.tenBit)
        // The own size is not measured twice
        #expect(Set(plan.sizes.map(\.key)).count == plan.sizes.count)
        #expect(plan.own?.key == plan.sizes[0].key)
    }

    @Test func aSmallScreenStillMeasuresFullHDAnSDRScreenNoHDRTheConsolesSizesToo() {
        let plan = DeviceBenchmark.plan(display: GpuDisplay(width: 1280, height: 720, refreshHz: 60), own: nil, others: [stream(2560, 1440)],
                                        aspect: "16:9")
        #expect(names(plan.table) == ["1280x720", "1920x1080"])
        #expect(plan.hdr == nil)
        #expect(plan.own == nil)
        #expect(names([plan.sizes[0]]) == ["2560x1440"])
    }

    @Test func rowsReadEachSizeAsPearlTideAloneAndBothTogetherMarkingThePlayersOwn() throws {
        let plan = DeviceBenchmark.plan(display: ipad, own: stream(1920, 1200), others: [], aspect: "16:10")
        let costs = Dictionary(uniqueKeysWithValues: plan.table.map { ($0.key, GpuFit.Cost(pearlMs: 5, tideFirstMs: 4, tideStepMs: 1, presentMs: 0.5)) })
        let rows = DeviceBenchmark.rows(plan, costs: costs, fps: 60, refreshHz: 120, multiplier: 2) { _ in 0 }
        #expect(rows.count == 3)
        #expect(rows.map(\.own) == [false, true, false])
        let row = rows[1]
        // Pearl 0.5 + 5 = 5.5 ms; Tide alone 0.5 × 2 + 4 = 5 ms; both 5 + 5 = 10 ms of a 16.7 ms frame
        #expect(abs(try #require(row.pearl.ms) - 5.5) < 0.01)
        #expect(abs(try #require(row.tide.ms) - 5) < 0.01)
        #expect(abs(try #require(row.both.ms) - 10) < 0.01)
        #expect(row.both.fit == .fits)
        let edge = DeviceBenchmark.row(plan.table[1], cost: GpuFit.Cost(pearlMs: 9, tideFirstMs: 6, tideStepMs: 1, presentMs: 0.5), fps: 60,
                                       refreshHz: 120, multiplier: 2, baseMs: 0, own: false)
        #expect(edge.both.fit == .edge)
    }

    @Test func aScreenNoFasterThanTheGameHasNoRoomForTideSizesWithoutAResultAreLeftOut() throws {
        let plan = DeviceBenchmark.plan(display: odin, own: stream(1920, 1080), others: [], aspect: "16:9")
        let rows = DeviceBenchmark.rows(plan, costs: [plan.table[0].key: GpuFit.Cost(pearlMs: 3, tideFirstMs: 4, tideStepMs: 1, presentMs: 0.5)],
                                        fps: 60, refreshHz: 60, multiplier: 2) { _ in 0 }
        let row = try #require(rows.count == 1 ? rows[0] : nil)
        #expect(row.tide.ms == nil)
        #expect(row.both.ms == nil)
        #expect(row.pearl.fit == .fits)
    }

    @Test func progressRunsThroughEachSizeInThirdsAndEndsWithTheHeatCheck() {
        #expect(abs(DeviceBenchmark.progress(.warmup, index: 0, count: 4)) < 0.001)
        #expect(abs(DeviceBenchmark.progress(.tide, index: 0, count: 4) - 1.0 / 12) < 0.001)
        #expect(abs(DeviceBenchmark.progress(.pearl, index: 2, count: 4) - 0.5) < 0.001)
        #expect(abs(DeviceBenchmark.progress(.heat, index: 3, count: 4) - 0.975) < 0.001)
        #expect(DeviceBenchmark.progress(.present, index: 3, count: 4) <= 1)
    }
}
