import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// A dialog taller than its content area (Android DialogLayoutTest; Fable's audit, 2026-12-15: the one-time-code dialog is 536 px
/// against the Pocket Micro's 434 and its Save / Cancel vanished): the buttons stay whole and the title, note and fields scroll above.
@Suite struct DialogLayoutTests {
    private let fieldHeight = 84.0

    /// The short compact panels (Pocket Micro, Retroid Mini, the DS-style bottom screen, the Thor's lower one) and the smallest
    /// iPhones in landscape (iPhone SE, 13 mini).
    private func stages(_ s: Double) -> [(String, Stage)] {
        let k = Stage.minPointsPerPixel
        return [("micro", 1082.5, 721.6), ("retroid mini", 1107.6, 830.7), ("dds bottom", 1190.7, 893), ("thor bottom", 1098.6, 956.8)]
            .map { ($0.0, Stage(size: CGSize(width: $0.1 * k, height: $0.2 * k), textScale: s)) }
            + [("iPhone SE", Stage(size: CGSize(width: 667, height: 375), textScale: s)),
               ("iPhone 13 mini", Stage(size: CGSize(width: 812, height: 375), safeArea: EdgeInsets(top: 0, leading: 50, bottom: 21, trailing: 50), textScale: s))]
    }

    /// The one-time-code dialog's body: the title (38, line 1.24), a two-line note (24, line 1.4), two fields and the ring room under them.
    private func body(_ s: Double) -> Double {
        38 * s * 1.24 + 22 + 2 * 24 * s * 1.4 + 22 + 2 * fieldHeight + DialogLayout.fieldGap + DialogLayout.ringRoom
    }

    private var footer: Double { DialogLayout.footerTop(fields: true) + FocusSpacing.pillHeight }

    @Test func theButtonsStayWholeAndTheFocusedFieldShowsOnEveryShortStage() {
        for s in [1.0, 1.2, 1.3] {
            for (name, stage) in stages(s) {
                let area = stage.contentArea(.statusBar, .hintBar)
                let room = area.height - 2 * 36
                let shown = min(body(s), DialogLayout.bodyRoom(room, footer: footer))
                #expect(shown + footer <= room + 0.01, "\(name) at \(s)")
                // A field scrolled into view keeps the fade and its ring clear on both sides
                #expect(shown >= fieldHeight + 2 * (DialogLayout.fade + DialogLayout.ringRoom), "\(name) at \(s): the body \(shown)")
            }
        }
    }

    @Test func theButtonsStandWhereTheyDidAndNothingScrollsOnSixteenByNine() {
        // The last field's ring room inside the body and the footer's top make the gap to the buttons the focus rule's, as before
        #expect(abs(DialogLayout.buttonsGap - DialogLayout.ringRoom - DialogLayout.footerTop(fields: true)) < 0.001)
        let area = Stage(size: CGSize(width: 1920, height: 1080)).contentArea(.statusBar, .hintBar)
        #expect(body(1) <= DialogLayout.bodyRoom(area.height - 2 * 52, footer: footer))
    }
}
