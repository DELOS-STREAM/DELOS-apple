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

    @Test func aSlowReleaseSettlesOnTheNearerPageAndAFlingGoesItsWay() {
        #expect(WorldSwipe.target(position: 0.49, predictedDx: 0, width: 1000) == false)
        #expect(WorldSwipe.target(position: 0.5, predictedDx: 0, width: 1000) == true)
        // A fling decides by its direction, also back toward the page it started on
        #expect(WorldSwipe.target(position: 0.2, predictedDx: -600, width: 1000) == true)
        #expect(WorldSwipe.target(position: 0.8, predictedDx: 600, width: 1000) == false)
        #expect(WorldSwipe.target(position: 0.8, predictedDx: 400, width: 1000) == true)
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
