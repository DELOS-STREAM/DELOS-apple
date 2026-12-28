import Testing
@testable import DelosUI

/// The start screen's touch swipe between its sides (owner, 2026-11-29; `StartWorldSwipeTest`).
@MainActor @Suite struct WorldSwipeTests {
    private func position(_ page: Int, _ dx: Double, _ count: Int = 2) -> Double { WorldSwipe.position(from: page, dx: dx, width: 1000, count: count) }
    private func target(_ page: Int, _ position: Double, _ dx: Double = 0, _ count: Int = 2) -> Int {
        WorldSwipe.target(from: page, position: position, predictedDx: dx, width: 1000, count: count)
    }

    @Test func thePagesFollowTheFingerWithARubberBandPastTheEnds() {
        #expect(position(0, -500) == 0.5)
        #expect(position(1, 250) == 0.75)
        // Past the ends only a quarter of the travel
        #expect(position(0, 400) == -0.1)
        #expect(position(1, -400) == 1.1)
    }

    @Test func aFifthOfAPageTurnsItAndAFlickGoesItsWay() {
        #expect(target(0, 0.19) == 0)
        #expect(target(0, 0.2) == 1)
        #expect(target(1, 0.81) == 1)
        #expect(target(1, 0.8) == 0)
        // A flick decides by its direction, also back toward the page it started on, and never leaves the ends
        #expect(target(0, 0.02, -151) == 1)
        #expect(target(1, 0.98, 151) == 0)
        #expect(target(0, 0.1, -149) == 0)
        #expect(target(0, 0.3, 200) == 0)
        #expect(target(0, -0.1, 200) == 0)
        #expect(target(1, 1.1, -200) == 1)
    }

    @Test func threeSidesGoRound() {
        // Past the last page comes the first, 1:1 with the finger
        #expect(position(2, -400, 3) == 2.4)
        #expect(WorldSwipe.page(2.4, count: 3) == 2 && WorldSwipe.page(2.5, count: 3) == 0 && WorldSwipe.page(-0.6, count: 3) == 2)
        #expect(abs(WorldSwipe.offset(0, position: 2.4, count: 3) - 0.6) < 1e-9)
        #expect(abs(WorldSwipe.offset(2, position: -0.4, count: 3) + 0.6) < 1e-9)
        #expect(target(2, 2.3, 0, 3) == 3 && target(0, -0.3, 0, 3) == -1)
        #expect(WorldSwipe.wrapped(3, 3) == 0 && WorldSwipe.wrapped(-1, 3) == 2)
    }

    @Test func onlyTheUpperBackgroundFadesOverTheLower() {
        #expect(SideFades.swiped(1, position: 0.3, count: 2) == 0.3 && SideFades.swiped(0, position: 0.3, count: 2) == 1)
        #expect(SideFades.swiped(1, position: 1.1, count: 2) == 1 && SideFades.swiped(1, position: -0.1, count: 2) == 0)
        // From the second page to the third: the third fades in over the whole second
        #expect(SideFades.swiped(1, position: 1.25, count: 3) == 1 && SideFades.swiped(2, position: 1.25, count: 3) == 0.25)
        // Round the end: the third fades out over the first
        #expect(SideFades.swiped(2, position: 2.25, count: 3) == 0.75 && SideFades.swiped(1, position: 2.25, count: 3) == 0)
    }

    @Test func theLookSwitchesHalfwayThroughASwipe() {
        let side = ShellSide()
        side.swipe = 0.49
        #expect(side.preview == .pc)
        side.swipe = 0.5
        #expect(side.preview == .playStation)
        side.swipe = nil
        #expect(side.preview == .pc)
    }

    @Test func aSettledBackgroundHidesTheOnesUnderIt() {
        let fades = SideFades(.pc)
        #expect(fades.shows(.pc) && !fades.shows(.playStation))
        fades.turn(to: .playStation, nil)
        #expect(!fades.shows(.pc) && fades.shows(.playStation) && fades.alpha(.playStation) == 1)
        fades.turn(to: .pc, nil)
        #expect(fades.shows(.pc) && !fades.shows(.playStation))
    }

    @Test func theHeaderGivesWayStepByStep() {
        let tabs = HeaderTabs(full: 900, icons: 600, bare: 480, gap: 20)
        func step(_ rooms: [Double]) -> HeaderStep { HeaderStep.fitting(tabs) { rooms[$0.rawValue] } }
        #expect(step([940, 940, 940, 940, 940]) == .full)
        #expect(step([939, 640, 900, 900, 900]) == .icons)
        #expect(step([500, 500, 640, 700, 700]) == .noWordmark)
        #expect(step([500, 500, 600, 640, 640]) == .noPercent)
        #expect(step([500, 500, 500, 500, 500]) == .noShoulders)
        // Two tabs only lose their labels
        #expect(HeaderStep.fitting(HeaderTabs(full: 900, icons: 600, bare: 480, gap: 20, last: .icons)) { _ in 100 } == .icons)
    }
}
