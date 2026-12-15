import CoreGraphics
import Testing
@testable import DelosUI

/// The per-game header (the eyebrow over the game's name) at the interface sizes 100 to 130 % (Android GameSettingsHeaderTest):
/// it used to keep a fixed 92 / 88 px, so the name's marquee clipped its descenders at the larger sizes.
@Suite struct GameSettingsHeaderTests {
    private let scales = [1.0, 1.1, 1.2, 1.3]
    /// Unbounded's ascender + descender (hhea), em.
    private let unboundedInk = 1.24

    /// 16:9, the 13" and 11" iPads, a large and a small iPhone in landscape, iPhone SE (points), and Apple TV with its 24 pt
    /// smallest text.
    private func stages() -> [(String, Stage)] {
        let sizes: [(Double, Double)] = [(1920, 1080), (1366, 1024), (1194, 834), (932, 430), (852, 393), (667, 375)]
        return scales.flatMap { scale in
            sizes.map { w, h in ("\(Int(w))x\(Int(h)) \(scale)", Stage(size: CGSize(width: w, height: h), textScale: scale, minimumText: 0)) }
                + [("tv \(scale)", Stage(size: CGSize(width: 1920, height: 1080), textScale: scale, minimumText: Stage.tvMinimumText))]
        }
    }

    @Test func thePerGameHeaderHoldsItsScaledLines() {
        for (name, stage) in stages() {
            let nameBox = GameSettingsLayout.headHeight(stage) - stage.textStagePx(16) * 1.2 - 4
            #expect(nameBox >= stage.textStagePx(46) * max(1.35, unboundedInk) - 0.01, "\(name): the name gets \(nameBox) px")
        }
    }

    @Test func thePerGameHeaderGrowsWithoutMovingItsGaps() {
        typealias L = GameSettingsLayout
        for (name, stage) in stages() {
            let head = L.headTop(stage)
            let headHeight = L.headHeight(stage)
            let base = stage.textScale == 1 && stage.minimumText == 0
            if stage.compact {
                if base { #expect(headHeight == L.compactHeadHeight, "\(name)") }
                #expect(abs(head + headHeight - L.listTop(stage)) < 0.01, "\(name)")
                #expect(L.bannerHeight(stage) - head - headHeight >= L.compactBannerBelowHead - L.compactHeadHeight - 0.01, "\(name)")
            } else {
                if base { #expect(headHeight == L.headHeight, "\(name)") }
                let under = head + headHeight
                #expect(abs(L.headToTabs - L.headHeight - (L.tabsTop(stage) - under)) < 0.01, "\(name)")
                #expect(abs(L.headToList - L.headHeight - (L.listTop(stage) - under)) < 0.01, "\(name)")
                #expect(abs(L.headToPanel - L.headHeight - (L.panelTop(stage) - under)) < 0.01, "\(name)")
                #expect(L.bannerHeight(stage) >= L.tabsTop(stage) + SettingsLayout.tabsHeight, "\(name)")
            }
        }
    }
}
