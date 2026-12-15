import CoreGraphics
import Testing
@testable import DelosUI

/// docs/DESIGN_SYSTEM.md L10 of DELOS for Android: the start screens never scroll; on 16:9 both tabs fit the 64 / 56 area as they
/// always did (`StartBlockTest`).
@Suite struct StartBlockTests {
    private let area = ContentArea(stageHeight: 1080, textScale: 1, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)

    @Test func bothTabsFitTheContentAreaOnSixteenByNine() {
        // The PC and the PlayStation tab share the block (heading with its status line, circles, pill) and the notice's room
        #expect(StartBlock.fits(area))
        let top = StartBlock.top(area)
        #expect(top >= area.top - 0.5)
        #expect(top + StartBlock.referenceHeight + StartBlock.noticeRoom <= area.stageHeight - area.bottom + 0.5)
    }

    @Test func theSixteenByNineBlockIsCentredWithItsNoticeInTheArea() {
        // The measured 790 px block (heading to notice) in the 792 px area: a pixel of air above the heading and under the notice
        let air = StartBlock.top(area) - area.top
        #expect(abs(area.height - StartBlock.referenceHeight - StartBlock.noticeRoom - 2 * air) < 0.001)
        #expect(air >= 0)
    }

    @Test func aTwoLineCircleLabelIsCountedInTheBlock() {
        // The measured block at interface size 1, one label line; every further line adds one scaled 31.2 px line (Android
        // StartBlockTest; Fable's audit: a full-size label wraps to two lines, "Spárovat nové PC" at 120 %)
        #expect(abs(StartBlock.height(1) - StartBlock.referenceHeight) < 0.001)
        #expect(abs(StartBlock.height(1.2, labelLines: 2) - StartBlock.height(1.2, labelLines: 1) - StartBlock.labelLine * 1.2) < 0.001)
        // The audit's growth with the interface size: about 503.6 + 170.2 × the size (707.8 at 120 %)
        #expect(abs(StartBlock.height(1.2) - 707.8) < 0.5)
        // A second label line at 16:9 and 100 % no longer fits: the L10 variant chain takes over there
        #expect(StartBlock.fits(area, height: StartBlock.height(1)))
        #expect(!StartBlock.fits(area, height: StartBlock.height(1, labelLines: 2)))
    }

    /// Android's compact stages (Thor's lower screen, the DS-style screens, the Retroid Mini, the Pocket Micro, 1:1, 4:3) and iPhone
    /// SE in portrait-sized windows are not needed: a stage below 1500 px across.
    private let compactStages: [(String, Double, Double)] = [
        ("thor bottom", 1098.6, 956.8), ("dds bottom", 1190.7, 893), ("dds top", 1488.4, 893), ("retroid mini", 1107.6, 830.7),
        ("micro", 1082.5, 721.6), ("1:1", 1050.6, 1050.6), ("4:3", 1452, 1089),
    ]

    @Test func theCompactColumnStartsUnderTheModeSwitch() {
        // The PC | PlayStation switch stands where the settings' tab row does; the column started 24 px under the area's top, so the
        // heading lay under the switch (Fable's audit)
        let k = Stage.minPointsPerPixel
        for s in [1.0, 1.2, 1.3] {
            for (name, w, h) in compactStages {
                let stage = Stage(size: CGSize(width: w * k, height: h * k), textScale: s)
                #expect(stage.compact, "\(name)")
                let area = SettingsLayout.area(stage)
                let switchBottom = SettingsLayout.tabsY(stage) + SettingsLayout.tabsHeight
                #expect(area.top + StartBlock.compactInset(stage) >= switchBottom - 0.001, "\(name) at \(s)")
            }
        }
    }

    @Test func theCompactColumnHoldsTheNoticeUnderThePill() {
        // A compact column only shows what its children report: the notice 48 under a 76 px pill must be part of the pill's height;
        // a standard stage keeps it hanging in noticeRoom
        let notice = 51.0
        #expect(StartBlock.pillExtent(76, notice: notice, gap: 48, compact: true) == 76 + 48 + notice)
        #expect(StartBlock.pillExtent(76, notice: notice, gap: 48, compact: false) == 76)
    }
}
