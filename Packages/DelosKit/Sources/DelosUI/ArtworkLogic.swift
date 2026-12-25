import CoreGraphics
import DelosData
import DelosHost
import DelosInput
import Foundation

/// The tab of each kind on the Artwork screen (`ArtTab` of DELOS for Android), with the columns of its grid (the
/// prototype's: 7 covers, 4 wide covers, 3 backgrounds, 5 logos per row) and the shape of its images. Every sentence that
/// names the kind has a string of its own per tab, so each language inflects it.
enum ArtworkTab: CaseIterable, Hashable {
    case cover, wide, hero, logo

    var kind: ArtKind {
        switch self {
        case .cover: .cover
        case .wide: .wide
        case .hero: .hero
        case .logo: .logo
        }
    }

    var label: String {
        switch self {
        case .cover: L("artwork_tab_cover")
        case .wide: L("artwork_tab_wide")
        case .hero: L("artwork_tab_hero")
        case .logo: L("artwork_tab_logo")
        }
    }

    /// "41 covers".
    func count(_ images: Int) -> String {
        switch self {
        case .cover: LPlural("artwork_count_cover", images)
        case .wide: LPlural("artwork_count_wide", images)
        case .hero: LPlural("artwork_count_hero", images)
        case .logo: LPlural("artwork_count_logo", images)
        }
    }

    /// "All 41 covers" (`countAll`).
    func countAll(_ images: Int) -> String {
        switch self {
        case .cover: LPlural("artwork_count_all_cover", images)
        case .wide: LPlural("artwork_count_all_wide", images)
        case .hero: LPlural("artwork_count_all_hero", images)
        case .logo: LPlural("artwork_count_all_logo", images)
        }
    }

    /// "10 of 41 covers" (`countOf`): the quantity is the total.
    func countOf(_ shown: Int, _ total: Int) -> String {
        switch self {
        case .cover: LPlural("artwork_count_of_cover", total, shown)
        case .wide: LPlural("artwork_count_of_wide", total, shown)
        case .hero: LPlural("artwork_count_of_hero", total, shown)
        case .logo: LPlural("artwork_count_of_logo", total, shown)
        }
    }

    /// "10 of 41 covers" when the unfiltered total differs, else "41 covers"; [all] says "All 41 covers" for an unfiltered
    /// list (`resultLine`).
    func resultLine(shown: Int, total: Int?, all: Bool) -> String {
        if let total, total != shown { return countOf(shown, total) }
        return all ? countAll(shown) : count(shown)
    }

    /// No image matches the filters.
    var none: String {
        switch self {
        case .cover: L("artwork_filtered_none_cover")
        case .wide: L("artwork_filtered_none_wide")
        case .hero: L("artwork_filtered_none_hero")
        case .logo: L("artwork_filtered_none_logo")
        }
    }

    /// Why none matches when the game's total is known: "Hades has 41 covers on SteamGridDB, none of them matches ...".
    func has(game: String, total: Int) -> String {
        switch self {
        case .cover: LPlural("artwork_filtered_has_cover", total, game)
        case .wide: LPlural("artwork_filtered_has_wide", total, game)
        case .hero: LPlural("artwork_filtered_has_hero", total, game)
        case .logo: LPlural("artwork_filtered_has_logo", total, game)
        }
    }

    /// Why none matches when the total is not known.
    var unknown: String {
        switch self {
        case .cover: L("artwork_filtered_unknown_cover")
        case .wide: L("artwork_filtered_unknown_wide")
        case .hero: L("artwork_filtered_unknown_hero")
        case .logo: L("artwork_filtered_unknown_logo")
        }
    }

    /// SteamGridDB has none for this app.
    var empty: String {
        switch self {
        case .cover: L("artwork_empty_cover")
        case .wide: L("artwork_empty_wide")
        case .hero: L("artwork_empty_hero")
        case .logo: L("artwork_empty_logo")
        }
    }

    var downloading: String {
        switch self {
        case .cover: L("artwork_downloading_cover")
        case .wide: L("artwork_downloading_wide")
        case .hero: L("artwork_downloading_hero")
        case .logo: L("artwork_downloading_logo")
        }
    }

    var updated: String {
        switch self {
        case .cover: L("artwork_updated_cover")
        case .wide: L("artwork_updated_wide")
        case .hero: L("artwork_updated_hero")
        case .logo: L("artwork_updated_logo")
        }
    }

    var icon: String {
        switch self {
        case .cover: Symbols.image
        case .wide: Symbols.aspectRatio
        case .hero: Symbols.wallpaper
        case .logo: Symbols.logo
        }
    }

    var columns: Int {
        switch self {
        case .cover: 7
        case .wide: 4
        case .hero: 3
        case .logo: 5
        }
    }

    /// Width over height of a tile.
    var ratio: Double {
        switch self {
        case .cover: 600.0 / 900
        case .wide: 920.0 / 430
        case .hero: 1920.0 / 620
        case .logo: 2
        }
    }

    /// The tab [direction] places further (L1 and R1), wrapping round.
    func step(_ direction: Int) -> ArtworkTab {
        let all = Self.allCases
        return all[((all.firstIndex(of: self)! + direction) % all.count + all.count) % all.count]
    }

    /// The columns of a grid on a stage [stageWidth] stage pixels wide: [columns] at the 1720 of a 1920 stage, in
    /// proportion otherwise.
    func columns(forStageWidth stageWidth: Double) -> Int {
        max(Int((Double(columns) * (stageWidth - 200) / 1720).rounded()), 1)
    }

    /// The narrowest tile of the compact grid (``ArtworkGrid/compact(width:viewport:ratio:minTile:maxTile:)``; Android
    /// ArtworkScreen.kt:240 `compactMin`): about 0.7 of the 1920 stage's tile, so a small panel shows more of them.
    var compactMin: Double {
        switch self {
        case .cover: ArtworkLayout.coverMin
        case .wide: ArtworkLayout.wideMin
        case .hero: ArtworkLayout.heroMin
        case .logo: ArtworkLayout.logoMin
        }
    }

    /// The widest tile of the compact grid (ArtworkScreen.kt:249 `compactMax`): the covers stop at ``ArtworkLayout/coverMax``
    /// and the room that is left goes into the gaps.
    var compactMax: Double { self == .cover ? ArtworkLayout.coverMax : .greatestFiniteMagnitude }
}

/// Where the grid's tiles stand (`ArtGridLayout` of DELOS for Android), stage pixels: the focused tile grows by 6 % and
/// wears a 4 px ring 4 px out (``ring`` is the band of both) inside its scale; two tiles keep the focus spacing rule's
/// room for that between them (``FocusSpacing``), side by side by their width and one above the other by their height.
struct ArtworkGrid: Equatable {
    static let focusScale = 1.06
    static let ring = 8.0
    static let minGap = 28.0

    let columns: Int
    let tileWidth: Double
    let tileHeight: Double
    let gapX: Double
    let gapY: Double
    /// How far the grid reaches past each edge of the width it was laid out for (Android `ArtGrid.overhang`; 0 here: the
    /// compact grid fills its width with the rule's gaps).
    var overhang = 0.0

    /// The room between two tiles [size] long on the axis they neighbour on.
    static func gap(_ size: Double) -> Double {
        max(minGap, FocusSpacing.gap(reach: size * (focusScale - 1) / 2 + ring * focusScale))
    }

    /// The tile width that [columns] tiles and their gaps fill [width] with.
    static func tileWidth(width: Double, columns: Int) -> Double {
        guard columns > 1 else { return width }
        // The rule's gap is the larger of two lines in the tile (twice the reach and the clear space, the reach and the focus air):
        // the row is as wide as the larger of the two, so the tile is the smaller of the two that fill the width (Android
        // FamilyLayout.kt `ArtGridLayout.fitWidth`)
        let base = ring * focusScale
        let slope = (focusScale - 1) / 2
        func filling(_ fixed: Double, _ share: Double) -> Double {
            (width - Double(columns - 1) * fixed) / (Double(columns) + Double(columns - 1) * share)
        }
        let byRule = min(filling(2 * base + FocusSpacing.clearance, 2 * slope), filling(base + FocusSpacing.air, slope))
        return gap(byRule) > minGap ? byRule : (width - Double(columns - 1) * minGap) / Double(columns)
    }

    /// The grid of [columns] tiles of [ratio] across [width].
    init(width: Double, ratio: Double, columns: Int) {
        let tile = Self.tileWidth(width: width, columns: columns)
        self.columns = columns
        tileWidth = tile
        tileHeight = tile / ratio
        gapX = columns > 1 ? (width - Double(columns) * tile) / Double(columns - 1) : Self.gap(tile)
        gapY = Self.gap(tileHeight)
    }

    private init(columns: Int, tileWidth: Double, tileHeight: Double, gapX: Double, gapY: Double, overhang: Double) {
        self.columns = columns
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.gapX = gapX
        self.gapY = gapY
        self.overhang = overhang
    }

    // MARK: Compact grid (Android FamilyLayout.kt · `ArtGrid`, `ArtGridLayout`)

    /// The tile's focus: 1.06 and its 4 px ring 4 px out, drawn scaled with the tile (`ArtGridLayout.LOOK`).
    static let look = FocusLook(scale: focusScale, outset: ring / 2, band: ring / 2)
    /// The room the tiles are sized with, besides 6 % of a tile (`SIZING_GAP`).
    static let sizingGap = 20.0
    /// Between neighbouring blocks: the ring of a focused first-row tile ends this far under the toolbar (`BLOCK_GAP`).
    static let blockGap = 24.0
    /// The tile's glow (`GLOW_OFFSET`, `GLOW_BLUR`, `GLOW_SPREAD`).
    static let glowOffset = 18.0, glowBlur = 50.0, glowSpread = -12.0
    /// How much of the next row shows under a focused row at least (`PEEK`).
    static let peek = 28.0
    /// A stage too short for a row of the normal tiles may take tiles down to this share of the kind's smallest width (`SHORT_SHARE`).
    static let shortShare = 0.72

    /// How far a focused tile of this size grows beyond its resting edge on each side (`growth`).
    static func growth(_ tile: Double) -> Double { tile * (focusScale - 1) / 2 }

    /// How far the focused tile's ring reaches beyond the tile's resting edge (`ringY`, `ringX`).
    var ringY: Double { Self.look.reach(tileHeight) }
    var ringX: Double { Self.look.reach(tileWidth) }

    /// How far its glow reaches beyond the resting edge (`glowSide`, `glowTop`, `glowBottom`).
    var glowSide: Double { Self.growth(tileWidth) + (Self.glowBlur + Self.glowSpread) * focusScaleLook }
    var glowTop: Double { Self.growth(tileHeight) + (Self.glowBlur + Self.glowSpread - Self.glowOffset) * focusScaleLook }
    var glowBottom: Double { Self.growth(tileHeight) + (Self.glowBlur + Self.glowSpread + Self.glowOffset) * focusScaleLook }
    private var focusScaleLook: Double { Self.look.scale }

    /// The room above the first row, from the compact toolbar's bottom edge (`padTop`): its focused tile's ring ends
    /// ``blockGap`` under the toolbar, and at least the focus spacing to the toolbar's pills.
    var padTop: Double {
        max(Self.blockGap + ringY, Self.look.minGap(tileHeight), FocusSpacing.pill.minGap(ArtworkLayout.toolbarHeight))
    }

    /// The room under the last row: its focused tile's glow ends inside the viewport (`padBottom`).
    var padBottom: Double { glowBottom + 4 }

    /// What a viewport needs to show the focused first row whole: its room above, the tile, and its glow or a peek of the next
    /// row under it (`rowRoom`).
    var rowRoom: Double { padTop + tileHeight + max(glowBottom, gapY + Self.peek) }

    /// The tile width that [columns] tiles fill [width] with, ``sizingGap`` and 6 % of a tile (at least ``minGap``) between them
    /// (Android `ArtGridLayout.tileWidth`; ``tileWidth(width:columns:)`` is Android's `fitWidth`).
    static func sizingWidth(width: Double, columns: Int) -> Double {
        guard columns > 1 else { return width }
        let byRule = (width - Double(columns - 1) * sizingGap) / (Double(columns) + Double(columns - 1) * (focusScale - 1))
        return byRule * (focusScale - 1) + sizingGap > minGap ? byRule : (width - Double(columns - 1) * minGap) / Double(columns)
    }

    /// The grid of [columns] tiles of [ratio] that fill [width] with the rule's gaps, a tile never over [maxTile] (what is left
    /// goes into the gaps between them; Android `ArtGridLayout.fitted`).
    static func fitted(width: Double, ratio: Double, columns: Int, maxTile: Double = .greatestFiniteMagnitude) -> ArtworkGrid {
        layout(width: width, ratio: ratio, columns: columns, maxTile: maxTile, natural: tileWidth(width: width, columns: columns))
    }

    /// The same with the tiles ``sizingWidth(width:columns:)`` wide (Android `ArtGridLayout.grid`).
    static func sized(width: Double, ratio: Double, columns: Int, maxTile: Double = .greatestFiniteMagnitude) -> ArtworkGrid {
        layout(width: width, ratio: ratio, columns: columns, maxTile: maxTile, natural: sizingWidth(width: width, columns: columns))
    }

    private static func layout(width: Double, ratio: Double, columns: Int, maxTile: Double, natural: Double) -> ArtworkGrid {
        let tile = min(natural, maxTile)
        let height = tile / ratio
        let gapX = columns > 1 ? max((width - Double(columns) * tile) / Double(columns - 1), gap(tile)) : gap(tile)
        let overhang = max((Double(columns) * tile + Double(columns - 1) * gapX - width) / 2, 0)
        return ArtworkGrid(columns: columns, tileWidth: tile, tileHeight: height, gapX: gapX,
                           gapY: natural > maxTile ? gap(height) : max(gapX, gap(height)), overhang: overhang)
    }

    /// The compact grid (Android FamilyLayout.kt:268 `ArtGridLayout.compact`): as many columns as keep the tile at [minTile]
    /// wide or more (and at [maxTile] at most); a [viewport] too short to show a focused row of those whole (``rowRoom``) takes
    /// more, smaller ones, down to ``shortShare`` of [minTile]. The grid fills [width] with the rule's gaps and takes a column
    /// fewer where its tiles would be smaller.
    static func compact(width: Double, viewport: Double, ratio: Double, minTile: Double,
                        maxTile: Double = .greatestFiniteMagnitude) -> ArtworkGrid {
        var columns = 1
        while sizingWidth(width: width, columns: columns + 1) >= minTile { columns += 1 }
        while sized(width: width, ratio: ratio, columns: columns, maxTile: maxTile).rowRoom > viewport,
              sizingWidth(width: width, columns: columns + 1) >= minTile * shortShare { columns += 1 }
        let least = min(sizingWidth(width: width, columns: columns), maxTile)
        // Less than a stage pixel smaller is the same tile
        while columns > 1, min(tileWidth(width: width, columns: columns), maxTile) < least - 1 { columns -= 1 }
        return fitted(width: width, ratio: ratio, columns: columns, maxTile: maxTile)
    }
}

/// What the grid of a tab shows (`Choices`).
enum ArtworkChoices: Equatable {
    case loading
    case noKey
    case noGame
    case failed(String)
    /// [total] is the unfiltered count when it is known (the unfiltered list was loaded).
    case ready(gameID: Int, images: [SteamGridDBImage], total: Int?)
}

/// Why a ready list has no image (`NoImages`).
enum ArtworkEmpty: Equatable {
    /// The filters left nothing: the message with Reset filters and Change filters and no tile. The first choice (the PC's
    /// artwork) is not drawn: it would stand beside the message as a stray cover, and Reset gives the whole grid back.
    case filtered
    /// SteamGridDB has no image of this kind: the first choice stays, with a note beside it.
    case bare

    static let resetID = "art-none-reset"
    static let changeID = "art-none-change"
    /// The glyphs on the two buttons: the button that does the same. Reset has none: X is the search by name on this screen
    /// (it resets the filters only inside the open sheet), so A is its button; Change filters is Y, which opens the sheet.
    static let resetGlyph: GlyphRole? = nil
    static let changeGlyph: GlyphRole? = .north

    /// Nil: the list has images.
    init?(images: Int, filters: ArtFilters) {
        guard images == 0 else { return nil }
        self = filters.active ? .filtered : .bare
    }

    /// Whether the first choice is drawn as a tile.
    var showsFirstChoice: Bool { self == .bare }

    /// The item the focus starts on.
    var firstFocus: String { self == .filtered ? Self.resetID : ArtworkScreen.noneID }
}

/// What A does on the focused item of the Artwork screen, which the hint bar's A button says (``ScreenHints/artworkSouth``).
/// The buttons of the whole screen are fixed, as on Android: X searches for another name (it resets the filters only in the
/// open sheet) and Y opens the sheet. So an item that resets the filters, such as the empty state's Reset, is not marked with
/// X, and the hint bar names what A does on it.
enum ArtworkSouth: Equatable, Sendable {
    case useImage, select, searchName, filter, resetFilters, changeFilters

    /// What A does on the item with this id.
    static func of(_ focused: AnyHashable?) -> ArtworkSouth {
        guard let id = focused as? String else { return .useImage }
        switch id {
        case ArtworkScreen.searchID: return .searchName
        case ArtworkScreen.filterID: return .filter
        case ArtworkFilterStrip.resetID, ArtworkEmpty.resetID: return .resetFilters
        case ArtworkEmpty.changeID: return .changeFilters
        default: return id.hasPrefix("art-tab-") || id.hasPrefix("art-chip-") ? .select : .useImage
        }
    }
}

/// What a command of the controller or keyboard does on the Artwork screen. L1 and R1 switch the tab, X (`.options`) searches
/// for another name and Y (`.toastAction`) opens the filter sheet; the open sheet takes every command (its own focus is moved
/// by the directions, A chooses, X resets, Y and B close it) so that nothing reaches the grid behind it.
enum ArtworkCommand: Equatable {
    case tab(Int)
    case search
    case openSheet
    case closeSheet
    case resetFilters
    case sheetAccept
    case sheetMove
    /// Consumed, nothing happens (a command the open sheet has no use for).
    case nothing
    /// Not the screen's: the focus gets it.
    case pass

    /// [toastOwnsY]: a toast with its own action keeps Y.
    static func route(_ command: MenuCommand, sheetOpen: Bool, toastOwnsY: Bool) -> ArtworkCommand {
        if sheetOpen {
            switch command {
            case .back, .toastAction: return .closeSheet
            case .options: return .resetFilters
            case .accept: return .sheetAccept
            case .up, .down, .left, .right: return .sheetMove
            case .previousTab, .nextTab, .previousSubTab, .nextSubTab, .menu, .mute: return .nothing
            }
        }
        switch command {
        case .previousTab: return .tab(-1)
        case .nextTab: return .tab(1)
        case .options: return .search
        case .toastAction: return toastOwnsY ? .pass : .openSheet
        case .up, .down, .left, .right, .accept, .back, .menu: return .pass
        case .mute, .previousSubTab, .nextSubTab: return .nothing
        }
    }
}

/// The info strip under the grid (`InfoStrip`), in stage px: as high as its content needs (the text of tvOS, 24 pt at least,
/// and of a big interface scale needs more than the design's 84), never less than that.
enum ArtworkInfoLayout {
    static let minHeight = 84.0
    /// Air above and below the content.
    static let padding = 14.0
    /// Between the title and the facts, and between the facts.
    static let gap = 44.0
}

/// The labels of the filter sheet and the strip (`ArtType.label`, `ArtSort.label`/`chip`/`first`, `ActiveFilter.label`).
extension ArtType {
    var label: String {
        switch self {
        case .all: L("filters_art_type_all")
        case .still: L("filters_art_type_static")
        case .animated: L("filters_art_type_animated")
        }
    }
}

extension ArtSort {
    var label: String {
        switch self {
        case .score: L("filters_art_sort_score")
        case .newest: L("filters_art_sort_newest")
        case .oldest: L("filters_art_sort_oldest")
        }
    }

    /// The removable chip of a non-default order.
    var chip: String {
        switch self {
        case .score: L("filters_art_sort_score_chip")
        case .newest: L("filters_art_sort_newest_chip")
        case .oldest: L("filters_art_sort_oldest_chip")
        }
    }

    /// The note under the toolbar.
    var first: String {
        switch self {
        case .score: L("filters_art_sort_score_first")
        case .newest: L("filters_art_sort_newest_first")
        case .oldest: L("filters_art_sort_oldest_first")
        }
    }
}

extension ActiveFilter {
    var label: String {
        switch self {
        case .type(let type): type.label
        case .style(let style): ArtworkFact.styleLabel(style)
        case .dimensions(let dimensions): ArtFilterRules.dimensionsLabel(dimensions)
        case .sort(let sort): sort.chip
        }
    }
}

/// A fact the info strip tells about the focused image (`ArtworkFact`): only what SteamGridDB's answer contained.
enum ArtworkFact: Equatable {
    case size(width: Int, height: Int)
    case file(String)
    case score(Int?, author: String?)
    case added(Int)

    /// The facts of [image] in the strip's order.
    static func of(_ image: SteamGridDBImage) -> [ArtworkFact] {
        var facts: [ArtworkFact] = []
        if image.width > 0, image.height > 0 { facts.append(.size(width: image.width, height: image.height)) }
        if let format = image.format { facts.append(.file(format)) }
        let author = image.author.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        if image.score != 0 || author != nil { facts.append(.score(image.score == 0 ? nil : image.score, author: author)) }
        if let date = image.date { facts.append(.added(date)) }
        return facts
    }

    /// The label and the value in the language of the interface.
    var text: (label: String, value: String) {
        switch self {
        case let .size(width, height): (L("artwork_fact_size"), String(format: L("artwork_fact_size_value"), width, height))
        case .file(let format): (L("artwork_fact_file"), format)
        case let .score(score, author):
            (L("artwork_fact_score"), Self.scoreText(score, author: author))
        case .added(let seconds): (L("artwork_fact_added"), Self.date(seconds))
        }
    }

    private static func scoreText(_ score: Int?, author: String?) -> String {
        switch (score, author) {
        case let (score?, author?): String(format: L("artwork_fact_score_by"), score, author)
        case let (score?, nil): String(format: L("artwork_fact_score_only"), score)
        default: String(format: L("artwork_fact_by_only"), author ?? "")
        }
    }

    /// The day an image was added in the medium date style, in UTC whatever the time zone of the device.
    static func date(_ epochSeconds: Int, locale: Locale = .current) -> String {
        Date(timeIntervalSince1970: TimeInterval(epochSeconds))
            .formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: .gmt))
    }

    /// The strip's title: the image's style ("White logo"), else the kind's own name.
    static func title(_ image: SteamGridDBImage, fallback: String) -> String {
        image.style.map(styleLabel) ?? fallback
    }

    static func styleLabel(_ style: String) -> String {
        switch style {
        case "alternate": L("filters_art_style_alternate")
        case "blurred": L("filters_art_style_blurred")
        case "white_logo": L("filters_art_style_white_logo")
        case "material": L("filters_art_style_material")
        case "no_logo": L("filters_art_style_no_logo")
        case "official": L("filters_art_style_official")
        case "white": L("filters_art_style_white")
        case "black": L("filters_art_style_black")
        case "custom": L("filters_art_style_custom")
        default:
            style.replacingOccurrences(of: "_", with: " ").prefix(1).uppercased()
                + style.replacingOccurrences(of: "_", with: " ").dropFirst()
        }
    }
}

/// The games in the choose-a-game menu (`changeGame`: at most eight).
enum ArtworkSearch {
    static let shown = 8

    static func label(_ game: SteamGridDBGame) -> String {
        game.year.map { String(format: L("artwork_game_with_year"), game.name, $0) } ?? game.name
    }
}

/// What the grid says when the app has no SteamGridDB game (`GridMessage` of `Choices.NoGame`): a game SteamGridDB did not
/// find, or, for an app whose artwork does not come from SteamGridDB (DELOS's own entries), "Choose what X looks like".
enum ArtworkNoGame {
    static func text(_ app: HostApp) -> (title: String, note: String) {
        BundledArtwork.kind(app) == nil
            ? (L("artwork_no_game_title", app.title), L("artwork_no_game_note"))
            : (L("artwork_choose_title", app.title), L("artwork_choose_note", app.title))
    }
}

/// SteamGridDB's takedown placeholder (`Thumbnails.looksRemoved` of DELOS for Android): the API does not flag a removed
/// image, its thumbnail does, as a black picture with one line of text. The grid leaves such a choice out unless it is
/// the one in use.
enum TakedownPlaceholder {
    /// The side of the square the thumbnail is shrunk to before it is looked at.
    static let side = 48

    /// Whether [rgba] (a small thumbnail, 4 bytes per pixel, red first) is a placeholder rather than artwork: nearly all of
    /// it opaque pure black, which real artwork, even a dark one, hardly ever is. Transparent images (logos) never qualify.
    static func looksRemoved(rgba: [UInt8]) -> Bool {
        let pixels = rgba.count / 4
        guard pixels > 0 else { return false }
        var black = 0
        for i in 0..<pixels {
            let p = i * 4
            if rgba[p + 3] >= 200, rgba[p] < 6, rgba[p + 1] < 6, rgba[p + 2] < 6 { black += 1 }
        }
        return Double(black) >= Double(pixels) * 0.9
    }

    /// [image] shrunk to ``side`` × ``side`` and looked at.
    static func looksRemoved(_ image: CGImage) -> Bool {
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn && looksRemoved(rgba: rgba)
    }

    /// The choices the grid shows: [images] without the placeholders found so far, except the one [chosen].
    static func shown(_ images: [SteamGridDBImage], chosen: ArtworkChoice, removed: Set<URL>) -> [SteamGridDBImage] {
        guard !removed.isEmpty else { return images }
        return images.filter { chosen == .image($0.id) || !removed.contains($0.previewURL) }
    }
}

/// The Artwork screen's breathing gaps (Android `screens/FamilyLayout.kt · ArtworkLayout`; docs/DESIGN_SYSTEM.md "Breathing
/// row"), stage pixels.
enum ArtworkLayout {
    /// The toolbar's pills (compact pills).
    static let toolbarHeight = 64.0
    /// Between the game chip and the two toolbar pills, and between the pills, at rest: the focus air; the pills breathe apart
    /// and the row keeps its end (Android `TOOLBAR_GAP`).
    static let toolbarGap = FocusSpacing.air
    /// The filter sheet's header (its pills) over its options at rest (Android `SHEET_HEADER`): it opens under the focused pill.
    static let sheetHeader = BreathingPair(before: FocusSpacing.pill, beforeSize: toolbarHeight, after: GlideLook.chip.focusLook,
                                           afterSize: 44, gap: 32)

    /// Where the tab row [rowWidth] wide goes between [left] (the game chip's least width and its gap, or the content's edge) and
    /// [right] (the content's right edge), stage px: flush with [right] where it fits, else scrolling in that room with L1 at its
    /// start and R1 at its end, the settings header's rule (``SettingsHeaderLayout/place(_:rowWidth:left:right:)``, anchored). Never
    /// past [right]: a row that spilled over the stage's side once hid its last tab and R1 off the iPhone's screen (2026-12-19).
    static func placeTabs(_ stage: Stage, rowWidth: Double, left: Double, right: Double) -> TabRowLayout.Placement {
        TabRowLayout.place(stageWidth: stage.width, rowWidth: rowWidth, outset: ShoulderLabel.outset, left: left, right: right, centred: false)
    }

    // MARK: Compact (Android FamilyLayout.kt · `ArtworkLayout`)

    /// The tab row's height (`TABS_HEIGHT`).
    static let tabsHeight = SettingsLayout.tabsHeight
    /// The first row (the game chip and the tabs) over the toolbar, a breathing gap: while a toolbar pill has the focus the first
    /// row moves up by the opening (`COMPACT_ROWS`).
    static let compactRows = BreathingPair(before: nil, beforeSize: 0, after: FocusSpacing.pill, afterSize: toolbarHeight, gap: 26)
    static var toolbarBelowTabs: Double { tabsHeight + compactRows.rest }
    /// How far the header of the filter sheet opens under its focused pill (`SHEET_HEADER_BREATH`).
    static var sheetHeaderBreath: Double { Breathing.target(FocusSpacing.pill, size: toolbarHeight, rest: sheetHeader.rest) }
    /// The compact grid's scrolling viewport starts this far under the toolbar's bottom edge (`GRID_INSET`).
    static let gridInset = 8.0
    /// The compact info strip and the room above it (`INFO_HEIGHT`, `INFO_GAP`).
    static let infoHeight = 84.0, infoGap = 16.0
    /// iPhone Duo's upright one has the room for even air round its texts, and the last row's glow over it.
    static func infoHeight(_ stage: Stage) -> Double { stage.duoSide == nil ? infoHeight : 112 }
    /// Upright on iPhone Duo two elements keep the focus air.
    static func infoGap(_ stage: Stage) -> Double { stage.duoSide == nil ? infoGap : FocusSpacing.air }
    /// The compact grid's fades (`FADE_TOP`, `FADE_BOTTOM`).
    static let fadeTop = 28.0, fadeBottom = 40.0
    /// The compact filter sheet's padding above its header (`SHEET_PAD_TOP`).
    static let sheetPadTop = 44.0
    /// The compact grid's tiles (`COVER_MIN` … `LOGO_MIN`).
    static let coverMin = 190.0, coverMax = 210.0, coverRatio = 600.0 / 900, wideMin = 210.0, heroMin = 290.0, logoMin = 190.0
    /// The game chip keeps this much of the first row beside the tabs (`CHIP_MIN`).
    static let chipMin = 300.0

    /// The first row's top (`top`; the compact stage's chip and tabs).
    static func top(_ stage: Stage) -> Double { SettingsLayout.top(stage) }
    /// The compact toolbar's top (`toolbarY`).
    static func toolbarY(_ stage: Stage) -> Double { top(stage) + toolbarBelowTabs }
    /// Where the compact grid's room starts: the toolbar's bottom edge (`gridY`).
    static func gridY(_ stage: Stage) -> Double { toolbarY(stage) + toolbarHeight }

    /// The compact grid's height with ([info]) or without the info strip under it, down to the content area's bottom (`viewport`).
    static func viewport(_ stage: Stage, info: Bool) -> Double {
        max(stage.height - SettingsLayout.bottom(stage) - (info ? infoHeight(stage) + infoGap(stage) : 0) - gridY(stage), 0)
    }

    /// Whether the info strip fits: with it, a focused row of the covers still shows whole at their least width (`hasInfo`).
    static func hasInfo(width: Double, _ stage: Stage) -> Bool {
        let viewport = viewport(stage, info: true)
        return ArtworkGrid.compact(width: width, viewport: viewport, ratio: coverRatio, minTile: coverMin, maxTile: coverMax).rowRoom <= viewport
    }
}

/// The compact grid in its [viewport] (stage px from the toolbar's bottom edge; the scrolling view starts
/// ``ArtworkLayout/gridInset`` lower) and the edges of that scrolling view (Android ArtworkScreen.kt:636-643).
struct ArtworkCompactGrid: Equatable {
    let grid: ArtworkGrid
    let viewport: Double

    /// Its fades, the first row's top padding inside the scrolling view and where a focused row rests.
    struct Edges: Equatable {
        let fadeTop: Double
        let fadeBottom: Double
        let padTop: Double
        let before: Double
    }

    var edges: Edges {
        let inner = viewport - ArtworkLayout.gridInset
        // A viewport that just holds one focused row with its glow gets a shorter top fade, so the last row still has its glow whole
        let fadeTop = min(ArtworkLayout.fadeTop, max(inner - grid.tileHeight - grid.glowBottom - grid.ringY - 2, 0))
        let padTop = grid.padTop - ArtworkLayout.gridInset
        return Edges(fadeTop: fadeTop, fadeBottom: ArtworkLayout.fadeBottom, padTop: padTop, before: max(padTop, fadeTop + grid.ringY + 2))
    }
}

/// What the compact Artwork toolbar gives up when it is short of room (Android FamilyLayout.kt · `ArtToolbarLayout`).
enum ArtToolbarLayout {
    /// Whether the game chip shows the image count: only when the whole name still fits beside it.
    static func showsCount(inner: Double, nameWidth: Double, countWidth: Double, gap: Double) -> Bool {
        nameWidth + gap + countWidth <= inner
    }

    /// The first of [labels] (their widths, longest first) that fits [available] beside the [fixed] rest; the last one when none does.
    static func label(available: Double, fixed: Double, labels: [Double]) -> Int {
        labels.firstIndex { fixed + $0 <= available } ?? labels.count - 1
    }

    /// The filter strip's line: the count's pill (its text padded by 20 px each side), 12 px, the sort (`FilterStripMetrics.lineWidth`).
    static func lineWidth(count: Double, sort: Double) -> Double { count + 40 + 12 + sort }
}
