import Testing
@testable import DelosUI

/// Android's WheelPagingTest (`ui/WheelPages.kt`), ported: one swipe pages exactly once, momentum included.
@Suite struct WheelPagingTests {
    private struct Run {
        var paging = WheelPaging(step: 64)
        var now = 0.0
        var moves: [WheelPaging.Move] = []

        mutating func scroll(_ delta: Double, held: Bool = false, coasting: Bool = false, touch: Int = 0) {
            moves.append(paging.scroll(delta, held: held, coasting: coasting, touch: touch))
        }

        mutating func frames(_ ms: Double, held: Bool = false, coasting: Bool = false, touch: Int = 0) {
            let end = now + ms
            while now < end {
                now += 16
                moves.append(paging.frame(now: now, held: held, coasting: coasting, touch: touch))
            }
        }

        var pages: [Int] { moves.compactMap { if case .page(let d) = $0 { d } else { nil } } }
    }

    @Test func aSwipeAndTheMomentumAfterItPageExactlyOnce() {
        var run = Run()
        for _ in 0..<12 {
            run.scroll(0.15, held: true, touch: 1)
            run.frames(8, held: true, touch: 1)
        }
        for _ in 0..<40 {
            run.scroll(0.3, coasting: true, touch: 1)
            run.frames(16, coasting: true, touch: 1)
        }
        run.frames(300, touch: 1)
        #expect(run.pages == [1])
        #expect(!run.paging.active)
    }

    @Test func theRowFollowsASwipeOnlyALittleBeforeItPages() {
        var run = Run()
        run.scroll(0.4, held: true, touch: 1)
        run.scroll(0.4, held: true, touch: 1)
        #expect(run.moves == [.follow(0.4 * 64 * WheelPaging.follow), .follow(0.8 * 64 * WheelPaging.follow)])
        run.scroll(0.4, held: true, touch: 1)
        #expect(run.moves.last == .page(1))
    }

    @Test func aLiftEndsASwipeThatHasNotPagedYet() {
        var run = Run()
        run.scroll(-0.5, held: true, touch: 3)
        run.frames(500, held: true, touch: 3)
        #expect(run.pages.isEmpty)
        run.frames(16, touch: 3)
        #expect(run.pages == [-1])
    }

    @Test func aTouchTooShortGoesBackToTheItemAtRest() {
        var run = Run()
        run.scroll(0.1, held: true, touch: 1)
        run.frames(16, touch: 1)
        #expect(run.pages == [0])
    }

    @Test func withoutPhasesAPauseEndsASwipeAndItsMomentumMovesNothing() {
        var run = Run()
        var delta = 0.3
        for _ in 0..<60 {
            run.scroll(delta)
            run.frames(16)
            delta *= 0.95
        }
        run.frames(200)
        #expect(run.pages == [1])
        run.scroll(-0.3)
        run.frames(200)
        #expect(run.pages == [1, -1])
    }

    @Test func eachTiltWheelNotchPages() {
        var run = Run()
        run.scroll(1)
        run.scroll(1)
        run.scroll(-1)
        #expect(run.pages == [1, 1, -1])
    }
}

/// The viewer's wheel decisions: one item per page, and the first and last items stop hard.
@Suite struct ViewerWheelTests {
    @Test func aWheelStopsHardAtTheFirstAndLastItems() {
        #expect(ViewerSlide.wheelFollow(x: 30, hasNeighbor: false) == 0)
        #expect(ViewerSlide.wheelFollow(x: -30, hasNeighbor: true) == -30)
        #expect(ViewerSlide.wheelTarget(index: 0, count: 3, direction: -1) == nil)
        #expect(ViewerSlide.wheelTarget(index: 2, count: 3, direction: 1) == nil)
    }

    @Test func aWheelsPageBringsInExactlyTheNeighbour() {
        #expect(ViewerSlide.wheelTarget(index: 1, count: 3, direction: 1) == 2)
        #expect(ViewerSlide.wheelTarget(index: 1, count: 3, direction: -1) == 0)
        #expect(ViewerSlide.wheelTarget(index: 1, count: 3, direction: 0) == nil)
    }

    @MainActor @Test func theDriverPagesOnceForASwipeAndItsMomentum() {
        let driver = ViewerWheelDriver()
        var pages: [Int] = []
        var follows: [Double] = []
        driver.onPage = { pages.append($0) }
        driver.onFollow = { follows.append($0) }
        for _ in 0..<12 { driver.scroll(0.15, held: true, coasting: false, touch: 1) }
        driver.frame(now: 0, held: false, coasting: true, touch: 1)
        for _ in 0..<40 { driver.scroll(0.3, held: false, coasting: true, touch: 1) }
        #expect(pages == [1])
        #expect(follows.allSatisfy { $0 >= 0 && $0 <= wheelPageStep * WheelPaging.follow })
    }
}
