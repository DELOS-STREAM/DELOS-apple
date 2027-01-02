import Foundation

/// How the device page (Settings → About → Device details, the device benchmark's device slide) fits its content area (owner,
/// 2026-12-15; prototype `build/layout-protos2/a/p2-device.html`, variant A; docs/DESIGN_SYSTEM.md L4–L6 of DELOS for Android;
/// Android `screens/DeviceDetailsFit.kt`). Each ``Layout`` in turn is laid out as it would be shown and measured; the first that fits
/// the area is shown (``choose(_:width:height:)``), else the last one, never squeezed. Today's layout stays wherever it fits; text
/// never shrinks, so the breakpoints follow the measured page (the fonts, the facts, the interface size). Stage pixels.
enum DeviceDetailsFit {
    /// The layouts in the order they are tried. ``pages``: the table shows its rows a page at a time (D-pad ← →).
    enum Layout: CaseIterable, Hashable, Sendable {
        /// F2: the title, the note on one line, the table and OK, centred.
        case today
        /// A start-aligned column (the title, the note wrapping in it, OK) left of the unchanged table.
        case side
        /// The title, the note, the table in pages of ``pageRows`` rows under a strip (‹ position bars ›), OK.
        case pages
        /// ``pages`` with the note beside OK (a low compact stage).
        case pagesFoot
        /// ``pagesFoot`` with the small title (``Heading``'s small size, as the benchmark's result slide on the same stage; Android
        /// `PAGES_SMALL`; owner, 2026-12-15, prototype `build/focus-air-protos/details`, B): Thor's lower screen at 130 %, and a title
        /// too wide for one line.
        case pagesSmall
        /// ``side`` with lower rows and the value column in the width left (a phone: wide and low; 2027-01-02, the iPhone scrolled).
        /// Only where it fits: when nothing does, ``pagesSmall`` scrolls.
        case sideLow

        var pages: Bool { self != .today && !beside }
        /// The heading beside the table.
        var beside: Bool { self == .side || self == .sideLow }
    }

    /// The title → note gap, and F2's design gaps: heading → table, table → OK.
    static let titleNote = 10.0, head = 30.0, foot = 36.0

    /// The gaps' floors (L4): the heading's own spacing, and above a pill its focus clearance with the focus air (L11, `reach + 24`).
    static let floorHead = 22.0
    static let floorFoot = FocusSpacing.pillMinGap()

    /// ``Layout/side``: between the heading column and the table; the column is at least this wide (else the title's width).
    static let sideGap = 64.0, headMin = 460.0

    /// ``Layout/sideLow``'s table: the label column, the card's padding, the rows' least height, and how narrow its value column may get.
    static let lowLabel = 250.0, lowPad = 28.0, lowRow = 58.0, lowValueMin = 400.0

    /// ``Layout/sideLow``'s value column beside a heading [head] wide in an area [area] wide, at most [most].
    static func lowValue(area: Double, head: Double, most: Double) -> Double {
        min(max(area - head - sideGap - lowLabel - 2 * lowPad, lowValueMin), most)
    }

    /// ``Layout/pagesFoot``: between the note and OK; the row is at least this wide (else the card's width).
    static let footGap = 48.0, footMin = 700.0

    /// Rows on a page: the device itself (device, platform, processor, graphics chip), then its graphics and screen.
    static let pageRows = 4

    /// The pager's strip at the card's top (its arrows and a position bar per page).
    static let strip = 56.0

    /// A layout as measured (``head`` / ``foot`` for ``Layout/today`` and ``Layout/side``, the floors for the pages): its [width] and
    /// [height].
    struct Need: Equatable, Sendable {
        var layout: Layout
        var width: Double
        var height: Double
    }

    /// The first of [needs] that fits an area [width] × [height]; when none does, the last stacked one, else the last (nil without any).
    static func choose(_ needs: some Sequence<Need>, width: Double, height: Double) -> Need? {
        var last: Need?
        for need in needs {
            if need.width <= width + 0.01 && need.height <= height + 0.01 { return need }
            if last == nil || need.layout != .sideLow { last = need }
        }
        return last
    }

    /// Whether the chosen [need] scrolls in an area [height] high: only the last layout when none fits (L12; the Retroid Mini and the
    /// Pocket Micro, lead's call 2026-12-18; Android `DeviceDetailsFit.scrolls`). It opens at its end, OK whole with its focus room.
    static func scrolls(_ need: Need, height: Double) -> Bool { need.height > height + 0.01 }

    /// The gaps heading → table and table → foot of a stacked page that needs [need] with both at their floors, in an area [height]
    /// high: the room left grows them back towards ``head`` and ``foot`` (half of it to the first), never under the floors.
    static func gaps(need: Double, height: Double) -> (head: Double, foot: Double) {
        let extra = max(height - need, 0)
        let head = min(Self.head - floorHead, extra / 2)
        let foot = min(Self.foot - floorFoot, extra - head)
        return (floorHead + head, floorFoot + foot)
    }

    /// The pages of a table of [rows] rows.
    static func pageCount(_ rows: Int) -> Int { (rows + pageRows - 1) / pageRows }

    /// ``Layout/pagesFoot``'s row: as wide as the [card] (at least ``footMin``), never wider than the [area] less OK's focus [reach]
    /// at both ends.
    static func footWidth(area: Double, card: Double, reach: Double) -> Double { min(area - 2 * reach, max(card, footMin)) }
}
