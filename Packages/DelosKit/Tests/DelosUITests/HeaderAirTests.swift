import CoreGraphics
import Testing
@testable import DelosUI

/// The headers of the settings family (Settings, PlayStation settings, per-game settings): a focused header pill or circle (Search,
/// Reset all) and a focused tab (a TV's) keep the focus air (docs/DESIGN_SYSTEM.md L11) from the row beside them in every frame, on
/// every shape at 100 to 130 % (Android `HeaderAirTest`). On the Odin (16:9, 120 %) the focused Search pill's ring overlapped the
/// selected tab by 6 px: the tab row stood 6 px under the pill.
@Suite struct HeaderAirTests {
    private let scales = [1.0, 1.1, 1.2, 1.3]
    /// Line height of the bundled Unbounded (hhea ascender + descender): 1.24 em.
    private let unboundedInk = 1.24
    private let epsilon = 1e-3

    /// The stage shapes in stage px (a 1:1 point stage at the design's 1920 wide is the same arithmetic).
    private let shapes: [(String, Double, Double)] = [
        ("16:9", 1920, 1080), ("16:10", 1920, 1200), ("20:9", 2400, 1080), ("21:9", 2520, 1080), ("Thor lower", 1098.6, 956.8),
        ("1:1", 1050.6, 1050.6), ("DDS top", 1488.4, 893), ("Retroid Mini", 1107.6, 830.7), ("Pocket Micro", 1082.5, 721.6),
    ]

    private func stages() -> [(String, Stage)] {
        shapes.flatMap { shape in scales.map { s in ("\(shape.0) at \(s)", Stage(size: CGSize(width: shape.1, height: shape.2), textScale: s)) } }
    }

    private func pill(_ look: FocusLook, _ size: Double) -> BreathingTests.Case { BreathingTests.Case(name: "\(look) \(size)", look: look, sizes: [size]) }

    @Test func theSettingsHeaderKeepsTheFocusAirFromTheTabs() {
        let pair = SettingsLayout.headerTabs
        for (id, stage) in stages() where !stage.compact {
            let top = SettingsLayout.top(stage)
            let tabs = SettingsLayout.tabsY(stage)
            // At rest the tabs stand the focus air under the Search pill (both at the top), and at least that under the title's line
            #expect(abs(tabs - top - FocusSpacing.pillHeight - pair.rest) < epsilon, "\(id)")
            #expect(tabs - top - 46 * stage.textScale * unboundedInk >= FocusSpacing.air - epsilon, "\(id) title")
        }
        // The Search pill focused, a TV's tab focused, the focus moving between them: in every frame
        #expect(BreathingTests.leastAir(pair, pill(FocusSpacing.pill, FocusSpacing.pillHeight), pill(TabFocus.look, SettingsLayout.tabsHeight))
            >= FocusSpacing.air - epsilon)
        // The PlayStation settings: the title alone over the row (it opens for a focused tab only)
        var title = pair
        title.before = nil
        #expect(BreathingTests.leastAir(title, nil, pill(TabFocus.look, SettingsLayout.tabsHeight)) >= FocusSpacing.air - epsilon)
    }

    @Test func thePerGameHeaderKeepsTheFocusAirFromTheTabs() {
        let pair = GameSettingsLayout.headTabs
        for (id, stage) in stages() where !stage.compact {
            let headBottom = GameSettingsLayout.headTop(stage) + GameSettingsLayout.headHeight(stage)
            let gap = GameSettingsLayout.tabsTop(stage) - headBottom
            #expect(abs(pair.rest - gap) < epsilon, "\(id)")
            // Reset all, centred on the header, never opens the gap: its focus edge at the spring's top keeps the air from the tabs
            let resetGap = gap + (GameSettingsLayout.headHeight(stage) - FocusSpacing.pillCompactHeight) / 2
            #expect(resetGap - FocusSpacing.pill.peakReach(FocusSpacing.pillCompactHeight) >= FocusSpacing.air - epsilon, "\(id) reset all")
        }
        #expect(BreathingTests.leastAir(pair, nil, pill(TabFocus.look, SettingsLayout.tabsHeight)) >= FocusSpacing.air - epsilon)
        // The custom-settings chip gives way beside Reset all, whatever the length of its label (compact pill, 180 to 560 px)
        for width in stride(from: 180.0, through: 560, by: 20) {
            let beside = BreathingPair(before: nil, beforeSize: 0, after: FocusSpacing.pill, afterSize: width, gap: GameSettingsLayout.chipToReset)
            #expect(BreathingTests.leastAir(beside, nil, pill(FocusSpacing.pill, width)) >= FocusSpacing.air - epsilon, "a \(width) px Reset all")
        }
    }

    /// Compact Settings and per-game settings: the tab row beside the Search or Reset all circle rests the focus air before it (a
    /// centred row may overhang its room by half ``TabRowLayout/overhang``) and gives way toward the start while the circle has the focus.
    @Test func aTabRowBesideACompactCircleKeepsTheFocusAir() {
        for (id, stage) in stages() where stage.compact {
            let margin = SettingsLayout.margin(stage)
            let size = SettingsLayout.searchSize(stage)
            let right = stage.width - margin - size - SettingsLayout.searchGap
            for row in stride(from: 400.0, through: stage.width, by: 25) {
                let p = TabRowLayout.place(stageWidth: stage.width, rowWidth: row, outset: ShoulderLabel.outset, left: margin, right: right)
                let gap = stage.width - margin - size - (p.x + p.width - ShoulderLabel.outset)
                #expect(gap >= FocusSpacing.air - epsilon, "\(id) \(row) px row rests \(gap) from the circle")
                let pair = SettingsLayout.circleGive(size, gap: gap)
                #expect(BreathingTests.leastAir(pair, nil, pill(FocusSpacing.pill, size)) >= FocusSpacing.air - epsilon, "\(id) \(row) px row")
            }
        }
    }
}
