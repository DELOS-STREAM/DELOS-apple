import Testing
@testable import DelosUI

/// The 16:9 home (`HomeStandardInfoTest` of DELOS for Android): the logo is centred between the status bar and the info row, and
/// the row keeps its distance from the focused cover's ring; where that box is lower than the title, the title and the info row
/// share one band (variant B).
@Suite struct HomeStandardInfoTests {
    private let scales = [1.0, 1.05, 1.1, 1.15, 1.2, 1.3]
    private typealias H = HomeLayout

    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

    @Test func theFocusedRingEndsAtTheContentAreasBottom() {
        // The covers (90 px under the row's top, 450 high) and their focused ring end 56 px above the hint glyphs (L1), which grows
        // with the interface scale and stands on the cutout
        let ring = HomeCompact.ringReach(HomeCompact.coverHeight)
        #expect(close(1080 - (Compact.hintBar - ScreenInsets.hintBarInset) - ScreenInsets.gapBottom,
                      H.rowTop(scale: 1) + H.rowPad + HomeCompact.coverHeight + ring, 0.001))
        #expect(close(1080 - (Compact.hintBar - ScreenInsets.hintBarInset) * 1.15 - ScreenInsets.gapBottom,
                      H.rowTop(scale: 1.15) + H.rowPad + HomeCompact.coverHeight + ring, 0.001))
        #expect(close(H.rowTop(scale: 1) - 30, H.rowTop(scale: 1, safeBottom: 30), 0.001))
    }

    @Test func theRowKeepsItsDistanceFromTheBottomOnATallerStage() {
        // A 4:3 stage is 1920 × 1440: the row moves down by the extra 360 px, so the covers end as far above the bottom as at 1080
        #expect(close(H.rowTop(scale: 1) + 360, H.rowTop(scale: 1, stageHeight: 1440), 0.001))
        #expect(close(1440 - H.rowTop(scale: 1, stageHeight: 1440), 1080 - H.rowTop(scale: 1), 0.001))
        // The title box keeps its size and the info row stays the same distance above the covers
        let tall = H(scale: 1, stageHeight: 1440), wide = H(scale: 1)
        #expect(tall.titleBox == 200)
        #expect(close(H.infoTop(scale: 1) + 360, H.infoTop(scale: 1, stageHeight: 1440), 0.001))
        #expect(wide.infoHeight == tall.infoHeight)
    }

    @Test func aLowerWideStageMovesTheRowUpAndKeepsTheTitleClearOfTheBar() {
        // A 2608 × 1200 phone is a 2205 × 1015 stage: the full-size covers end as far above the bottom as at 1080, and the title box
        // shrinks before it would touch the status bar or the row
        for scale in scales {
            #expect(close(1015 - H.rowTop(scale: scale, stageHeight: 1015), 1080 - H.rowTop(scale: scale), 0.001))
            let l = H(scale: scale, stageHeight: 1015)
            #expect(l.titleGap >= ScreenInsets.gapTop - 0.01)
            #expect(l.titleBox > 0)
        }
    }

    @Test func theLogoIsCentredWithTheLeastAirAboveAndUnder() {
        for scale in scales {
            let l = H(scale: scale)
            if l.beside { continue }
            let statusBottom = (Compact.statusBar - ScreenInsets.statusBarInset) * scale
            // Centred: the same gap from the status bar to the box and from the box to the row
            #expect(close(l.titleTop - statusBottom, l.titleGap))
            #expect(close(H.infoTop(scale: scale), l.titleTop + l.titleBox + l.titleGap))
            // The logo's box keeps the content area's gap from the bar (L1) and, centred, from the row
            #expect(l.titleGap >= ScreenInsets.gapTop - 0.01)
            #expect(l.titleGap >= HomeCompact.gapTitle - 0.01)
        }
    }

    /// The logo's box gives up what the content area's gaps take: at 1080 it is 144 at interface scale 1 and shrinks with every
    /// step of it (a layout variant is needed there, L6); the 4:3 stage keeps the full 200 at every scale.
    @Test func theLogoKeepsItsFullSizeWhereTheRoomHoldsItAndTheGaps() {
        #expect(close(H(scale: 1).titleBox, 144.15))
        for scale in scales {
            let l = H(scale: scale)
            if !l.beside { #expect(close(min(200, H.infoTop(scale: scale) - (Compact.statusBar - ScreenInsets.statusBarInset) * scale - 2 * ScreenInsets.gapTop),
                          l.titleBox)) }
            #expect(H(scale: scale, stageHeight: 1440).titleBox == 200)
        }
        #expect(H.titleBoxMax - 2 * H.logoPad == 180)
    }

    @Test func theInfoRowClearsTheFocusedRing() {
        for scale in scales {
            let l = H(scale: scale)
            if l.beside { continue }
            let clearance = H.ringTop(scale: scale) - (H.infoTop(scale: scale) + l.infoHeight)
            #expect(clearance >= HomeCompact.gapChips)
            #expect(close(l.infoHeight, 44 * scale))
        }
    }

    @Test func aCutoutShrinksTheBoxOnlyWhenTheRoomIsUsedUp() {
        let l = H(scale: 1.3, safeTop: 40)
        #expect(l.titleBox < 200 && l.titleBox > 0)
        #expect(close(l.titleGap, ScreenInsets.gapTop))
    }

    /// Stage heights of the shapes the home runs on at full size (the width does not change the home's heights).
    private let wide = 1080.0
    private let low = 1005.0 // 20:9, 2233 × 1005
    private let tall = [1200.0, 1440.0] // 16:10, 4:3

    @Test func todaysLayoutStaysWhereItsBoxHoldsTheTitle() {
        // 16:9 at 100 % (box 144, the title needs 100) is today's home, unchanged; 16:10 and 4:3 keep it at every size
        #expect(!H(scale: 1).beside)
        for scale in [1.0, 1.2, 1.3] { for height in tall {
            let l = H(scale: scale, stageHeight: height)
            #expect(!l.beside)
            #expect(l.titleBox >= H.titleNeed(scale))
        } }
    }

    @Test func theTitleGoesBesideTheInfoRowWhereItsBoxCutsIt() {
        // 16:9 at 120 % (box 102, the title needs 116: the "g" was cut) and 130 %; 20:9 at every size (box 69 / 27 / 6)
        let todayBox = min(200, H.infoTop(scale: 1.2) - (Compact.statusBar - ScreenInsets.statusBarInset) * 1.2 - 2 * ScreenInsets.gapTop)
        #expect(close(todayBox, 101.8, 0.1))
        #expect(todayBox < H.titleNeed(1.2))
        for (height, scale) in [(wide, 1.2), (wide, 1.3), (low, 1.0), (low, 1.2), (low, 1.3)] {
            #expect(H(scale: scale, stageHeight: height).beside)
        }
    }

    @Test func besideTheTitleAndTheInfoRowFitTheBand() {
        // The band runs from the content area's top to the info gap above the focused ring; the box (≤ 200) holds the title's ink and
        // a logo's air, the two-line info row is centred on it, and neither leaves the band (20:9 at 130 % has about 3 px to spare)
        for (height, scale) in [(wide, 1.2), (wide, 1.3), (low, 1.0), (low, 1.2), (low, 1.3)] {
            let l = H(scale: scale, stageHeight: height)
            let top = (Compact.statusBar - ScreenInsets.statusBarInset) * scale + ScreenInsets.gapTop
            let bottom = H.ringTop(scale: scale, stageHeight: height) - H.infoRingGap
            let block = max(l.titleBox, l.infoHeight)
            #expect(l.titleBox >= H.titleNeed(scale) && l.titleBox <= H.titleBoxMax)
            #expect(close(l.infoHeight, HomeCompact.infoHeight(scale: scale, above: true), 0.001))
            #expect(l.titleTop >= top - 0.01)
            #expect(l.titleTop + block <= bottom + 0.01)
            // Centred in the band
            #expect(close(l.titleTop - top, bottom - (l.titleTop + block)))
        }
    }
}
