import Testing
@testable import DelosUI

/// The tab swipe's decision (Android `TabSwipeTest`, docs/DESIGN_SYSTEM.md L16): which drags it takes, where the content follows the
/// finger and which tab a let-go swipe lands on. Points, finger travel and velocity positive to the right; a 1000 pt wide content.
@Suite struct TabSwipeTests {
    private let width = 1000.0
    private let both: (Int) -> Bool = { _ in true }

    @Test func onlyAClearlySidewaysDragIsTheSwipe() {
        #expect(TabSwipe.axis(dx: 6, dy: 7, slop: 8) == .undecided)
        #expect(TabSwipe.axis(dx: -8, dy: 0, slop: 8) == .undecided)
        #expect(TabSwipe.axis(dx: 20, dy: 10, slop: 8) == .horizontal)
        #expect(TabSwipe.axis(dx: -30, dy: -4, slop: 8) == .horizontal)
        #expect(TabSwipe.axis(dx: 20, dy: 11, slop: 8) == .other)
        #expect(TabSwipe.axis(dx: 3, dy: 12, slop: 8) == .other)
        #expect(TabSwipe.axis(dx: -9, dy: -9, slop: 8) == .other)
    }

    @Test func aFingerMovingLeftGoesToTheNextTab() {
        #expect(TabSwipe.direction(-1) == 1)
        #expect(TabSwipe.direction(1) == -1)
    }

    @Test func theContentFollowsTheFingerAndHoldsBackWhereThereIsNoTab() {
        #expect(TabSwipe.offset(travel: -300, width: width, canStep: both) == -300)
        #expect(TabSwipe.offset(travel: 1600, width: width, canStep: both) == 1000)
        #expect(TabSwipe.offset(travel: 0, width: width, canStep: both) == 0)
        let noPrevious: (Int) -> Bool = { $0 > 0 }
        #expect(abs(TabSwipe.offset(travel: 400, width: width, canStep: noPrevious) - 400 * TabSwipe.rubber) < 1e-9)
        #expect(TabSwipe.offset(travel: -400, width: width, canStep: noPrevious) == -400)
    }

    @Test func aLongEnoughDragTurnsTheTabAndAShortOneSpringsBack() {
        #expect(TabSwipe.step(travel: -width * TabSwipe.commit, velocity: 0, width: width, canStep: both) == 1)
        #expect(TabSwipe.step(travel: width * TabSwipe.commit, velocity: 0, width: width, canStep: both) == -1)
        #expect(TabSwipe.step(travel: -width * TabSwipe.commit + 5, velocity: 0, width: width, canStep: both) == 0)
        #expect(TabSwipe.step(travel: 0, velocity: 0, width: width, canStep: both) == 0)
    }

    @Test func aFlickTurnsTheTabUnlessItGoesBack() {
        let fast = width * TabSwipe.fling + 1
        #expect(TabSwipe.step(travel: -40, velocity: -fast, width: width, canStep: both) == 1)
        #expect(TabSwipe.step(travel: 40, velocity: fast, width: width, canStep: both) == -1)
        #expect(TabSwipe.step(travel: -400, velocity: fast, width: width, canStep: both) == 0)
        #expect(TabSwipe.step(travel: -400, velocity: width * TabSwipe.fling - 1, width: width, canStep: both) == 1)
    }

    @Test func aSideWithoutATabNeverTurns() {
        let noNext: (Int) -> Bool = { $0 < 0 }
        #expect(TabSwipe.step(travel: -900, velocity: -5000, width: width, canStep: noNext) == 0)
        #expect(TabSwipe.step(travel: 900, velocity: 0, width: width, canStep: noNext) == -1)
    }

    @Test func theContentFadesWithItsDistanceAndNeverPastTheFloor() {
        #expect(TabSwipe.alpha(offset: 0, width: width) == 1)
        #expect(abs(TabSwipe.alpha(offset: -500, width: width) - (1 - TabSwipe.fade / 2)) < 1e-9)
        #expect(abs(TabSwipe.alpha(offset: 5000, width: width) - (1 - TabSwipe.fade)) < 1e-9)
    }
}
