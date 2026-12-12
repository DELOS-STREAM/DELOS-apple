import Testing
@testable import DelosUI

/// Android's WheelPagingTest and WheelPagesTest (`ui/WheelPages.kt`), ported: one swipe pages exactly once, momentum
/// included, and the row stops hard at both ends.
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

/// A carousel of eight items 120 points apart whose offset ends at 620 points.
@MainActor @Suite struct CarouselWheelPagerTests {
    @MainActor private final class Row {
        var offset = 0.0
        var seen: [Double] = []
        lazy var pager = CarouselWheelPager(
            step: 64, count: 8, stride: 120, maxOffset: 620,
            offset: { [unowned self] in offset },
            setOffset: { [unowned self] in offset = $0; seen.append($0) },
            glide: { [unowned self] to, done in offset = to; seen.append(to); done() })
        var touch = 0

        /// A trackpad swipe of small steps while held, the lift, then its momentum.
        func swipe(_ direction: Double) {
            touch += 1
            for _ in 0..<12 { pager.scroll(0.15 * direction, held: true, coasting: false, touch: touch) }
            pager.frame(now: 0, held: false, coasting: true, touch: touch)
            for _ in 0..<40 { pager.scroll(0.3 * direction, held: false, coasting: true, touch: touch) }
        }
    }

    @Test func aSwipeWithItsMomentumMovesExactlyOneItem() {
        let row = Row()
        row.swipe(1)
        #expect(row.offset == 120)
        #expect(row.seen.allSatisfy { $0 >= 0 && $0 <= 120 })
        row.swipe(1)
        #expect(row.offset == 240)
        row.swipe(-1)
        #expect(row.offset == 120)
    }

    @Test func theLastItemStaysPut() {
        let row = Row()
        row.offset = 620
        row.swipe(1)
        #expect(row.seen.allSatisfy { $0 == 620 })
    }

    @Test func theFirstItemStaysPut() {
        let row = Row()
        row.swipe(-1)
        #expect(row.seen.allSatisfy { $0 == 0 })
    }

    @Test func fromTheEndASwipeBackGoesToTheItemBeforeTheOneNearestTheAnchor() {
        let row = Row()
        row.offset = 620
        row.swipe(-1)
        #expect(row.offset == 480)
    }
}
