import Testing
@testable import DelosMedia

/// The frame budget rule (Android `FrameBudgetTest`): more than 5 % missed over at least 30 measured seconds misses it.
@Suite struct FrameBudgetTests {
    private let tide = FrameBudget.combination(
        fps: 60, upscaler: UpscalerSettings(enabled: true), frameGeneration: FrameGenerationSettings(enabled: true, multiplier: 2))

    /// `seconds` one-second windows of `expected` frames with `missed` of them not shown.
    private func windows(_ tally: inout FrameBudgetTally, _ combination: String, seconds: Int, expected: Int, missed: Int,
                         supersampled: Bool = false) {
        for _ in 0..<seconds { tally.add(combination, seconds: 1, expected: expected, missed: missed, supersampled: supersampled) }
    }

    @Test func moreThanFivePercentMissedOverThirtySecondsMissesTheBudget() {
        var tally = FrameBudgetTally()
        windows(&tally, tide, seconds: 30, expected: 120, missed: 7, supersampled: true)
        #expect(tally.verdicts[tide]?.kept == false)
        #expect(tally.verdicts[tide]?.supersampled == true)
    }

    @Test func fivePercentOrLessKeepsTheBudget() {
        var tally = FrameBudgetTally()
        windows(&tally, tide, seconds: 40, expected: 120, missed: 6)
        #expect(tally.verdicts[tide]?.kept == true)
    }

    @Test func aShortRunGivesNoVerdict() {
        var tally = FrameBudgetTally()
        windows(&tally, tide, seconds: 29, expected: 120, missed: 60)
        #expect(tally.verdicts.isEmpty)
    }

    @Test func quietWindowsNeitherCountNorDilute() {
        var tally = FrameBudgetTally()
        windows(&tally, tide, seconds: 20, expected: 120, missed: 12)
        // A paused stream: few frames, all of them shown, for minutes
        windows(&tally, tide, seconds: 300, expected: 10, missed: 0)
        #expect(tally.verdicts.isEmpty)
        windows(&tally, tide, seconds: 10, expected: 120, missed: 12)
        #expect(tally.verdicts[tide]?.kept == false)
    }

    @Test func aLiveChangeStartsAnotherCombination() {
        var tally = FrameBudgetTally()
        let plain = FrameBudget.combination(fps: 60, upscaler: UpscalerSettings(enabled: true), frameGeneration: FrameGenerationSettings())
        windows(&tally, tide, seconds: 30, expected: 120, missed: 20)
        windows(&tally, plain, seconds: 30, expected: 60, missed: 0)
        #expect(tally.verdicts[tide]?.kept == false)
        #expect(tally.verdicts[plain]?.kept == true)
    }

    @Test func theCombinationNamesTheOutputRateAndEverySettingThatCosts() {
        let twice = FrameGenerationSettings(enabled: true, multiplier: 2)
        #expect(FrameBudget.combination(fps: 60, upscaler: UpscalerSettings(enabled: true, supersamplingLevel: 2), frameGeneration: twice)
            == "120hz-pearl-ss2-tide2")
        // Supersampling is only Pearl's: Sharpen only and an upscaler that is off have none
        #expect(FrameBudget.combination(
            fps: 60, upscaler: UpscalerSettings(enabled: true, mode: .sharpen, supersamplingLevel: 2),
            frameGeneration: FrameGenerationSettings()) == "60hz-sharpen-ss0-tide1")
        #expect(FrameBudget.combination(fps: 60, upscaler: UpscalerSettings(supersamplingLevel: 2), frameGeneration: twice)
            == "120hz-off-ss0-tide2")
    }

    @Test func theMeterClosesASecondOfDueAndMissedFrames() {
        var meter = FrameBudgetMeter()
        for i in 0..<120 { meter.due(at: Double(i) / 120) }
        meter.miss()
        #expect(meter.close(at: 0.5) == nil)
        #expect(meter.close(at: 1.0) == FrameBudgetMeter.Window(seconds: 1.0, expected: 120, missed: 1))
    }
}
