import DelosData
import DelosMedia
import Testing
@testable import DelosUI

/// What the device benchmark measures, in which order, and how its result reads per stream size (Android `DeviceBenchmarkTest`).
@Suite struct DeviceBenchmarkTests {
    private let ipad = GpuDisplay(width: 2752, height: 2064, refreshHz: 120, hdr: true)
    private let odin = GpuDisplay(width: 1920, height: 1080, refreshHz: 60)

    private func stream(_ w: Int, _ h: Int, fps: Double = 60) -> GpuStream {
        GpuStream(width: w, height: h, fps: fps, hdr: false, pearl: true, supersamplingLevel: 1, frameGenerationMultiplier: 2)
    }

    private func names(_ sizes: [GpuFit.Size]) -> [String] { sizes.map { "\($0.streamWidth)x\($0.streamHeight)" } }

    @Test func thePlayersOwnStreamRunsFirstThenTheScreenShapedClassesUpToTheDisplayThenTheSameInHDR() throws {
        let plan = DeviceBenchmark.plan(display: ipad, own: stream(1920, 1200), others: [], aspect: "16:10")
        #expect(names([plan.sizes[0]]) == ["1920x1200"])
        #expect(names(plan.table) == ["1280x800", "1920x1200", "2560x1600"])
        #expect(plan.table.allSatisfy { !$0.tenBit })
        #expect(names(plan.hdrTable) == names(plan.table))
        #expect(plan.hdrTable.allSatisfy { $0.tenBit })
        // HDR comes after every SDR size, so a first start has both before the result shows
        #expect(plan.sizes.suffix(plan.hdrTable.count).map(\.key) == plan.hdrTable.map(\.key))
        // The own size is not measured twice
        #expect(Set(plan.sizes.map(\.key)).count == plan.sizes.count)
        #expect(plan.own?.key == plan.sizes[0].key)
    }

    @Test func aSmallScreenStillMeasuresFullHDAnSDRScreenNoHDRTheConsolesSizesToo() {
        let plan = DeviceBenchmark.plan(display: GpuDisplay(width: 1280, height: 720, refreshHz: 60), own: nil, others: [stream(2560, 1440)],
                                        aspect: "16:9")
        #expect(names(plan.table) == ["1280x720", "1920x1080"])
        #expect(plan.hdrTable.isEmpty)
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

    @Test func aChipThatSlowsDownUnderSustainedLoadTurnsFittingCellsYellowNeverRedAndShowsFullSpeedMs() throws {
        let plan = DeviceBenchmark.plan(display: ipad, own: stream(1920, 1200), others: [], aspect: "16:10")
        // The iPad Pro M5 at 1920x1200 HDR: Pearl 5.2 ms at full speed, ×2.27 once slowed
        let ipadM5 = GpuFit.Slowdown(pearl: 2.27, tideFirst: 1.5, tideStep: 1.65, present: 1.55)
        let cost = GpuFit.Cost(pearlMs: 5.2, tideFirstMs: 9.6, tideStepMs: 1, presentMs: 0.62)
        let row = DeviceBenchmark.row(plan.table[1], cost: cost, slowdown: ipadM5, fps: 60, refreshHz: 120, multiplier: 2, baseMs: 0, own: false)
        // Pearl: 5.8 ms at full speed, 12.8 ms slowed of 16.7 (0.77): still green, shown at full speed
        #expect(row.pearl.fit == .fits)
        #expect(abs(try #require(row.pearl.ms) - 5.82) < 0.01)
        // Both: 16.0 ms at full speed fits a frame, slowed it does not: yellow
        #expect(row.both.fit == .edge)
        // At 120 fps even full speed does not fit: red
        #expect(DeviceBenchmark.row(plan.table[1], cost: cost, slowdown: ipadM5, fps: 120, refreshHz: 240, multiplier: 2, baseMs: 0,
                                    own: false).both.fit == .tooSlow)
    }

    @Test func eachRowCarriesItsSizesHDRResultWithHDRsOwnCostsAndShownFrame() throws {
        let plan = DeviceBenchmark.plan(display: ipad, own: GpuStream(width: 1920, height: 1200, fps: 60, hdr: true, pearl: true,
                                                                      supersamplingLevel: 1, frameGenerationMultiplier: 2),
                                        others: [], aspect: "16:10")
        var costs = Dictionary(uniqueKeysWithValues: plan.table.map { ($0.key, GpuFit.Cost(pearlMs: 5, tideFirstMs: 4, tideStepMs: 1, presentMs: 0.5)) })
        for size in plan.hdrTable.dropFirst() { costs[size.key] = GpuFit.Cost(pearlMs: 7, tideFirstMs: 6, tideStepMs: 1, presentMs: 0.5) }
        let rows = DeviceBenchmark.rows(plan, costs: costs, fps: 60, refreshHz: 120, multiplier: 2) { $0 ? 1 : 0 }
        // The smallest size's HDR was not measured: no HDR result for it
        #expect(rows[0].hdr == nil)
        let hdr = try #require(rows[1].hdr)
        #expect(hdr.size.tenBit)
        #expect(hdr.own)
        // HDR reads its own costs and shown frame: 8 ms against SDR's 5.5 ms
        let hdrMs = try #require(hdr.pearl.ms), sdrMs = try #require(rows[1].pearl.ms)
        #expect(abs(hdrMs - 8) < 0.01)
        #expect(abs(sdrMs - 5.5) < 0.01)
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

    @Test func aResultThatDoesNotFitNamesTheHighestOfferedFrameRateWhereItWould() {
        // 144 fps on a 144 Hz screen: Tide has no room until a game frame spans two refreshes (72 fps); Pearl's 9.5 ms fits from 90 fps
        let rates = DeviceBenchmark.frameRates(own: 144, refreshHz: 144)
        #expect(rates == [30, 60, 72, 90, 120, 144])
        let plan = DeviceBenchmark.plan(display: odin, own: stream(1920, 1080), others: [], aspect: "16:9")
        let row = DeviceBenchmark.row(plan.table[0], cost: GpuFit.Cost(pearlMs: 9, tideFirstMs: 1, tideStepMs: 1, presentMs: 0.5), fps: 144,
                                      refreshHz: 144, multiplier: 2, baseMs: 0, own: false, choices: rates)
        #expect(row.pearl.fit == .tooSlow)
        #expect(row.pearl.maxFps == 90)
        #expect(row.tide.ms == nil)
        #expect(row.tide.maxFps == 72)
        // A result that fits names none; the profile's own uncommon rate is offered too, nothing above the screen
        let fits = DeviceBenchmark.row(plan.table[0], cost: GpuFit.Cost(pearlMs: 1, tideFirstMs: 1, tideStepMs: 1, presentMs: 0.5), fps: 60,
                                       refreshHz: 144, multiplier: 2, baseMs: 0, own: false, choices: rates)
        #expect(fits.pearl.maxFps == nil)
        #expect(DeviceBenchmark.frameRates(own: 100, refreshHz: 60) == [30, 60, 100])
    }

    @Test func progressFollowsTheStepsRunTimesEachStepEndingWhereTheNextBegins() {
        // 4 sizes: warm-up 1 s, 3.5 s a size, the hold to 25 s of load (10 s) and the sustained check's passes 3.5 s = 28.5 s
        #expect(DeviceBenchmark.span(.warmup, index: 0, count: 4) == 0...(1.0 / 28.5))
        #expect(DeviceBenchmark.span(.pearl, index: 0, count: 4) == (1.0 / 28.5)...(2.0 / 28.5))
        #expect(abs(DeviceBenchmark.span(.tide, index: 1, count: 4).upperBound - DeviceBenchmark.span(.present, index: 1, count: 4).lowerBound) < 0.0001)
        #expect(abs(DeviceBenchmark.span(.present, index: 3, count: 4).upperBound - DeviceBenchmark.span(.heat, index: 3, count: 4).lowerBound) < 0.0001)
        #expect(abs(DeviceBenchmark.span(.heat, index: 3, count: 4).upperBound - 1) < 0.0001)
        // One size has no heat check: its presentation ends the run
        #expect(abs(DeviceBenchmark.span(.present, index: 0, count: 1).upperBound - 1) < 0.0001)
        #expect(DeviceBenchmark.span(.heat, index: 0, count: 0).upperBound <= 0)
    }

    @Test func theRingsStepSpringOvershootsAndEndsOnItsTargetWithoutASnap() {
        let move = StepSpring(from: 0.2, to: 0.5)
        #expect(move.position(0) == 0.2)
        let samples = stride(from: 0.0, to: move.duration, by: 1.0 / 120).map(move.position)
        #expect(samples.max()! > 0.5)
        // The last frame before the end is already within the settle threshold: reaching the target is no visible jump
        #expect(abs(move.position(move.duration - 1.0 / 120) - 0.5) < StepSpring.settled * 2)
        #expect(move.position(move.duration) == 0.5)
        #expect(StepSpring(from: 0.5, to: 0.5).duration == 0)
    }
}
