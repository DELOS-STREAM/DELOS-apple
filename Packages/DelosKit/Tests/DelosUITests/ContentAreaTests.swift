import Testing
@testable import DelosUI

/// The content area (`ContentAreaTest` of DELOS for Android; docs/DESIGN_SYSTEM.md L1–L3 there).
@Suite struct ContentAreaTests {
    @Test func theGapsAreMeasuredFromTheBarsVisibleContent() {
        let area = ContentArea(stageHeight: 1080, textScale: 1, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        // The mode pill's lowest pixel is 94 from the top, the hint glyphs' tops at 1006 (owner 2026-12-14)
        #expect(Compact.statusBar - ScreenInsets.statusBarInset == 94)
        #expect(1080 - (Compact.hintBar - ScreenInsets.hintBarInset) == 1006)
        #expect(area.top == 94 + ScreenInsets.gapTop)
        #expect(area.bottom == (1080 - 1006) + ScreenInsets.gapBottom)
    }

    @Test func theVisibleInsetsZoomWithTheInterfaceScaleAndTheCutoutComesOnTop() {
        for scale in [1.15, 1.3] {
            let area = ContentArea(stageHeight: 1080, textScale: scale, safeTop: 30, safeBottom: 20, header: .statusBar, footer: .hintBar)
            #expect(abs(area.top - (30 + (Compact.statusBar - ScreenInsets.statusBarInset) * scale + ScreenInsets.gapTop)) < 0.001)
            #expect(abs(area.bottom - (20 + (Compact.hintBar - ScreenInsets.hintBarInset) * scale + ScreenInsets.gapBottom)) < 0.001)
        }
    }

    @Test func aPagesOwnHintBarCountsItsLiftAndTheFocusReachComesOnTop() {
        // The tutorial and the benchmark: no status bar, their hint bar 24 above the edge; the benchmark's pill rings reach 7 px
        let area = ContentArea(stageHeight: 1080, textScale: 1, safeTop: 0, safeBottom: 0, header: .edge, footer: .pageHintBar, reach: 7)
        #expect(area.top == ScreenInsets.gapTop + 7)
        #expect(area.bottom == 24 + (Compact.hintBar - ScreenInsets.hintBarInset) + ScreenInsets.gapBottom + 7)
    }

    @Test func aBlockFitsOnlyWithItsFullGaps() {
        let area = ContentArea(stageHeight: 722, textScale: 1, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        #expect(area.fits(area.height))
        #expect(!area.fits(area.height + 1))
    }
}
