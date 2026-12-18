import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// A dialog taller than its content area (Android DialogLayoutTest; Fable's audit, 2026-12-15: the one-time-code dialog is 536 px
/// against the Pocket Micro's 434 and its Save / Cancel vanished): the buttons stay whole and the title, note and fields scroll above.
@Suite struct DialogLayoutTests {
    private let fieldHeight = 84.0

    /// The short compact panels (Pocket Micro, Retroid Mini, the DS-style bottom screen, the Thor's lower one) and the smallest
    /// iPhones in landscape (iPhone SE, 13 mini) with their physical size, at the interface size [size].
    private func stages(_ size: Double) -> [(String, Stage)] {
        let phone = PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 2)
        let mini = PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3)
        return [TestPanels.micro, TestPanels.retroidMini, TestPanel(name: "dds bottom", widthPx: 960, heightPx: 720, dpi: 300), TestPanels.thor]
            .map { ($0.name, $0.stage(size)) }
            + [("iPhone SE", Stage(size: CGSize(width: 667, height: 375), sizing: StageSizing(mmPerPoint: phone, size: size))),
               ("iPhone 13 mini", Stage(size: CGSize(width: 812, height: 375), safeArea: EdgeInsets(top: 0, leading: 50, bottom: 21, trailing: 50),
                                        sizing: StageSizing(mmPerPoint: mini, size: size)))]
    }

    /// The one-time-code dialog's body: the title (38, line 1.24), a two-line note (26, line 1.4), two fields and the ring room under them.
    private var body: Double {
        38 * 1.24 + 22 + 2 * 26 * 1.4 + 22 + 2 * fieldHeight + DialogLayout.fields.rest + DialogLayout.ringRoom
    }

    private var footer: Double { DialogLayout.footerTop(fields: true) + FocusSpacing.pillHeight }

    /// L13: a focused field's edge (1.05 across its width and the ring) keeps the focus air from the card's sides; a field across
    /// the card's whole width came within 10 px of them on the iPhone (2026-12-18).
    @Test func aFocusedFieldKeepsTheFocusAirFromTheCardsSides() {
        for s in TestPanels.sizes {
            for (name, stage) in stages(s) + [("16:9", Stage(size: CGSize(width: 1920, height: 1080)))] {
                let room = (DialogLayout.cardWidth(stage) - DialogLayout.fieldWidth) / 2 - DialogLayout.fieldLook.reach(DialogLayout.fieldWidth)
                #expect(room >= FocusSpacing.air, "\(name) at \(s): \(room)")
            }
        }
    }

    @Test func theButtonsStayWholeAndTheFocusedFieldShowsOnEveryShortStage() {
        for s in TestPanels.sizes {
            for (name, stage) in stages(s) where stage.compact {
                let area = stage.contentArea(.statusBar, .hintBar)
                let room = area.height - 2 * 36
                let shown = min(body, DialogLayout.bodyRoom(room, footer: footer))
                #expect(shown + footer <= room + 0.01, "\(name) at \(s)")
                // A field scrolled into view keeps the fade and its ring clear on both sides
                #expect(shown >= fieldHeight + 2 * (DialogLayout.fade + DialogLayout.ringRoom), "\(name) at \(s): the body \(shown)")
            }
        }
    }

    @Test func theButtonsStandWhereTheyDidAndNothingScrollsOnSixteenByNine() {
        // The last field's ring room inside the body and the footer's top make the gap to the buttons its breathing rest
        #expect(abs(DialogLayout.buttons.rest - DialogLayout.ringRoom - DialogLayout.footerTop(fields: true)) < 0.001)
        let area = Stage(size: CGSize(width: 1920, height: 1080)).contentArea(.statusBar, .hintBar)
        #expect(body <= DialogLayout.bodyRoom(area.height - 2 * 52, footer: footer))
    }
}
