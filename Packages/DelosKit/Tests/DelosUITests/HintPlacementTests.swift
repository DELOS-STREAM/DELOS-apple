import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

/// The first-use hint never covers the control it talks about (its anchor), the focused control or the screen's title, and stays in the
/// content area (Android `HintPlacementTest`, ``HintLayout/fit(preferred:preferredCaret:area:anchor:keep:width:measure:)``; 2026-12-18: on
/// small screens Game info's hint covered Play and App settings and Home's the title; on the iPad Air it ran off the bottom). Game info's
/// and Home's screens as boxes on the Android shapes, the iPads and the iPhones, the hint's text wrapping as Figtree does (≈ .48 em).
@MainActor
@Suite struct HintPlacementTests {
    private var shapes: [(name: String, width: Double, height: Double)] {
        let panels = [TestPanels.odin, TestPanels.phone, TestPanels.thor, TestPanels.retroidMini,
                      TestPanel(name: "4 in 4:3", widthPx: 960, heightPx: 720, dpi: 300), TestPanels.sixteenTen]
        let android = panels.flatMap { panel in TestPanels.sizes.map { ("\(panel) at \($0)", panel.stage($0).width, panel.stage($0).height) } }
        let apple = (TestPanels.appleTablets + TestPanels.appleNotTablets).map { ("\($0)", $0.stage().width, $0.stage().height) }
        return android + apple
    }

    /// The Game info hint's text (about 90 characters at 25 px) on lines as wide as the pill leaves, its Tip line and Close chip.
    private func measure(_ max: Double) -> (width: Double, height: Double) {
        let frame = 30.0 + 44 + 56 + 20 + 30 + 20
        let text = 90 * 25 * 0.48
        let lines = Swift.max(ceil(text / (max - frame)), 1)
        return (Swift.min(max, frame + text), 18 + 18 + 16 * 1.2 + 4 + lines * 25 * 1.35 + 10 + 34)
    }

    private func area(_ width: Double, _ height: Double) -> HintBox {
        let a = ContentArea(stageHeight: height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        return HintBox(left: HintSize.side, top: a.top, right: width - HintSize.side, bottom: height - a.bottom)
    }

    private func fit(_ place: HintPlace, anchor: HintBox, area: HintBox, width: Double) -> HintLayout.Fit {
        let beside: Double? = if case .aboveEnd = place { HintLayout.besideWidth(anchor, stageWidth: width, safeRight: 0) } else { nil }
        let max = beside ?? HintLayout.width(place, stageWidth: width, safeLeft: 0, safeRight: 0)
        let probe = measure(beside != nil ? max - HintSize.caret / 2 : max)
        let tip = HintSize.caret / 2
        let preferred = HintLayout.place(place, stageWidth: width, areaTop: area.top, areaBottom: area.bottom, safeLeft: 0, safeRight: 0,
                                         hintWidth: probe.width + (beside != nil ? tip : 0), hintHeight: probe.height + (beside == nil ? tip : 0), anchor: anchor)
        return HintLayout.fit(preferred: preferred, preferredCaret: beside != nil ? .start : .down, area: area, anchor: anchor, keep: place.keep,
                              width: max, measure: measure)
    }

    private func inside(_ box: HintBox, _ area: HintBox) -> Bool {
        box.left >= area.left - 0.5 && box.right <= area.right + 0.5 && box.top >= area.top - 0.5 && box.bottom <= area.bottom + 0.5
    }

    @Test func gameInfosHintCoversNeitherTheCueNorTheButtons() {
        for shape in shapes {
            let area = area(shape.width, shape.height)
            let column = area.left + 0.13 * shape.width + 40
            let cue = HintBox(left: shape.width / 2 - 200, top: area.bottom - 50, right: shape.width / 2 + 200, bottom: area.bottom - 20)
            let buttons = HintBox(left: column, top: cue.top - 180, right: column + 520, bottom: cue.top - 100)
            let title = HintBox(left: column, top: area.top + 40, right: column + 500, bottom: area.top + 120)
            let fit = fit(.above(keep: [buttons, title]), anchor: cue, area: area, width: shape.width)
            #expect(inside(fit.box, area), "\(shape.name): \(fit.box)")
            #expect(!fit.box.overlaps(cue), "\(shape.name): over the cue")
            #expect(!fit.box.overlaps(buttons), "\(shape.name): over Play and App settings")
            if fit.caret == .down { #expect(fit.caretX >= cue.left && fit.caretX <= cue.right, "\(shape.name): the caret points at the cue") }
        }
    }

    @Test func homesHintCoversNeitherTheCoverNorTheTitle() {
        for shape in shapes {
            let area = area(shape.width, shape.height)
            let cover = HintBox(left: area.left, top: area.bottom - 0.34 * shape.height, right: area.left + 0.3 * shape.width, bottom: area.bottom)
            let title = HintBox(left: area.left, top: area.top + 50, right: area.left + 520, bottom: area.top + 140)
            let fit = fit(.aboveEnd(keep: [title]), anchor: cover, area: area, width: shape.width)
            #expect(inside(fit.box, area), "\(shape.name): \(fit.box)")
            #expect(!fit.box.overlaps(cover), "\(shape.name): over the cover")
            #expect(!fit.box.overlaps(title), "\(shape.name): over the title")
        }
    }

    /// Tablet layout B (the 11 in iPad, Android 16:10): the cue is below the screen, the hint points at the band's About heading, about
    /// 80 px under the stat row (2026-12-18: the hint beside the heading covered the stat row; Android `HintPlacementTest`).
    @Test func aTabletBandsHintCoversNeitherTheAboutHeadingNorTheStatRow() {
        for panel in TestPanels.appleTablets {
            let stage = panel.stage()
            let area = area(stage.width, stage.height)
            let column = area.left + 400
            let buttons = HintBox(left: column, top: area.top + 330, right: column + 520, bottom: area.top + 410)
            let stats = HintBox(left: column, top: buttons.bottom + 36, right: column + 560, bottom: buttons.bottom + 96)
            let title = HintBox(left: column, top: area.top + 40, right: column + 500, bottom: area.top + 120)
            let about = HintBox(left: area.left + 60, top: stats.bottom + 80, right: area.left + 220, bottom: stats.bottom + 124)
            let fit = fit(.above(keep: [buttons, title, stats]), anchor: about, area: area, width: stage.width)
            #expect(inside(fit.box, area), "\(panel): \(fit.box)")
            #expect(!fit.box.overlaps(about), "\(panel): over the About heading")
            #expect(!fit.box.overlaps(stats), "\(panel): over the stat row")
            #expect(!fit.box.overlaps(buttons), "\(panel): over Play and App settings")
        }
    }

    @Test func aHintWithRoomStandsWhereItAlwaysStood() {
        let area = HintBox(left: 72, top: 150, right: 1848, bottom: 940)
        let anchor = HintBox(left: 760, top: 880, right: 1160, bottom: 910)
        let preferred = HintBox(left: 500, top: 650, right: 1420, bottom: 854)
        let fit = HintLayout.fit(preferred: preferred, preferredCaret: .down, area: area, anchor: anchor,
                                 keep: [HintBox(left: 560, top: 500, right: 1100, bottom: 600)], width: 1776, measure: measure)
        #expect(fit.box == preferred)
        #expect(fit.caret == .down)
    }

    @Test func aCoverTitleClearsTheGameInfoChip() {
        // One line ending under the chip (starting at 300, its top 70 over the cover's lower edge) rises by 12 of air over it
        #expect(abs(CoverChipClear.lift(lines: [(480, 26)], chipLeft: 300, chipTop: 70, gap: 12) - (70 + 12 - 26)) < 0.001)
        // A title that ends before the chip, or a line already above it, stays
        #expect(CoverChipClear.lift(lines: [(280, 26)], chipLeft: 300, chipTop: 70, gap: 12) == 0)
        #expect(CoverChipClear.lift(lines: [(600, 90)], chipLeft: 300, chipTop: 70, gap: 12) == 0)
    }

    @Test func theSideCaretIsTheDownCaretTurned() {
        // The one pointer shape: the side caret's tail is the down caret's, the same size and rounding (owner, 2026-12-18)
        let tip = 16.0
        let down = HintCaretOutline.tail(cx: 0, box: 0, tip: tip)
        #expect(down.count == 6)
        let reach = down.compactMap { command -> Double? in if case .quad(_, _, _, let y) = command { y } else { nil } }.max() ?? 0
        #expect(abs(reach - (tip - tip * 0.25)) < 0.001, "the tail is tip long to its rounded end")
        #expect(HintCaretOutline.baseHalf(tip) == 1.5 * tip)
    }
}
