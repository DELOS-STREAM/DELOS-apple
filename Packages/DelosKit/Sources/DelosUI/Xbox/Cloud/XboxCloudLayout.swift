#if DELOS_XBOX_CLOUD
import Foundation

/// Where everything of the cloud's page stands on a stage, in stage px (owner, 2026-12-28; prototype C; `XboxCloudLayout.kt`): the player's strip, the
/// box with the games played last, the tabs and the grid of 2:3 covers. The strip and the box scroll away with the covers; the tabs stop at the content
/// area's top.
struct XboxCloudLayout: Equatable {
    static let columnRange = 3...6
    static let tabsHeight = 64.0, cardGap = 37.0, coverRatio = 1.5
    /// The covers' fade under the standing tabs.
    static let fade = 104.0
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
    /// Where the covers end, above the hint bar's glyphs.
    let bottom: Double
    let gap: Double
    let hasRecent: Bool
    /// 0: there is no strip.
    let stripHeight: Double
    /// The strip's parts stand in two rows.
    let stripRows: Bool
    let boxPad: Double, boxTitleHeight: Double, boxTitleY: Double, cardY: Double, cardWidth: Double, cardHeight: Double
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
        // Beside iPhone Duo's rail there is no hint bar under the covers
        let foot = stage.duo == nil ? ScreenInsets.footerContent(stage.footerless ? .edge : .hintBar, safeBottom: stage.safe.bottom) : stage.safe.bottom + DuoRailLayout.footer
        let bottom = min(stage.height - foot - 10, keyboard > 0 ? stage.height - keyboard - 14 : .infinity)
        let gap = flat ? 16.0 : narrow ? 18 : 24

        // The box: half a card always looks out at its end, so it reads as a row that goes on
        let boxPad = tight ? 34.0 : 40, boxAir = tight ? 22.0 : 28
        let boxTitleHeight = tight ? 34.0 : 38, boxTitleY = boxAir - 8, cardY = boxTitleY + boxTitleHeight + 32
        func card(_ shown: Double) -> Double { (width - boxPad - shown.rounded(.down) * Self.cardGap) / shown }

        // How the head gives way on a stage too short for it: smaller cards first, then no strip; a part of the first covers always shows
        let stripRows = width < Self.oneRow
        let cards = stripRows ? 1.5 : narrow ? 2.5 : flat ? 5.5 : compact ? 3.5 : 4.5
        let strip = stripRows ? 176.0 : flat ? 84 : narrow ? 100 : 112
        let heads: [(Double, Double)] = bare ? [(cards, 0)] : [(cards, strip), (cards + 1, strip), (cards + 1, 0)]
        func fits(_ cards: Double, _ strip: Double) -> Bool {
            let box: Double = hasRecent ? cardY + card(cards) * 9 / 16 + 10 + boxAir + gap : 0
            let head: Double = (strip > 0 ? strip + gap : 0) + box
            return top + head + Self.tabsHeight + 30 + Self.leastCovers <= bottom
        }
        let head = heads.first { fits($0.0, $0.1) } ?? heads[heads.count - 1]
        let stripHeight = head.1, cardWidth = card(head.0), cardHeight = (cardWidth * 9 / 16).rounded()
        let boxY = stripHeight > 0 ? stripHeight + gap : 0, boxHeight = hasRecent ? cardY + cardHeight + 10 + boxAir : 0
        let headHeight = hasRecent ? boxY + boxHeight : stripHeight
        let tabsY = top + headHeight + (headHeight > 0 ? gap : 0)
        let pinnedY = top + Self.tabsHeight + 30
        let gridY = searching ? (keyboard > 0 ? top + 20 : pinnedY) : headHeight > 0 ? tabsY + Self.tabsHeight + (flat ? 24 : 30) : pinnedY

        let view = bottom - (searching ? gridY : pinnedY) - 10
        let tallest = max(200, view - 24) / Self.coverRatio
        let can = Self.columnRange.filter { let cover = Self.fitted($0, width); return cover >= Self.smallest && min(cover, tallest) >= 0.74 * cover }
        // A stage too narrow for three keeps three: two covers a row are no grid
        let choices = can.isEmpty ? (stripRows ? 3...3 : 6...6) : can[0]...can[can.count - 1]
        let found = max(min(330, view - 14), 120)
        let count = searching ? max(3, Int(((width + 36) / (found / Self.coverRatio + 36)).rounded(.down)))
            : min(max(columns ?? (stripRows ? 3 : narrow ? 4 : compact && !flat ? 5 : 6), choices.lowerBound), choices.upperBound)
        let coverWidth = min(Self.fitted(count, width), searching ? found / Self.coverRatio : tallest).rounded(.down)
        let coverHeight = (coverWidth * Self.coverRatio).rounded()
        let gapX = (width - Double(count) * coverWidth) / Double(count - 1)

        (self.compact, self.narrow, self.flat, upright) = (compact, narrow, flat, stage.height > stage.width)
        (self.left, self.width, self.top, self.bottom, self.gap, self.hasRecent) = (left, width, top, bottom, gap, hasRecent)
        (self.stripHeight, self.stripRows, self.boxPad, self.boxTitleHeight, self.boxTitleY) = (stripHeight, stripRows, boxPad, boxTitleHeight, boxTitleY)
        (self.cardY, self.cardWidth, self.cardHeight, self.boxY, self.boxHeight) = (cardY, cardWidth, cardHeight, boxY, boxHeight)
        (self.tabsY, self.pinnedY, self.gridY, self.choices, self.columns) = (tabsY, pinnedY, gridY, choices, count)
        (self.coverWidth, self.coverHeight) = (coverWidth, coverHeight)
        self.gapX = searching ? min(gapX, 46) : gapX
        gapY = (2 * Self.reach(coverHeight) + 8).rounded(.up)
    }

    /// The content's side: the bar's own, iPhone Duo's beside its rail.
    private static func edge(_ stage: Stage, _ safe: Double) -> Double { stage.duo == nil ? StatusBarLayout.edge(safe: safe) : Duo.margin + safe }

    /// The cover's width with `n` a row, between two of them two rings and air.
    private static func fitted(_ n: Int, _ width: Double) -> Double {
        var gap = 40.0, cover = 0.0
        for _ in 0..<4 {
            cover = (width - Double(n - 1) * gap) / Double(n)
            gap = (2 * reach(cover) + 8).rounded(.up)
        }
        return cover
    }

    /// How far a focused cover of this size reaches past itself: its growth, its ring and the ring's distance.
    static func reach(_ size: Double) -> Double { 0.0275 * size + 10.55 }

    /// The kind of a stage: the player's own number of covers belongs to it.
    static func kind(_ stage: Stage) -> String {
        stage.width < narrowStage ? "narrow" : stage.height < flatHeight ? "flat" : stage.compact ? "compact" : "wide"
    }

    func rows(_ count: Int) -> Int { (count + columns - 1) / columns }

    /// Where cover `index` stands on the page while nothing is scrolled.
    func place(_ index: Int) -> (x: Double, y: Double) {
        (left + Double(index % columns) * (coverWidth + gapX), gridY + Double(index / columns) * pitch)
    }

    /// The furthest the page of `count` games scrolls: the last row stands whole above the hints.
    func end(_ count: Int) -> Double { max(0, gridY + Double(rows(count)) * pitch - gapY + Self.reach(coverHeight) + 8 - bottom) }

    /// Where the page rests with the focus in `row`, coming from `y` of a grid with `count` games: the shortest way to a place where the row clears the
    /// fade under the tabs and the next row's, centred where there is only room for one. The first row goes back to the page's top only where it fits
    /// there; below it the tabs always stand at the top, so the page never rests half folded.
    func rest(_ row: Int, _ y: Double, _ count: Int) -> Double {
        let ring = Self.reach(coverHeight)
        if row == 0, gridY + coverHeight + ring <= bottom + 6 { return 0 }
        let top0 = gridY + Double(row) * pitch, high = pinnedY + Self.fade - 26, low = bottom - coverHeight - ring - 26
        let to = low - high < pitch * 0.75 ? top0 - (low > high ? (high + low) / 2 : max(pinnedY, low)) : min(max(y, top0 - low), top0 - high)
        return min(max(to, fold), end(count))
    }

    /// The rows that show with the page scrolled to `y`, one more on each side: only their covers are made.
    func shown(_ y: Double, _ height: Double, _ count: Int) -> Range<Int> {
        let from = max(Int(((y - gridY) / pitch).rounded(.down)) - 1, 0), to = min(Int(((y + height - gridY) / pitch).rounded(.up)) + 1, rows(count))
        return min(from, to)..<to
    }
}
#endif
