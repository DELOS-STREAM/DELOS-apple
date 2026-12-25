import CoreGraphics
import CoreText
import DelosData
import DelosHost
import Foundation

/// Game info's sizes on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"; prototype `build/duo-proto`), stage pixels.
enum OverviewDuoSize {
    /// The closed display's cover, and the ones of the upright inner display and of the clamshell, which have the full width and buttons
    /// beside the cover.
    static let cover = 220.0, unfoldedCover = 268.0, tallCover = 340.0, clamshellCover = 236.0
    /// A page beside the rail wider than this is the unfolded one.
    static let unfoldedWidth = 660.0
    /// Between the first page's rows, and between the cover and the column beside it.
    static let row = 36.0
    static func coverGap(_ shape: OverviewDuoShape?) -> Double { shape == .tall ? 48 : 32 }
    /// The gaps over the streaming time and over the ratings: the clamshell's first page ends with the ratings, above the page's fade; the
    /// upright display has air.
    static func statRow(_ shape: OverviewDuoShape?) -> Double {
        switch shape {
        case .tall: 48
        case .clamshell: 26
        case .rail, nil: row
        }
    }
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
    /// The panel's top, its rows' gaps (at least), a heading and the room under it.
    static let sideTop = 48.0, blockGap = 40.0, heading = 40.0, headingGap = 20.0
    /// Under the clamshell's fold: the panel's top, its air over the hint bar (L1) and the gap between its two columns.
    static let lowerTop = 36.0, lowerAir = 48.0, lowerGap = 40.0
    /// Between the media tiles and between the similar games.
    static let tileGap = 24.0, similarGap = 36.0
    /// A similar game that shares the row with at most one more: its cover beside its name.
    static let cardHeight = 200.0, cardMin = 160.0

    /// The theme's colour under the texts, from the leading edge of the backdrop to the trailing one. Beside the rail that is the canvas of both
    /// halves (``Duo/backdrop``), whose second one begins past the middle.
    static func shade(_ duo: Duo) -> [(at: Double, share: Double)] {
        duo.rail != nil ? [(0, 0.9), (0.3, 0.75), (0.51, 0.75), (0.8, 0.5), (1, 0.1)] : [(0, 0.9), (0.6, 0.7), (1, 0.3)]
    }

    static let lightShade = 0.8

    /// What a panel on [stage] leaves free at its end: beside the rail the button hints while there are any, under the fold always the hint
    /// bar's room, which shows hints for touch too.
    static func sideBottom(_ stage: Stage, hints: Bool) -> Double {
        if stage.duo != nil { return stage.safe.bottom + (hints ? Duo.contentBottom : 0) }
        return ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom) + lowerAir
    }

    /// The page's fade at the bottom beside the rail (distances from the bottom edge): over the button hints ([hints]), else down to the home
    /// indicator.
    static func pageFade(hints: Bool, safeBottom: Double) -> (solid: Double, clear: Double) {
        hints ? (safeBottom + Duo.contentBottom + 28, safeBottom + Duo.contentBottom - 6) : (safeBottom + 28, safeBottom * 0.5)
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
        let side = shape == .rail ? Duo.margin : OverviewSize.compactSide
        let width = stage.width - stage.safe.leading - stage.safe.trailing - 2 * side
        let cover = switch shape {
        case .rail: width > S.unfoldedWidth ? S.unfoldedCover : S.cover
        case .tall: S.tallCover
        case .clamshell: S.clamshellCover
        }
        return OverviewHeaderFit(layout: .duo, side: side, cover: cover, coverHeight: cover * 1.5, column: width - cover - S.coverGap(shape), roundSettings: false,
                                 duo: shape)
    }
}

/// What the unfolded device's panel shows of Game info and where, stage pixels of ``Duo/side``. Everything here has left the page beside or
/// above it.
struct OverviewDuoPlan: Equatable, Sendable {
    var facts: CGRect?
    /// The facts' tiles in a row: under the fold their column is narrow, and one beside the other broke the labels.
    var factColumns = 2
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
        static let stretch = 0.88...1.3

        /// The tiles that come nearest to [height].
        func filling(_ height: Double) -> [CGRect] {
            let gaps = (rows - 1) * OverviewDuoSize.tileGap, natural = OverviewDuoPlan.height(tiles(1)) - gaps
            return tiles(min(max((height - gaps) / natural, Self.stretch.lowerBound), Self.stretch.upperBound))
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
        if count >= 1 { all.append(Gallery(rows: 1) { grid(1, columns: 1, $0) }) }
        if count >= 2 { all.append(Gallery(rows: 1) { grid(1, columns: 2, $0) }) }
        if count >= 3 {
            all.append(Gallery(rows: 1) { mosaic($0) })
            all.append(Gallery(rows: 2) { let top = grid(1, columns: 1, $0); return top + grid(1, columns: 2, y: height(top) + gap, $0) })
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
        func shelf(_ columns: Int, count: Int, height: (Double) -> Double) -> [CGRect] {
            let w = (width - S.similarGap * Double(columns - 1)) / Double(columns), h = height(w)
            return (0..<count).map { CGRect(x: Double($0 % columns) * (w + S.similarGap), y: Double($0 / columns) * (h + S.similarGap), width: w, height: h) }
        }
        if count == 0 { return [] }
        if count < 3 { return [S.cardHeight, S.cardMin].map { h in (shelf(count, count: count) { _ in h }, true) } }
        return [3, 4].filter { $0 <= count }.map { n in (shelf(n, count: n) { $0 * 1.5 }, false) }
            + [3, 4].filter { 2 * $0 <= count }.map { n in (shelf(n, count: 2 * n) { $0 * 1.5 }, false) }
    }

    /// The panel [size] large with [bottom] free at its end: the facts ([facts] high at a width with so many tiles in a row, [factsLeast] wide at least with two), the pictures and the similar games, in the
    /// sizes that fill it best. Where the game has no pictures or no similar games its details ([details] high) take their place. What finds
    /// no room stays on the page. [wide]: under the clamshell's fold, two columns.
    static func of(size: CGSize, bottom: Double, wide: Bool = false, facts: (_ width: Double, _ columns: Int) -> Double?, factsLeast: Double = 0, media: Int, similar: Int,
                   details: (Double) -> Double?) -> OverviewDuoPlan {
        typealias S = OverviewDuoSize
        guard wide else {
            let area = CGRect(x: Duo.margin, y: S.sideTop, width: size.width - 2 * Duo.margin, height: size.height - max(bottom, Duo.margin) - S.sideTop)
            return column(area, facts: facts(area.width, 2), media: media, similar: similar, details: media == 0 || similar == 0 ? details(area.width) : nil)
        }
        let side = OverviewSize.compactSide
        let area = CGRect(x: side, y: S.lowerTop, width: size.width - 2 * side, height: size.height - bottom - S.lowerTop)
        // One fact under the other where they all fit, else as wide a column as two of them need
        let single = facts((area.width - S.lowerGap) / 2, 1).map { $0 <= area.height } ?? true
        let half = single ? (area.width - S.lowerGap) / 2 : min(max((area.width - S.lowerGap) / 2, factsLeast), area.width * 0.6)
        let height = facts(half, single ? 1 : 2)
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
                    if gallery != nil { left -= heading + height(tiles) }
                    guard left >= -0.01 else { continue }
                    let score = Double(count) * 1e6 - max(left - S.blockGap, 0) * 1e3 + Double(tiles.count + shelf.tiles.count) * 100 - left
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
                // Half a point more per text: SwiftUI rounds each line up
                Double(DelosFonts.height(fact.label.uppercased() + "MMM", label, width: text) + DelosFonts.height(fact.text, value, width: text)) / k + 4 + FactTile.valueTop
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
    /// settings has to be its icon alone.
    static func buttons(width: Double, stage: Stage) -> (play: Double, settings: Double)? {
        let font = DelosFonts.figtreeFont(stage.tpx(26), weight: 700)
        func need(_ label: String) -> Double { 2 * 26 + 32 + 14 + Double(DelosFonts.width(label, font)) / stage.scale + 1 }
        // The gap opens beside the focused one: App settings gives way to the right, still inside the row
        let gap = Breathing.rest(OverviewSpacing.buttonsGap)
        let room = width - gap - Breathing.target(OverviewSpacing.buttonLook, size: width / 2, rest: gap), play = need(L("overview_play")), settings = need(L("home_menu_settings"))
        guard play + settings <= room else { return nil }
        let half = room / 2
        return play <= half && settings <= half ? (half, half) : settings > half ? (room - settings, settings) : (play, room - play)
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
    /// [hints]: button hints are shown, which in the rail's poses stand under the panel.
    static func plan(_ content: OverviewContent?, duo: Duo?, hints: Bool, memo: OverviewDuoMemo) -> OverviewDuoPlan? {
        guard let content, let duo, let shape = OverviewDuoShape(duo), shape != .tall else {
            memo.key = []
            memo.plan = nil
            memo.factsFirst = false
            return nil
        }
        let page = duo.stage(in: duo.column), side = duo.side.map { duo.stage(in: $0) }
        let key: [AnyHashable] = [hints, side?.width, side?.height, page.scale, page.width, content.details.id, content.facts.map(\.text), content.media.count,
                                  content.similar.count, content.groups.map(\.values)]
        if memo.key == key { return memo.plan }
        memo.key = key
        // On the panel they stand at its top
        memo.factsFirst = side == nil && !content.facts.isEmpty && factsOnPage(content, width: page.width - page.safe.trailing - 2 * Duo.margin, stage: page)
        memo.plan = side.map { side in
            OverviewDuoPlan.of(
                size: CGSize(width: side.width, height: side.height),
                bottom: OverviewDuoSize.sideBottom(side, hints: hints),
                wide: shape == .clamshell, facts: { facts(content, width: $0, columns: $1, stage: side) }, factsLeast: factsLeast(content.facts, stage: side),
                media: content.media.count, similar: content.similar.count, details: { details(content.duoGroups, width: $0, stage: side) })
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
