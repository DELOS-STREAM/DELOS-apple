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
    /// A list 600 points high over rows 1000 high, 100 free over and under the focused row, that has gone 40 up already.
    private func scroll(offset: Double) -> DuoRowsLayout.Scroll {
        .init(distance: 40, list: .init(offset: offset, viewport: 600, room: 100, top: 10, bottom: 90, pixels: 3))
    }

    @Test func theRowsGoUpByWhatTheListScrollsForTheFocusedRow() {
        #expect(scroll(offset: 0).taken(rowTop: 200, rowBottom: 300, height: 1000) == 40, "in view: the list stays")
        #expect(scroll(offset: 0).taken(rowTop: 500, rowBottom: 600, height: 1000) == 40 + 110, "under the end")
        #expect(scroll(offset: 300).taken(rowTop: 290, rowBottom: 390, height: 1000) == 40 - 100, "over the start")
        #expect(scroll(offset: 0).taken(rowTop: 900, rowBottom: 1000, height: 1000) == 40 + 500, "the last row: the list's end")
        // The row left closes with this move: the list is shorter than where it stands
        #expect(scroll(offset: 500).taken(rowTop: 600, rowBottom: 700, height: 800) == 40 - 200)
        // Whole pixels, where a scroll view stops
        let taken = scroll(offset: 0).taken(rowTop: 500.1, rowBottom: 600.1, height: 1000) * 3
        #expect(abs(taken - taken.rounded()) < 1e-6)
    }

    /// Opened 550 high, it leaves less than the free room at both ends: seen whole all the same.
    @Test func anOpenedRowThatNearlyFillsTheListIsSeenWhole() {
        #expect(scroll(offset: 0).taken(rowTop: 300, rowBottom: 850, height: 1000) == 40 + 260)
    }

    @Test func aListTheFocusDoesNotMoveStaysWhereItIs() {
        #expect(DuoRowsLayout.Scroll(distance: 40).taken(rowTop: 900, rowBottom: 1000, height: 1000) == 40)
    }

    /// The scroll view and the rows' way always change by as much, so nothing is seen of it.
    @Test func theScrollViewFollowsTheRowsUnseen() {
        let travel = SettingsListTravel()
        travel.leads = true
        travel.report(.init(offset: 0, viewport: 600, content: 1100))
        travel.land(110)
        #expect(travel.offset == 110 && travel.distance == 110)
        travel.report(.init(offset: 110, viewport: 600, content: 1100))
        #expect(travel.distance == 110, "its own move is not told twice")
        // The content got shorter and took the scroll view along
        travel.report(.init(offset: 80, viewport: 600, content: 680))
        #expect(travel.offset == 80 && travel.distance == 80)
        travel.playerScrolls()
        travel.report(.init(offset: 30, viewport: 600, content: 1100))
        #expect(travel.offset == 30 && travel.distance == 80, "the player's scroll moves the list")
    }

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
