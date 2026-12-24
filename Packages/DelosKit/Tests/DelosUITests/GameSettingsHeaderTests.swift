import CoreGraphics
import Testing
@testable import DelosUI

/// The per-game header row (the eyebrow over the game's name, the tabs and Reset all) on every shape at every interface size
/// (Android GameSettingsHeaderTest): a fixed height once clipped the name's descenders with larger text.
@Suite struct GameSettingsHeaderTests {
    /// Unbounded's ascender + descender (hhea), em.
    private let unboundedInk = 1.24

    /// Android's panels, the 13" and 11" iPads, a large and a small iPhone in landscape, iPhone SE (points, with their physical size),
    /// and Apple TV with its smallest text.
    private func stages() -> [(String, Stage)] {
        let panels = TestPanels.all + [TestPanel(name: "21:9", widthPx: 2520, heightPx: 1080, dpi: 369), TestPanel(name: "RG DDS bottom", widthPx: 960, heightPx: 720, dpi: 300)]
        let apple: [(String, Double, Double, Double?)] = [
            ("iPad 13", 1376, 1032, PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2)), ("iPad 11", 1194, 834, PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2)),
            ("iPhone Pro Max", 932, 430, PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3)), ("iPhone", 852, 393, PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3)),
            ("iPhone SE", 667, 375, PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 2)),
        ]
        return TestPanels.sizes.flatMap { size in
            panels.map { ("\($0) at \(size)", $0.stage(size)) }
                + apple.map { name, w, h, mm in ("\(name) at \(size)", Stage(size: CGSize(width: w, height: h), sizing: StageSizing(mmPerPoint: mm, size: size), minimumText: nil)) }
                + [("tv at \(size)", TestPanels.appleTV(size))]
        }
    }

    @Test func thePerGameHeaderHoldsItsLines() {
        for (name, stage) in stages() {
            let nameBox = GameSettingsLayout.headHeight(stage) - stage.textStagePx(16) * 1.2 - 4
            #expect(nameBox >= stage.textStagePx(GameSettingsLayout.nameSize) * max(1.35, unboundedInk) - 0.01, "\(name): the name gets \(nameBox) px")
        }
    }

    /// The wide list ends the same distance short of the panel on every stage, the ones whose panel grows with them too: on Apple TV's
    /// the rows and their values ran under it.
    @Test func thePerGameListEndsShortOfThePanel() {
        typealias L = GameSettingsLayout
        for (name, stage) in stages() where !stage.compact {
            let panelLeft = stage.width - stage.safe.trailing - SettingsLayout.titleX - SettingsFit.widePanel(stage)
            #expect(abs(panelLeft - (stage.safe.leading + L.listX + L.listWidth(stage)) - 38) < 0.01, "\(name)")
        }
        #expect(abs(L.listWidth(TestPanels.odin.stage()) - 1080) < 0.01)
    }

    /// The list and the panel keep the global settings' distances under the header row, and the banner holds the row.
    @Test func thePerGameHeaderKeepsTheSettingsGaps() {
        typealias L = GameSettingsLayout
        for (name, stage) in stages() {
            let under = L.headTop(stage) + L.headHeight(stage)
            #expect(L.headHeight(stage) >= SettingsLayout.tabsHeight, "\(name)")
            #expect(abs(L.listTop(stage) - under - (stage.compact ? 0 : L.headToList)) < 0.01, "\(name)")
            if !stage.compact { #expect(abs(L.panelTop(stage) - L.listTop(stage) - L.panelBelowList) < 0.01, "\(name)") }
            #expect(L.bannerHeight(stage) >= under, "\(name)")
        }
    }
}
