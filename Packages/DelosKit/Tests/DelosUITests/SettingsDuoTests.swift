import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// Settings on iPhone Duo: the column, the tabs, and the panel that has the whole help and says nothing twice.
@MainActor @Suite struct SettingsDuoTests {
    private static let main = DuoTests.all.prefix(3).map { Duo($0) }.map { $0.stage(in: $0.column) }

    @Test func theContentStaysBesideTheRailWithEqualMargins() {
        for stage in Self.main {
            let edges = SettingsHeaderLayout.edges(stage)
            #expect(edges.left == Duo.margin && edges.right == Duo.margin + stage.railWidth)
            #expect(SettingsLayout.listTop(stage) + DuoSettings.row < stage.height - SettingsLayout.bottom(stage))
        }
    }

    /// Every other device keeps its margin, header and row gap.
    @Test func otherDevicesKeepTheirLayout() {
        let phone = Stage(size: CGSize(width: 812, height: 375), safeArea: EdgeInsets(top: 0, leading: 50, bottom: 21, trailing: 50))
        #expect(SettingsHeaderLayout.edges(phone).left == SettingsLayout.margin(phone) && SettingsHeaderLayout.edges(phone).right == SettingsLayout.margin(phone))
        #expect(SettingsLayout.listTop(phone) == SettingsLayout.top(phone) + SettingsLayout.compactTabsToList)
        #expect(SettingsLayout.rowGap(phone) == SettingsLayout.rowGap && SettingsHeaderLayout.titleSize(phone) == SettingsHeaderLayout.titleSize)
    }

    @Test(arguments: [40.0, 110, 180, 260, 600]) func theTabsFillTheirRowAndNeverLeaveIt(label: Double) {
        for count in [4, 6, 8] {
            let tabs = DuoSettings.tabs(width: 596, count: count, label: label)
            #expect(tabs.selected + Double(count - 1) * (tabs.other + DuoSettings.tabGap) <= 596.01)
            #expect(tabs.other >= DuoSettings.tabMin - 0.01 && tabs.other <= DuoSettings.tabMax)
        }
    }

    @Test func thePanelSaysTheRowsWholeHelpOnce() {
        let form = StreamSettingsForm(settings: StreamSettings(), device: StreamDevice(
            pixelWidth: 2034, pixelHeight: 1398, maxFramesPerSecond: 120, decodable: [], hdrDisplay: true))
        for tab in SettingsTab.availableCases {
            for row in form.catalogRows(tab) {
                let help = DuoHelp.settings(row, tab: tab, form: form, appearance: nil)
                let texts = [help.about].compactMap { $0 } + help.options.compactMap(\.help), said = texts.joined(separator: "\n")
                // The chosen value's part of it stands in that value's card
                for part in DuoHelp.text(of: row).split(separator: "\n") { #expect(said.contains(part), "\(row.id): \(part)") }
                #expect(help.about?.contains("\n\n\n") != true, "\(row.id): no gap where that part was")
                for (index, text) in texts.enumerated() { #expect(!texts[..<index].contains { $0.contains(text) }, "\(row.id): \(text)") }
                if case .choice(_, let options, let selected) = row.value, options.count > 1 {
                    #expect(help.options.map(\.label) == options && help.options.firstIndex { $0.current } == selected)
                }
            }
        }
    }

    /// Unfolded the focused row's plate ends at the content's sides; closed it reaches into the margins.
    @Test func theFocusedRowsPlateEndsAtTheContentsSides() {
        for window in DuoTests.all {
            let duo = Duo(window), stage = duo.stage(in: duo.column), sides = SettingsHeaderLayout.edges(stage)
            let out = DuoSettings.plateRoom - DuoSettings.listReach(stage)
            let row = CGRect(x: sides.left + out, y: 0, width: stage.width - sides.left - sides.right - 2 * out, height: 100), plate = SettingsPlateGeometry.target(row)
            #expect(duo.unfolded ? abs(plate.minX - sides.left) < 0.1 && abs(stage.width - plate.maxX - sides.right) < 0.1 : plate.minX < sides.left, "\(duo.pose)")
        }
    }

    /// The panel and the column end on one line beside the rail; under the fold the panel keeps off the hint bar as every screen.
    @Test func thePanelEndsWhereTheColumnEnds() {
        for window in DuoTests.all {
            let duo = Duo(window)
            guard let side = duo.side else { continue }
            let stage = duo.stage(in: side), column = duo.stage(in: duo.column), low = duo.lower != nil, panel = DuoSettings.panel(stage, low: low)
            #expect(Double(panel.bottom) == stage.contentArea().bottom && (low || Double(panel.bottom) == column.contentArea().bottom))
            #expect(Double(panel.leading) == SettingsHeaderLayout.edges(column).left, "one margin for the column and the panel")
        }
    }
}
