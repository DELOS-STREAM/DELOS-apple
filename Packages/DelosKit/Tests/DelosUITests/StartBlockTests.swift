import CoreGraphics
import Testing
@testable import DelosUI

/// docs/DESIGN_SYSTEM.md L10 of DELOS for Android: the start screens never scroll. The fit of the block on every shape (16:9 at 100 %
/// keeping today's column, its gaps tightened toward their floor) is ``StartFitTests``'s; this checks what a compact stage's column
/// holds (`StartBlockTest`).
@Suite struct StartBlockTests {
    @Test func theCompactColumnHoldsTheNoticeUnderThePill() {
        // A compact column only shows what its children report: the notice 48 under a 76 px pill must be part of the pill's height;
        // a standard stage keeps it hanging in the notice's room
        let notice = 51.0
        #expect(StartBlock.pillExtent(76, notice: notice, gap: 48, compact: true) == 76 + 48 + notice)
        #expect(StartBlock.pillExtent(76, notice: notice, gap: 48, compact: false) == 76)
    }
}
