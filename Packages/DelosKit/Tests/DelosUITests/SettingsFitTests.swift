import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// When the settings family puts the help beside its list (`SettingsFitTest` of DELOS for Android; variant C of
/// `build/layout-protos2/b/p5-settings.html`, owner 2026-12-15) and when it keeps today's layout, on the prototype's stages and on every
/// shape at every interface size.
@Suite struct SettingsFitTests {
    /// A stage [width] × [height] stage px at the legibility floor (compact below 1500 px across).
    private func stage(_ width: Double, _ height: Double, safeLeading: Double = 0) -> Stage {
        let k = Stage.minPointsPerPixel
        return Stage(size: CGSize(width: width * k, height: height * k), safeArea: EdgeInsets(top: 0, leading: safeLeading * k, bottom: 0, trailing: 0))
    }

    @Test func aTabletsPanelTakesFortyPercentOfTheContent() {
        // The prototype's 11 in iPad Pro at 120 % and 145 % of the Odin's size (build/tablet-proto, Settings A), and the 13 in and
        // 11 in iPads as they are
        let tablets = TestPanels.tablets.map { ("\($0.width)", TestPanels.tabletStage($0.width, $0.height)) }
            + TestPanels.appleTablets.map { ($0.name, $0.stage()) }
        for (name, s) in tablets {
            #expect(SettingsFit.tablet(s), "\(name)")
            let panel = SettingsFit.widePanel(s)
            #expect(abs((s.width - 2 * SettingsLayout.titleX) * SettingsFit.tabletPanelShare - panel) <= 1, "\(name)")
            #expect(panel > SettingsFit.widePanel(s.width), "\(name)")
        }
        // Never on the Odin (100 / 120 %), a phone or Thor, the iPad mini or an iPhone: today's panel
        let others = TestPanels.notTablet.flatMap { entry in entry.sizes.map { ("\(entry.panel) at \($0)", entry.panel.stage($0)) } }
            + TestPanels.appleNotTablets.flatMap { panel in [1.0, 1.2].map { ("\(panel) at \($0)", panel.stage($0)) } }
        for (name, s) in others {
            #expect(!SettingsFit.tablet(s), "\(name)")
            #expect(SettingsFit.widePanel(s) == SettingsFit.widePanel(s.width), "\(name)")
        }
    }

    private let panels = TestPanels.all + [TestPanel(name: "21:9", widthPx: 2520, heightPx: 1080, dpi: 369),
                                           TestPanel(name: "DDS top", widthPx: 1200, heightPx: 720, dpi: 300),
                                           TestPanel(name: "DDS bottom", widthPx: 960, heightPx: 720, dpi: 300)]

    /// Where each screen's first row starts, as the screens ask ``SettingsFit/variant(_:rowsTop:)``.
    private func variants(_ s: Stage) -> [String: SettingsFit.Variant] {
        ["settings": SettingsFit.variant(s, rowsTop: SettingsLayout.listTop(s) + 14 + SettingsLayout.sectionHeading),
         "playstation": SettingsFit.variant(s, rowsTop: SettingsLayout.listTop(s) + 14),
         "game": SettingsFit.variant(s, rowsTop: GameSettingsLayout.listTop(s) + GameSettingsLayout.compactListInnerTop),
         "debug": SettingsFit.variant(s, rowsTop: DebugLayout.compactListTop(s) + 14 + SettingsLayout.sectionHeading)]
    }

    /// 16:9 never takes a compact arrangement: its list and 520 px panel stay as they were; so does every stage that is not compact.
    @Test func sixteenByNineKeepsItsWideLayoutAtEverySize() {
        for (_, variant) in variants(Stage(size: CGSize(width: 1920, height: 1080))) { #expect(variant == .wide) }
        for panel in panels {
            for size in TestPanels.sizes {
                let stage = panel.stage(size)
                if stage.compact { continue }
                for (screen, variant) in variants(stage) { #expect(variant == .wide, "\(screen) \(panel) at \(size)") }
            }
        }
    }

    /// The AYN Thor's lower screen (1099 × 957) shows two whole rows above the dock: the help goes beside.
    @Test func theThorLowerScreenPutsTheHelpBesideTheList() {
        let v = variants(stage(1099, 957))
        #expect(v["settings"] == .beside)
        #expect(v["debug"] == .beside)
        #expect(v["playstation"] == .beside)
    }

    /// The breakpoint is the dock's whole rows: the variant is DOCK exactly when it shows three of them, on every compact stage and size.
    @Test func theDockStaysExactlyWhereItShowsThreeWholeRows() {
        let compact = [(1099.0, 957.0), (1116, 1116), (1051, 1051), (1488, 893), (1191, 893), (1108, 831), (1082, 722)].map { stage($0.0, $0.1) }
            + panels.flatMap { panel in TestPanels.sizes.map { panel.stage($0) } }.filter(\.compact)
        for s in compact {
            let rowsTop = SettingsLayout.listTop(s) + 14 + SettingsLayout.sectionHeading
            let whole = HelpDockLayout.wholeRows(stageHeight: s.height, rowsTop: rowsTop, bottom: SettingsLayout.bottom(s),
                                                 rowHeight: SettingsLayout.tallRow(s))
            #expect(SettingsFit.variant(s, rowsTop: rowsTop) == (whole >= 3 ? .dock : .beside), "\(s.width)x\(s.height) shows \(whole)")
        }
        // A larger interface size (a smaller stage) never brings the dock back on a panel that left it
        for panel in TestPanels.small {
            let beside = TestPanels.sizes.map { panel.stage($0) }.map {
                SettingsFit.variant($0, rowsTop: SettingsLayout.listTop($0) + 14 + SettingsLayout.sectionHeading) == .beside
            }
            #expect(beside == beside.sorted { !$0 && $1 }, "\(panel)")
        }
    }

    /// The panel is 40 % of the content between the margins (the cutout's margin included): 401 px on the Thor, leaving the list 574.
    @Test func thePanelBesideIsFortyPercentOfTheContent() {
        let thor = stage(1099, 957)
        #expect(SettingsFit.panelWidth(thor) == 401)
        #expect(thor.width - 2 * SettingsLayout.margin(thor) - SettingsFit.panelWidth(thor) - SettingsFit.panelGap == 574)
        let cut = stage(1099, 957, safeLeading: 40)
        #expect(abs(SettingsFit.panelWidth(cut) - ((1099 - 2 * (48 + 40)) * 0.4).rounded()) < 0.01)
        #expect(SettingsFit.panelWidth(cut) < SettingsFit.panelWidth(thor))
    }
}
