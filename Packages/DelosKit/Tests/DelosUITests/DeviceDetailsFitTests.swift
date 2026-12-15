import Foundation
import Testing
@testable import DelosUI

/// The device page's layout on the stage shapes and interface sizes the app runs at (`DeviceDetailsFitTest` of DELOS for Android:
/// English, the AYN Odin 2 Portal Max's seven facts). The page is modelled as it lays out: texts grow with the interface size [s] (the
/// title's line is 1.24 × 56, the note's 1.2 × 24, the note 868 px across on one line at 100 %, the title 475), the table's rows stay
/// 74 px high, OK 76 × 150 (prototype `build/layout-protos2/a/p2-device.html`).
@Suite struct DeviceDetailsFitTests {
    private typealias F = DeviceDetailsFit
    private let reach = FocusSpacing.pillReach()

    private struct Shape { let width: Double, height: Double }

    private let wide = Shape(width: 1920, height: 1080)
    private let low = Shape(width: 2233, height: 1005) // 20:9
    private let square = Shape(width: 1116, height: 1116) // 1:1, compact
    private let thor = Shape(width: 1099, height: 957) // the AYN Thor's lower screen, compact
    private let tall = Shape(width: 1920, height: 1200) // 16:10
    private let tablet = Shape(width: 1860, height: 1395) // 4:3

    private func areaWidth(_ shape: Shape) -> Double { shape.width - 2 * Compact.side }

    private func areaHeight(_ shape: Shape, _ s: Double) -> Double {
        ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, reach: reach).height
    }

    /// Each layout as measured on [shape] at [s], in the order the page tries them.
    private func needs(_ shape: Shape, _ s: Double) -> [F.Need] {
        let area = areaWidth(shape)
        let title = 56 * 1.24 * s
        let titleWidth = 475 * s
        let noteLine = 24 * 1.2 * s
        let noteWidth = 868 * s
        func note(_ width: Double) -> Double { (noteWidth / width).rounded(.up) * noteLine }
        let value = min(620, shape.width - 2 * Compact.side - 80 - 320)
        let card = 80 + 320 + value
        let table = 2 * 8.0 + 7 * 74 + 6 * 1
        let pager = 2 * 8 + F.strip + 1 + 4 * 74 + 3 * 1
        let ok = FocusSpacing.pillHeight
        let okWidth = 150.0
        let head = max(F.headMin, titleWidth)
        return F.Layout.allCases.map { layout in
            switch layout {
            case .today: return F.Need(layout: layout, width: max(card, noteWidth, titleWidth),
                                height: title + F.titleNote + noteLine + F.head + table + F.foot + ok)
            case .side: return F.Need(layout: layout, width: head + F.sideGap + card,
                               height: max(table, title + F.titleNote + note(head) + F.foot + ok))
            case .pages: return F.Need(layout: layout, width: max(card, min(noteWidth, area)),
                                height: title + F.titleNote + note(area) + F.floorHead + pager + F.floorFoot + ok)
            case .pagesFoot:
                let foot = F.footWidth(area: area, card: card, reach: reach)
                return F.Need(layout: layout, width: max(card, foot),
                              height: title + F.floorHead + pager + F.floorFoot + max(ok, note(foot - okWidth - F.footGap)))
            }
        }
    }

    private func chosen(_ shape: Shape, _ s: Double) -> F.Need { F.choose(needs(shape, s), width: areaWidth(shape), height: areaHeight(shape, s))! }

    @Test func todaysPageStaysWhereItFits() {
        // 16:10 and 4:3 keep F2 at every size; 1:1 at 100 % too (its one-line note still inside the sides)
        for s in [1.0, 1.2, 1.3] {
            #expect(chosen(tall, s).layout == .today)
            #expect(chosen(tablet, s).layout == .today)
        }
        #expect(chosen(square, 1).layout == .today)
    }

    @Test func wideStagesPutTheHeadingBesideTheTable() {
        // 16:9 fails today at every size (16:9 at 120 % needed 810 of 735 px); the heading beside the unchanged table fits with room
        for s in [1.0, 1.2, 1.3] {
            #expect(needs(wide, s)[0].height > areaHeight(wide, s))
            for shape in [wide, low] {
                let need = chosen(shape, s)
                #expect(need.layout == .side)
                #expect(areaHeight(shape, s) - need.height > 100)
            }
        }
    }

    @Test func compactStagesPageTheTable() {
        // 1:1 at 120 / 130 % (its one-line note runs past the sides) and Thor at 100 %: pages under the note; Thor at 120 / 130 %: the
        // note beside OK
        #expect(chosen(square, 1.2).layout == .pages)
        #expect(chosen(square, 1.3).layout == .pages)
        #expect(chosen(thor, 1).layout == .pages)
        #expect(chosen(thor, 1.2).layout == .pagesFoot)
        #expect(chosen(thor, 1.3).layout == .pagesFoot)
        for (shape, s) in [(square, 1.2), (square, 1.3), (thor, 1.0), (thor, 1.2), (thor, 1.3)] {
            let need = chosen(shape, s)
            #expect(need.height <= areaHeight(shape, s) && need.width <= areaWidth(shape))
        }
    }

    @Test func nothingFittingShowsTheLastLayout() {
        #expect(F.choose(needs(thor, 1.3), width: areaWidth(thor), height: 300)?.layout == .pagesFoot)
    }

    @Test func theRoomLeftGrowsTheGapsBackToTheDesign() {
        let floors = F.gaps(need: 600, height: 600)
        #expect(floors.head == F.floorHead && floors.foot == F.floorFoot)
        // Half the room to the heading's gap first, the rest to OK's, neither past F2's 30 / 36
        let some = F.gaps(need: 600, height: 604)
        #expect(abs(some.head - (F.floorHead + 2)) < 0.001)
        #expect(abs(some.foot - (F.floorFoot + 2)) < 0.001)
        let full = F.gaps(need: 600, height: 700)
        #expect(full.head == F.head && full.foot == F.foot)
    }

    @Test func theTableSplitsIntoFourAndThreeRows() {
        #expect(F.pageCount(7) == 2)
        #expect(F.pageCount(4) == 1)
        // The note beside OK stays inside the area with OK's reach at both ends
        #expect(abs(F.footWidth(area: 1099 - 2 * Compact.side, card: 955, reach: reach) - (1099 - 2 * Compact.side - 2 * reach)) < 0.001)
        #expect(abs(F.footWidth(area: 1776, card: 600, reach: reach) - F.footMin) < 0.001)
    }
}
