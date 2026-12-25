import CoreGraphics
import CoreText
import DelosData
import DelosHost
import Foundation

/// Game info's sizes on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"; prototype `build/duo-proto`), stage pixels.
enum OverviewDuoSize {
    /// The closed display's cover, and the ones of the upright inner display and of the clamshell, which have the full width and buttons
    /// beside the cover.
    static let cover = 220.0, tallCover = 340.0, clamshellCover = 194.0
    /// Between the cover and the column beside it, and between the first page's rows.
    static let coverGap = 32.0, row = 36.0
    /// The gaps over the streaming time and over the ratings: the clamshell's first page ends with the ratings, above the page's fade.
    static func statRow(_ shape: OverviewDuoShape?) -> Double { shape == .clamshell ? 20 : row }
    /// Between two sections of the page (every overview's).
    static let section = 70.0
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

    /// The page's fade at the bottom beside the rail (distances from the bottom edge): over the button hints ([hints]), else down to the home
    /// indicator.
    static func pageFade(hints: Bool, safeBottom: Double) -> (solid: Double, clear: Double) {
        hints ? (safeBottom + Duo.contentBottom + 28, safeBottom + Duo.contentBottom - 6) : (safeBottom + 28, safeBottom * 0.5)
    }
}

/// How Game info is laid out on iPhone Duo.
enum OverviewDuoShape: Equatable, Sendable {
    /// Beside the rail: closed, and the trailing half when open.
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
        let cover = switch shape {
        case .rail: S.cover
        case .tall: S.tallCover
        case .clamshell: S.clamshellCover
        }
        let width = stage.width - stage.safe.leading - stage.safe.trailing - 2 * side
        return OverviewHeaderFit(layout: .duo, side: side, cover: cover, coverHeight: cover * 1.5, column: width - cover - S.coverGap, roundSettings: false,
                                 duo: shape)
    }
}

/// What the opened device's left half shows of Game info and where, stage pixels of ``Duo/side``. Everything here has left the page on the
/// right: the closed display's first page keeps it whole (``OverviewDuoPlan/factsOnPage``), so opening moves nothing of the picture.
struct OverviewDuoPlan: Equatable, Sendable {
    var facts: CGRect?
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

    /// Whether the focus id [id] is an item of this half.
    func holds(_ id: String) -> Bool { ids.contains(id) }

    /// The focus ids of what stands here.
    var ids: [String] {
        (facts == nil ? [] : [OverviewNavigation.facts]) + media.indices.map(OverviewNavigation.media)
            + (details == nil ? [] : [OverviewNavigation.details]) + similar.indices.map(OverviewNavigation.similar)
    }

    /// Where a page scrolled to [scroll] goes when sections leave it (they moved to the left half) or come back, so that what is read stays in
    /// place: [frames] are theirs, with the gap above each, on the page that has them, and [line] is where the page's content begins.
    static func scroll(_ scroll: Double, leaving frames: [CGRect], line: Double) -> Double {
        max(scroll - frames.reduce(0) { $0 + min(max(scroll + line - $1.minY, 0), $1.height) }, 0)
    }

    static func scroll(_ scroll: Double, returning frames: [CGRect], line: Double) -> Double {
        frames.sorted { $0.minY < $1.minY }.reduce(scroll) { $1.minY < $0 + line ? $0 + $1.height : $0 }
    }

    var frames: [CGRect] { [facts, details].compactMap { $0 } + media + similar }

    /// A heading's frame above its section's first tile.
    static func heading(over tiles: [CGRect], width: Double) -> CGRect? {
        tiles.first.map { CGRect(x: $0.minX, y: $0.minY - OverviewDuoSize.headingGap - OverviewDuoSize.heading, width: width, height: OverviewDuoSize.heading) }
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

    /// The panel [size] large with [bottom] free at its end: the facts ([facts] high), the pictures and the similar games, in the sizes
    /// that fill it best. Where the game has no pictures or no similar games its details ([details] high) take their place. What finds no
    /// room stays on the page.
    static func of(size: CGSize, bottom: Double, facts: Double?, media: Int, similar: Int, details: Double?) -> OverviewDuoPlan {
        typealias S = OverviewDuoSize
        let x = Duo.margin, width = size.width - 2 * Duo.margin
        let end = size.height - max(bottom, Duo.margin), room = end - S.sideTop
        let heading = S.heading + S.headingGap
        let galleries: [Gallery?] = galleries(media, width: width) + [nil]
        let shelves = shelves(similar, width: width) + [(tiles: [], cards: false)]
        let details = media == 0 || similar == 0 ? details : nil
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
                    var plan = OverviewDuoPlan(), y = S.sideTop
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

/// What the texts of Game info need on iPhone Duo, as Core Text measures them, for the first page and the left half alike.
@MainActor
enum OverviewDuoMeasure {
    /// The facts card's height at [width] (``FactsCard``): its tiles' rows as high as their longer text, nil without facts.
    static func facts(_ content: OverviewContent, width: Double, stage: Stage) -> Double? {
        guard !content.facts.isEmpty else { return nil }
        let k = stage.scale
        let label = DelosFonts.figtreeFont(stage.tpx(FactTile.label), weight: 700), value = DelosFonts.figtreeFont(stage.tpx(FactTile.value), weight: 500)
        let inner = width - 2 * FactTile.cardPad
        var total = 2 * FactTile.cardPad, i = 0
        while i < content.facts.count {
            let pair = content.facts[i..<min(i + 2, content.facts.count)]
            let tile = pair.count == 2 ? (inner - FactTile.gap) / 2 : inner
            let text = (tile - 2 * FactTile.padH - FactTile.disc - FactTile.iconGap) * k
            let height = pair.map { fact in
                // Half a point more per text: SwiftUI rounds each line up
                Double(DelosFonts.height(fact.label.uppercased() + "MMM", label, width: text) + DelosFonts.height(fact.text, value, width: text)) / k + 4 + FactTile.valueTop
            }.max() ?? 0
            total += max(height, FactTile.disc) + 2 * FactTile.padV + (i > 0 ? FactTile.gap : 0)
            i += 2
        }
        return total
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

    /// The plan of [duo]'s left half for [content], nil without one, and whether the facts end the first page
    /// (``OverviewDuoMemo/factsFirst``). [memo]: the last ones and what they were made for.
    static func plan(_ content: OverviewContent?, duo: Duo?, memo: OverviewDuoMemo) -> OverviewDuoPlan? {
        guard let content, let duo, OverviewDuoShape(duo) == .rail else {
            memo.key = []
            memo.plan = nil
            memo.factsFirst = false
            return nil
        }
        let page = duo.stage(in: duo.main), side = duo.side.map { duo.stage(in: $0) }
        let key: [AnyHashable] = [side?.width, side?.height, page.scale, page.width, content.details.id, content.facts.map(\.text), content.media.count,
                                  content.similar.count, content.groups.map(\.values)]
        if memo.key == key { return memo.plan }
        memo.key = key
        memo.factsFirst = !content.facts.isEmpty && factsOnPage(content, width: page.width - page.safe.trailing - 2 * Duo.margin, stage: page)
        memo.plan = side.map { side in
            let width = side.width - 2 * Duo.margin
            return OverviewDuoPlan.of(
                size: CGSize(width: side.width, height: side.height), bottom: side.safe.bottom,
                facts: memo.factsFirst ? nil : facts(content, width: width, stage: side),
                media: content.media.count, similar: content.similar.count, details: details(content.duoGroups, width: width, stage: side))
        }
        return memo.plan
    }
}

/// The left half's plan as it was last made.
@MainActor
final class OverviewDuoMemo {
    var key: [AnyHashable] = []
    var plan: OverviewDuoPlan?
    /// About's text is short: the facts end the first page.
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
