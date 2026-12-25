import CoreGraphics
import CoreText
import DelosData
import DelosHost
import Foundation

/// Game info's sizes on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"; prototype `build/duo-proto`), stage pixels.
enum OverviewDuoSize {
    /// The cover beside the rail, and the ones of the upright inner display and of the clamshell, which have the full width and buttons
    /// beside the cover.
    static let cover = 220.0, tallCover = 340.0, clamshellCover = 236.0
    /// A page beside the rail wider than this is the unfolded one.
    static let unfoldedWidth = 660.0
    /// Unfolded, what takes the focus on the page's sections stands this far inside the content's sides: the summary's ring, the widest one,
    /// ends at them.
    static let indent = OverviewSpacing.summaryPad + OverviewSpacing.ring
    /// Between the first page's rows; unfolded a focused button's ring keeps the 24 px to what is above and below it.
    static func row(_ fit: OverviewHeaderFit) -> Double { fit.unfolded ? 39 : 36 }
    /// Between the cover and the column beside it, whose first button's ring keeps clear of the cover.
    static func coverGap(_ shape: OverviewDuoShape?) -> Double { shape == .rail || shape == nil ? 32 : 48 }
    /// The gaps over the streaming time and over the ratings: the clamshell's first page ends with the ratings, above the page's fade; the
    /// upright display has air.
    static func statRow(_ fit: OverviewHeaderFit) -> Double { fit.duo == .tall ? 48 : row(fit) }
    static func ratingRow(_ fit: OverviewHeaderFit) -> Double { fit.duo == .tall ? 48 : fit.unfolded ? 26 : row(fit) }
    /// About's gap under the ratings beside the rail. Unfolded two whole lines of its text stand over the page's end and the third fades out.
    static func about(_ fit: OverviewHeaderFit) -> Double { fit.unfolded ? 28 : 44 }
    /// Between two sections of the page (70 is every overview's).
    static func section(_ shape: OverviewDuoShape?) -> Double { shape == .tall ? 88 : 70 }
    /// The title's largest and smallest size and its logo's height.
    static let title = 50.0, titleMin = 30.0, titleLines = 3.0
    static func logo(_ shape: OverviewDuoShape?) -> Double {
        switch shape {
        case .tall: 190
        case .clamshell: 84
        case .rail, nil: 130
        }
    }
    /// The clamshell's title is about as high as its logo: two lines of a smaller size at most.
    static func titleLimit(_ shape: OverviewDuoShape?) -> (lines: Double, height: Double) {
        shape == .clamshell ? (2, 85) : (titleLines, .infinity)
    }
    /// About's text on the closed display.
    static let summary = 25.0, summaryLine = 1.45
    /// A summary shorter than this many lines leaves room on the first page: the facts stand under it there.
    static let summaryLines = 3.0
    /// The panel's top, its rows' gaps (at least), a heading and the room under it. All its gaps leave 24 px beside a focused one's ring.
    static let sideTop = 48.0, blockGap = 40.0, heading = 40.0, headingGap = 38.0
    /// The panel's parts stand this far inside the content's sides and its bottom, where the ring of a focused one ends.
    static let sideIndent = 16.0, sideReach = 14.0
    /// Under the clamshell's fold: the panel's top and the gap between its two columns.
    static let lowerTop = 36.0, lowerGap = 40.0
    /// Between the media tiles, between the similar games and between their cards.
    static let tileGap = 40.0, similarGap = 36.0, cardGap = 40.0
    /// A picture lower than this has no room for the play mark.
    static let tileMin = 96.0
    /// A similar game that shares the row with at most one more: its cover beside its name.
    static let cardHeight = 200.0, cardMin = 160.0

    /// The theme's colour under the texts, from the leading edge of the backdrop to the trailing one. Beside the rail that is the canvas of both
    /// halves (``Duo/backdrop``), whose second one begins past the middle.
    static func shade(_ duo: Duo) -> [(at: Double, share: Double)] {
        duo.rail != nil ? [(0, 0.9), (0.3, 0.75), (0.51, 0.75), (0.8, 0.5), (1, 0.1)] : [(0, 0.9), (0.6, 0.7), (1, 0.3)]
    }

    static let lightShade = 0.8

    /// The side margin of the panel on [stage]: beside the rail the content's, under the fold the header's.
    static func side(_ stage: Stage) -> Double { stage.duoSide ?? Duo.margin }

    /// The page's fade at the bottom beside the rail (distances from the bottom edge). Closed over the button hints ([hints]), else down to the
    /// home indicator; unfolded always from the content area's end, where the panel ends too, one line of About's text further: of the
    /// one after it there is no trace.
    static func pageFade(_ stage: Stage, unfolded: Bool, hints: Bool) -> (solid: Double, clear: Double) {
        let area = stage.contentArea().bottom, safe = stage.safe.bottom
        if unfolded { return (area, area - summary * summaryLine) }
        return hints ? (safe + Duo.contentBottom + 28, safe + Duo.contentBottom - 6) : (safe + 28, safe * 0.5)
    }
}

/// How Game info is laid out on iPhone Duo.
enum OverviewDuoShape: Equatable, Sendable {
    /// Beside the rail: closed, and the leading half once the picture has unfolded.
    case rail
    /// The inner display upright, and its half above the fold.
    case tall, clamshell

    init?(_ duo: Duo?) {
        switch duo?.pose {
        case .closed, .open, .book: self = .rail
        case .tall: self = .tall
        case .clamshell: self = .clamshell
        case .tent, nil: return nil
        }
    }
}

extension OverviewHeaderFit {
    /// The header on iPhone Duo's [stage]: the cover beside the title, as wide as [shape] has room for.
    static func duo(_ shape: OverviewDuoShape, stage: Stage) -> OverviewHeaderFit {
        typealias S = OverviewDuoSize
        let side = S.side(stage)
        let width = stage.width - stage.safe.leading - stage.safe.trailing - 2 * side
        let cover = switch shape {
        case .rail: S.cover
        case .tall: S.tallCover
        case .clamshell: S.clamshellCover
        }
        return OverviewHeaderFit(layout: .duo, side: side, cover: cover, coverHeight: cover * 1.5, column: width - cover - S.coverGap(shape), roundSettings: false,
                                 duo: shape, indent: shape == .rail && width <= S.unfoldedWidth ? 0 : S.indent)
    }
}

/// What the unfolded device's panel shows of Game info and where, stage pixels of ``Duo/side``. Everything here has left the page beside or
/// above it.
struct OverviewDuoPlan: Equatable, Sendable {
    var facts: CGRect?
    /// The facts' tiles in a row: under the fold their column is narrow, and one beside the other broke the labels.
    var factColumns = 2
    /// The room above and below a fact's texts: the tiles fill the card's height.
    var factPad = FactTile.padV
    var media: [CGRect] = []
    var similar: [CGRect] = []
    /// The similar games are cards with their names beside the covers.
    var cards = false
    var details: CGRect?
    /// The sections of the page that stand here instead of there; the facts are a part of About (``facts``).
    var sections: Set<OverviewContent.Section> {
        var sections = Set<OverviewContent.Section>()
        if !media.isEmpty { sections.insert(.media) }
        if !similar.isEmpty { sections.insert(.similar) }
        if details != nil { sections.insert(.details) }
        return sections
    }

    /// Whether the focus id [id] is an item of the panel.
    func holds(_ id: String) -> Bool { ids.contains(id) }

    /// The focus ids of what stands here.
    var ids: [String] {
        (facts == nil ? [] : [OverviewNavigation.facts]) + media.indices.map(OverviewNavigation.media)
            + (details == nil ? [] : [OverviewNavigation.details]) + similar.indices.map(OverviewNavigation.similar)
    }

    /// Where a page scrolled to [scroll] goes when its sections are laid out anew, so that what is read stays at [line] under the page's top:
    /// [old] and [new] are the frames of the sections before and after by their keys. A section that has left the page (it is on the panel
    /// now) gives way to the next one that stayed. [away]: the sections that were and are not on the page, whose frames may still be there from
    /// an earlier layout and say nothing. Nil: nothing of the page is known yet.
    static func scroll(_ scroll: Double, line: Double, old: [String: CGRect], new: [String: CGRect],
                       away: (old: Set<String>, new: Set<String>) = ([], [])) -> Double? {
        let new = new.filter { !away.new.contains($0.key) }
        let point = scroll + line, sections = old.filter { !away.old.contains($0.key) }.sorted { $0.value.minY < $1.value.minY }
        // Above the first section stands the header, which stays where it is
        guard let first = sections.first, point >= first.value.minY else { return scroll }
        guard let at = sections.lastIndex(where: { $0.value.minY <= point }) else { return scroll }
        if let now = new[sections[at].key] {
            let was = sections[at].value
            return max(now.minY + min((point - was.minY) / max(was.height, 1), 1) * now.height - line, 0)
        }
        if let next = sections[(at + 1)...].lazy.compactMap({ new[$0.key] }).first { return max(next.minY - line, 0) }
        return sections[..<at].reversed().lazy.compactMap { new[$0.key] }.first.map { max($0.maxY - line, 0) }
    }

    var frames: [CGRect] { [facts, details].compactMap { $0 } + media + similar }

    /// A heading's frame above its section's first tile.
    static func heading(over tiles: [CGRect]) -> CGRect? {
        tiles.first.map {
            CGRect(x: $0.minX, y: $0.minY - OverviewDuoSize.headingGap - OverviewDuoSize.heading, width: (tiles.map(\.maxX).max() ?? $0.maxX) - $0.minX,
                   height: OverviewDuoSize.heading)
        }
    }

    /// A way to lay the pictures out: [tiles] by how much higher (or lower) than 16:9 their rows are drawn, [rows] of them. The pictures fill
    /// their tiles, so a little is cut off instead of leaving a band.
    private struct Gallery {
        let rows: Double
        let tiles: (_ stretch: Double) -> [CGRect]
        static let stretch = 0.82...1.3

        /// The tiles that come nearest to [height].
        func filling(_ height: Double) -> [CGRect]? {
            let gaps = (rows - 1) * OverviewDuoSize.tileGap, natural = OverviewDuoPlan.height(tiles(1)) - gaps
            let tiles = tiles(min(max((height - gaps) / natural, Self.stretch.lowerBound), Self.stretch.upperBound))
            return tiles.allSatisfy { $0.height >= OverviewDuoSize.tileMin } ? tiles : nil
        }
    }

    private static func height(_ tiles: [CGRect]) -> Double { Double(tiles.map(\.maxY).max() ?? 0) }

    /// The media's tiles across [width] by how many there are: one, two, the first one large with two beside or under it (and three more under
    /// them), four or six.
    private static func galleries(_ count: Int, width: Double) -> [Gallery] {
        let gap = OverviewDuoSize.tileGap
        func grid(_ rows: Int, columns: Int, y: Double = 0, _ stretch: Double) -> [CGRect] {
            let w = (width - gap * Double(columns - 1)) / Double(columns), h = w * 9 / 16 * stretch
            return (0..<rows * columns).map { i in
                CGRect(x: Double(i % columns) * (w + gap), y: y + Double(i / columns) * (h + gap), width: w, height: h)
            }
        }
        func mosaic(_ stretch: Double) -> [CGRect] {
            // Two small tiles and the gap between them are as high as the large one
            let small = (width - gap - gap * 16 / 9) / 3, large = width - gap - small, height = large * 9 / 16 * stretch, half = (height - gap) / 2
            return [CGRect(x: 0, y: 0, width: large, height: height), CGRect(x: large + gap, y: 0, width: small, height: half),
                    CGRect(x: large + gap, y: half + gap, width: small, height: half)]
        }
        var all: [Gallery] = []
        /// One across: its growth is the largest, and its ring too ends at the content's side.
        func whole(_ stretch: Double) -> [CGRect] {
            let inset = max(OverviewSpacing.mediaLook.reach(width) - OverviewDuoSize.sideIndent, 0), w = width - 2 * inset
            return [CGRect(x: inset, y: 0, width: w, height: w * 9 / 16 * stretch)]
        }
        if count >= 1 { all.append(Gallery(rows: 1) { whole($0) }) }
        if count >= 2 { all.append(Gallery(rows: 1) { grid(1, columns: 2, $0) }) }
        if count >= 3 {
            all.append(Gallery(rows: 1) { mosaic($0) })
            all.append(Gallery(rows: 2) { let top = whole($0); return top + grid(1, columns: 2, y: height(top) + gap, $0) })
        }
        if count >= 4 { all.append(Gallery(rows: 2) { grid(2, columns: 2, $0) }) }
        if count >= 6 {
            all.append(Gallery(rows: 2) { let top = mosaic($0); return top + grid(1, columns: 3, y: height(top) + gap, $0) })
            all.append(Gallery(rows: 3) { grid(3, columns: 2, $0) })
        }
        return all
    }

    /// The similar games' rows across [width]: covers in one row or two, or cards for one or two games.
    private static func shelves(_ count: Int, width: Double) -> [(tiles: [CGRect], cards: Bool)] {
        typealias S = OverviewDuoSize
        func shelf(_ columns: Int, count: Int, gap: Double = S.similarGap, height: (Double) -> Double) -> [CGRect] {
            let w = (width - gap * Double(columns - 1)) / Double(columns), h = height(w)
            return (0..<count).map { CGRect(x: Double($0 % columns) * (w + gap), y: Double($0 / columns) * (h + gap), width: w, height: h) }
        }
        if count == 0 { return [] }
        if count < 3 {
            // One card alone grows past the content's side as one picture does
            let inset = max(OverviewSpacing.mediaLook.reach(width) - S.sideIndent, 0)
            return [S.cardHeight, S.cardMin].map { h in
                (count == 1 ? [CGRect(x: inset, y: 0, width: width - 2 * inset, height: h)] : shelf(2, count: 2, gap: S.cardGap) { _ in h }, true)
            }
        }
        return [3, 4].filter { $0 <= count }.map { n in (shelf(n, count: n) { $0 * 1.5 }, false) }
            + [3, 4].filter { 2 * $0 <= count }.map { n in (shelf(n, count: 2 * n) { $0 * 1.5 }, false) }
    }

    /// The panel [size] large with [side] free at its sides and [bottom] at its end: the facts ([facts] high at a width with so many tiles in a
    /// row, [factsLeast] wide at least with two, [factsGive] lower where one of them is under the other), the pictures and the similar games, in
    /// the sizes that fill it best. Where the game has no pictures or no similar games its details ([details] high) take their place. What finds
    /// no room stays on the page. [wide]: under the clamshell's fold, two columns.
    static func of(size: CGSize, side: Double = Duo.margin, bottom: Double, wide: Bool = false, facts: (_ width: Double, _ columns: Int) -> Double?,
                   factsLeast: Double = 0, factsGive: Double = 0, media: Int, similar: Int, details: (Double) -> Double?) -> OverviewDuoPlan {
        typealias S = OverviewDuoSize
        let x = side + S.sideIndent, top = wide ? S.lowerTop : S.sideTop
        let area = CGRect(x: x, y: top, width: size.width - 2 * x, height: size.height - bottom - S.sideReach - top)
        guard wide else {
            let columns = factsLeast <= area.width ? 2 : 1
            var plan = column(area, facts: facts(area.width, columns), media: media, similar: similar, details: media == 0 || similar == 0 ? details(area.width) : nil)
            plan.factColumns = columns
            return plan
        }
        // One fact under the other where they all fit, else as wide a column as two of them need
        let single = facts((area.width - S.lowerGap) / 2, 1).map { $0 - factsGive <= area.height } ?? true
        let half = single ? (area.width - S.lowerGap) / 2 : min(max((area.width - S.lowerGap) / 2, factsLeast), area.width * 0.6)
        let height = facts(half, single ? 1 : 2).map { single ? min($0, area.height) : $0 }
        var start = area, end = area
        start.size.width = half
        end.size.width = area.width - S.lowerGap - half
        end.origin.x = area.maxX - end.width
        // The pictures fill a column of their own; without any the similar games do, without those the details
        let known = height != nil
        var plan: OverviewDuoPlan, other: OverviewDuoPlan
        if media > 0 {
            guard known || similar > 0 || details(half) != nil else { return column(area, facts: nil, media: media, similar: 0, details: nil) }
            plan = column(start, facts: height, media: 0, similar: similar, details: similar == 0 ? details(half) : nil)
            // Neither fits: the pictures have the whole of it
            if plan.frames.isEmpty { return column(area, facts: nil, media: media, similar: 0, details: nil) }
            other = column(end, facts: nil, media: media, similar: 0, details: nil)
        } else {
            guard known, similar > 0 || details(half) != nil else {
                return column(area, facts: facts(area.width, 2), media: 0, similar: similar, details: details(area.width))
            }
            plan = column(start, facts: height, media: 0, similar: 0, details: nil)
            other = column(end, facts: nil, media: 0, similar: similar, details: details(end.width))
            if plan.frames.isEmpty || other.frames.isEmpty {
                return column(area, facts: facts(area.width, 2), media: 0, similar: similar, details: details(area.width))
            }
        }
        plan.media = other.media
        if !other.similar.isEmpty { (plan.similar, plan.cards) = (other.similar, other.cards) }
        plan.details = plan.details ?? other.details
        plan.factColumns = single ? 1 : 2
        // Alone in its column the card is as high as what stands beside it, its tiles up to so much higher
        if plan.facts != nil, plan.frames.allSatisfy({ $0.minX >= end.minX || $0 == plan.facts }), let low = other.frames.map(\.maxY).max() {
            plan.facts?.size.height = min(max(height ?? 0, low - area.minY), (height ?? 0) * 1.75)
        }
        return plan
    }

    /// One column of the panel in [area].
    private static func column(_ area: CGRect, facts: Double?, media: Int, similar: Int, details: Double?) -> OverviewDuoPlan {
        typealias S = OverviewDuoSize
        let x = area.minX, width = area.width, room = area.height
        let heading = S.heading + S.headingGap
        let galleries: [Gallery?] = galleries(media, width: width) + [nil]
        let shelves = shelves(similar, width: width) + [(tiles: [], cards: false)]
        // Every choice: more kinds of content first, then no band left over, then the more pictures and games
        var best: (score: Double, plan: OverviewDuoPlan)?
        for gallery in galleries {
            for shelf in shelves {
                for withDetails in details == nil ? [false] : [true, false] {
                    let fixed: [Double] = [facts, withDetails ? details : nil].compactMap { $0 } + (shelf.tiles.isEmpty ? [] : [heading + height(shelf.tiles)])
                    let count = fixed.count + (gallery == nil ? 0 : 1), gaps = Double(count - 1)
                    guard count > 0 else { continue }
                    var left = room - fixed.reduce(0, +) - gaps * S.blockGap
                    // The pictures take the room the others leave, as far as they stretch
                    let tiles = gallery?.filling(left - heading) ?? []
                    if gallery != nil {
                        guard !tiles.isEmpty else { continue }
                        left -= heading + height(tiles)
                    }
                    guard left >= -0.01 else { continue }
                    let score = Double(count) * 1e6 - max(left - S.blockGap, 0) * 1e3 + Double(tiles.count + shelf.tiles.count) * 100 - left
                        // The details are on the page too: they only fill in
                        - (withDetails ? 5e4 : 0)
                    guard score > best?.score ?? -.infinity else { continue }
                    // The room that is still left opens the gaps, up to double: more would tear the blocks apart
                    let gap = S.blockGap + (gaps > 0 ? min(max(left, 0) / gaps, S.blockGap) : 0)
                    var plan = OverviewDuoPlan(), y = Double(area.minY)
                    if let facts {
                        plan.facts = CGRect(x: x, y: y, width: width, height: facts)
                        y += facts + gap
                    }
                    if !tiles.isEmpty {
                        plan.media = tiles.map { $0.offsetBy(dx: x, dy: y + heading) }
                        y += heading + height(tiles) + gap
                    }
                    if withDetails, let details {
                        plan.details = CGRect(x: x, y: y, width: width, height: details)
                        y += details + gap
                    }
                    if !shelf.tiles.isEmpty {
                        plan.similar = shelf.tiles.map { $0.offsetBy(dx: x, dy: y + heading) }
                        plan.cards = shelf.cards
                    }
                    best = (score, plan)
                }
            }
        }
        return best?.plan ?? OverviewDuoPlan()
    }
}

/// What the texts of Game info need on iPhone Duo, as Core Text measures them, for the first page and the panel alike.
@MainActor
enum OverviewDuoMeasure {
    /// The facts card's height at [width] (``FactsCard``): its tiles' rows as high as their longer text, nil without facts.
    static func facts(_ content: OverviewContent, width: Double, columns: Int = 2, stage: Stage) -> Double? {
        guard !content.facts.isEmpty else { return nil }
        let k = stage.scale
        let label = DelosFonts.figtreeFont(stage.tpx(FactTile.label), weight: 700), value = DelosFonts.figtreeFont(stage.tpx(FactTile.value), weight: 500)
        let inner = width - 2 * FactTile.cardPad
        var total = 2 * FactTile.cardPad, i = 0
        while i < content.facts.count {
            let pair = content.facts[i..<min(i + columns, content.facts.count)]
            let tile = pair.count == 2 ? (inner - FactTile.gap) / 2 : inner
            let text = (tile - 2 * FactTile.padH - FactTile.disc - FactTile.iconGap) * k
            let height = pair.map { fact in
                // The note stands under the value where the two have no room beside each other (``FactTileView``)
                let lines = fact.note != nil && DelosFonts.width(fact.text, value) > text ? [fact.value, fact.note!] : [fact.text]
                // The label with its tracking
                let name = fact.label.uppercased(), wide = DelosFonts.width(name, label) + stage.tpx(FactTile.label) * 0.16 * CGFloat(name.count)
                // Half a point more per text: SwiftUI rounds each line up
                return Double(DelosFonts.height("M", label, width: 1000) * (wide / text).rounded(.up) + lines.map { DelosFonts.height($0, value, width: text) }.reduce(0, +)) / k
                    + 4 + FactTile.valueTop
            }.max() ?? 0
            total += max(height, FactTile.disc) + 2 * FactTile.padV + (i > 0 ? FactTile.gap : 0)
            i += columns
        }
        return total
    }

    /// The narrowest facts card with two tiles in a row that breaks no label.
    static func factsLeast(_ facts: [OverviewContent.Fact], stage: Stage) -> Double {
        let size = stage.tpx(FactTile.label), font = DelosFonts.figtreeFont(size, weight: 700)
        let label = facts.map { Double(DelosFonts.width($0.label.uppercased(), font) + size * 0.16 * CGFloat($0.label.count)) / stage.scale }.max() ?? 0
        return 2 * FactTile.cardPad + FactTile.gap + 2 * (2 * FactTile.padH + FactTile.disc + FactTile.iconGap + label.rounded(.up) + 2)
    }

    /// The details card's height in two columns at [width] (``OverviewDuoDetails``).
    static func details(_ groups: [OverviewContent.DetailGroup], width: Double, stage: Stage) -> Double? {
        guard !groups.isEmpty else { return nil }
        let k = stage.scale, tag = DelosFonts.figtreeFont(stage.tpx(20))
        let column = (width - 2 * OverviewSize.cardPad - OverviewSize.compactCoverGap) / 2
        func height(_ group: OverviewContent.DetailGroup) -> Double {
            let head = Double(DelosFonts.height(OverviewContent.title(group.kind), DelosFonts.figtreeFont(stage.tpx(15), weight: 700), width: 10_000)) / k + 12
            if group.kind == .ageRatings { return head + 54 }
            let widths = group.values.map { min(2 * 16 + (group.kind == .keywords ? 0 : 23 + 8) + Double(DelosFonts.width($0, tag)) / k + 2, column) }
            let lines = Double(OverviewRatingsFit.lines(width: column, widths: widths, gap: OverviewSpacing.tagGap).count)
            return head + lines * 40 + (lines - 1) * OverviewSpacing.tagGap
        }
        var total = 72.0
        for i in stride(from: 0, to: groups.count, by: 2) {
            total += groups[i..<min(i + 2, groups.count)].map(height).max()! + (i > 0 ? 30 : 0)
        }
        return total
    }

    /// Whether About's text leaves the first page's end to the facts (``OverviewDuoSize/summaryLines``).
    static func factsOnPage(_ content: OverviewContent, width: Double, stage: Stage) -> Bool {
        guard let summary = content.details.summary else { return true }
        let font = DelosFonts.figtreeFont(stage.tpx(OverviewDuoSize.summary))
        let line = Double(DelosFonts.height("M", font, width: 1000))
        return Double(DelosFonts.height(summary, font, width: stage.px(width))) < line * (OverviewDuoSize.summaryLines - 0.5)
    }

    /// The title's size in a column [width] wide: its longest word whole, at most ``OverviewDuoSize/titleLines`` lines.
    static func title(_ text: String, width: Double, shape: OverviewDuoShape?, stage: Stage) -> Double {
        typealias S = OverviewDuoSize
        let words = text.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        let limit = S.titleLimit(shape)
        var size = S.title
        while size > S.titleMin {
            let font = DelosFonts.unboundedFont(stage.tpx(size), weight: 700)
            let widest = Double(words.map { DelosFonts.width($0, font) }.max() ?? 0)
            let line = DelosFonts.height("M", font, width: 1000)
            if widest <= stage.px(width),
               Double(DelosFonts.height(text, font, width: stage.px(width))) <= min(Double(line) * (limit.lines + 0.5), stage.px(limit.height)) { break }
            size -= 2
        }
        return size
    }

    /// The widths of Play and App settings in a row [width] wide: alike while both labels fit, else each what it needs; nil where App
    /// settings has to be its icon alone. Unfolded ([rings]) a focused one's ring stays in the row too, Play's begins the row ([start]: Play's
    /// place in it) but [beside] the cover, whose gap it has, and there both are as wide as their labels ask where there is room.
    static func buttons(width: Double, rings: Bool = false, beside: Bool = false, stage: Stage) -> (play: Double, settings: Double, start: Double)? {
        let font = DelosFonts.figtreeFont(stage.tpx(26), weight: 700), look = OverviewSpacing.buttonLook
        func need(_ label: String, pad: Double = 26) -> Double { 2 * pad + 32 + 14 + Double(DelosFonts.width(label, font)) / stage.scale + 1 }
        // The gap opens beside the focused one: App settings gives way to the right, still inside the row
        let gap = Breathing.rest(OverviewSpacing.buttonsGap), reach = rings ? look.reach(width / 2) : 0, start = beside ? 0 : reach
        let room = width - gap - Breathing.target(look, size: width / 2, rest: gap) - start - reach
        let play = need(L("overview_play")), settings = need(L("home_menu_settings"))
        guard play + settings <= room else { return nil }
        if beside {
            let natural = (need(L("overview_play"), pad: 54), need(L("home_menu_settings"), pad: 54))
            if natural.0 + natural.1 <= room { return (natural.0, natural.1, 0) }
        }
        let half = room / 2
        return play <= half && settings <= half ? (half, half, start) : settings > half ? (room - settings, settings, start) : (play, room - play, start)
    }

    /// Which of ``OverviewDuoRatings``' rows fits [width]; the same one in two poses glides, another one fades in.
    static func ratingRow(_ content: OverviewContent, width: Double, stage: Stage) -> Int {
        func wide(_ text: String, _ size: Double, _ weight: Int = 400) -> Double {
            Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(size), weight: CGFloat(weight)))) / stage.scale
        }
        let rings = 2 * (84.0 + 14) + max(wide(L("overview_critics"), 23, 700), wide(OverviewHeaderMeasure.criticsSub(content), 20))
            + max(wide(L("overview_players"), 23, 700), wide(OverviewHeaderMeasure.playersSub(content), 20))
        let rating = content.ageRatings.first
        let badge = max(16 + Double(DelosFonts.width(rating?.rating ?? "—", DelosFonts.unboundedFont(stage.tpx(22), weight: 700))) / stage.scale, 54)
        let notes = rating.map { max(wide("\($0.organization) \($0.rating)", 24), wide($0.descriptors.joined(separator: ", "), 17)) }
            ?? max(wide(L("overview_not_rated"), 24), wide(L("overview_no_age_rating"), 17))
        if rings + badge + 12 + min(notes, 520) + 60 <= width { return 0 }
        if rings + badge + 60 <= width { return 1 }
        return 2 * (84 + 14 + 200) + badge + 60 <= width ? 2 : 3
    }

    /// The stat row's name of HowLongToBeat and the gap between its parts.
    struct Stats: Equatable {
        var name: String
        var gap: Double
    }

    /// The stat row in [width] with HowLongToBeat in it, by its whole name or its short one; nil where it has no room beside the other two.
    static func stats(_ texts: PlaytimeTexts, completion: CompletionLength?, width: Double, stage: Stage) -> Stats? {
        guard let completion else { return nil }
        let k = stage.scale, name = DelosFonts.figtreeFont(stage.tpx(17), weight: 700), value = DelosFonts.figtreeFont(stage.tpx(25), weight: 600)
        func head(_ text: String) -> Double { Double(DelosFonts.width(text, name) + stage.tpx(17) * 0.08 * CGFloat(text.count)) / k }
        let time = Double(DelosFonts.width(texts.full.number, DelosFonts.figtreeFont(stage.tpx(31), weight: 700))
            + DelosFonts.width(texts.full.unit, DelosFonts.figtreeFont(stage.tpx(21), weight: 600))) / k + 8
        let two = max(head(texts.eyebrowTime), time) + max(head(texts.eyebrowLast), Double(DelosFonts.width(texts.last, value)) / k)
        let length = Double(DelosFonts.width(TagLook.completionText(completion), value)) / k
        // Two lines of 2 px between the three, a gap at each side of them
        return [Stats(name: "HOWLONGTOBEAT", gap: 36), Stats(name: "HLTB", gap: 36), Stats(name: "HLTB", gap: 28), Stats(name: "HLTB", gap: 20)].first {
            two + max(head($0.name), length) + 4 + 4 * $0.gap + 2 <= width
        }
    }

    /// A 40 px chip's width with [text].
    static func chip(_ text: String, stage: Stage) -> Double {
        2 * 16 + 23 + 8 + Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(20)))) / stage.scale + 1
    }

    /// The tags the header shows in [column] and [rows] lines: what does not fit leaves, the last theme first, then the genres; the first
    /// genre and the [chips] after the tags (HowLongToBeat, HDR; their widths) stay.
    static func tags(genres: [String], themes: [String], chips: [Double], column: Double, rows: Int, stage: Stage) -> (genres: Int, themes: Int) {
        let g = genres.map { chip($0, stage: stage) }, t = themes.map { chip($0, stage: stage) }
        return tags(genres: g, themes: t, chips: chips, column: column, rows: rows)
    }

    nonisolated static func tags(genres: [Double], themes: [Double], chips: [Double], column: Double, rows: Int) -> (genres: Int, themes: Int) {
        var g = genres.count, t = themes.count
        func lines() -> Int { OverviewRatingsFit.lines(width: column, widths: genres.prefix(g) + themes.prefix(t) + chips, gap: OverviewSpacing.tagGap).count }
        while lines() > rows, g + t > 1 { if t > 0 { t -= 1 } else { g -= 1 } }
        return (g, t)
    }

    /// The plan of [duo]'s panel for [content], nil without one, and whether the facts end the first page
    /// (``OverviewDuoMemo/factsFirst``). [memo]: the last ones and what they were made for.
    static func plan(_ content: OverviewContent?, duo: Duo?, memo: OverviewDuoMemo) -> OverviewDuoPlan? {
        guard let content, let duo, let shape = OverviewDuoShape(duo), shape != .tall else {
            memo.key = []
            memo.plan = nil
            memo.factsFirst = false
            return nil
        }
        let page = duo.stage(in: duo.column), side = duo.side.map { duo.stage(in: $0) }
        let key: [AnyHashable] = [side?.width, side?.height, page.scale, page.width, content.details.id, content.facts.map(\.text), content.media.count,
                                  content.similar.count, content.groups.map(\.values)]
        if memo.key == key { return memo.plan }
        memo.key = key
        // On the panel they stand at its top
        memo.factsFirst = side == nil && !content.facts.isEmpty && factsOnPage(content, width: page.width - page.safe.trailing - 2 * Duo.margin, stage: page)
        memo.plan = side.map { side in
            var plan = OverviewDuoPlan.of(
                size: CGSize(width: side.width, height: side.height), side: OverviewDuoSize.side(side), bottom: side.contentArea().bottom,
                wide: shape == .clamshell, facts: { facts(content, width: $0, columns: $1, stage: side) }, factsLeast: factsLeast(content.facts, stage: side),
                // Four of the 18 px above and below the texts
                factsGive: 8 * Double(content.facts.count),
                media: content.media.count, similar: content.similar.count, details: { details(content.duoGroups, width: $0, stage: side) })
            if let card = plan.facts, let natural = facts(content, width: card.width, columns: plan.factColumns, stage: side) {
                let rows = (Double(content.facts.count) / Double(plan.factColumns)).rounded(.up)
                plan.factPad = FactTile.padV + (card.height - natural) / rows / 2
            }
            return plan
        }
        return memo.plan
    }
}

/// The panel's plan as it was last made.
@MainActor
final class OverviewDuoMemo {
    var key: [AnyHashable] = []
    var plan: OverviewDuoPlan?
    /// About's text is short: the facts end the closed display's first page.
    var factsFirst = false
}

extension OverviewContent.Fact {
    /// The value with its note, as the fact's tile shows it.
    var text: String { note.map { L("home_meta_join", value, $0) } ?? value }
}

extension OverviewContent {
    /// The details' groups on iPhone Duo's narrow cards: the ways to play together are a tag each instead of one long line.
    var duoGroups: [DetailGroup] {
        groups.map { $0.kind == .multiplayer ? DetailGroup(kind: .multiplayer, values: $0.values.flatMap { $0.components(separatedBy: " · ") }) : $0 }
    }

    static func title(_ kind: DetailGroup.Kind) -> String {
        switch kind {
        case .genres: L("overview_detail_genres")
        case .themes: L("overview_detail_themes")
        case .modes: L("overview_detail_modes")
        case .perspectives: L("overview_detail_perspective")
        case .platforms: L("overview_detail_platforms")
        case .ageRatings: L("overview_detail_age")
        case .multiplayer: L("overview_detail_multiplayer")
        case .languages: L("overview_detail_languages")
        case .keywords: L("overview_detail_keywords")
        }
    }
}
