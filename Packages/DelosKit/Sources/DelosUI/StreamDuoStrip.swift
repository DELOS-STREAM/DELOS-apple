import DelosMedia
import SwiftUI

/// Where the statistics stand on the lower half of iPhone Duo's clamshell, stage pixels of that half: a strip between the two round buttons
/// under the fold, and under it, over the menu's tiles, the rest of Full. There they are never on the picture.
///
/// | Overlay | Without touch controls | With DELOS Geranos, a page or the keyboard |
/// |---|---|---|
/// | Full | the pinned readings in the strip, as many others as fit in three columns under it, the most important first | two lines: the pinned readings, the others running |
/// | Compact | the pinned readings in one line | the same |
///
/// On the open display and in the book DELOS Geranos lies on the picture; there the strip stands between its controls in the same way (Full in two
/// lines), and the controls never move for it (design system, L19).
///
/// Where the player's own controls leave less room Full gives way to Compact, and Compact to fewer readings. A larger size (``StatsSize``)
/// gets its room from the last pinned reading, which Full then has among the others, their text no larger than their names have room for.
struct StreamDuoStrip: Equatable {
    /// Every other reading of Full, under the strip.
    struct Grid: Equatable {
        let rect: CGRect
        /// The size of its text, and the height of one of its lines.
        let text: Double, line: Double
        /// The readings of least use have left.
        let trimmed: Bool
    }

    let rect: CGRect
    let lines: Int
    /// How many of ``StatsMetric/pins`` stand in the first line.
    let pins: Int
    /// The zoom of the overlay's stage: the player's size, as far as it fits.
    let scale: Double
    /// Between its edge and the readings, pixels of its own stage.
    let padding: Double
    let grid: Grid?

    typealias M = StreamMenuLayout
    static let air = FocusSpacing.air, columns = 3, columnGap = 32.0
    /// The strip's padding and the gap between two pinned readings, pixels of its own stage: before a reading leaves they shrink to ``tight``.
    static let loose = (padding: 24.0, gap: 16.0), tight = (padding: 14.0, gap: 9.0)
    private static let gridGap = 16.0
    /// How much wider than its readings the strip gets at most.
    private static let stretch = 1.25

    /// The strip does not stand beside the menu's button: touch controls have that place. To there it cannot glide.
    let displaced: Bool

    /// The menu's round button in the corner, the mirror of the Screenshot button.
    static var button: CGRect {
        CGRect(x: Duo.margin, y: StreamMenuButton.top, width: StreamMenuButton.size, height: StreamMenuButton.size)
    }

    /// The menu's button beside the touch controls [taken]: on the middle of their top [row], in the corner, or right of the ones that have it. They
    /// never move for it (design system, L19).
    static func button(beside taken: [CGRect], row: Double) -> CGRect {
        var place = button.offsetBy(dx: 0, dy: row - button.midY)
        for box in taken.sorted(by: { $0.minX < $1.minX }) where box.insetBy(dx: 0.01 - air, dy: 0.01 - air).intersects(place) {
            place.origin.x = box.maxX + air
        }
        return place
    }

    /// The Screenshot button with its focus ring, for what stands beside it.
    static func cameraTaken(_ stage: Stage) -> CGRect {
        let box = camera(stage)
        return CGRect(x: box.left, y: box.top, width: box.right - box.left, height: box.bottom - box.top)
            .insetBy(dx: -StreamCamera.roundReach, dy: -StreamCamera.roundReach)
    }

    static func camera(_ stage: Stage) -> StageBox {
        StageBox(left: stage.width - Duo.margin - StreamMenuButton.size, top: StreamMenuButton.top, right: stage.width - Duo.margin,
                 bottom: StreamMenuButton.top + StreamMenuButton.size)
    }

    /// The height of a strip with [lines] at [scale]: one is as high as the buttons beside it.
    static func height(lines: Int, scale: Double) -> Double {
        lines == 1 ? max(M.statsCompactHeight * scale, StreamMenuButton.size) : M.statsCompactTwoLineHeight * scale
    }

    /// [full]: Full, else Compact. [size]: the player's (``StatsSize/scale(_:)``). [taken]: the buttons and the touch controls that show.
    /// [button]: the menu's, whose row the strip shares where there is room.
    /// [pinWidths]: each pinned reading's width at a zoom, pixels of that zoom's stage. [below]: where the room for Full's other readings ends, and
    /// which ones there are for a number of pinned ones without the ones of least use or with them; nil where something else stands there.
    /// [centred]: in the stage's middle where there is room. [name]: a reading's label. Nil: no reading has room.
    init?(full: Bool, size: Double, stage: Stage, taken: [CGRect], button: CGRect = StreamDuoStrip.button, centred: Bool = false, pinWidths: (Double) -> [Double],
          below: (end: Double, metrics: (_ pins: Int, _ trimmed: Bool) -> [StatsMetric])? = nil, name: (StatsMetric) -> String = StreamStatsOverlay.name) {
        let least = StreamDuo.statisticsZoom, wanted = max(size, 1) * least
        // Over the compact ones' row the controls keep the least air they make room with (less what the millimetres round)
        let boxes = taken.map { $0.insetBy(dx: -Self.air, dy: full ? -Self.air : 0.1 - StatsPlace.leastAir) }
        let tops = ([button.minY] + boxes.map(\.maxY)).filter { $0 >= button.minY }.sorted()

        /// The widest free stretch of the row at [y], [height] high, in the upper part of the half, if it holds [least]; of it as much as [width]
        /// needs and a little more.
        func place(_ width: Double, least: Double, _ height: Double, at y: Double) -> CGRect? {
            guard y + height <= stage.height / 2 else { return nil }
            var left = Duo.margin, best = 0.0...0.0
            for box in boxes.filter({ $0.minY < y + height && $0.maxY > y }).sorted(by: { $0.minX < $1.minX }) {
                if box.minX - left > best.upperBound - best.lowerBound { best = left...box.minX }
                left = max(left, box.maxX)
            }
            let end = stage.width - Duo.margin
            if end - left > best.upperBound - best.lowerBound { best = left...end }
            let room = best.upperBound - best.lowerBound
            guard room >= least else { return nil }
            let own = min(room, width * Self.stretch)
            // On the picture in its middle where that is free, else in the middle of the free stretch
            let middle = (stage.width - own) / 2
            let x = centred && middle >= best.lowerBound && middle + own <= best.upperBound ? middle : best.lowerBound + (room - own) / 2
            return CGRect(x: x, y: y, width: own, height: height)
        }

        /// The topmost row with room for [counts] of the pinned readings counts before the size, and the size before their number.
        func strip(lines: Int, _ counts: [Int], _ fits: (CGRect, Int, Double) -> Bool = { _, _, _ in true }) -> (CGRect, Int, Double, Double)? {
            for y in tops {
                for scale in stride(from: wanted, through: least - 0.001, by: -0.06) {
                    let widths = pinWidths(scale), height = Self.height(lines: lines, scale: scale)
                    // One line has the middle of the buttons beside it
                    let y = lines == 1 && y == button.minY ? y - (height - button.height) / 2 : y
                    for pins in counts {
                        func width(_ air: (padding: Double, gap: Double)) -> Double {
                            (2 * air.padding + widths.prefix(pins).reduce(0, +) + air.gap * Double(pins - 1)) * scale
                        }
                        let loose = width(Self.loose), tight = width(Self.tight)
                        guard let rect = place(loose, least: tight, height, at: y), fits(rect, pins, scale) else { continue }
                        let share = min((rect.width - tight) / (loose - tight), 1)
                        return (rect, pins, scale, Self.tight.padding + (Self.loose.padding - Self.tight.padding) * share)
                    }
                }
            }
            return nil
        }

        let all = StatsMetric.pins.count, most = [all, all - 1]
        var grid: Grid?, lines = 1
        var found: (CGRect, Int, Double, Double)?
        if full, let below {
            for trimmed in [false, true] where found == nil {
                found = strip(lines: 1, most) { rect, pins, scale in
                    grid = Self.grid(under: rect, stage: stage, scale: scale, metrics: below.metrics(pins, trimmed), name: name, trimmed: trimmed, end: below.end)
                    return grid != nil
                }
            }
        }
        if full, found == nil {
            found = strip(lines: 2, most) ?? strip(lines: 2, [2])
            if found != nil { lines = 2 }
        }
        guard let found = found ?? strip(lines: 1, most) ?? strip(lines: 1, [2, 1]) else { return nil }
        (rect, pins, scale, padding) = found
        displaced = rect.minY > button.minY
        self.lines = lines
        self.grid = grid
    }

    /// [metrics] down the columns.
    static func split(_ metrics: [StatsMetric]) -> [[StatsMetric]] {
        let rows = max((metrics.count + columns - 1) / columns, 1)
        return stride(from: 0, to: metrics.count, by: rows).map { Array(metrics[$0..<min($0 + rows, metrics.count)]) }
    }

    /// The width the columns of [metrics] need with [text], the names whole beside the longest values.
    static func width(_ metrics: [StatsMetric], text: Double, name: (StatsMetric) -> String) -> Double {
        let columns = split(metrics)
        return columnGap * Double(max(columns.count - 1, 0)) + columns.reduce(0) { width, column in
            width + (column.map { CompactStatsFit.monoWidth(name($0), text) + 0.6 * text * Double(1 + $0.slots) }.max() ?? 0)
        }
    }

    /// The largest text up to the player's size whose lines hold [metrics] with their names whole; the smallest one has every line, whatever its names
    /// need. [trimmed]: they are without the ones of least use.
    private static func grid(under strip: CGRect, stage: Stage, scale: Double, metrics: [StatsMetric], name: (StatsMetric) -> String, trimmed: Bool,
                             end: Double) -> Grid? {
        let top = max(strip.maxY + gridGap, cameraTaken(stage).maxY + air), height = end - top
        let rows = (metrics.count + columns - 1) / columns, room = stage.width - 2 * Duo.margin
        for zoom in stride(from: scale, through: StreamDuo.statisticsZoom - 0.001, by: -0.06) {
            let text = 16 * zoom, line = stage.textStagePx(text) * 1.3
            guard Double(rows) * line <= height, zoom < StreamDuo.statisticsZoom + 0.06 || width(metrics, text: stage.textStagePx(text), name: name) <= room else { continue }
            return Grid(rect: CGRect(x: Duo.margin, y: top, width: room, height: height), text: text,
                        line: min(height / Double(rows), line * 1.3), trimmed: trimmed)
        }
        return nil
    }

    /// The readings of ``Grid`` in its order, down its columns: the rhythm of the pictures, the connection, the way through DELOS, the
    /// format and the output; first the pinned ones without room in the strip.
    static func gridMetrics(pins: Int, trimmed: Bool, _ s: StreamStatistics) -> [StatsMetric] {
        let order: [StatsMetric] = StatsMetric.pins.dropFirst(pins) + [0, 4, 5, 1, 2, 3, 6, 7].flatMap { StatsMetric.pages[$0] }
        return order.filter { statsApplicable($0, s, encrypted: s.encryption != nil) && !(trimmed && StatsMetric.leastOfUse.contains($0)) }
    }
}
