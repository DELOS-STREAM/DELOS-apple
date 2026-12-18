import CoreGraphics
import Testing
@testable import DelosUI

/// The per-game header (the eyebrow over the game's name) on every shape at every interface size (Android GameSettingsHeaderTest): it
/// used to keep a fixed 92 / 88 px, so the name's marquee clipped its descenders with larger text.
@Suite struct GameSettingsHeaderTests {
    /// Unbounded's ascender + descender (hhea), em.
    private let unboundedInk = 1.24

    /// Android's panels, the 13" and 11" iPads, a large and a small iPhone in landscape, iPhone SE (points, with their physical size),
    /// and Apple TV with its 24 pt smallest text.
    private func stages() -> [(String, Stage)] {
        let panels = TestPanels.all + [TestPanel(name: "21:9", widthPx: 2520, heightPx: 1080, dpi: 369), TestPanel(name: "RG DDS bottom", widthPx: 960, heightPx: 720, dpi: 300)]
        let apple: [(String, Double, Double, Double?)] = [
            ("iPad 13", 1376, 1032, PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2)), ("iPad 11", 1194, 834, PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2)),
            ("iPhone Pro Max", 932, 430, PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3)), ("iPhone", 852, 393, PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3)),
            ("iPhone SE", 667, 375, PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 2)),
        ]
        return TestPanels.sizes.flatMap { size in
            panels.map { ("\($0) at \(size)", $0.stage(size)) }
                + apple.map { name, w, h, mm in ("\(name) at \(size)", Stage(size: CGSize(width: w, height: h), sizing: StageSizing(mmPerPoint: mm, size: size), minimumText: 0)) }
                + [("tv at \(size)", Stage(size: CGSize(width: 1920, height: 1080), sizing: StageSizing(size: size), minimumText: Stage.tvMinimumText))]
        }
    }

    @Test func thePerGameHeaderHoldsItsLines() {
        for (name, stage) in stages() {
            let nameBox = GameSettingsLayout.headHeight(stage) - stage.textStagePx(16) * 1.2 - 4
            #expect(nameBox >= stage.textStagePx(46) * max(1.35, unboundedInk) - 0.01, "\(name): the name gets \(nameBox) px")
        }
    }

    @Test func thePerGameHeaderKeepsItsGaps() {
        typealias L = GameSettingsLayout
        for (name, stage) in stages() {
            let head = L.headTop(stage)
            let headHeight = L.headHeight(stage)
            let base = stage.minimumText == 0
            if stage.compact {
                if base { #expect(headHeight == max(L.compactHeadHeight, L.titleHeight(stage)), "\(name)") }
                #expect(abs(head + headHeight - L.listTop(stage)) < 0.01, "\(name)")
                #expect(L.bannerHeight(stage) - head - headHeight >= L.compactBannerBelowHead - L.compactHeadHeight - 0.01, "\(name)")
            } else {
                if base { #expect(headHeight == max(L.headHeight, L.titleHeight(stage)), "\(name)") }
                let under = head + headHeight
                #expect(abs(L.headToTabs - L.headHeight - (L.tabsTop(stage) - under)) < 0.01, "\(name)")
                #expect(abs(L.headToList - L.headHeight - (L.listTop(stage) - under)) < 0.01, "\(name)")
                #expect(abs(L.headToPanel - L.headHeight - (L.panelTop(stage) - under)) < 0.01, "\(name)")
                #expect(L.bannerHeight(stage) >= L.tabsTop(stage) + SettingsLayout.tabsHeight, "\(name)")
            }
        }
    }
}
