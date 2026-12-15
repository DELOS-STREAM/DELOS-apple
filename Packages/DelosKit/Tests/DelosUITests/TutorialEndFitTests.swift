import CoreGraphics
import CoreText
import Testing
@testable import DelosUI

/// The tutorial's end page (Android TutorialLessonFitTest `theEndPageScalesItsCheckAndFallsBackOnTheShortestStages`), measured
/// with the real fonts on the Apple stages.
@Suite struct TutorialEndFitTests {
    private func end(_ stage: Stage) -> EndFit {
        let room = stage.compact ? 0 : EndSize.buttonRoom
        let area = stage.contentArea(.edge, .pageHintBar, reach: stage.compact ? EndSize.buttonReach : 0)
        let width = stage.width - 2 * (stage.compact ? Compact.margin : 0) - stage.safe.leading - stage.safe.trailing
        func h(_ text: String, _ font: CTFont, _ w: Double) -> Double { Double(DelosFonts.height(text, font, width: CGFloat(w * stage.scale))) / stage.scale }
        return endPageFit(height: area.height, compactScale: stage.compactScale,
                          kicker: h(L("tutorial_end_benchmark_kicker").uppercased(), DelosFonts.figtreeFont(stage.tpx(22), weight: 600), width),
                          title: h(L("tutorial_end_benchmark"), DelosFonts.unboundedFont(stage.tpx(stage.compact ? 60 : 84), weight: 700), width),
                          note: h(L("tutorial_end_benchmark_note"), DelosFonts.figtreeFont(stage.tpx(30)), min(EndSize.noteMax, width)), buttonRoom: room)
    }

    @Test func sixteenNineKeepsTodaysPage() {
        for s in [1.0, 1.2, 1.3] {
            let fit = end(Stage(size: CGSize(width: 1920, height: 1080), textScale: s))
            #expect(fit == EndFit(layout: .a, check: EndSize.check, gapScale: 1), "\(s)")
        }
    }

    // Android TutorialLessonFit.kt `endPageFit` (2026-12-15): A, or straight to the 64 px check in the kicker's row
    @Test func aShortBlockTakesTheSmallRowDirectly() {
        let rest: Double = 40.0 + 30.0 + 20.0 + 90.0 + 22.0 + 80.0 + 60.0 + 86.0 + 88.0
        #expect(endPageFit(height: rest + 200, compactScale: 1, kicker: 30, title: 90, note: 80, buttonRoom: 44).check == 200)
        let small = EndFit(layout: .c, check: EndSize.checkSmall, gapScale: 1)
        #expect(endPageFit(height: rest + 150, compactScale: 1, kicker: 30, title: 90, note: 80, buttonRoom: 44) == small)
        // C's own height: the check beside the kicker, its 40 px button gap
        let c = endPageHeight(small, kicker: 30, title: 90, note: 80, buttonRoom: 44)
        #expect(c == 64 + 20 + 90 + 22 + 80 + 40 + 86 + 88)
    }
}
