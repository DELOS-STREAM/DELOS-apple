import Foundation
import Testing
@testable import DelosUI

/// The device page's layout on the stage shapes and interface sizes the app runs at (`DeviceDetailsFitTest` of DELOS for Android:
/// English, the AYN Odin 2 Portal Max's seven facts). The page is modelled as it lays out in stage px (the title's line is 1.24 × 56,
/// the note's 1.2 × 24, the note 868 px across on one line, the title 475), the table's rows 74 px high, OK 76 × 150 (prototype
/// `build/layout-protos2/a/p2-device.html`). The interface size changes the stage.
@Suite struct DeviceDetailsFitTests {
    private typealias F = DeviceDetailsFit
    private let reach = FocusSpacing.pillReach()

    private struct Shape {
        let name: String, width: Double, height: Double
        var compact = false
    }

    private static func shape(_ panel: TestPanel, _ size: Double = 1) -> Shape {
        let stage = panel.stage(size)
        return Shape(name: "\(panel)", width: stage.width, height: stage.height, compact: stage.compact)
    }

    private var wide: Shape { Self.shape(TestPanels.odin) }
    private var low: Shape { Self.shape(TestPanel(name: "20:9 low", widthPx: 2400, heightPx: 1080, dpi: 400)) } // 2233 x 1005
    private var square: Shape { Self.shape(TestPanels.square) }
    private var thor: Shape { Self.shape(TestPanels.thor) } // the AYN Thor's lower screen
    private var tall: Shape { Self.shape(TestPanels.sixteenTen) }
    private var tablet: Shape { Self.shape(TestPanel(name: "4:3 large", widthPx: 1600, heightPx: 1200, dpi: 320)) } // 1860 x 1395

    private func areaWidth(_ shape: Shape) -> Double { shape.width - 2 * Compact.side }

    private func areaHeight(_ shape: Shape) -> Double {
        ContentArea(stageHeight: shape.height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, reach: reach).height
    }

    /// The title (56 px, letter spacing −0.01 em) and the note (24 px) on one line, per language (Chromium, the app's fonts).
    private let words: [String: (title: Double, note: Double)] = ["en": (475, 868), "cs": (760, 855), "de": (470, 1053)]

    /// Each layout as measured on [shape] in [lang], in the order the page tries them.
    private func needs(_ shape: Shape, _ lang: String = "en") -> [F.Need] {
        let area = areaWidth(shape)
        let w = words[lang]!
        let titleLine = 56 * 1.24
        let titleWidth = w.title
        // The paged layouts keep the title inside the area: a wider one wraps
        let title = (titleWidth / area).rounded(.up) * titleLine
        let small = shape.compact ? 42.0 : 44
        let smallTitle = (titleWidth * small / 56 / area).rounded(.up) * small * 1.24
        let noteLine = 24 * 1.2
        let noteWidth = w.note
        func note(_ width: Double) -> Double { (noteWidth / width).rounded(.up) * noteLine }
        let value = min(620, shape.width - 2 * Compact.side - 80 - 320)
        let card = 80 + 320 + value
        let table = 2 * 8.0 + 7 * 74 + 6 * 1
        let pager = 2 * 8 + F.strip + 1 + 4 * 74 + 3 * 1
        let ok = FocusSpacing.pillHeight
        let okWidth = 150.0
        let head = max(F.headMin, titleWidth)
        let foot = F.footWidth(area: area, card: card, reach: reach)
        let footLine = max(ok, note(foot - okWidth - F.footGap))
        return F.Layout.allCases.map { layout in
            switch layout {
            case .today: return F.Need(layout: layout, width: max(card, noteWidth, titleWidth),
                                height: titleLine + F.titleNote + noteLine + F.head + table + F.foot + ok)
            case .side: return F.Need(layout: layout, width: head + F.sideGap + card,
                               height: max(table, titleLine + F.titleNote + note(head) + F.foot + ok))
            case .pages: return F.Need(layout: layout, width: max(card, min(noteWidth, area)),
                                height: title + F.titleNote + note(area) + F.floorHead + pager + F.floorFoot + ok)
            case .pagesFoot: return F.Need(layout: layout, width: max(card, foot), height: title + F.floorHead + pager + F.floorFoot + footLine)
            case .pagesSmall: return F.Need(layout: layout, width: max(card, foot), height: smallTitle + F.floorHead + pager + F.floorFoot + footLine)
            case .sideLow:
                let lowCard = 2 * F.lowPad + F.lowLabel + F.lowValue(area: area, head: head, most: value)
                return F.Need(layout: layout, width: head + F.sideGap + lowCard,
                              height: max(2 * 8.0 + 7 * F.lowRow + 6, titleLine + F.titleNote + note(head) + F.foot + ok))
            }
        }
    }

    private func chosen(_ shape: Shape, _ lang: String = "en") -> F.Need {
        F.choose(needs(shape, lang), width: areaWidth(shape), height: areaHeight(shape))!
    }

    @Test func todaysPageStaysWhereItFits() {
        // 16:10 and 4:3 keep F2
        #expect(chosen(tall).layout == .today)
        #expect(chosen(tablet).layout == .today)
        // 1:1 pages under the note: the zoomed bars took its room for F2
        #expect(chosen(square).layout == .pages)
    }

    @Test func wideStagesPutTheHeadingBesideTheTable() {
        // 16:9 fails today; the heading beside the unchanged table fits with room
        #expect(needs(wide)[0].height > areaHeight(wide))
        for shape in [wide, low] {
            let need = chosen(shape)
            #expect(need.layout == .side, "\(shape.name)")
            #expect(areaHeight(shape) - need.height > 100, "\(shape.name) spare")
        }
    }

    @Test func compactStagesPageTheTable() {
        // Thor: pages under the note
        let need = chosen(thor)
        #expect(need.layout == .pages)
        #expect(need.height <= areaHeight(thor) && need.width <= areaWidth(thor))
    }

    @Test func okKeepsTheFocusAirOnEveryShapeSizeAndLanguage() {
        // Owner, 2026-12-15 (prototype `build/focus-air-protos/details`, B): the table → OK floor is OK's reach and the focus air (35.68,
        // not 2 × reach + 8 = 31.36); a stage too low for the big title's pages takes the small title, and so does a title too wide for
        // the area
        #expect(abs(FocusSpacing.pill.air(FocusSpacing.pillHeight, gap: F.floorFoot) - FocusSpacing.air) < 0.001)
        // Lead's call 2026-12-18 (L12): where no layout fits (the Retroid Mini and the Pocket Micro at 100 / 120 %), the last one
        // scrolls; only then
        for lang in words.keys.sorted() { for panel in TestPanels.all + [TestPanels.threeTwo] { for size in TestPanels.sizes {
            let shape = Self.shape(panel, size)
            let id = "\(lang) \(panel) at \(size) (\(shape.width) x \(shape.height))"
            let need = chosen(shape, lang)
            #expect(need.width <= areaWidth(shape) + 0.01, "\(id) \(need.layout) fits across: \(need.width) in \(areaWidth(shape))")
            if F.scrolls(need, height: areaHeight(shape)) {
                #expect(need.layout == .pagesSmall, "\(id)")
                #expect(!needs(shape, lang).contains { $0.width <= areaWidth(shape) + 0.01 && $0.height <= areaHeight(shape) + 0.01 },
                        "\(id) scrolls although a layout fits")
            } else if size == 1 {
                #expect(need.layout != .pagesSmall, "\(id) \(need.layout)")
            }
        } } }
        for lang in words.keys.sorted() { for panel in TestPanels.neverScroll {
            let shape = Self.shape(panel)
            #expect(!F.scrolls(chosen(shape, lang), height: areaHeight(shape)), "\(lang) \(panel) never scrolls")
        } }
        let micro = Self.shape(TestPanels.micro)
        #expect(F.scrolls(chosen(micro), height: areaHeight(micro)))
    }

    @Test func aPhonePutsTheWholeTableBesideItsHeading() {
        // Areas under the benchmark's page dots as an iPhone 18 Pro Max (measured), 14 Pro Max and 17 have them: wide and low. They scrolled,
        // with the title and OK's glow cut off (owner's iPhone, 2027-01-02)
        for (width, height) in [(1445.0, 468.0), (1400, 449), (1290, 430)] {
            let value = F.lowValue(area: width, head: F.headMin, most: 620)
            #expect(value >= F.lowValueMin && F.headMin + F.sideGap + 2 * F.lowPad + F.lowLabel + value <= width, "\(width)")
            let low = F.Need(layout: .sideLow, width: F.headMin + F.sideGap + 2 * F.lowPad + F.lowLabel + value, height: 2 * 8 + 7 * F.lowRow + 6)
            let small = F.Need(layout: .pagesSmall, width: 1020, height: 557)
            #expect(F.choose([small, low], width: width, height: height)?.layout == .sideLow, "\(width) x \(height)")
        }
    }

    @Test func nothingFittingShowsTheLastLayout() {
        #expect(F.choose(needs(thor), width: areaWidth(thor), height: 300)?.layout == .pagesSmall)
    }

    @Test func theRoomLeftGrowsTheGapsBackToTheDesign() {
        let floors = F.gaps(need: 600, height: 600)
        #expect(floors.head == F.floorHead && floors.foot == F.floorFoot)
        // Half the room to the heading's gap first, the rest to OK's, neither past F2's 30 / 36 (OK's floor, its focus air, is all but 36)
        let some = F.gaps(need: 600, height: 604)
        #expect(abs(some.head - (F.floorHead + 2)) < 0.001)
        #expect(abs(some.foot - F.foot) < 0.001)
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
