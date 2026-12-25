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
                #expect(DuoHelp.text(of: row).isEmpty || said.contains(DuoHelp.text(of: row)) || texts.contains { DuoHelp.text(of: row).contains($0) }, "\(row.id)")
                for (index, text) in texts.enumerated() { #expect(!texts[..<index].contains { $0.contains(text) }, "\(row.id): \(text)") }
                if case .choice(_, let options, let selected) = row.value, options.count > 1 {
                    #expect(help.options.map(\.label) == options && help.options.firstIndex { $0.current } == selected)
                }
            }
        }
    }
}
