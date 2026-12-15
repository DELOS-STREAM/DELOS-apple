import Testing
@testable import DelosUI

/// The layout of the benchmark result for the stage shapes and interface sizes the app runs at (`BenchmarkResultFitTest` of DELOS for
/// Android: 4 sizes, SDR and HDR, English). The slide is modelled as it lays out: texts grow with the interface size [s], boxes,
/// paddings, the 66 px tab row, the 76 px pill and the table's 104 px rows stay in stage px. The text sizes are the AYN Odin's at
/// 120 %: the heading 216 px, the one-line cell "On the edge 16.3 ms" 240, its SDR / HDR line 302, the size column 170; the
/// pager's numbers are the prototype's. The areas are the 64 / 56 content area less the 78 px of page dots.
@Suite struct BenchmarkResultFitTests {
    private typealias F = BenchmarkResultFit

    /// The slide at interface size [s].
    private struct Slide {
        let s: Double
        var k: Double { s / 1.2 }
        var cells: F.Cells { F.Cells(sizeColumn: 170 * k, oneCell: 240 * k, bothCell: 302 * k, fixedColumn: max(202, 245 * k), sizeLine: 387 * k) }
        var title: Double { 83.3 * k }
        var small: Double { title * 44 / 56 }
        var note: Double { 34.6 * k }
        var heat: Double { 31.7 * k }
        let tabs = 66.0
        let pill = FocusSpacing.pillHeight
        var tabsWidth: Double { 755 * k }
        var titleWidth: Double { 695 * k }
        var noteWidth: Double { 790 * k }
        var budgetWidth: Double { 492 * k }
        var heatWidth: Double { 240 * k }
        let pillWidth = 255.0
        let switchWidth = 272.0
        let floors = F.floorHead + F.floorFoot
        var head: Double { title + F.titleNote + note + F.noteTabs + tabs }
        let bothTable = 2 * 16.0 + 58 + 4 * (1 + 104.0)
        let oneTable = 2 * 16.0 + 58 + 4 * (1 + 80.0)
        var pagerCard: Double { 2 * 12 + 56 + (19.2 * s + 6 + 8) + 3 * (1 + 2 * 10 + 28 * s) }
        var stacked: Double { max(note + F.footStack + heat, pill) }
        var groups: [Double] { [124.4, 125.4, 125.4, 125.4].map { $0 * k } }

        func measured(_ fit: F.Fit) -> F.Need {
            let t = fit.tableWidth
            switch fit.layout {
            case .e1: return F.Need(fit: fit, width: max(tabsWidth, t), height: head + bothTable + F.heatGap + heat + pill + floors)
            case .w: return F.Need(fit: fit, width: max(tabsWidth, noteWidth, titleWidth) + F.splitGap + t,
                                   height: max(head + F.splitStack + pill, bothTable + F.heatGap + heat))
            case .p1C: return F.Need(fit: fit, width: max(titleWidth + F.headlineGap + tabsWidth, t, noteWidth + F.footGap + pillWidth),
                                     height: max(title, tabs) + bothTable + stacked + floors)
            case .a1, .a2: return F.Need(fit: fit, width: max(tabsWidth + 53 + switchWidth, t), height: head + oneTable + pill + floors)
            case .a3: return F.Need(fit: fit, width: max(tabsWidth, t, switchWidth + F.footGap + pillWidth),
                                    height: head + oneTable + F.heatGap + heat + pill + floors)
            case .p2A: return F.Need(fit: fit, width: max(tabsWidth, t, heatWidth + F.footGap + pillWidth),
                                     height: small + F.titleNote + note + F.noteTabs + tabs + pagerCard + pill + floors)
            case .p2A2: return F.Need(fit: fit, width: max(tabsWidth, t, budgetWidth + F.footGap + pillWidth),
                                      height: small + F.noteTabs + tabs + pagerCard + stacked + floors)
            case .c2:
                let body = F.minBody(groups)
                return F.Need(fit: fit, width: max(tabsWidth, t), height: head + 16 + 58 + 1 + body + 16 + F.heatGap + heat + pill + floors,
                              give: body - groups[0])
            }
        }
    }

    /// The slide's area on a stage [width] × [height] at interface size [s]: the content area less the page dots.
    private func area(_ width: Double, _ height: Double, _ s: Double) -> (Double, Double) {
        let area = ContentArea(stageHeight: height, textScale: s, safeTop: 0, safeBottom: 0, header: .edge, footer: .pageHintBar,
                               reach: FocusSpacing.pillReach())
        return (width - 2 * Compact.side, area.height - F.slideTop)
    }

    private func choose(_ width: Double, _ height: Double, _ s: Double, taller: Double = 0) -> F.Need {
        let slide = Slide(s: s)
        let (w, h) = area(width, height, s)
        let needs = F.Layout.allCases.lazy.compactMap { F.build($0, cells: slide.cells, width: w) }
            .map { fit -> F.Need in var n = slide.measured(fit); n.height += taller; return n }
        return F.choose(needs, width: w, height: h)!
    }

    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

    @Test func sixteenByNineShowsEverySizeWithTheHeadingOnOneLine() {
        // 1C at 100 and 120 %: E1 is too tall (and at 120 % its 320 px columns are narrower than the SDR / HDR line)
        for s in [1.0, 1.2] {
            let need = choose(1920, 1080, s)
            #expect(need.fit.layout == .p1C)
            let (w, h) = area(1920, 1080, s)
            #expect(need.width <= w && need.height <= h)
        }
        #expect(choose(1920, 1200, 1.2).fit.layout == .p1C)
        #expect(choose(1860, 1395, 1.2).fit.layout == .p1C)
        // 4:3 at 100 % is tall enough for E1, which still comes first
        #expect(choose(1860, 1395, 1).fit.layout == .e1)
    }

    @Test func thorsLowerScreenPagesTheSizesAndDropsTheNoteAt130() {
        // The Odin's Thor preview, 1240 × 1080 at 420 dpi: a 1099 × 957 stage. Nothing with a table of every size fits its 955 px
        #expect(choose(1099, 957, 1).fit.layout == .p2A)
        #expect(choose(1099, 957, 1.2).fit.layout == .p2A)
        let large = choose(1099, 957, 1.3)
        #expect(large.fit.layout == .p2A2)
        let (w, h) = area(1099, 957, 1.3)
        #expect(large.width <= w && large.height <= h)
    }

    @Test func theSquareAndTwentyByNinePageTheSizesInsteadOfReachingPastTheArea() {
        // 1116 × 1116 at 120 %: A3 needed the side margins; 2A fits whole
        let square = choose(1116, 1116, 1.2)
        #expect(square.fit.layout == .p2A)
        #expect(square.width <= 972)
        // The Odin's 20:9 preview (2233 × 1005): too short for 1C and the A layouts, it pages rather than scrolls
        #expect(choose(2233, 1005, 1.2).fit.layout == .p2A)
    }

    @Test func aSixteenByNineTooShortFor1CPagesTheSizes() {
        #expect(choose(1920, 1080, 1.2, taller: 30).fit.layout == .p2A)
    }

    @Test func whenNothingFitsTheFallbacksStayInOrder() {
        func fit(_ layout: F.Layout) -> F.Fit { F.Fit(layout: layout, first: 0, column: 0, padding: 0) }
        // A3 when its height fits (into the side margins), else C2 when its body can give up the peek, else the least overflowing
        let a3 = F.Need(fit: fit(.a3), width: 1000, height: 390)
        let c2 = F.Need(fit: fit(.c2), width: 900, height: 420, give: 30)
        let p2a = F.Need(fit: fit(.p2A), width: 920, height: 405)
        #expect(F.choose([p2a, a3, c2], width: 900, height: 400)?.fit.layout == .a3)
        var tallA3 = a3
        tallA3.height = 410
        #expect(F.choose([tallA3, p2a, c2], width: 900, height: 400)?.fit.layout == .c2)
        tallA3.height = 460
        var rigidC2 = c2
        rigidC2.give = 0
        #expect(F.choose([tallA3, p2a, rigidC2], width: 900, height: 400)?.fit.layout == .p2A)
    }

    @Test func columnsShareTheAreaAndNeverGoUnderTheWidestCell() {
        let cells = Slide(s: 1.2).cells
        #expect(F.build(.e1, cells: cells, width: 1716) == nil)
        #expect(F.build(.w, cells: cells, width: 2256) == nil)
        #expect(F.build(.a2, cells: cells, width: 1096)!.column == 280)
        #expect(F.build(.a3, cells: cells, width: 700)!.column == cells.oneCell + F.columnAir)
        // 1C keeps E1's table, its columns as wide as the SDR / HDR line where that is wider than E1's
        #expect(F.build(.p1C, cells: cells, width: 955)!.column == cells.bothCell! + F.columnAir)
        var narrow = Slide(s: 1).cells
        narrow.bothCell = 200
        #expect(F.build(.p1C, cells: narrow, width: 1776)!.column == F.wideColumn)
        // C2 has no size column and E1's two-line cells
        let c2 = F.build(.c2, cells: cells, width: 955)!
        #expect(c2.first == 0)
        #expect(c2.column == cells.bothCell! + F.columnAir)
        // Without HDR, C2's cells are one line
        var sdr = cells
        sdr.bothCell = nil
        #expect(F.build(.c2, cells: sdr, width: 955)!.column == 299)
    }

    @Test func aPagersPageHoldsItsHeadingAndItsRangesWithoutOverlap() {
        let cells = Slide(s: 1.2).cells
        // SDR | HDR side by side, each the widest one-line cell wide; the page starts after its gutter
        let both = F.build(.p2A, cells: cells, width: 955)!
        #expect(both.columns == 2)
        #expect(both.column == cells.oneCell + F.columnAir)
        #expect(both.first == cells.fixedColumn + F.columnAir)
        #expect(close(2 * both.padding + both.first + F.pagerGutter + 2 * both.column, both.tableWidth))
        // A page heading wider than its columns widens them (the size and its tag never run into the next page)
        var longTag = cells
        longTag.sizeLine = 700
        #expect(close(700 + F.columnAir, 2 * F.build(.p2A2, cells: longTag, width: 955)!.column))
        // Without HDR one column per page
        var sdr = cells
        sdr.bothCell = nil
        sdr.sizeLine = 100
        let one = F.build(.p2A, cells: sdr, width: 955)!
        #expect(one.columns == 1)
        #expect(one.column == cells.oneCell + F.columnAir)
    }

    @Test func thePagerOpensOnTheOwnSizeAndStopsAtItsEnds() {
        #expect(F.firstPage(own: 1, count: 4) == 1)
        // No own size among them (or an index past the list): the first
        #expect(F.firstPage(own: -1, count: 4) == 0)
        #expect(F.firstPage(own: 4, count: 4) == 0)
        #expect(F.turn(1, by: 1, count: 4) == 2)
        #expect(F.turn(1, by: -1, count: 4) == 0)
        // Past either end there is no page: the D-pad press passes on to the focus
        #expect(F.turn(0, by: -1, count: 4) == nil)
        #expect(F.turn(3, by: 1, count: 4) == nil)
        #expect(F.turn(0, by: 1, count: 1) == nil)
        #expect(F.turn(2, by: 0, count: 4) == nil)
    }

    @Test func c2sBodyShowsWholeGroupsAndAPeekOfTheNext() {
        let groups = [124.4, 125.4, 125.4, 125.4]
        // All of them when they fit
        #expect(close(F.body(groups, room: 600), groups.reduce(0, +)))
        // Two whole groups and 60 % of the third at most
        #expect(close(F.body(groups, room: 340), 249.8 + 0.6 * 125.4))
        // A peek under 40 px gives way to one more whole group less and a larger peek of the next
        #expect(close(F.body(groups, room: 269.8), 124.4 + 0.6 * 125.4))
        // Never less than the first group
        #expect(close(F.body(groups, room: 90), 124.4))
    }

    @Test func theFreeHeightIsSharedEquallyAboveTheFloors() {
        let floors = F.floorHead + F.floorFoot
        let (above, below) = F.gaps(need: 740, height: 800)
        #expect(close(above, below, 0.001))
        #expect(close(above + below, floors + 60, 0.001))
        let tight = F.gaps(need: 798, height: 800)
        #expect(tight.below == F.floorFoot)
        #expect(close(tight.above, F.floorHead + 2, 0.001))
    }
}
