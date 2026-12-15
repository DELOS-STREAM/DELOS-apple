import SwiftUI

/// The statistics overlay's and the Screenshot button's numbers (Android `StreamMenuLayout`, StreamMenuLayout.kt:371-397, #162),
/// stage pixels.
extension StreamMenuLayout {
    /// Both statistics overlays keep this stage margin (plus safe insets) from the screen edges next to them; the Compact notch
    /// keeps it from the sides only and hangs from the top edge (StreamMenuLayout.kt:371-376, owner 2026-12-06).
    static let statsEdgeInset = 46.0
    static let statsCompactHeight = 64.0
    /// Full's width at text scale 1 (it grows with the text), and its height rolled up over the menu: 12 px padding, its
    /// header line (the 27 px drawn FPS) and 12 px.
    static let statsFullWidth = 660.0
    static let statsFullHeaderHeight = 56.0

    /// The Screenshot button: a 96 px pill whose content (30 px padding, 44 px symbol, 18 px gap, its word, 36 px padding)
    /// sets its width.
    static let cameraHeight = 96.0
    static let cameraChromeWidth = 30.0 + 44 + 18 + 36
    /// The Screenshot button keeps this far from everything else on the stage: its focus ring (5 px gap and 5 px band) lies
    /// there.
    static let cameraAir = 10.0
    /// The Screenshot button's bottom edge lies this far above the tiles (owner, 2026-12-05: a little higher than the
    /// name's 46).
    static let cameraGap = 52.0
    /// The button's round right end reaches this far past the last tile's right edge: a semicircle touches the edge at one
    /// point only and reads as set in next to the tile's long straight side.
    static let cameraOpticalOverhang = 6.0

    /// The name's line height (Android `TITLE_LINE_HEIGHT`).
    static let titleLineHeight = 1.15

    /// The top edge of the dock's head (the game's name over the A / B hints, ``headBottom`` above the tiles at [tilesTop];
    /// Android `dockHeadTop`). [hintsInRow]: a low compact stage puts the two hints side by side.
    static func dockHeadTop(tilesTop: Double, hintsInRow: Bool) -> Double {
        let hints = hintsInRow ? hintGlyph : 2 * hintGlyph + hintsGap
        return tilesTop - headBottom - (titleSize * titleLineHeight + headGap + hints)
    }

    /// The top edge of the tallest card a page can have: the popover's margin below the stage's top, or half of it below
    /// the safe area (``maxHeight(stageHeight:lift:top:margin:)``).
    static func tallestCardTop(safeTop: Double) -> Double { max(popoverMargin, safeTop + popoverMargin / 2) }

    /// The bottom edge of the Compact statistics notch, which hangs from the stage's safe top (Android `compactStatsBottom`).
    static func compactStatsBottom(safeTop: Double) -> Double { safeTop + statsCompactHeight }

    /// Whether the Compact statistics notch stays in view over the open stream menu (Android `compactStatsClearOfMenu`, owner
    /// 2026-12-05/06): only where it touches no part of the menu: it ends above the tallest popover card and above the dock's
    /// head ([headTop]). It hides where it would not fit (a deep cutout at the top).
    static func compactStatsClearOfMenu(safeTop: Double, headTop: Double) -> Bool {
        let bottom = compactStatsBottom(safeTop: safeTop)
        return bottom < tallestCardTop(safeTop: safeTop) && bottom < headTop
    }

    /// Whether Full statistics in the top-left corner, rolled up to their header (``statsMenuBox(compact:safe:stageWidth:textScale:)``),
    /// stay in view over the open stream menu (Android StreamMenuLayout.kt `fullStatsClearOfMenu`): like the Compact notch, only
    /// where the header ends above the tallest popover card and above the dock's head ([headTop]).
    static func fullStatsClearOfMenu(safe: EdgeInsets, stageWidth: Double, textScale: Double, headTop: Double) -> Bool {
        let bottom = statsMenuBox(compact: false, safe: safe, stageWidth: stageWidth, textScale: textScale).bottom
        return bottom < tallestCardTop(safeTop: safe.top) && bottom < headTop
    }

    /// Where the statistics overlay that stays over the open menu lies on a stage [stageWidth] across with [safe] insets
    /// (Android `statsMenuBox`): the Compact notch across the top, or Full in the top-left corner rolled up to its header,
    /// which grows with the [textScale].
    static func statsMenuBox(compact: Bool, safe: EdgeInsets, stageWidth: Double, textScale: Double) -> StageBox {
        let left = statsEdgeInset + safe.leading
        let top = statsEdgeInset + safe.top
        return compact
            ? StageBox(left: left, top: safe.top, right: stageWidth - statsEdgeInset - safe.trailing, bottom: compactStatsBottom(safeTop: safe.top))
            : StageBox(left: left, top: top, right: left + statsFullWidth * textScale, bottom: top + statsFullHeaderHeight * textScale)
    }

    /// The Screenshot button, [width] wide (Android `screenshotButtonBox`, owner 2026-12-05): its right end on the last
    /// tile's right edge (a scrolling row's at its end; optically ``cameraOpticalOverhang`` past it), its bottom edge
    /// ``cameraGap`` above the tiles at [tilesTop]; it sinks with the dock by [shift].
    static func screenshotButtonBox(_ g: DockGeometry, tilesTop: Double, width: Double, shift: Double = 0) -> StageBox {
        let right = g.width - (g.scrolls ? DockGeometry.scrollSide : g.tilesLeft) + cameraOpticalOverhang
        let bottom = tilesTop + shift - cameraGap
        return StageBox(left: right - width, top: bottom - cameraHeight, right: right, bottom: bottom)
    }

    /// The dock's head (the game's name, [headWidth] wide, over the A / B hints from [headTop]), sunk by [shift] (Android
    /// `dockHeadBox`).
    static func dockHeadBox(_ g: DockGeometry, tilesTop: Double, headTop: Double, headWidth: Double, shift: Double = 0) -> StageBox {
        StageBox(left: g.tilesLeft, top: headTop + shift, right: g.tilesLeft + headWidth, bottom: tilesTop + shift - headBottom)
    }

    /// The open popover's card [place] with its caret, its card's bottom edge at [cardBottom] (Android `popoverBox`).
    static func popoverBox(_ place: PopoverPlacement, cardBottom: Double) -> StageBox {
        StageBox(left: place.left, top: cardBottom - place.height, right: place.left + place.width, bottom: cardBottom + caretHeight)
    }

    /// The focus ring of the tile centred at [tileCenter] whose top is at [tilesTop], the dock sunk by [shift] (Android
    /// `tileRingBox`).
    static func tileRingBox(tileCenter: Double, tilesTop: Double, shift: Double) -> StageBox {
        let left = tileCenter - StreamDockLayout.ring / 2
        let top = tilesTop + shift + (StreamDockLayout.tile - StreamDockLayout.ring) / 2
        return StageBox(left: left, top: top, right: left + StreamDockLayout.ring, bottom: top + StreamDockLayout.ring)
    }

    /// Whether the Screenshot button shows (Android `screenshotButtonShows`): it hides (fading and shrinking) while it would
    /// come within ``cameraAir`` of anything in [others] (the open card and its caret, the name and hints, the focused tile's
    /// ring, the statistics over the menu).
    static func screenshotButtonShows(_ button: StageBox, others: [StageBox]) -> Bool {
        !others.contains { button.near($0, air: cameraAir) }
    }

    /// The camera pill's width (Android `streamCameraWidth`): its padding, symbol and gap, and the wider of its two words
    /// (the pill keeps that width), at the interface's [textScale].
    static func cameraWidth(textScale: Double) -> Double {
        let font = DelosFonts.figtreeFont(28 * textScale, weight: 600)
        return cameraChromeWidth + max(DelosFonts.width(L("stream_menu_screenshot"), font), DelosFonts.width(L("stream_menu_screenshot_saved"), font))
    }
}

/// A box on the stage, stage pixels (Android `StageBox`).
struct StageBox: Equatable, Sendable {
    var left: Double
    var top: Double
    var right: Double
    var bottom: Double

    /// Whether it comes within [air] of [other].
    func near(_ other: StageBox, air: Double = 0) -> Bool {
        left < other.right + air && right > other.left - air && top < other.bottom + air && bottom > other.top - air
    }

    func shifted(dx: Double, dy: Double) -> StageBox {
        StageBox(left: left + dx, top: top + dy, right: right + dx, bottom: bottom + dy)
    }
}
