import CoreGraphics
import Testing
@testable import DelosUI

/// docs/DESIGN_SYSTEM.md L10 of DELOS for Android: the start screens never scroll. The fit of the block on every shape (16:9 at 100 %
/// keeping today's column, its gaps tightened toward their floor) is ``StartFitTests``'s; this checks where a compact stage's column
/// starts and what it holds (`StartBlockTest`).
@Suite struct StartBlockTests {
    /// The compact panels of the audit: Thor's lower screen, the DS-style screens, the Retroid Mini, the Pocket Micro, 1:1, 4:3 at
    /// 369 dpi.
    private let compactPanels = [
        TestPanels.thor, TestPanel(name: "dds bottom", widthPx: 960, heightPx: 720, dpi: 300), TestPanel(name: "dds top", widthPx: 1200, heightPx: 720, dpi: 300),
        TestPanels.retroidMini, TestPanels.micro, TestPanels.square, TestPanels.fourThree,
    ]

    @Test func theCompactColumnStartsUnderTheModeSwitch() {
        // The PC | PlayStation switch stands where the settings' tab row does; the column started 24 px under the area's top, so the
        // heading lay under the switch (Fable's audit)
        for panel in compactPanels { #expect(panel.stage().compact, "\(panel)") }
        for panel in compactPanels + TestPanels.standard {
            for size in TestPanels.sizes {
                let stage = panel.stage(size)
                if !stage.compact { continue }
                let area = SettingsLayout.area(stage)
                let switchBottom = SettingsLayout.tabsY(stage) + SettingsLayout.tabsHeight
                #expect(area.top + StartBlock.compactInset(stage) >= switchBottom - 0.001, "\(panel) at \(size)")
            }
        }
    }

    @Test func theCompactColumnHoldsTheNoticeUnderThePill() {
        // A compact column only shows what its children report: the notice 48 under a 76 px pill must be part of the pill's height;
        // a standard stage keeps it hanging in the notice's room
        let notice = 51.0
        #expect(StartBlock.pillExtent(76, notice: notice, gap: 48, compact: true) == 76 + 48 + notice)
        #expect(StartBlock.pillExtent(76, notice: notice, gap: 48, compact: false) == 76)
    }
}
