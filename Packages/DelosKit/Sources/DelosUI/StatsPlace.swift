import DelosData
import SwiftUI

/// Where the statistics stand while DELOS Geranos has their place (design system, L19: the controls never move, the statistics do; `StatsPlace.kt`
/// of DELOS for Android). On ordinary iPhones and iPads; iPhone Duo has ``StreamDuoStrip``. All lengths are pixels of the overlay's own stage,
/// zoomed by the player's size (``StatsSize``). The text keeps its size.
struct StatsPlace: Hashable, Sendable {
    let box: StageBox
    /// Full's panel; else the compact form.
    var full = false
    /// The running row has a line of its own under the pinned readings.
    var twoLines = false
    /// The sign leads the pinned readings; in one line the running row then follows them.
    var sign = false
    var shortPins = false
    /// How many of ``StatsMetric/pins`` show.
    var pins = 0
    /// Between the edge and the readings, and between two pinned readings.
    var padding = 0.0
    var gap = 0.0
    /// It hangs from the top edge as the notch does; elsewhere it is a plate of its own, round on every side.
    var hangs = false

    /// No reading has room: the statistics leave.
    var none: Bool { !full && pins == 0 }
    var fit: CompactStatsFit { CompactStatsFit(twoLines: twoLines, shortPins: shortPins) }

    /// The compact form's words: the sign, the pinned readings' [long] and [short] labels, and whether the first one shows two rates (DELOS
    /// Tide).
    struct Words {
        var sign: String
        var long: [String]
        var short: [String]
        var tide = false
    }

    /// What stays free around every control, stage pixels at the size of 100 %.
    static let air = FocusSpacing.air
    /// The compact form's padding and the gap between two pinned readings: today's, and what they shrink to before a reading leaves.
    static let loose = (padding: 28.0, gap: 20.0), tight = (padding: 14.0, gap: 9.0)
    /// How much wider than its readings one line with the running row gets at most: what it does not cover stays the picture's.
    private static let stretch = 1.25
    /// What the arithmetic of edges may lose, pixels: a box exactly ``air`` away is clear.
    private static let rounding = 0.01
    /// "120 / 240".
    static let tideSlots = 9

    /// A pinned reading's width: its 16 px label, 8, its 24 px reading in the widest form.
    static func pinWidth(_ index: Int, _ words: Words, short: Bool) -> Double {
        let tide = index == 0 && words.tide
        return CompactStatsFit.monoWidth(tide ? "FPS" : (short ? words.short : words.long)[index], 16) + 8
            + Double(tide ? tideSlots : StatsMetric.pins[index].slots) * 0.6 * 24
    }

    /// Full's height with the readings [shown], pixels of its stage; never less than what is drawn.
    static func fullHeight(_ shown: Set<StatsMetric>) -> Double {
        // A reading's line, a group's title, and everything else: padding, header, rule, trace, the gaps between them, 4 for rounded lines
        let line = 23.5, title = 18.5, fixed = 24 + 36 + 14 + 57.5 + 6 + 4
        func count(_ metrics: [StatsMetric]) -> Int { metrics.count { shown.contains($0) } }
        func group(_ metrics: [StatsMetric]) -> Double { count(metrics) == 0 ? 0 : title + Double(count(metrics)) * line }
        let columns = max(group(StatsMetric.range(.received, through: .judder)) + 6 + group(StatsMetric.range(.rtt, through: .keyframeWaits)),
                          group(StatsMetric.range(.host, through: .sharpen)))
        return fixed + columns + title + Double((count(StatsMetric.pages[6] + StatsMetric.pages[7]) + 1) / 2) * line
    }

    /// Where the statistics stand on [stage] beside the controls [taken], with at least [air] to each; nil: at today's place, which is free.
    ///
    /// Compact takes the topmost free row in the upper half: its gaps shrink, then readings leave. Full moves within its [position]'s half of the
    /// stage, as little as possible; without room there it becomes the compact form with its running second line, on that side.
    static func of(compact: Bool, position: StatsPosition, stage: Stage, air: Double, taken: [StageBox], fullHeight: Double, words: Words) -> StatsPlace? {
        guard !taken.isEmpty else { return nil }
        let inset = StreamMenuLayout.statsEdgeInset, safeTop = stage.safe.top
        let left = inset + stage.safe.leading, right = stage.width - inset - stage.safe.trailing
        func free(_ box: StageBox) -> Bool { !taken.contains { box.near($0, air: air - rounding) } }

        if compact {
            let today = CompactStatsFit.fit(notchWidth: right - left, sign: words.sign, labels: words.long, short: words.short)
            if free(StageBox(left: left, top: safeTop, right: right, bottom: safeTop + today.height)) { return nil }
        } else {
            let width = StreamMenuLayout.statsFullWidth
            let top = inset + safeTop, bottom = stage.height - inset - stage.safe.bottom - fullHeight
            let home = StageBox(left: 0, top: 0, right: width, bottom: fullHeight)
                .shifted(dx: position.leading ? left : right - width, dy: position.top ? top : bottom)
            if free(home) { return nil }
            // It never reaches over the middle, where the game is looked at
            let from = position.leading ? left : stage.width / 2, to = position.leading ? stage.width / 2 - width : right - width
            let across = (taken.flatMap { [$0.right + air, $0.left - air - width] } + [home.left]).filter { $0 >= from && $0 <= to }
            let down = (taken.flatMap { [$0.bottom + air, $0.top - air - fullHeight] } + [home.top]).filter { $0 >= top && $0 <= bottom }
            func way(_ box: StageBox) -> Double { hypot(box.left - home.left, box.top - home.top) }
            let near = across.flatMap { x in down.map { y in home.shifted(dx: x - home.left, dy: y - home.top) } }.filter(free).min { way($0) < way($1) }
            if let near { return StatsPlace(box: near, full: true) }
        }

        let rows = Set(taken.map { $0.bottom + air }.filter { $0 > safeTop } + [safeTop]).sorted()

        /// The free stretch of the row from [y] to [bottom] with room for [least]: Compact's is the widest, Full's the one nearest to its side.
        func stretch(_ y: Double, _ bottom: Double, least: Double) -> (from: Double, to: Double)? {
            var from = left, wide: [(from: Double, to: Double)] = []
            func add(to end: Double) { if end - from >= least { wide.append((from, end)) } }
            for box in taken.filter({ $0.top - air < bottom - rounding && $0.bottom + air > y + rounding }).sorted(by: { $0.left < $1.left }) {
                add(to: min(box.left - air, right))
                from = max(from, box.right + air)
            }
            add(to: right)
            // Of two equally wide ones the left
            if compact { return wide.max { $0.to - $0.from + rounding < $1.to - $1.from } }
            return position.leading ? wide.first : wide.last
        }

        func row(_ y: Double, twoLines: Bool, pins: Int) -> StatsPlace? {
            let bottom = y + CompactStatsFit(twoLines: twoLines, shortPins: false).height
            guard bottom <= stage.height / 2 else { return nil }
            for (sign, short) in [(true, false), (false, false), (false, true)] {
                let readings = (0..<pins).reduce(0) { $0 + pinWidth($1, words, short: short) }
                    + (sign ? CompactStatsFit.signWidth(words.sign) + (twoLines ? 0 : CompactStatsFit.run) : 0)
                let loose = readings + 2 * Self.loose.padding + Double(pins - 1) * Self.loose.gap
                let tight = sign ? loose : readings + 2 * Self.tight.padding + Double(pins - 1) * Self.tight.gap
                guard let room = stretch(y, bottom, least: tight) else { continue }
                let width = min(room.to - room.from, sign && !twoLines ? loose * Self.stretch : loose)
                let share = sign ? 1 : min(max((width - tight) / (loose - tight), 0), 1)
                let middle = (stage.width - width) / 2
                let x = !compact ? (position.leading ? room.from : room.to - width)
                    : middle >= room.from && middle + width <= room.to ? middle : (room.from + room.to - width) / 2
                return StatsPlace(
                    box: StageBox(left: x, top: y, right: x + width, bottom: bottom), twoLines: twoLines, sign: sign, shortPins: short, pins: pins,
                    padding: Self.tight.padding + (Self.loose.padding - Self.tight.padding) * share,
                    gap: Self.tight.gap + (Self.loose.gap - Self.tight.gap) * share, hangs: y == safeTop)
            }
            return nil
        }

        // The topmost row counts before the number of readings, as long as at most one of them leaves
        func line(_ twoLines: Bool, _ counts: [Int]) -> StatsPlace? {
            for y in rows {
                for pins in counts { if let place = row(y, twoLines: twoLines, pins: pins) { return place } }
            }
            return nil
        }
        let all = StatsMetric.pins.count, most = [all, all - 1], fewer = Array((1...(all - 2)).reversed())
        return (compact ? nil : line(true, most) ?? line(true, fewer)) ?? line(false, most) ?? line(false, fewer)
            ?? StatsPlace(box: StageBox(left: 0, top: 0, right: 0, bottom: 0))
    }
}
