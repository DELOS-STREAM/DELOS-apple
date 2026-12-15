import Testing
@testable import DelosUI

/// Android's WheelPagingTest (`ui/WheelPages.kt`, f36bb7b8a), ported: one swipe pages at most once, however many scrolls it sends.
@Suite struct WheelPagingTests {
    private static let step = 64.0

    private struct Run {
        var paging = WheelPaging(step: WheelPagingTests.step)
        var now = 0.0
        var moves: [WheelPaging.Move] = []

        mutating func scroll(_ delta: Double) { moves.append(paging.scroll(delta)) }

        mutating func frames(_ ms: Double) {
            let end = now + ms
            while now < end {
                now += 8
                moves.append(paging.frame(now: now))
            }
        }

        /// A pause that ends the swipe: ``WheelPaging/quietMs`` from the first frame after its last scroll.
        mutating func pause() { frames(WheelPaging.quietMs + 16) }

        /// One fast swipe: [count] scrolls of [delta] notches a frame apart.
        mutating func burst(_ delta: Double, _ count: Int) {
            for _ in 0..<count {
                scroll(delta)
                frames(16)
            }
        }

        var pages: [Int] { moves.compactMap { if case .page(let d) = $0, d != 0 { d } else { nil } } }
    }

    @Test func aFastSwipeOfManyScrollsPagesExactlyOnce() {
        var run = Run()
        run.burst(0.4, 80)
        // A flywheel's whole notches, thinning out towards the end but never pausing for a whole gap
        for gap in [40.0, 80, 120, 160, 200, WheelPaging.quietMs - 16] {
            run.scroll(1)
            run.frames(gap)
        }
        run.pause()
        #expect(run.pages == [1])
        #expect(!run.paging.active)
    }

    @Test func aBurstOfWholeNotchesPagesOnce() {
        var run = Run()
        run.burst(-3, 20)
        run.pause()
        #expect(run.pages == [-1])
    }

    @Test func twoSwipesApartByThePausePageTwice() {
        var run = Run()
        run.burst(0.3, 30)
        run.pause()
        run.burst(0.3, 30)
        run.pause()
        #expect(run.pages == [1, 1])
    }

    @Test func aSwipeThatPausesForLessThanTheGapStaysOneSwipe() {
        var run = Run()
        run.burst(0.3, 30)
        run.frames(WheelPaging.quietMs - 24)
        run.burst(0.3, 30)
        run.pause()
        #expect(run.pages == [1])
    }

    @Test func scrollNoiseUnderTheThresholdMovesNothingAndTheItemGoesBackToRest() {
        var run = Run()
        run.burst(0.1, 3)
        run.burst(-0.05, 2)
        run.pause()
        #expect(run.pages.isEmpty)
        #expect(run.moves.filter { if case .page = $0 { true } else { false } } == [.page(0)])
        #expect(!run.paging.active)
    }

    @Test func theItemFollowsASwipeOnlyALittleBeforeItPages() {
        var run = Run()
        run.scroll(0.4)
        run.scroll(0.4)
        #expect(run.moves == [.follow(0.4 * Self.step * WheelPaging.follow), .follow(0.8 * Self.step * WheelPaging.follow)])
        run.scroll(0.4)
        #expect(run.moves.last == .page(1))
    }

    @Test func eachTiltWheelNotchAPauseApartPages() {
        var run = Run()
        run.scroll(1)
        run.pause()
        run.scroll(1)
        run.pause()
        run.scroll(-1)
        run.pause()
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
        // The fingers, then the momentum after them without a pause: one swipe
        for i in 0..<52 {
            driver.scroll(i < 12 ? 0.15 : 0.3)
            driver.frame(now: Double(i) * 16)
        }
        #expect(pages == [1])
        #expect(follows.allSatisfy { $0 >= 0 && $0 <= wheelPageStep * WheelPaging.follow })
    }
}
