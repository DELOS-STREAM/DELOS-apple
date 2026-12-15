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
}
