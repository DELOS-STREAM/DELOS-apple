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

    @Test func aBarWithoutPillsLetsTheContentUpByWhatItCannotShow() {
        // The back button (68 centred in 104) stops 18 under the pills' line, the brand (40, its moon 1 past it) 31 (owner, 2026-12-19)
        let pills = ContentArea(stageHeight: 1080, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        let back = ContentArea(stageHeight: 1080, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, bar: .back)
        let brand = ContentArea(stageHeight: 1080, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, bar: .brand)
        #expect(abs(back.top - (pills.top - 8 * BarZoom.defaultFactor)) < 0.001)
        #expect(abs(brand.top - (pills.top - 21 * BarZoom.defaultFactor)) < 0.001)
        #expect(brand.bottom == pills.bottom)
        #expect(ContentArea(stageHeight: 1080, safeTop: 0, safeBottom: 0, header: .edge, footer: .edge, bar: .brand).top == ScreenInsets.gapTop)
    }

    @Test func screensWhoseBarShowsPillsKeepTheirPlaceOthersReserveTheBackButton() {
        for screen in [Screen.home(hostID: "a"), .settings, .profile, .devices, .start, .playStationSettings(ps5: true)] {
            #expect(screen.barReach(canGoBack: true) == .pills)
        }
        for screen in [Screen.appSettings(hostID: "a", appID: 1), .debugInfo, .deviceDetails, .createProfile(editing: false)] {
            #expect(screen.barReach(canGoBack: true) == .back)
        }
        #expect(Screen.createProfile(editing: false).barReach(canGoBack: false) == .brand)
    }

    @Test func aBlockFitsOnlyWithItsFullGaps() {
        let area = ContentArea(stageHeight: 722, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        #expect(area.fits(area.height))
        #expect(!area.fits(area.height + 1))
    }
}
