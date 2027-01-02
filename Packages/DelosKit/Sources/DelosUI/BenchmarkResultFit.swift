import Foundation

/// How the device benchmark's result slide fits its content area (owner, 2026-12-14; prototypes `build/bench-fit-proto/a.html`,
/// variant A "range switch", and `build/bench-fit2-proto/` variants 1C and 2A; docs/DESIGN_SYSTEM.md L4–L6 of DELOS for Android;
/// Android `screens/BenchmarkResultFit.kt`). Each ``Layout`` in turn is built (``build(_:cells:width:)``: its table's columns for
/// the area) and measured as the slide would lay it out, every gap at its floor; the first that fits the slide's area is shown
/// (``choose(_:width:height:)``). Text never shrinks, so the breakpoints come from the measured slide (they grow with the interface
/// size and the fonts), not from numbers per device. When none fits, ``choose(_:width:height:)`` falls back to A3 or C2 (or the
/// one reaching least past the area), every block at its size and its gaps at their floors: it may run into the side margins, and
/// a slide taller than its area scrolls (``scrolls(_:height:)``), never squeezed. Stage pixels.
enum BenchmarkResultFit {
    /// The layouts in the order they are tried. ``oneRange``: the table shows one range at a time, one line per cell, and an
    /// SDR | HDR switch picks it (when the display measured HDR too; otherwise the only range is SDR and there is no switch).
    enum Layout: CaseIterable, Hashable, Sendable {
        /// The full table, SDR above HDR in each cell; the heat line under the table, Run again alone below.
        case e1
        /// Side by side on very wide stages: heading, frame rates and Run again on the left, E1's table and the heat line on the right.
        case w
        /// 1C (owner, 2026-12-14; prototype `build/bench-fit2-proto/p1.html`): the title and the frame rates on one line (at least as
        /// wide as the table), E1's table with its columns as wide as their widest cell, the note and the heat line stacked beside
        /// Run again.
        case p1C
        /// One range at a time, one line per cell, E1's column widths; the switch right of the frame rates, the heat line beside Run again.
        case a1
        /// A1 with narrow columns (the area's width shared, down to the widest cell).
        case a2
        /// A2 with the switch beside Run again and the heat line back under the table.
        case a3
        /// 2A (owner, 2026-12-14; prototype `build/bench-fit2-proto/p2.html`): the small title, one size per page in a pager card (the
        /// tool headings and the arrows fixed, SDR | HDR side by side on each page; D-pad ← → from Run again or the arrows turn it), the
        /// heat line beside Run again.
        case p2A
        /// 2A without the note: the time a frame has and the screen's refresh rate stacked over the heat line beside Run again.
        case p2A2
        /// 2A's pager beside the heading (a phone: wide and low; 2027-01-02, the iPhone scrolled): the small title, the frame rates and Run
        /// again on the left, the pager card with the short note and the heat line under it on the right.
        case w2A
        /// The last resort (owner, 2026-12-14; prototype `c.html`, C2): no size column, each size a group (its size and tag on a line,
        /// its three E1 cells under it), the tool headings fixed on top and the groups scrolling inside the card, which takes the
        /// height left (whole groups and a peek of the next under a fade); D-pad ↑ / ↓ from Run again scroll the groups.
        case c2

        var oneRange: Bool { self == .a1 || self == .a2 || self == .a3 }

        /// The layouts that show one size per page (``p2A``, ``p2A2``, ``w2A``).
        var pager: Bool { self == .p2A || self == .p2A2 || self == .w2A }

        /// The layouts side by side: the heading and Run again on the left, the table on the right.
        var sideBySide: Bool { self == .w || self == .w2A }
    }

    /// The page dots above the slides and their gap to the slide: the slide's area is the content area less these.
    static let dots = 56.0, dotsGap = 22.0
    static let slideTop = dots + dotsGap

    /// Inside the heading: title → note, note → frame rates.
    static let titleNote = 10.0, noteTabs = 22.0

    /// The note wraps at this width at most (and at the area's width).
    static let noteMax = 1000.0

    /// Floor of the gap heading → table (the heading's own spacing, L4).
    static let floorHead = 22.0

    /// Floor of the gap table (or heat) → Run again: the pill's focus clearance (L4, `2 × reach + 8`).
    static let floorFoot = FocusSpacing.pillMinGap()

    /// Table → heat line under it; heat (or the switch) → Run again in one row.
    static let heatGap = 22.0, footGap = 48.0

    /// The thin divider between the frame rates and the switch, with its margins (26 + 1 + 26).
    static let switchDivider = 1.0, switchMargin = 26.0

    /// 1C: least room between the title and the frame rates; the note above the heat line beside Run again.
    static let headlineGap = 48.0, footStack = 6.0

    /// The pager card (2A, 2A2): its side padding, and the room before each page (a tone dot's glow of the next page stays out of view).
    static let pagerPadding = 28.0, pagerGutter = 16.0

    /// W: between the two columns, and heading → Run again in the left one.
    static let splitGap = 96.0, splitStack = 56.0

    /// E1's table: size column, result columns and card padding (E1, W, A1).
    static let wideFirst = 300.0, wideColumn = 320.0, widePadding = 40.0

    /// The narrow table (A2, A3): size column and card padding; the result columns share the rest up to ``wideColumn``.
    static let narrowFirst = 200.0, narrowPadding = 28.0

    /// Air a column keeps beside its widest content.
    static let columnAir = 22.0

    /// C2's scrolling body: the peek of the next group (at least, and at most this share of it) and its fades at the top and bottom.
    static let peekMin = 40.0, peekMax = 0.6, fadeTop = 56.0, fadeBottom = 48.0

    /// The widest contents of the table's columns, measured: [sizeColumn] (a size or the own tag), [oneCell] (a one-line cell or a
    /// tool heading), [bothCell] (an SDR / HDR line of an E1 cell or a tool heading; nil with one range), [fixedColumn] (the pager's
    /// fixed column: its arrows with the position bars, or a tool heading) and [sizeLine] (a size with its own tag on one line, a
    /// pager's page heading).
    struct Cells: Equatable, Sendable {
        var sizeColumn: Double
        var oneCell: Double
        var bothCell: Double?
        var fixedColumn: Double
        var sizeLine: Double
    }

    /// A layout's table for an area: its [first] column, [columns] result columns [column] wide and [padding]; a pager's page is
    /// [gutter] and its columns wide.
    struct Fit: Equatable, Sendable {
        var layout: Layout
        var first: Double
        var column: Double
        var padding: Double
        var columns = 3
        var gutter = 0.0

        var tableWidth: Double { 2 * padding + first + gutter + Double(columns) * column }
    }

    /// A layout as measured with its gaps at their floors: the [width] and [height] it needs, and how much of that height it can
    /// [give] when nothing fits (C2's body, down to one whole group).
    struct Need: Equatable, Sendable {
        var fit: Fit
        var width: Double
        var height: Double
        var give = 0.0
    }

    /// [layout]'s table for an area [width] wide, or nil when its fixed columns (E1, W, A1) are narrower than their widest cell (a
    /// long translation, a large interface size). A2, A3 and C2 always build: columns narrower than their widest cell widen to it,
    /// and the slide then no longer fits the width. C2 has no size column; its cells are E1's (both ranges) when there is HDR. 1C's
    /// columns are E1's at least, as wide as their widest cell. A pager's columns are its ranges (SDR | HDR, or SDR alone), each the
    /// widest one-line cell wide, its page at least its heading wide.
    static func build(_ layout: Layout, cells: Cells, width: Double) -> Fit? {
        switch layout {
        case .p1C:
            return Fit(layout: layout, first: max(wideFirst, cells.sizeColumn + columnAir),
                       column: max(wideColumn, (cells.bothCell ?? cells.oneCell) + columnAir), padding: widePadding)
        case .p2A, .p2A2, .w2A:
            let ranges = cells.bothCell != nil ? 2 : 1
            let page = max(Double(ranges) * (cells.oneCell + columnAir), cells.sizeLine + columnAir)
            return Fit(layout: layout, first: cells.fixedColumn + columnAir, column: page / Double(ranges), padding: pagerPadding,
                       columns: ranges, gutter: pagerGutter)
        case .c2:
            let shared = ((width - 2 * narrowPadding) / 3).rounded(.down)
            return Fit(layout: layout, first: 0, column: max(min(wideColumn, shared), (cells.bothCell ?? cells.oneCell) + columnAir),
                       padding: narrowPadding)
        case .e1, .w, .a1:
            let cell = layout.oneRange ? cells.oneCell : cells.bothCell ?? cells.oneCell
            if cell + columnAir > wideColumn { return nil }
            return Fit(layout: layout, first: max(wideFirst, cells.sizeColumn + columnAir), column: wideColumn, padding: widePadding)
        case .a2, .a3:
            let first = max(narrowFirst, cells.sizeColumn + columnAir)
            let shared = ((width - 2 * narrowPadding - first) / 3).rounded(.down)
            return Fit(layout: layout, first: first, column: max(min(wideColumn, shared), cells.oneCell + columnAir), padding: narrowPadding)
        }
    }

    /// The layout for an area [width] × [height] from the measured [needs] (in ``Layout``'s order; read lazily, so the rest is not
    /// measured once one fits): the first that fits. When none does (owner, 2026-12-14): A3 if its height fits (it reaches into the
    /// side margins), else C2 if its height fits once its body gives up the peek, else the one that reaches least past the area on
    /// any edge (half its excess width per side, or its excess height below), the earlier on a tie. Nil without any need.
    static func choose(_ needs: some Sequence<Need>, width: Double, height: Double) -> Need? {
        var tried: [Need] = []
        for need in needs {
            if need.width <= width && need.height <= height { return need }
            tried.append(need)
        }
        if let a3 = tried.first(where: { $0.fit.layout == .a3 && $0.height <= height }) { return a3 }
        if let c2 = tried.first(where: { $0.fit.layout == .c2 && $0.height - $0.give <= height }) { return c2 }
        func excess(_ need: Need) -> Double { max((need.width - width) / 2, need.height - need.give - height) }
        // Side by side only where it fits
        return tried.filter { !$0.fit.layout.sideBySide }.reduce(nil as Need?) { best, need in best.map { excess(need) < excess($0) ? need : $0 } ?? need }
    }

    /// Whether the chosen [need] scrolls in a slide [height] high: only when no layout fits, its height (C2 with its body given up)
    /// past the slide (L12; the Retroid Mini and the Pocket Micro, lead's call 2026-12-18; Android `BenchmarkResultFit.scrolls`). It
    /// opens at its end, Run again whole with its focus room.
    static func scrolls(_ need: Need, height: Double) -> Bool { need.height - need.give > height + 0.01 }

    /// The page a pager of [count] sizes opens on: the own size ([own], -1 without one), else the first.
    static func firstPage(own: Int, count: Int) -> Int { (0..<count).contains(own) ? own : 0 }

    /// The page [by] pages on from [page] of [count], or nil when there is none (the D-pad press then passes on to the focus).
    static func turn(_ page: Int, by: Int, count: Int) -> Int? {
        let next = page + by
        return by != 0 && (0..<count).contains(next) ? next : nil
    }

    /// C2's least body for groups [groups] high (their lines included): the first whole and ``peekMin`` of the next.
    static func minBody(_ groups: [Double]) -> Double { groups.count < 2 ? groups.reduce(0, +) : groups[0] + min(peekMin, groups[1]) }

    /// C2's body in [room] (stage px) for groups [groups] high: all of them when they fit, else whole groups and part of the next one
    /// (at least ``peekMin`` of it, so it plainly continues, at most ``peekMax`` of it; the rest goes to the gaps), never less than
    /// the first group (when the slide has less room it runs past the area instead).
    static func body(_ groups: [Double], room: Double) -> Double {
        var ends: [Double] = []
        for group in groups { ends.append((ends.last ?? 0) + group) }
        guard let last = ends.last else { return 0 }
        if last <= room { return last }
        if room <= ends[0] { return ends[0] }
        var next = ends.firstIndex { $0 > room }!
        var peek = room - ends[next - 1]
        if peek < peekMin && next > 1 {
            next -= 1
            peek = room - ends[next - 1]
        }
        return ends[next - 1] + min(peek, peekMax * groups[next])
    }

    /// The two gaps of a stacked layout (heading → table, table → Run again) in an area [height] high, for a slide that needs
    /// [need] with both at their floors: the free height shared equally (as `SpaceBetween`), neither below its floor.
    static func gaps(need: Double, height: Double) -> (above: Double, below: Double) {
        let total = floorHead + floorFoot + max(height - need, 0)
        let half = total / 2
        if half < floorFoot { return (total - floorFoot, floorFoot) }
        if half < floorHead { return (floorHead, total - floorHead) }
        return (half, half)
    }
}

/// The running page's column (Android BenchmarkResultFit.kt `BenchmarkRunning`; audit P1 #19, owner 2026-12-15: prototype
/// `build/audit-protos/benchmark` variant A "orbit scales"): the 500 px orbit with the mark, then the kicker, the step row, the bar and
/// the percentage ``gaps`` apart. Only the orbit and the mark scale (decorative, L7); texts, bar and gaps keep their size.
enum BenchmarkRunning {
    static let orbit = 500.0
    static let stepRow = 44.0
    static let bar = 6.0
    static let minScale = 0.5

    /// Orbit → kicker, kicker → step row, step row → bar, bar → percentage: today's drawn positions on 16:9 (its old offsets made real).
    static let gaps = [6.0, 22, 28, 14]

    /// Everything in the column but the orbit, for the kicker's, the step row's and the percentage row's measured heights.
    static func rest(kicker: Double, stepRow: Double, percent: Double) -> Double {
        kicker + max(self.stepRow, stepRow) + bar + percent + gaps.reduce(0, +)
    }

    /// The orbit's scale in a content area [areaHeight] high when the rest of the column needs [restHeight] (``rest(kicker:stepRow:percent:)``).
    static func orbitScale(areaHeight: Double, restHeight: Double) -> Double {
        min(max((areaHeight - restHeight) / orbit, minScale), 1)
    }
}
