import DelosInput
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

    @Test func theContentFollowsTheFingerDampedAndHoldsBackWhereThereIsNoTab() {
        // Behind the finger, the same way, and never further than the damped share of the width
        #expect(abs(TabSwipe.offset(travel: -300, width: width, canStep: both) - -300 * TabSwipe.follow) < 1e-9)
        #expect(TabSwipe.offset(travel: -300, width: width, canStep: both) > -300)
        #expect(abs(TabSwipe.offset(travel: 1600, width: width, canStep: both) - width * TabSwipe.follow) < 1e-9)
        #expect(TabSwipe.offset(travel: 0, width: width, canStep: both) == 0)
        // No tab to the left: a right drag holds back more, a left one follows
        let noPrevious: (Int) -> Bool = { $0 > 0 }
        #expect(abs(TabSwipe.offset(travel: 400, width: width, canStep: noPrevious) - 400 * TabSwipe.rubber) < 1e-9)
        #expect(abs(TabSwipe.offset(travel: 400, width: width, canStep: noPrevious)) < abs(TabSwipe.offset(travel: -400, width: width, canStep: noPrevious)))
    }

    @Test func theContentFadesOnlyALittleUnderTheFinger() {
        #expect(TabSwipe.alpha(offset: TabSwipe.offset(travel: -width, width: width, canStep: both), width: width) >= 0.7)
        #expect(TabSwipe.alpha(offset: TabSwipe.offset(travel: -width * TabSwipe.commit, width: width, canStep: both), width: width) < 1)
    }

    @Test func theTurnComesFromTheSideTheSwipeOrTheStepWent() {
        // A swipe says its way, whatever the places are (the wrap of a two-tab row too)
        #expect(TabSwipe.travel(from: 1, to: 0, count: 2, wraps: true, hint: 1) == 1)
        #expect(TabSwipe.travel(from: 0, to: 1, count: 2, wraps: true, hint: -1) == -1)
        // A tap further on comes from the right, one back from the left, however far
        #expect(TabSwipe.travel(from: 1, to: 5, count: 8, wraps: true) == 1)
        #expect(TabSwipe.travel(from: 6, to: 2, count: 8, wraps: true) == -1)
        // R1 on the last tab of a row that wraps goes on to the right to the first, L1 on the first to the left to the last
        #expect(TabSwipe.travel(from: 7, to: 0, count: 8, wraps: true) == 1)
        #expect(TabSwipe.travel(from: 0, to: 7, count: 8, wraps: true) == -1)
        // A row that does not wrap: the places alone
        #expect(TabSwipe.travel(from: 7, to: 0, count: 8, wraps: false) == -1)
        #expect(TabSwipe.travel(from: 0, to: 7, count: 8, wraps: false) == 1)
    }

    @Test func reducedMotionCrossfadesWithoutTheSlide() {
        let full = TabSwipe.look(reducedMotion: false)
        #expect(full.slides)
        #expect(full.outMs == Motion.infoOut)
        #expect(full.inMs == Motion.fade)
        let reduced = TabSwipe.look(reducedMotion: true)
        #expect(!reduced.slides)
        #expect(reduced.outMs == Motion.infoOut && reduced.inMs == Motion.fade)
    }

    @MainActor @Test func theMovesWaitWhileTheTabBeforeLeaves() {
        let turn = TabTurn(0)
        // Tab 1 selected, tab 0's content still drawn: the moves wait, the rest goes through
        for move in [MenuCommand.up, .down, .left, .right] { #expect(turn.holds(move, selected: 1)) }
        #expect(!turn.holds(.accept, selected: 1))
        #expect(!turn.holds(.nextTab, selected: 1))
        // The content of the selected tab is in: nothing waits
        #expect(!turn.holds(.down, selected: 0))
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
