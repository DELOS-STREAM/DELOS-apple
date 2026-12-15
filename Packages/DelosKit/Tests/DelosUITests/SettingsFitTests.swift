import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// When the settings family puts the help beside its list (`SettingsFitTest` of DELOS for Android; variant C of
/// `build/layout-protos2/b/p5-settings.html`, owner 2026-12-15) and when it keeps today's layout, on the prototype's stages at the
/// interface sizes 100, 115, 120 and 130 %.
@Suite struct SettingsFitTests {
    private let scales = [1.0, 1.15, 1.2, 1.3]

    /// A stage [width] × [height] stage px at the legibility floor (compact below 1500 px across).
    private func stage(_ width: Double, _ height: Double, _ scale: Double, safeLeading: Double = 0) -> Stage {
        let k = Stage.minPointsPerPixel
        return Stage(size: CGSize(width: width * k, height: height * k), safeArea: EdgeInsets(top: 0, leading: safeLeading * k, bottom: 0, trailing: 0),
                     textScale: scale)
    }

    /// Where each screen's first row starts, as the screens ask ``SettingsFit/variant(_:rowsTop:)``.
    private func variants(_ s: Stage) -> [String: SettingsFit.Variant] {
        ["settings": SettingsFit.variant(s, rowsTop: SettingsLayout.listTop(s) + 14 + SettingsLayout.sectionHeading),
         "playstation": SettingsFit.variant(s, rowsTop: SettingsLayout.listTop(s) + 14),
         "game": SettingsFit.variant(s, rowsTop: GameSettingsLayout.listTop(s) + GameSettingsLayout.compactListInnerTop),
         "debug": SettingsFit.variant(s, rowsTop: DebugLayout.compactListTop(s) + 14 + SettingsLayout.sectionHeading)]
    }

    /// 16:9 never takes a compact arrangement: its list and 520 px panel stay as they were at every size, 120 % included.
    @Test func sixteenByNineKeepsItsWideLayoutAtEverySize() {
        for scale in scales {
            let s = Stage(size: CGSize(width: 1920, height: 1080), textScale: scale)
            for (_, variant) in variants(s) { #expect(variant == .wide) }
        }
    }

    /// The AYN Thor's lower screen (1099 × 957) shows two whole rows above the dock at every size: the help goes beside.
    @Test func theThorLowerScreenPutsTheHelpBesideTheList() {
        for scale in scales {
            let v = variants(stage(1099, 957, scale))
            #expect(v["settings"] == .beside)
            #expect(v["debug"] == .beside)
            // Android: beside at every size. Apple's list rows are 12 px apart (Android's 18) and its tallest row is lower, so the
            // PlayStation list (no section heading) still shows three whole rows above the dock at 100 % and keeps it there
            #expect(v["playstation"] == (scale == 1 ? .dock : .beside))
        }
    }

    /// The 1:1 stage (1116 × 1116) shows three whole rows above the dock from 115 %: it keeps the dock there.
    @Test func theSquareStageKeepsTheDockWhereThreeRowsFit() {
        for scale in [1.15, 1.2, 1.3] {
            let v = variants(stage(1116, 1116, scale))
            #expect(v["settings"] == .dock)
            #expect(v["debug"] == .dock)
        }
    }

    /// The breakpoint is the dock's whole rows: the variant is DOCK exactly when it shows three of them, on every compact stage and size.
    @Test func theDockStaysExactlyWhereItShowsThreeWholeRows() {
        let compact: [(Double, Double)] = [(1099, 957), (1116, 1116), (1051, 1051), (1488, 893), (1191, 893), (1108, 831), (1082, 722)]
        for (w, h) in compact {
            for scale in scales {
                let s = stage(w, h, scale)
                let rowsTop = SettingsLayout.listTop(s) + 14 + SettingsLayout.sectionHeading
                let whole = HelpDockLayout.wholeRows(stageHeight: s.height, rowsTop: rowsTop, bottom: SettingsLayout.bottom(s),
                                                     rowHeight: SettingsLayout.tallRow(s))
                #expect(SettingsFit.variant(s, rowsTop: rowsTop) == (whole >= 3 ? .dock : .beside))
            }
            // A taller interface size never brings the dock back on a stage that left it
            let beside = scales.map { scale in
                let s = stage(w, h, scale)
                return SettingsFit.variant(s, rowsTop: SettingsLayout.listTop(s) + 14 + SettingsLayout.sectionHeading) == .beside
            }
            #expect(beside == beside.sorted { !$0 && $1 })
        }
    }

    /// The panel is 40 % of the content between the margins (the cutout's margin included): 401 px on the Thor, leaving the list 574.
    @Test func thePanelBesideIsFortyPercentOfTheContent() {
        let thor = stage(1099, 957, 1.2)
        #expect(SettingsFit.panelWidth(thor) == 401)
        #expect(thor.width - 2 * SettingsLayout.margin(thor) - SettingsFit.panelWidth(thor) - SettingsFit.panelGap == 574)
        let cut = stage(1099, 957, 1.2, safeLeading: 40)
        #expect(abs(SettingsFit.panelWidth(cut) - ((1099 - 2 * (48 + 40)) * 0.4).rounded()) < 0.01)
        #expect(SettingsFit.panelWidth(cut) < SettingsFit.panelWidth(thor))
    }
}
