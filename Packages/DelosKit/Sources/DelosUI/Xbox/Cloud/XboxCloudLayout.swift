#if DELOS_XBOX_CLOUD
import Foundation

/// Where everything of the cloud's page stands on a stage, in stage px (owner, 2026-12-28; prototype C; `XboxCloudLayout.kt`): the player's strip, the
/// row of games played last, the tabs and the grid of 2:3 covers. The strip and the box scroll away with the covers; the tabs stop at the content
/// area's top.
struct XboxCloudLayout: Equatable {
    static let columnRange = 3...6
    static let tabsHeight = 64.0, coverRatio = 1.5
    /// The covers' fades under the standing tabs and over the hints at their longest, and the least a stage without room for them has.
    private static let fades = (head: 104.0, foot: 84.0, least: 24.0)
    private static let widestGap = 1.35
    private static let smallest = 158.0, leastCovers = 60.0, flatHeight = 960.0
    /// A stage narrower than this is about square (`Compact.NARROW_STAGE`).
    static let narrowStage = 1280.0
    /// A strip narrower than this stands in two rows (iPhone Duo's closed display and its halves).
    private static let oneRow = 900.0

    /// The app's compact layout; `narrow` is about square, `flat` a phone.
    let compact: Bool, narrow: Bool, flat: Bool
    /// Held upright: what stands beside another thing has too little room.
    let upright: Bool
    let left: Double, width: Double, top: Double
    /// Where the covers are gone: the content area's end.
    let bottom: Double
    let gap: Double
    /// How long the covers' fades are here: never so long that a focused row in the middle lies in one.
    let fade: Double, foot: Double
    let hasRecent: Bool
    /// 0: there is no strip.
    let stripHeight: Double
    /// The strip's parts stand in two rows.
    let stripRows: Bool
    let cardGap: Double, boxTitleHeight: Double, cardY: Double, cardWidth: Double, cardHeight: Double
    let boxY: Double, boxHeight: Double
    /// The tabs' top while nothing is scrolled; scrolled they stand at ``top``.
    let tabsY: Double
    /// The line under the tabs that stand at ``top``, and the first row's top while nothing is scrolled.
    let pinnedY: Double, gridY: Double
    /// The numbers of covers a row this stage can show: none too small to read, none taller than what lies between the tabs and the hints.
    let choices: ClosedRange<Int>
    let columns: Int
    let coverWidth: Double, coverHeight: Double, gapX: Double, gapY: Double

    var pitch: Double { coverHeight + gapY }
    /// The covers' fades on a stage that high: from the line under the standing tabs, and to the content area's end.
    func fades(_ height: Double) -> FadeEdges {
        let clear = min(pinnedY, gridY) - Self.reach(coverHeight)
        return FadeEdges(start: FadeEdge(solid: clear + fade, clear: clear), end: FadeEdge(solid: height - bottom + foot, clear: height - bottom))
    }

    /// How far the page scrolls until the tabs stand still.
    var fold: Double { max(gridY - pinnedY, 0) }

    /// - Parameters:
    ///   - hasRecent: there is a box with games played last.
    ///   - columns: the player's own number of covers a row, nil the stage's.
    ///   - searching: the results stand under the search field in one place, and over a `keyboard` that high (stage px), which holds the field itself, in
    ///     the field's place.
    ///   - bare: the strip and the box stand elsewhere (iPhone Duo's other half).
    init(_ stage: Stage, hasRecent: Bool, columns: Int? = nil, searching: Bool = false, keyboard: Double = 0, bare: Bool = false) {
        let compact = stage.compact, narrow = stage.width < Self.narrowStage, flat = !narrow && stage.height < Self.flatHeight
        let tight = compact || flat
        let hasRecent = hasRecent && !bare
        let left = Self.edge(stage, stage.safe.leading), width = stage.width - left - Self.edge(stage, stage.safe.trailing)
        let area = stage.contentArea(.statusBar, .hintBar)
        let top = area.top
        // The covers are gone at the content area's end, and over a keyboard with its own room
        let bottom = min(stage.height - area.bottom, keyboard > 0 ? stage.height - keyboard - FocusSpacing.air : .infinity)
        // The blocks are parted by room alone (owner, 2026-12-29)
        let gap = tight ? 44.0 : 52

        // The games played last: half a card always looks out at the row's end, so it reads as one that goes on
        let boxTitleHeight = tight ? 34.0 : 38
        /// From the title's box to the top of its capitals, so the room over it is measured to what is seen.
        let capitals = tight ? 8.0 : 7
        func cards(_ shown: Double) -> (width: Double, gap: Double) {
            var card = (width: 0.0, gap: 0.0)
            for _ in 0..<4 {
                card.gap = FocusSpacing.gap(reach: Self.cardReach(card.width)).rounded(.up)
                card.width = (width - shown.rounded(.down) * card.gap) / shown
            }
            return card
        }
        /// The cards of the row: as high as 16:9 cards of which `tall` fit. A lower one is no narrower than its game's name needs, twelve letters: it gets
        /// wider than 16:9 instead.
        let nameRoom = 10.4 * stage.textStagePx(24) + 2 * FocusSpacing.air
        func fit(_ tall: Double) -> (width: Double, gap: Double) {
            var shown = min(tall, flat ? 5.5 : tall)
            while shown > 2.5, cards(shown).width < nameRoom { shown -= 1 }
            return cards(shown)
        }
        /// The box with cards that high: its title, the air to a focused card, and the card.
        func box(_ shown: Double) -> (cardY: Double, height: Double) {
            let high = (cards(shown).width * 9 / 16).rounded(), ring = Self.cardReach(high), y = (boxTitleHeight + FocusSpacing.air + ring).rounded(.up)
            return (y, y + high)
        }

        // How the head gives way on a stage too short for it: smaller cards first, then no strip; a part of the first covers always shows
        let stripRows = width < Self.oneRow
        let shown = stripRows ? 1.5 : narrow ? 2.5 : flat ? 6.5 : compact ? 3.5 : 4.5
        // Both lines of a part whole, also where the smallest text size makes them higher than its picture
        let part = max(tight ? 60 : 72, ((stage.textStagePx(tight ? 25 : 28) + stage.textStagePx(tight ? 22 : 24)) * 1.2 + 4).rounded(.up))
        let strip = stripRows ? 2 * part + 16 : part
        let heads: [(Double, Double)] = bare ? [(shown, 0)] : [(shown, strip), (shown + 1, strip), (shown + 1, 0)]
        func fits(_ shown: Double, _ strip: Double) -> Bool {
            let head: Double = (strip > 0 ? strip + gap : 0) + (hasRecent ? box(shown).height + gap - (strip > 0 ? capitals : 0) : 0)
            return top + head + Self.tabsHeight + 2 * FocusSpacing.air + Self.leastCovers <= bottom
        }
        let head = heads.first { fits($0.0, $0.1) } ?? heads[heads.count - 1]
        let stripHeight = head.1, cardWidth = fit(head.0).width, cardHeight = (cards(head.0).width * 9 / 16).rounded()
        let boxY = stripHeight > 0 ? stripHeight + gap - capitals : 0, cardY = box(head.0).cardY, boxHeight = hasRecent ? box(head.0).height : 0
        let headHeight = hasRecent ? boxY + boxHeight : stripHeight
        let tabsY = top + headHeight + (headHeight > 0 ? gap - 2 : 0)

        // Between the tabs and a focused cover's ring there is the focus's air; how far the ring reaches depends on the covers this leaves room for
        var ring = Self.reach(330), choices = 6...6, count = 6, coverWidth = 0.0, coverHeight = 0.0, pinnedY = 0.0, gridY = 0.0
        for _ in 0..<3 {
            let under = Self.tabsHeight + FocusSpacing.air + ring
            pinnedY = top + under
            gridY = searching ? (keyboard > 0 ? top + ring : pinnedY) : headHeight > 0 ? tabsY + under : pinnedY
            let view = bottom - (searching ? gridY : pinnedY) - ring
            let tallest = max(200, view - 2 * Self.fades.least) / Self.coverRatio
            // A stage too narrow for three keeps three: two covers a row are no grid
            let usual = stripRows ? 3 : narrow ? 4 : compact && !flat ? 5 : 6
            func room(_ n: Int) -> Double { (width - Double(n) * min(Self.fitted(n, width), tallest).rounded(.down)) / Double(n - 1) }
            // A row is filled by covers, not by gaps: where covers can grow no higher and that leaves wide ones, the number is not offered (owner, 2026-12-29)
            func offered(_ n: Int) -> Bool { Self.columnRange.contains(n) && Self.fitted(n, width) >= Self.smallest && room(n) <= Self.widestGap * room(usual) }
            var (least, most) = (usual, usual)
            while offered(least - 1) { least -= 1 }
            while offered(most + 1) { most += 1 }
            choices = least...most
            let found = max(min(330, view), 120)
            count = searching ? max(3, Int(((width + 36) / (found / Self.coverRatio + 36)).rounded(.down)))
                : min(max(columns ?? usual, choices.lowerBound), choices.upperBound)
            coverWidth = min(Self.fitted(count, width), searching ? found / Self.coverRatio : tallest).rounded(.down)
            coverHeight = (coverWidth * Self.coverRatio).rounded()
            ring = Self.reach(coverHeight)
        }
        let free = max((bottom - pinnedY - coverHeight - ring) / 2, Self.fades.least)
        (fade, foot) = (min(Self.fades.head, free), min(Self.fades.foot, free))
        let gapX = (width - Double(count) * coverWidth) / Double(count - 1)

        (self.compact, self.narrow, self.flat, upright) = (compact, narrow, flat, stage.height > stage.width)
        (self.left, self.width, self.top, self.bottom, self.gap, self.hasRecent) = (left, width, top, bottom, gap, hasRecent)
        (self.stripHeight, self.stripRows, self.boxTitleHeight) = (stripHeight, stripRows, boxTitleHeight)
        self.cardGap = fit(head.0).gap
        (self.cardY, self.cardWidth, self.cardHeight, self.boxY, self.boxHeight) = (cardY, cardWidth, cardHeight, boxY, boxHeight)
        (self.tabsY, self.pinnedY, self.gridY, self.choices, self.columns) = (tabsY, pinnedY, gridY, choices, count)
        (self.coverWidth, self.coverHeight) = (coverWidth, coverHeight)
        self.gapX = searching ? min(gapX, 46) : gapX
        gapY = FocusSpacing.gap(reach: Self.reach(coverHeight)).rounded(.up)
    }

    /// What an empty list needs: its title on two lines, the note and a button with its focus.
    private static let messageRoom = 260.0

    /// The page's layout; where "Continue playing" would leave no room for the message of an `empty` list, it goes.
    static func of(_ stage: Stage, recent: Bool, empty: Bool, columns: Int?, searching: Bool, keyboard: Double, bare: Bool) -> XboxCloudLayout {
        let whole = XboxCloudLayout(stage, hasRecent: recent, columns: columns, searching: searching, keyboard: keyboard, bare: bare)
        guard whole.hasRecent, empty, !searching, whole.bottom - whole.gridY < messageRoom else { return whole }
        return XboxCloudLayout(stage, hasRecent: false, columns: columns, bare: bare)
    }

    /// The content's side: the bar's own, iPhone Duo's beside its rail.
    private static func edge(_ stage: Stage, _ safe: Double) -> Double { stage.duo == nil ? StatusBarLayout.edge(safe: safe) : Duo.margin + safe }

    /// The cover's width with `n` a row, between two of them two rings and air.
    private static func fitted(_ n: Int, _ width: Double) -> Double {
        var gap = 40.0, cover = 0.0
        for _ in 0..<4 {
            cover = (width - Double(n - 1) * gap) / Double(n)
            gap = FocusSpacing.gap(reach: reach(cover)).rounded(.up)
        }
        return cover
    }

    /// How far a focused cover of this size reaches past itself: its growth, its ring and the ring's distance.
    static func reach(_ size: Double) -> Double { 0.0275 * size + 10.55 }

    /// The same of a focused card that high in the row of games played last (``CloudRecentCard``).
    static func cardReach(_ size: Double) -> Double { FocusSpacing.reach(size: size, scale: 1.03, outset: 3, ring: 4, ringScales: true) }

    /// The kind of a stage: the player's own number of covers belongs to it.
    static func kind(_ stage: Stage) -> String {
        stage.width < narrowStage ? "narrow" : stage.height < flatHeight ? "flat" : stage.compact ? "compact" : "wide"
    }

    func rows(_ count: Int) -> Int { (count + columns - 1) / columns }

    /// Where cover `index` stands on the page while nothing is scrolled.
    func place(_ index: Int) -> (x: Double, y: Double) {
        (left + Double(index % columns) * (coverWidth + gapX), gridY + Double(index / columns) * pitch)
    }

    /// The furthest the page of `count` games scrolls: the last row stands whole above the hints. A page that has to scroll at all scrolls until the tabs
    /// stand, so none rests half folded.
    func end(_ count: Int) -> Double {
        let whole = whole(count)
        return whole > 0 ? max(whole, fold) : 0
    }

    private func whole(_ count: Int) -> Double { max(0, gridY + Double(rows(count)) * pitch - gapY + Self.reach(coverHeight) - bottom) }

    /// Where the page rests with the focus in `row`, coming from `y` of a grid with `count` games: the shortest way to a place where the row clears the
    /// fade under the tabs and the next row's, centred where there is only room for one. The first row goes back to the page's top only where it fits
    /// there; below it the tabs always stand at the top, so the page never rests half folded.
    func rest(_ row: Int, _ y: Double, _ count: Int) -> Double {
        let ring = Self.reach(coverHeight)
        if row == 0, gridY + coverHeight + ring <= bottom - foot { return 0 }
        let top0 = gridY + Double(row) * pitch, high = pinnedY + fade, low = bottom - foot - ring - coverHeight
        let to = low - high < pitch * 0.75 ? top0 - (low > high ? (high + low) / 2 : max(pinnedY, low)) : min(max(y, top0 - low), top0 - high)
        return min(max(to, fold), end(count))
    }

    /// The rows that show with the page scrolled to `y`, and `more` on each side.
    func shown(_ y: Double, _ height: Double, _ count: Int, more: Int = 1) -> Range<Int> {
        let from = max(Int(((y - gridY) / pitch).rounded(.down)) - more, 0), to = min(Int(((y + height - gridY) / pitch).rounded(.up)) + more, rows(count))
        return min(from, to)..<to
    }

    /// The covers of `rows`, by their place in the list.
    func covers(_ rows: Range<Int>, _ count: Int) -> Range<Int> { min(rows.lowerBound * columns, count)..<min(rows.upperBound * columns, count) }
}
#endif
