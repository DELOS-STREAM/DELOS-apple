import Foundation
import Testing
@testable import DelosUI

struct StreamMenuTourTests {
    private var steps: [StreamMenuTour.Step] {
        StreamMenuTour.steps([(.resume, false), (.overlay, true), (.bitrate, true), (.quit, false)])
    }

    @Test func walksTheDockTryingWhatOpensAPage() {
        #expect(steps.map(\.item) == [.resume, .overlay, .bitrate, .quit])
        #expect(steps.map(\.kind) == [.info, .try, .try, .info])
    }

    @Test func triedTileWaitsUntilThePageCloses() {
        var run = TourRun(steps: steps, start: 1)
        #expect(StreamMenuTour.key(.accept, step: run.step) == .try)
        run.tried()
        #expect(run.trying && run.step.item == .overlay)
        run.pageClosed()
        #expect(!run.trying && run.step.item == .bitrate)
        run.pageClosed()
        #expect(run.step.item == .bitrate)
    }

    @Test func directionalKeysMoveBackEndsAndAcceptActs() {
        var run = TourRun(steps: steps, start: -1)
        #expect(StreamMenuTour.key(.right, step: run.step) == .next)
        #expect(StreamMenuTour.key(.left, step: run.step) == .back)
        #expect(StreamMenuTour.key(.back, step: run.step) == .end)
        #expect(StreamMenuTour.key(.accept, step: run.step) == .act)
        #expect(StreamMenuTour.key(.down, step: run.step) == .pass)
        run.back()
        #expect(run.index == 0)
        for _ in 0..<3 { run.next() }
        #expect(run.step.item == .quit && !run.ended)
        run.next()
        #expect(run.ended)
    }

    @Test func pauseClampsToAShorterDock() {
        let run = TourRun(steps: [steps[0], steps[3]], start: 4)
        #expect(run.step.item == .quit)
        #expect(TourRun(steps: [], start: 0).ended)
    }

    @MainActor @Test func storeResumesAndClearsTourAndGuideIndependently() throws {
        let name = "StreamMenuTourTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(FirstUseHintStore.step(.streamMenu, defaults) == 0)
        FirstUseHintStore.pause(.streamMenu, 4, defaults)
        let reopened = try #require(UserDefaults(suiteName: name))
        #expect(FirstUseHintStore.step(.streamMenu, reopened) == 4)
        #expect(FirstUseHintStore.step(.home, reopened) == 0)
        #expect(!FirstUseHintStore.done(.streamMenu, reopened))
        FirstUseHintStore.finish(.streamMenu, reopened)
        #expect(FirstUseHintStore.done(.streamMenu, reopened))
        #expect(!FirstUseHintStore.shows(.streamMenu, reopened))
        for _ in 0..<FirstUseHints.maxShowings {
            #expect(FirstUseHintStore.shows(.guide, reopened))
            FirstUseHintStore.shown(.guide, reopened)
        }
        #expect(!FirstUseHintStore.shows(.guide, reopened))
        #expect(!FirstUseHintStore.done(.guide, reopened))
        FirstUseHintStore.resetAll(reopened)
        #expect(FirstUseHintStore.step(.streamMenu, reopened) == 0)
        #expect(!FirstUseHintStore.done(.streamMenu, reopened))
        #expect(FirstUseHintStore.shows(.guide, reopened))
    }
}
