import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

/// The first-use hint is anchored to what it points at and only stays inside the content area and off its anchor (Android
/// `HintPlacementTest`, ``HintLayout/fit(preferred:preferredCaret:area:anchor:width:measure:)``; owner, 2026-12-18: it moves off nothing
/// else, Game info's stands centred over its cue; on the iPad Air it ran off the bottom). Game info's and Home's screens as boxes on the
/// Android shapes, the iPads and the iPhones, the hint's text wrapping as Figtree does (≈ .48 em).
@MainActor
@Suite struct HintPlacementTests {
    private var shapes: [(name: String, width: Double, height: Double)] {
        let panels = [TestPanels.odin, TestPanels.phone, TestPanels.thor, TestPanels.retroidMini,
                      TestPanel(name: "4 in 4:3", widthPx: 960, heightPx: 720, dpi: 300), TestPanels.sixteenTen, narrow]
        let android = panels.flatMap { panel in TestPanels.sizes.map { ("\(panel) at \($0)", panel.stage($0).width, panel.stage($0).height) } }
        let apple = (TestPanels.appleTablets + TestPanels.appleNotTablets).map { ("\($0)", $0.stage().width, $0.stage().height) }
        return android + apple
    }

    /// The Game info hint's text (about 90 characters at 25 px) on lines as wide as the pill leaves, its Tip line and Close chip.
    private func measure(_ max: Double) -> (width: Double, height: Double) {
        let frame = 30.0 + 44 + 56 + 20 + 30 + 20
        let text = 90 * 25 * 0.48
        let lines = Swift.max(ceil(text / (max - frame)), 1)
        return (Swift.min(max, frame + text), 18 + 18 + 16 * 1.2 + 4 + lines * 25 * GlyphText.lineEm + HintSize.closeGap + 34)
    }

    /// The showcase's narrow stage (Android preview shape 1240x1080@420): no room for Home's tip beside the cover.
    private let narrow = TestPanel(name: "1240 × 1080", widthPx: 1240, heightPx: 1080, dpi: 420)

    /// Home on a standard stage, the wide first cover focused (the showcase's Elden Ring) at the row's start, its prototype size
    /// (Android `HintPlacementTest.wideHome`).
    private func wideCover(_ area: HintBox) -> HintBox {
        HintBox(left: HomeLayout.side, top: area.bottom - HomeCompact.coverHeight, right: HomeLayout.side + HomeCompact.wide, bottom: area.bottom)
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
        return HintLayout.fit(preferred: preferred, preferredCaret: beside != nil ? .start : .down, area: area, anchor: anchor,
                              width: max, measure: measure)
    }

    private func inside(_ box: HintBox, _ area: HintBox) -> Bool {
        box.left >= area.left - 0.5 && box.right <= area.right + 0.5 && box.top >= area.top - 0.5 && box.bottom <= area.bottom + 0.5
    }

    /// [fit] lands onto [anchor] (``HintLayout/landsOn(_:_:)``), or stands above it pushed down by the area's top: at least a third on
    /// it, its caret's tip still inside it (Android `HintPlacementTest.lands`).
    private func lands(_ fit: HintLayout.Fit, _ anchor: HintBox, _ area: HintBox) -> Bool {
        HintLayout.landsOn(fit.box, anchor) || (fit.caret == .down && fit.box.top <= area.top + 0.5
            && fit.box.bottom >= anchor.top + fit.box.height * HintSize.ontoShare - 0.5 && fit.box.bottom <= anchor.bottom + 0.5)
    }

    private func cue(_ width: Double, _ area: HintBox) -> HintBox {
        HintBox(left: width / 2 - 200, top: area.bottom - 50, right: width / 2 + 200, bottom: area.bottom - 20)
    }

    @Test func gameInfosHintStaysInsideTheAreaOffItsCue() {
        for shape in shapes {
            let area = area(shape.width, shape.height)
            let cue = cue(shape.width, area)
            let fit = fit(.above, anchor: cue, area: area, width: shape.width)
            #expect(inside(fit.box, area), "\(shape.name): \(fit.box)")
            #expect(!fit.box.overlaps(cue), "\(shape.name): over the cue")
            if fit.caret == .down { #expect(fit.caretX >= cue.left && fit.caretX <= cue.right, "\(shape.name): the caret points at the cue") }
        }
    }

    /// Owner, 2026-12-18: on the Odin the tip moved to the bottom right, off the stat row; it stands centred over the cue it points at.
    @Test func onTheOdinGameInfosHintStandsCentredOverItsCuePointingDown() {
        let stage = TestPanels.odin.stage()
        let area = area(stage.width, stage.height)
        let cue = cue(stage.width, area)
        let fit = fit(.above, anchor: cue, area: area, width: stage.width)
        #expect(fit.caret == .down)
        #expect(abs(fit.box.midX - cue.midX) < 0.5)
        #expect(abs(fit.caretX - cue.midX) < 0.5)
        #expect(abs(fit.box.bottom - (cue.top - HintSize.anchorGap)) < 0.5)
    }

    @Test func homesHintStaysInsideTheAreaOffItsCover() {
        for shape in shapes {
            let area = area(shape.width, shape.height)
            let cover = HintBox(left: area.left, top: area.bottom - 0.34 * shape.height, right: area.left + 0.3 * shape.width, bottom: area.bottom)
            let fit = fit(.aboveEnd, anchor: cover, area: area, width: shape.width)
            #expect(inside(fit.box, area), "\(shape.name): \(fit.box)")
            // Beside or above it, it lands onto the cover by a third (owner, 2026-12-19), never further
            #expect(lands(fit, cover, area), "\(shape.name): over the cover")
            #expect(fit.box.overlaps(cover), "\(shape.name): off the cover")
        }
    }

    /// Owner, 2026-12-19: at 1240 × 1080 the tip floated above the cover, off it; with no room beside it, it stands above the cover with a
    /// third of its height on it, its pointer down into the cover, where the ripple starts (Android
    /// `HintPlacementTest.onANarrowStageHomesHintLandsOntoTheCoverFromAbove`).
    @Test func onANarrowStageHomesHintLandsOntoTheCoverFromAbove() {
        let stage = narrow.stage()
        let area = area(stage.width, stage.height)
        let cover = wideCover(area)
        let fit = fit(.aboveEnd, anchor: cover, area: area, width: stage.width)
        #expect(fit.caret == .down)
        // At least a third of it on the cover; more only where the area's top pushes it down (the taller glyph lines)
        #expect(fit.box.bottom >= cover.top + fit.box.height * HintSize.ontoShare - 0.5, "\(fit.box)")
        #expect(lands(fit, cover, area), "\(fit.box)")
        #expect(inside(fit.box, area), "\(fit.box)")
        #expect(fit.caretX >= cover.left && fit.caretX <= cover.right)
    }

    /// The same wide cover on the Odin's 16:9 stage leaves room beside it: a third of the bubble's width on the cover's end.
    @Test func onTheOdinHomesHintLandsOntoTheWideCoverBesideIt() {
        let stage = TestPanels.odin.stage()
        let area = area(stage.width, stage.height)
        let cover = wideCover(area)
        let fit = fit(.aboveEnd, anchor: cover, area: area, width: stage.width)
        #expect(fit.caret == .start)
        #expect(abs(fit.box.left - (cover.right - fit.box.width * HintSize.ontoShare)) < 0.5)
        #expect(inside(fit.box, area), "\(fit.box)")
    }

    /// Owner, 2026-12-19: the bubble taps onto the focused cover, a third of it on the cover (``HintSize/ontoShare``), where the ripple starts.
    @Test func onTheOdinHomesHintLandsOntoTheCoversEdge() {
        let stage = TestPanels.odin.stage()
        let area = area(stage.width, stage.height)
        let cover = HintBox(left: area.left, top: area.bottom - 0.34 * stage.height, right: area.left + 0.3 * stage.width, bottom: area.bottom)
        let fit = fit(.aboveEnd, anchor: cover, area: area, width: stage.width)
        #expect(fit.caret == .start)
        #expect(abs(fit.box.left - (cover.right - fit.box.width * HintSize.ontoShare)) < 0.5)
        #expect(inside(fit.box, area))
        #expect(fit.box.top >= cover.top && fit.box.bottom <= cover.bottom)
    }

    @Test func aHintWithRoomStandsWhereItAlwaysStood() {
        // It covers what lies between it and its anchor (here a row of buttons): it moves off nothing but its anchor
        let area = HintBox(left: 72, top: 150, right: 1848, bottom: 940)
        let anchor = HintBox(left: 760, top: 880, right: 1160, bottom: 910)
        let preferred = HintBox(left: 500, top: 650, right: 1420, bottom: 854)
        let fit = HintLayout.fit(preferred: preferred, preferredCaret: .down, area: area, anchor: anchor, width: 1776, measure: measure)
        #expect(fit.box == preferred)
        #expect(fit.caret == .down)
    }

    @Test func aHintThatWouldLeaveTheAreaStaysInsideIt() {
        // The anchor near the area's top: no room over it, the hint stands beside it, its caret at it (an iPad's About heading)
        let area = HintBox(left: 72, top: 150, right: 1848, bottom: 940)
        let anchor = HintBox(left: 700, top: 200, right: 860, bottom: 244)
        let preferred = HintLayout.place(.above, stageWidth: 1920, areaTop: area.top, areaBottom: area.bottom, safeLeft: 0, safeRight: 0,
                                         hintWidth: 900, hintHeight: 200, anchor: anchor)
        let fit = HintLayout.fit(preferred: preferred, preferredCaret: .down, area: area, anchor: anchor, width: 1776, measure: measure)
        #expect(inside(fit.box, area), "\(fit.box)")
        #expect(abs(fit.box.left - (anchor.right - fit.box.width * HintSize.ontoShare)) < 0.5)
        #expect(fit.caret == .start)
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

    /// The outline has no corner (owner, 2026-12-18: the pointer's joint read jagged): every piece leaves where the one before arrives.
    @Test func theCaretOutlineHasNoCorner() {
        for (height, tip) in [(140.0, 11.0), (120, 16), (96, 16)] {
            let commands = HintCaretOutline.commands(width: 800, height: height, corner: 999, caretX: 400, tip: tip)
            var at = (0.0, 0.0)
            var dirs: [((Double, Double), (Double, Double))] = []
            func d(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) { (b.0 - a.0, b.1 - a.1) }
            for command in commands {
                switch command {
                case .move(let x, let y): at = (x, y)
                case .line(let x, let y):
                    if hypot(x - at.0, y - at.1) > 1e-3 { dirs.append((d(at, (x, y)), d(at, (x, y)))) }
                    at = (x, y)
                case .quad(let cx, let cy, let x, let y): dirs.append((d(at, (cx, cy)), d((cx, cy), (x, y)))); at = (x, y)
                case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y): dirs.append((d(at, (c1x, c1y)), d((c2x, c2y), (x, y)))); at = (x, y)
                }
            }
            for i in dirs.indices {
                let a = dirs[i].1, b = dirs[(i + 1) % dirs.count].0
                let angle = atan2(a.0 * b.1 - a.1 * b.0, a.0 * b.0 + a.1 * b.1) * 180 / .pi
                #expect(abs(angle) < 0.5, "height \(height) tip \(tip) joint \(i): \(angle)°")
            }
        }
    }

    /// A corner of the box is a quarter circle as every other pill's: its middle lies on the circle.
    @Test func theCaretOutlineCornersAreRound() {
        let r = 50.0
        let corner = HintCaretOutline.commands(width: 800, height: 116, corner: r, caretX: 400, tip: 16).compactMap { command -> [Double]? in
            if case .cubic(let a, let b, let c, let d, let e, let f) = command { [a, b, c, d, e, f] } else { nil }
        }.first!
        let x = 0.125 * 750 + 0.375 * corner[0] + 0.375 * corner[2] + 0.125 * corner[4]
        let y = 0.375 * corner[1] + 0.375 * corner[3] + 0.125 * corner[5]
        #expect(abs(hypot(x - 750, y - r) - r) < 0.1)
    }
}
