import Testing
@testable import DelosUI

/// The 16:9 home (`HomeStandardInfoTest` of DELOS for Android): the logo is centred between the status bar and the info row, and
/// the row keeps its distance from the focused cover's ring.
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
            #expect(close(min(200, H.infoTop(scale: scale) - (Compact.statusBar - ScreenInsets.statusBarInset) * scale - 2 * ScreenInsets.gapTop),
                          l.titleBox))
            #expect(H(scale: scale, stageHeight: 1440).titleBox == 200)
        }
        #expect(H.titleBoxMax - 2 * H.logoPad == 180)
    }

    @Test func theInfoRowClearsTheFocusedRing() {
        for scale in scales {
            let l = H(scale: scale)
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
}
