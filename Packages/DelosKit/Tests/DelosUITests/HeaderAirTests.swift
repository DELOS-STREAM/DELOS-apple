import CoreGraphics
import Testing
@testable import DelosUI

/// The header row of the settings family (Settings, PlayStation settings, per-game settings; ``SettingsHeader``): a focused header
/// circle (Search, Reset all) keeps the focus air (docs/DESIGN_SYSTEM.md L11) from the tabs beside it in every frame, on every shape
/// at every interface size (Android `HeaderAirTest`).
@Suite struct HeaderAirTests {
    private let unboundedInk = 1.24
    private let epsilon = 1e-3

    private let panels = TestPanels.all + [TestPanel(name: "21:9", widthPx: 2520, heightPx: 1080, dpi: 369),
                                           TestPanel(name: "DDS top", widthPx: 1200, heightPx: 720, dpi: 300)]

    private func stages() -> [(String, Stage)] {
        panels.flatMap { panel in TestPanels.sizes.map { size in
            let stage = panel.stage(size)
            return ("\(panel.name) at \(size) (\(stage.width)x\(stage.height))", stage)
        } }
    }

    private func pill(_ look: FocusLook, _ size: Double) -> BreathingTests.Case { BreathingTests.Case(name: "\(look) \(size)", look: look, sizes: [size]) }

    /// The header row holds its title's line, the per-game title block and the circle, whose focus reach stays in the content area.
    @Test func theHeaderRowHoldsItsTitleAndCircle() {
        #expect(SettingsHeaderLayout.titleSize * unboundedInk <= SettingsLayout.tabsHeight)
        for (id, stage) in stages() {
            let size = SettingsLayout.searchSize(stage)
            #expect(size <= SettingsLayout.tabsHeight, "\(id)")
            let circleTop = SettingsLayout.top(stage) + (SettingsLayout.tabsHeight - size) / 2
            #expect(circleTop - FocusSpacing.pillReach(size) >= SettingsLayout.area(stage).top - epsilon, "\(id): the focused circle's ring")
            #expect(SettingsLayout.listTop(stage) > SettingsLayout.top(stage) + SettingsLayout.tabsHeight, "\(id)")
            #expect(GameSettingsLayout.titleHeight(stage) <= GameSettingsLayout.headHeight(stage), "\(id)")
        }
    }

    /// The header row's tabs beside the Search or Reset all circle (every shape) rest the focus air before it (a centred row may
    /// overhang its room by half ``TabRowLayout/overhang``), give way toward the start while the circle has the focus, and never
    /// reach past the title's gap.
    @Test func aTabRowBesideTheHeaderCircleKeepsTheFocusAir() {
        for (id, stage) in stages() {
            let margin = SettingsLayout.margin(stage)
            let size = SettingsLayout.searchSize(stage)
            let right = stage.width - margin - size - SettingsLayout.searchGap
            let left = margin + 180 + SettingsHeaderLayout.titleGap
            for row in stride(from: 400.0, through: stage.width, by: 25) {
                let p = TabRowLayout.place(stageWidth: stage.width, rowWidth: row, outset: ShoulderLabel.outset, left: left, right: right)
                let gap = stage.width - margin - size - (p.x + p.width - ShoulderLabel.outset)
                #expect(gap >= FocusSpacing.air - epsilon, "\(id) \(row) px row rests \(gap) from the circle")
                let pair = SettingsLayout.circleGive(size, gap: gap)
                #expect(BreathingTests.leastAir(pair, nil, pill(FocusSpacing.pill, size)) >= FocusSpacing.air - epsilon, "\(id) \(row) px row")
                #expect(p.x + ShoulderLabel.outset >= left - TabRowLayout.overhang - TabRowLayout.rounding - epsilon, "\(id) \(row) px row")
            }
        }
    }

    /// The tabs keep their labels on a phone and the Odin (Android `SettingsHeaderFitTest`): English labels and title in em of the
    /// bundled fonts; only a room for fewer than three labelled tabs collapses.
    @Test func phonesKeepTheTabLabels() {
        let labels = [3.303, 3.324, 2.687, 3.907, 5.515, 3.226, 3.599, 2.83].map { $0 * SettingsLayout.tabLabel }
        for (id, stage) in stages() where stage.width >= 1700 {
            let room = SettingsHeaderLayout.tabsRoom(stage, titleWidth: 5.365 * SettingsHeaderLayout.titleSize, buttonWidth: SettingsLayout.searchSize(stage))
            let widths = labels.map { SettingsHeaderLayout.tabWidth(stage, labelWidth: $0, icon: true, badge: 0) }
            #expect(!SettingsHeaderLayout.collapses(room: room, tabWidths: widths), "\(id)")
        }
        #expect(!SettingsHeaderLayout.collapses(room: 600, tabWidths: Array(repeating: 200, count: 8)))
        #expect(SettingsHeaderLayout.collapses(room: 599, tabWidths: Array(repeating: 200, count: 8)))
        #expect(!SettingsHeaderLayout.collapses(room: 100, tabWidths: Array(repeating: 200, count: 3)))
    }
}
