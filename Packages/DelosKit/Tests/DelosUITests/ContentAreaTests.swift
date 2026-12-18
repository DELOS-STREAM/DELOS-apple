import Testing
@testable import DelosUI

/// The content area (`ContentAreaTest` of DELOS for Android; docs/DESIGN_SYSTEM.md L1–L3 there).
@Suite struct ContentAreaTests {
    @Test func theGapsAreMeasuredFromTheBarsVisibleContent() {
        let area = ContentArea(stageHeight: 1080, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        // The mode pill's lowest pixel is 94 bar px from the top, the hint glyphs' tops 74 above the bottom (owner 2026-12-14); the bars
        // are zoomed by BarZoom
        #expect(Compact.statusBar - ScreenInsets.statusBarInset == 94)
        #expect(Compact.hintBar - ScreenInsets.hintBarInset == 74)
        #expect(abs(area.top - (94 * BarZoom.defaultFactor + ScreenInsets.gapTop)) < 0.001)
        #expect(abs(area.bottom - (74 * BarZoom.defaultFactor + ScreenInsets.gapBottom)) < 0.001)
    }

    @Test func theCutoutComesOnTopOfTheVisibleInsets() {
        let area = ContentArea(stageHeight: 1080, safeTop: 30, safeBottom: 20, header: .statusBar, footer: .hintBar)
        #expect(abs(area.top - (30 + (Compact.statusBar - ScreenInsets.statusBarInset) * BarZoom.defaultFactor + ScreenInsets.gapTop)) < 0.001)
        #expect(abs(area.bottom - (20 + (Compact.hintBar - ScreenInsets.hintBarInset) * BarZoom.defaultFactor + ScreenInsets.gapBottom)) < 0.001)
    }

    @Test func aPagesOwnHintBarCountsItsLiftAndTheFocusReachComesOnTop() {
        // The tutorial and the benchmark: no status bar, their hint bar 24 above the edge; the benchmark's pill rings reach 7 px
        let area = ContentArea(stageHeight: 1080, safeTop: 0, safeBottom: 0, header: .edge, footer: .pageHintBar, reach: 7)
        #expect(area.top == ScreenInsets.gapTop + 7)
        #expect(abs(area.bottom - ((24 + Compact.hintBar - ScreenInsets.hintBarInset) * BarZoom.defaultFactor + ScreenInsets.gapBottom + 7)) < 0.001)
    }

    @Test func aBlockFitsOnlyWithItsFullGaps() {
        let area = ContentArea(stageHeight: 722, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        #expect(area.fits(area.height))
        #expect(!area.fits(area.height + 1))
    }
}
