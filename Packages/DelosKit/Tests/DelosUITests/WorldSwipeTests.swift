import Testing
@testable import DelosUI

/// The start screen's touch swipe between the PC and PlayStation pages (owner, 2026-11-29).
@Suite struct WorldSwipeTests {
    @Test func thePagesFollowTheFingerWithARubberBandPastTheEnds() {
        #expect(WorldSwipe.position(from: false, dx: -500, width: 1000) == 0.5)
        #expect(WorldSwipe.position(from: true, dx: 250, width: 1000) == 0.75)
        // Past the ends only a quarter of the travel
        #expect(WorldSwipe.position(from: false, dx: 400, width: 1000) == -0.1)
        #expect(WorldSwipe.position(from: true, dx: -400, width: 1000) == 1.1)
    }

    @Test func aFifthOfAPageTurnsItAndAFlickGoesItsWay() {
        #expect(WorldSwipe.target(from: false, position: 0.19, predictedDx: 0, width: 1000) == false)
        #expect(WorldSwipe.target(from: false, position: 0.2, predictedDx: 0, width: 1000) == true)
        #expect(WorldSwipe.target(from: true, position: 0.81, predictedDx: 0, width: 1000) == true)
        #expect(WorldSwipe.target(from: true, position: 0.8, predictedDx: 0, width: 1000) == false)
        // A flick decides by its direction, also back toward the page it started on
        #expect(WorldSwipe.target(from: false, position: 0.02, predictedDx: -151, width: 1000) == true)
        #expect(WorldSwipe.target(from: true, position: 0.98, predictedDx: 151, width: 1000) == false)
        #expect(WorldSwipe.target(from: false, position: 0.1, predictedDx: -149, width: 1000) == false)
    }

    @MainActor @Test func theLookSwitchesHalfwayThroughASwipe() {
        let world = PlayStationWorld()
        world.active = false
        world.swipe = 0.49
        #expect(!world.showsPlayStation)
        world.swipe = 0.5
        #expect(world.showsPlayStation)
        world.swipe = nil
        #expect(!world.showsPlayStation)
    }
}
