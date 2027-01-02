import CoreVideo
import Metal
import Testing
@testable import DelosMedia

@Suite struct FrameGenerationTests {
    @Test func storedMultipliersRoundTripAndUnknownValuesStayOff() {
        for value in ["0", "2", "3", "4"] { #expect(FrameGenerationSettings(value: value).storedValue == value) }
        #expect(!FrameGenerationSettings(value: "1").enabled)
        #expect(!FrameGenerationSettings(value: "unknown").enabled)
        #expect(FrameGenerationSettings(enabled: true, multiplier: 99).multiplier == 4)
    }

    // MARK: TideDecisions (Android TideDecisionsTest)

    @Test func noiseAndRefinementBoundariesDoNotHideTheNextGamePicture() {
        #expect(TideDecisions.repeated(changed: 0, refinement: false))
        #expect(TideDecisions.repeated(changed: 11, refinement: false))
        #expect(!TideDecisions.repeated(changed: 12, refinement: false))
        #expect(TideDecisions.refinement(changed: 34, lastWasRepeat: false, lastPictureCells: 100))
        #expect(!TideDecisions.refinement(changed: 35, lastWasRepeat: false, lastPictureCells: 100))
        #expect(!TideDecisions.refinement(changed: 12, lastWasRepeat: false, lastPictureCells: 59))
        #expect(TideDecisions.refinement(changed: 20, lastWasRepeat: false, lastPictureCells: 60))
        #expect(!TideDecisions.refinement(changed: 20, lastWasRepeat: true, lastPictureCells: 60))
        #expect(!TideDecisions.refinement(changed: 11, lastWasRepeat: false, lastPictureCells: 100))
        #expect(TideDecisions.repeated(changed: 34, refinement: true))
    }

    @Test func plansRequireTwoIncreasingPicturesAndResetAfterHitches() {
        #expect(!TideDecisions.validPair(frames: 0, interval: 33, period: 8, previousInterval: 0))
        #expect(!TideDecisions.validPair(frames: 1, interval: 0, period: 8, previousInterval: 33))
        #expect(!TideDecisions.validPair(frames: 1, interval: -1, period: 8, previousInterval: 33))
        #expect(!TideDecisions.validPair(frames: 1, interval: 33, period: 0, previousInterval: 33))
        #expect(!TideDecisions.validPair(frames: 1, interval: 33, period: -1, previousInterval: 33))
        #expect(TideDecisions.validPair(frames: 1, interval: 33, period: 8, previousInterval: 0))
        #expect(TideDecisions.validPair(frames: 2, interval: 99, period: 8, previousInterval: 33))
        #expect(!TideDecisions.validPair(frames: 2, interval: 100, period: 8, previousInterval: 33))
        #expect(TideDecisions.smoothInterval(0, 32, 0) == 32)
        #expect(TideDecisions.smoothInterval(32, 36, 0) == 33)
        #expect(TideDecisions.refreshes(33_333_333, 8_333_333) == 4)
        #expect(TideDecisions.refreshes(33_333_333, 16_666_667) == 2)
        #expect(TideDecisions.refreshes(1, 100) == 1)
    }

    private static let fps60: Int64 = 16_666_667, fps48: Int64 = 20_833_333, fps30: Int64 = 33_333_333, fps24: Int64 = 41_666_667
    private static let hz90: Int64 = 11_111_111, hz120: Int64 = 8_333_333, hz144: Int64 = 6_944_444

    /// TideDecisionsTest.sixtyFpsOnNinetyHertzPlansNoGeneratedFrames.
    @Test func sixtyFpsOnNinetyHertzPlansNoGeneratedFrames() {
        #expect(TideDecisions.refreshes(Self.fps60, Self.hz90) == 1)
        #expect(TideDecisions.steps(TideDecisions.refreshes(Self.fps60, Self.hz90), 2) == 1)
    }

    /// TideDecisionsTest.wholeAndNearWholeRatiosKeepTheirRefreshes.
    @Test func wholeAndNearWholeRatiosKeepTheirRefreshes() {
        #expect(TideDecisions.refreshes(Self.fps60, Self.hz120) == 2)
        #expect(TideDecisions.refreshes(Self.fps30, Self.hz90) == 3)
        #expect(TideDecisions.refreshes(Self.fps30, Self.hz120) == 4)
        #expect(TideDecisions.refreshes(Self.fps24, Self.hz120) == 5)
        #expect(TideDecisions.refreshes(Self.fps60, Self.hz144) == 2)
        #expect(TideDecisions.refreshes(Self.fps48, Self.hz120) == 2)
        #expect(TideDecisions.refreshes(Self.hz120 * 2 - 1_500_000, Self.hz120) == 2)
    }

    private static let period120Hz: Int64 = 8_333_333

    /// The refreshes planned per pair, as `TidePlan.newPicture` plans them, for picture intervals in microseconds.
    private static func plannedRefreshes(_ intervalsUs: [Int64]) -> [Int] {
        var frames = 1
        var smoothed: Int64 = 0, last: Int64 = 0
        return intervalsUs.map { us in
            let interval = us * 1000
            #expect(TideDecisions.validPair(frames: frames, interval: interval, period: period120Hz, previousInterval: smoothed))
            smoothed = TideDecisions.smoothInterval(smoothed, interval, last)
            last = interval
            frames += 1
            return TideDecisions.refreshes(smoothed, period120Hz)
        }
    }

    @Test func aThirtyFpsGameThatMissesAFrameKeepsItsEvenPlan() {
        // PS5 GTA 6 in a 60 fps stream, captured on the Odin: game pictures 33 ms apart with arrival jitter, one 50 ms late
        let planned = Self.plannedRefreshes([32012, 34062, 33587, 32755, 32940, 32712, 34233, 34208, 32682, 33444, 33118, 50407,
                                             32645, 34197, 33498, 32394, 34285, 32858, 33108, 33344, 34056, 33382, 32859, 33243, 34154])
        #expect(planned.allSatisfy { $0 == 4 })
        #expect(TideDecisions.steps(4, 2) == 2)
        #expect(TideDecisions.offset(1, 4, 2) == 2)
        #expect(TideDecisions.steps(4, 4) == 4)
        for step in 1..<4 { #expect(TideDecisions.offset(step, 4, 4) == step) }
    }

    @Test func sixtyFpsArrivalJitterAndBurstsDoNotChangeThePlan() {
        // Returnal at 60 fps, captured on the Odin: alternating arrival jitter, then a late picture followed by a burst
        #expect(Self.plannedRefreshes([16158, 16659, 21305, 11979, 21112, 12157, 16705, 16232, 18239, 15822, 15953, 16686])
            .allSatisfy { $0 == 2 })
        #expect(Self.plannedRefreshes([16640, 20422, 19399, 10530, 37253, 2577, 9316, 17285, 16467, 17605, 15830, 20369, 13813])
            .allSatisfy { $0 == 2 })
    }

    @Test func aNewRateIsFollowedAfterTwoAgreeingIntervals() {
        // The first pair after a pause spans the pause (Returnal, 625 ms): the plan is even again from the third pair
        let planned = Self.plannedRefreshes([625281, 15994, 17655, 16433, 16150, 22218, 11034, 17364])
        #expect(planned[0] == 75 && planned[1] == 75)
        #expect(planned.dropFirst(2).allSatisfy { $0 == 2 })
        // 30 fps to 60 and back: one interval of the new rate is a hitch, the second one is the new rate
        #expect(Self.plannedRefreshes([33333, 33333, 33333, 16667, 16667, 16667, 33333, 33333, 33333]) == [4, 4, 4, 4, 2, 2, 2, 4, 4])
    }

    @Test func multiplierCapsCountButStepsRemainSpreadAcrossTheGameInterval() {
        for refreshes in 1...8 {
            for multiplier in 1...4 {
                let steps = TideDecisions.steps(refreshes, multiplier)
                #expect(steps <= min(refreshes, multiplier))
                var previous = 0
                for step in stride(from: 1, to: steps, by: 1) {
                    let offset = TideDecisions.offset(step, refreshes, steps)
                    #expect(offset > previous && offset < refreshes)
                    previous = offset
                }
            }
        }
        #expect(TideDecisions.offset(1, 4, 2) == 2)
        #expect(TideDecisions.offset(1, 4, 3) == 1)
        #expect(TideDecisions.offset(2, 4, 3) == 3)
        #expect(TideDecisions.steps(4, 0) == 0)
        // 30 fps on 120 Hz: 3x would be uneven (0, 1, 3), so it runs evenly as 2x; 2x and 4x stay
        #expect(TideDecisions.steps(4, 3) == 2)
        #expect(TideDecisions.steps(4, 2) == 2)
        #expect(TideDecisions.steps(4, 4) == 4)
        // 40 fps on 120 Hz has no even count above 1: the multiplier stays as it was
        #expect(TideDecisions.steps(3, 2) == 2)
        #expect(TideDecisions.steps(6, 4) == 3)
    }

    // MARK: TidePlan (Tide.java's plan, DelosOutput's refresh counting)

    /// A 30 fps game on a 120 Hz display at 4×: the picture's refresh shows the frame at a quarter, the next three refreshes
    /// the half, three quarters and the picture itself, which is so shown three refreshes (25 ms) late.
    @Test func interpolationShowsThePictureAsTheLastStep() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 0, period: refresh, multiplier: 4, error: nil, presentation: 1)
        #expect(!plan.interpolates)
        #expect(plan.step(at: 1 + refresh, refresh: refresh) == nil)
        let started = plan.newPicture(timestamp: 1.0 / 30, period: refresh, multiplier: 4, error: nil, presentation: 2)
        #expect(!started.startedOver)
        #expect(plan.interpolates && plan.refreshes == 4 && plan.steps == 4)
        #expect(plan.anchorTau == 0.25)
        #expect(plan.stepDue(at: 2 + refresh, refresh: refresh))
        #expect(plan.step(at: 2 + refresh, refresh: refresh) == .interpolated(0.5))
        #expect(plan.step(at: 2 + 2 * refresh, refresh: refresh) == .interpolated(0.75))
        #expect(plan.step(at: 2 + 3 * refresh, refresh: refresh) == .picture)
        #expect(!plan.hasStep)
        #expect(plan.step(at: 2 + 4 * refresh, refresh: refresh) == nil)
        #expect(plan.pictures == 2)
    }

    /// A refresh that passed (a busy GPU, a missed callback) skips its step; the next refresh shows its own.
    @Test func aPassedStepIsSkippedAndTheNextOneShownOnItsRefresh() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 0, period: refresh, multiplier: 4, error: nil, presentation: 1)
        _ = plan.newPicture(timestamp: 1.0 / 30, period: refresh, multiplier: 4, error: nil, presentation: 2)
        #expect(plan.step(at: 2 + 2 * refresh, refresh: refresh) == .interpolated(0.75))
        #expect(plan.late == 1)
        #expect(!plan.stepDue(at: 2 + 2 * refresh, refresh: refresh))
        #expect(plan.stepDue(at: 2 + 3 * refresh, refresh: refresh))
    }

    @Test func sixtyFPSOnProMotionAtTwoTimesShowsTheMidpointThenThePicture() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 1, period: refresh, multiplier: 2, error: nil, presentation: 1)
        _ = plan.newPicture(timestamp: 1 + 1.0 / 60, period: refresh, multiplier: 2, error: nil, presentation: 2)
        #expect(plan.anchorTau == 0.5)
        #expect(plan.step(at: 2 + refresh, refresh: refresh) == .picture)
        // 60 fps on a 60 Hz display: no refresh between two pictures, no interpolation
        plan.reset()
        _ = plan.newPicture(timestamp: 1, period: 1.0 / 60, multiplier: 2, error: nil, presentation: 1)
        _ = plan.newPicture(timestamp: 1 + 1.0 / 60, period: 1.0 / 60, multiplier: 2, error: nil, presentation: 2)
        #expect(!plan.interpolates)
    }

    @Test func aLongGapOrACutStartsThePairOver() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 1, period: refresh, multiplier: 4, error: 100, presentation: 1)
        #expect(plan.newPicture(timestamp: 1 + 1.0 / 30, period: refresh, multiplier: 4, error: 100, presentation: 2) == (false, false))
        // More than three game intervals: a new pair
        let gap = plan.newPicture(timestamp: 2, period: refresh, multiplier: 4, error: 100, presentation: 3)
        #expect(gap.startedOver && !plan.interpolates)
        // Three times the difference of the pair before: a cut (no pre-shift)
        _ = plan.newPicture(timestamp: 2 + 1.0 / 30, period: refresh, multiplier: 4, error: 100, presentation: 4)
        #expect(plan.newPicture(timestamp: 2 + 2.0 / 30, period: refresh, multiplier: 4, error: 400, presentation: 5).cut)
    }

    // MARK: The waiting anchor (Apple, the iPad's lowest GPU clock)

    /// A 30 fps game at 2× on 120 Hz whose anchor waits a refresh: the refresh that took the picture shows nothing of the
    /// pair, the next one the anchor, and the picture itself two refreshes after it, so the frames stay two refreshes
    /// apart. The refresh right before the picture's own step keeps a new picture in the queue.
    @Test func aWaitingAnchorMovesEveryStepByItsDelay() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 0, period: refresh, multiplier: 2, error: nil, presentation: 1, delay: 1)
        // No pair yet: nothing to wait for
        #expect(plan.anchorDelay == 0)
        _ = plan.newPicture(timestamp: 1.0 / 30, period: refresh, multiplier: 2, error: nil, presentation: 2, delay: 1)
        #expect(plan.anchorDelay == 1 && plan.maximumAnchorDelay == 2)
        #expect(!plan.stepDue(at: 2, refresh: refresh))
        #expect(plan.step(at: 2, refresh: refresh) == nil)
        #expect(plan.stepDue(at: 2 + refresh, refresh: refresh))
        #expect(plan.step(at: 2 + refresh, refresh: refresh) == .interpolated(0.5))
        #expect(plan.step(at: 2 + 2 * refresh, refresh: refresh) == nil)
        #expect(plan.holdsNewPicture(at: 2 + 2 * refresh, refresh: refresh))
        #expect(!plan.holdsNewPicture(at: 2 + 3 * refresh, refresh: refresh))
        #expect(plan.step(at: 2 + 3 * refresh, refresh: refresh) == .picture)
        #expect(!plan.hasStep && plan.late == 0)
    }

    /// The anchor may wait only until the picture's own step falls on the next picture's refresh, and not at all when every
    /// refresh shows a step (30 fps at 4×, 60 fps at 2× on 120 Hz): the steps stay where they are.
    @Test func theAnchorWaitsAtMostUntilTheNextPicturesRefresh() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 0, period: refresh, multiplier: 2, error: nil, presentation: 1)
        _ = plan.newPicture(timestamp: 1.0 / 30, period: refresh, multiplier: 2, error: nil, presentation: 2, delay: 5)
        #expect(plan.anchorDelay == 2)
        #expect(plan.step(at: 2 + 2 * refresh, refresh: refresh) == .interpolated(0.5))
        #expect(plan.step(at: 2 + 4 * refresh, refresh: refresh) == .picture)
        for (fps, multiplier) in [(30.0, 4), (60.0, 2)] {
            plan.reset()
            _ = plan.newPicture(timestamp: 0, period: refresh, multiplier: multiplier, error: nil, presentation: 1)
            _ = plan.newPicture(timestamp: 1 / fps, period: refresh, multiplier: multiplier, error: nil, presentation: 2, delay: 2)
            #expect(plan.anchorDelay == 0 && plan.maximumAnchorDelay == 0)
            #expect(!plan.holdsNewPicture(at: 2 + refresh, refresh: refresh))
            #expect(plan.step(at: 2 + refresh, refresh: refresh) == (multiplier == 2 ? .picture : .interpolated(0.5)))
        }
    }

    /// A waiting anchor whose refresh passed is skipped like any step; the picture still shows on its own refresh.
    @Test func aWaitingAnchorWhoseRefreshPassedIsSkipped() {
        var plan = TidePlan()
        let refresh = 1.0 / 120
        _ = plan.newPicture(timestamp: 0, period: refresh, multiplier: 2, error: nil, presentation: 1)
        _ = plan.newPicture(timestamp: 1.0 / 30, period: refresh, multiplier: 2, error: nil, presentation: 2, delay: 1)
        #expect(plan.step(at: 2 + 2 * refresh, refresh: refresh) == nil)
        #expect(plan.late == 1)
        #expect(plan.step(at: 2 + 3 * refresh, refresh: refresh) == .picture)
    }

    /// The iPad at its lowest clock: about 24 ms of work against a 16.7 ms lead waits two refreshes (one would leave too
    /// little room); a fast GPU waits none; coming back from a wait needs 2 ms more room.
    @Test func theAnchorWaitsForTheWorkTimeOfThePicturesBefore() {
        var pacer = TideAnchorPacer()
        let refresh = 1.0 / 120, lead = 2 * refresh
        #expect(pacer.delay(lead: lead, refresh: refresh) == 0)
        for _ in 0..<TideAnchorPacer.window { pacer.anchorDrawn(taken: 0, end: 0.0245) }
        #expect(pacer.delay(lead: lead, refresh: refresh) == 2)
        for _ in 0..<TideAnchorPacer.window { pacer.anchorDrawn(taken: 0, end: 0.020) }
        #expect(pacer.delay(lead: lead, refresh: refresh) == 1)
        // 15 ms leaves 1.7 ms: enough to wait no longer from nothing, not to come back from a wait
        for _ in 0..<TideAnchorPacer.window { pacer.anchorDrawn(taken: 0, end: 0.015) }
        #expect(pacer.delay(lead: lead, refresh: refresh) == 1)
        for _ in 0..<TideAnchorPacer.window { pacer.anchorDrawn(taken: 0, end: 0.008) }
        #expect(pacer.delay(lead: lead, refresh: refresh) == 0)
        for _ in 0..<TideAnchorPacer.window { pacer.anchorDrawn(taken: 0, end: 0.015) }
        #expect(pacer.delay(lead: lead, refresh: refresh) == 0)
    }

    /// A prepared picture's work ends with its anchor, less the GPU's wait for the anchor's refresh, in either order of
    /// the two reports; another picture's report does not count.
    @Test func aPreparedPicturesWorkEndsWithItsAnchorLessTheWaitForItsRefresh() {
        var pacer = TideAnchorPacer()
        pacer.preparing(picture: 5, taken: 1)
        pacer.anchorDrawn(picture: 4, start: 1.020, end: 1.030)
        pacer.anchorDrawn(picture: 5, start: 1.020, end: 1.022)
        #expect(pacer.neededSeconds == nil)
        pacer.prepared(picture: 5, end: 1.018)
        #expect(abs((pacer.neededSeconds ?? 0) - 0.020) < 1e-9)
        pacer.preparing(picture: 6, taken: 2)
        pacer.prepared(picture: 6, end: 2.025)
        pacer.anchorDrawn(picture: 6, start: 2.010, end: 2.027)
        // The anchor ran behind the preparation: no wait to take off
        #expect(abs((pacer.neededSeconds ?? 0) - 0.027) < 1e-9)
    }

    // MARK: The repeat test

    @Test(arguments: [false, true]) func encoderRepeatsDoNotCountAsGamePictures(_ hdr: Bool) throws {
        var cadence = FramePictureCadence()
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let scale = hdr ? 4 : 1
        func picture(_ level: Int) throws -> CVPixelBuffer {
            try PixelBuffers.make(width: 64, height: 64, format: format,
                                  luma: { _, _ in level * scale }, chroma: { _, _ in (128 * scale, 128 * scale) })
        }
        #expect(cadence.classify(try picture(40)) == .picture)
        #expect(cadence.classify(try picture(40)) != .picture)
        #expect(cadence.error == 0)
        #expect(cadence.classify(try picture(42)) != .picture)
        #expect(cadence.classify(try picture(100)) == .picture)
        // Every cell moved by 58 codes: the summed mean difference is DIFF's G, min(255, 58 × 16 / 4) per cell
        #expect(cadence.error == 64 * 36 * 232)
        cadence.reset()
        #expect(cadence.classify(try picture(100)) == .picture)
    }

    @Test func aRefinementAfterFastMotionRepeatsThePictureAsOnAndroid() throws {
        var cadence = FramePictureCadence()
        // The left fifth of the picture (13 of 64 columns) at `left`, the rest at `right`
        func picture(left: Int, right: Int) throws -> CVPixelBuffer {
            try PixelBuffers.make(width: 64, height: 64, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  luma: { x, _ in x < 13 ? left : right }, chroma: { _, _ in (128, 128) })
        }
        #expect(cadence.classify(try picture(left: 40, right: 40)) == .picture)
        #expect(cadence.classify(try picture(left: 100, right: 100)) == .picture)
        // A fifth of the cells change right after the whole picture moved: the encoder refining the same picture
        #expect(cadence.classify(try picture(left: 160, right: 100)) != .picture)
        #expect(cadence.classify(try picture(left: 160, right: 100)) == .same)
        // Right after a repeat the same small change counts as a new picture (Tide.java:1101)
        #expect(cadence.classify(try picture(left: 100, right: 100)) == .picture)
    }

    @Test func generatedFramesAreCountedOnlyAfterSuccessfulPresentation() {
        var ledger = FramePresentationLedger()
        let generated = ledger.submitted(sequence: 1, due: 1, decodedAt: 0.98, generated: true)!
        ledger.gpuCompleted(ticket: generated, succeeded: true)
        #expect(ledger.generated == 0)
        ledger.complete(ticket: generated, at: 1.01)
        ledger.complete(ticket: generated, at: 1.01)
        #expect(ledger.generated == 1 && ledger.shown == 1)
        let skipped = ledger.submitted(sequence: 1, due: 1.02, decodedAt: 0.98, generated: true)!
        ledger.gpuCompleted(ticket: skipped, succeeded: false)
        #expect(ledger.generated == 1 && ledger.dropped == 1)
    }

    @Test func theGameRateIsTheNewPicturesNotTheShownRealFrames() {
        var before = VideoPresentationCounters(totalFrames: 0, droppedFrames: 0, accumulatedDelaySeconds: 0)
        before.frameGeneration = true
        var now = before
        // A second at 30 fps on 120 Hz, 4×: 30 pictures, 90 generated frames, but only 20 pictures shown as themselves
        now.totalFrames = 110
        now.generatedFrames = 90
        now.pictures = 30
        let window = RendererWindow(now, since: before, total: 110, dropped: 0, seconds: 1)
        #expect(window.gameFPS == 30)
    }
}
