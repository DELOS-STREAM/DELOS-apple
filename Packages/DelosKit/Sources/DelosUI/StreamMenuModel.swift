import Foundation

/// The decisions of the stream menu that need no SwiftUI (`StreamMenuLayout.kt` of DELOS for Android): which tile of the
/// dock a page belongs to, where the focus goes when a page closes, and where the popover with its caret sits. Sizes are
/// stage pixels.

/// The tiles of the dock. Brightness stays a tile for console streams and moves to More for PC streams.
enum BarItem: Int, CaseIterable, Sendable {
    case resume, keyboard, overlay, brightness, bitrate, upscaler, frameGeneration, touch, more, disconnect, quit

    /// The tile's focus id.
    var id: String {
        switch self {
        case .resume: "stream-resume"
        case .keyboard: "stream-keyboard"
        case .overlay: "stream-statistics"
        case .brightness: "stream-brightness"
        case .bitrate: "stream-bitrate"
        case .upscaler: "stream-upscaler"
        case .frameGeneration: "stream-frame-generation"
        case .touch: "stream-touch"
        case .more: "stream-more"
        case .disconnect: "stream-disconnect"
        case .quit: "stream-quit"
        }
    }

    init?(id: AnyHashable?) {
        guard let id = id?.base as? String, let item = Self.allCases.first(where: { $0.id == id }) else { return nil }
        self = item
    }

    /// The page this tile opens in the popover; nil: the tile acts at once.
    var page: MenuPage? {
        switch self {
        case .overlay: .overlay
        case .brightness: .brightness
        case .bitrate: .bitrate
        case .upscaler: .upscaler
        case .frameGeneration: .frameGeneration
        case .touch: .touch
        case .more: .more
        default: nil
        }
    }
}

/// What this device can do for the menu's tiles and pages.
struct StreamMenuCapabilities: Equatable, Sendable {
    /// The system keyboard can be raised over the stream (iPhone and iPad; the Mac has its keyboard, Apple TV none): the More
    /// page's Open system keyboard row (Android's Open Android keyboard).
    var systemKeyboard: Bool
    /// The screen's brightness can be changed (iPhone and iPad).
    var brightness: Bool
    /// The stream has a touchscreen (iPhone and iPad): the Touch tile, and More offers Zoom and Touch sensitivity.
    var touchscreen = false
    /// The device has a haptic motor: the touch controls' rows for it.
    var haptics = false

    static let platform: StreamMenuCapabilities = {
        #if os(iOS)
        StreamMenuCapabilities(systemKeyboard: true, brightness: true, touchscreen: true, haptics: DeviceHardware.haptics)
        #else
        StreamMenuCapabilities(systemKeyboard: false, brightness: false)
        #endif
    }()

    /// The tiles of the dock for these capabilities, in Android's order.
    var tiles: [BarItem] {
        BarItem.allCases.filter { $0 != .brightness && ($0 != .touch || touchscreen) }
    }
}

/// What the popover above the dock shows; ``main`` is no popover (the dock alone). `MenuPage` of StreamMenuLayout.kt:26.
enum MenuPage: Equatable, Sendable {
    case main, more, keys, commands, overlay, brightness, bitrate, upscaler, frameGeneration, touch, mouse, rumble
    /// The presets of the Rumble feel, from the touch controls' page.
    case touchRumble
    case category(StreamMoreSection)

    /// The page B goes back to: the dock for the pages of a tile, More for the pages that More opens.
    var parent: MenuPage? {
        switch self {
        case .main: nil
        case .keys, .mouse: .category(.input)
        case .commands: .category(.pc)
        case .rumble: .category(.controller)
        case .touchRumble: .touch
        case .category: .more
        case .more, .overlay, .brightness, .bitrate, .upscaler, .frameGeneration, .touch: .main
        }
    }

    /// The tile that opens this page, directly or through More.
    var barItem: BarItem? {
        switch self {
        case .main: nil
        case .more, .category, .keys, .commands, .mouse, .rumble: .more
        case .overlay: .overlay
        case .brightness: .brightness
        case .bitrate: .bitrate
        case .upscaler: .upscaler
        case .frameGeneration: .frameGeneration
        case .touch, .touchRumble: .touch
        }
    }

    /// The stream behind the menu is sharp and keeps its own brightness while this page is open, so its changes to the picture can be judged
    /// (StreamMenuRoot.kt:186-191,329-331): the Upscaler page, More → Visuals, whose rows are only Ambient mode's, and the
    /// touch controls' page.
    var showsVideoSharp: Bool { self == .upscaler || self == .category(.visuals) || self == .touch }

    /// The row of the parent page that opened this page (the focus returns to it), or nil when the dock's tile did.
    var openedByRow: MenuRowID? {
        switch self {
        case .keys: .keys
        case .commands: .commands
        case .mouse: .mouseMode
        case .rumble: .rumble
        case .touchRumble: .touchRumbleFeel
        case .category(let category): category.rowID
        default: nil
        }
    }
}

/// The rows of the pages by their focus id, the More page's in Android's order (StreamMenuRoot.kt:484-501).
enum MenuRowID: String, Sendable {
    case categoryInput = "more-category-input"
    case categoryController = "more-category-controller"
    case categoryDisplay = "more-category-display"
    case categoryVisuals = "more-category-visuals"
    case categoryPC = "more-category-pc"
    case categoryConsole = "more-category-console"
    case keys = "more-keys"
    case sendClipboard = "more-send-clipboard"
    case getClipboard = "more-get-clipboard"
    case commands = "more-commands"
    case taskManager = "more-task-manager"
    case zoom = "more-zoom"
    case mouseMode = "more-mouse-mode"
    case systemKeyboard = "more-system-keyboard"
    case touchSensitivity = "more-touch-sensitivity"
    case touchRumbleFeel = "geranos_rumble_feel"
    case rumble = "more-rumble"
    case gyroSmoothing = "more-gyro-smoothing"
    case ambient = "more-ambient"
    case ambientStyle = "more-ambient-style"
    case ambientOpacity = "more-ambient-opacity"
    case ambientBlur = "more-ambient-blur"
    case ambientRemoveLetterbox = "more-ambient-remove-letterbox"
    /// The Statistics page behind the Overlay tile (Android `MenuKey.OVERLAY_ON`, `OVERLAY_MODE`, `OVERLAY_SIZE`).
    case statisticsEnabled = "statistics-enabled"
    case statisticsMode = "statistics-mode"
    case statisticsSize = "statistics-size"
    case brightness = "brightness-screen"
    case bitrate = "bitrate-bitrate"
    case applyBitrate = "bitrate-apply"
    case upscalerEnabled = "upscaler-enabled"
    case supersamplingQuality = "upscaler-quality"
    case upscalerMode = "upscaler-mode"
    case sharpness = "upscaler-sharpness"
    /// DELOS Pearl's neural model (Android `MenuKey.NEURAL_MODEL`).
    case neuralModel = "upscaler-neural-model"
    case frameGenerationEnabled = "frame-generation-enabled"
    case frameGenerationMultiplier = "frame-generation-multiplier"
    case touchscreenMode = "mouse-touchscreen-mode"
    case localCursor = "mouse-local-cursor"

    /// The rows that open and close with another setting, in one ``InsetGroup`` under ``insetAfter``: DELOS Pearl's own
    /// (StreamMenuRoot.kt:963-990).
    static func inInset(_ id: String) -> Bool { id == supersamplingQuality.rawValue || id == neuralModel.rawValue }
    /// The row the inset group follows: Mode.
    static let insetAfter = upscalerMode
}

/// Where the menu goes after a page closes: the [page] to show and what gets the focus there.
struct PageExit: Equatable, Sendable {
    let page: MenuPage
    let focusTile: BarItem?
    let focusRow: MenuRowID?
}

enum StreamMenuNavigation {
    /// B (or the back chevron) on [page]: one level up, to the row that opened it or to its tile on the dock. Nil on the
    /// dock itself: there B resumes the stream.
    static func afterBack(_ page: MenuPage) -> PageExit? {
        guard let parent = page.parent else { return nil }
        return parent == .main ? PageExit(page: parent, focusTile: page.barItem, focusRow: nil)
            : PageExit(page: parent, focusTile: nil, focusRow: page.openedByRow)
    }

    /// A tap outside the popover: the whole popover closes and its tile gets the focus. Nil when none is open.
    static func afterDismiss(_ page: MenuPage) -> PageExit? {
        page == .main ? nil : PageExit(page: .main, focusTile: page.barItem, focusRow: nil)
    }

    /// What a tap outside the menu's dock and popover does (`outsideTapAction`, StreamMenuLayout.kt:133-140): with a popover
    /// open, the popover closes first; with none, the menu itself closes; nothing while the menu is already closing. Either way
    /// the tap is the menu's: it never quits, and never reaches the game.
    enum OutsideTap: Equatable, Sendable {
        case dismissPopover(PageExit)
        case closeMenu
        case none
    }

    static func afterOutsideTap(_ page: MenuPage, closing: Bool = false) -> OutsideTap {
        if closing { return .none }
        return afterDismiss(page).map(OutsideTap.dismissPopover) ?? .closeMenu
    }

    /// The tile to press while a popover is open: nothing for a tile without a page (it is dimmed and does nothing).
    static func tileWorks(opensPage: Bool, popoverOpen: Bool) -> Bool { !popoverOpen || opensPage }

    /// The tiles one step from [index] in [count] tiles, cyclic: Right on the last goes to the first, Left on the first
    /// to the last (the dock wraps; the popover's rows do not).
    static func wrapped(_ index: Int, count: Int, step: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index + step) % count + count) % count
    }
}

/// The numbers of the dock and its popover that are not already in ``StreamDockLayout``.
enum StreamMenuLayout {
    static let hintsGap = 12.0
    static let headGap = 22.0
    static let headBottom = 46.0
    static let titleSize = 36.0
    static let titleMaxWidth = 900.0

    /// The card from [cardLeft] to [cardRight] lies over the head (with 24 px of air) (`dockHeadCovered`, StreamMenuLayout.kt:457).
    static func headCovered(cardLeft: Double, cardRight: Double, headLeft: Double, headRight: Double, air: Double = 24) -> Bool {
        cardLeft < headRight + air && cardRight > headLeft - air
    }
    static let hintSize = 24.0
    static let hintGlyph = 44.0
    /// How far the gradient under the menu starts higher than on 16:9, a share of the stage's height: its stops are shares of that height,
    /// but the dock keeps its size, so on a lower stage, or lifted from the bottom edge, its labels would stand on a brighter part. With
    /// their middle at the same share of the gradient everywhere they read over a white picture on every shape. [tilesTop]: stage pixels
    /// (`StreamMenuLayout.kt · gradientRise`).
    static func gradientRise(stageHeight: Double, tilesTop: Double) -> Double {
        let labelMiddle = StreamDockLayout.tile + StreamDockLayout.labelGap + StreamDockLayout.labelSize * 0.6
        let designTop = Stage.designHeight - StreamDockLayout.topFromBottom
        return min(max((designTop + labelMiddle) / Stage.designHeight - (tilesTop + labelMiddle) / stageHeight, 0), 0.3)
    }

    /// The shade under the title block: how far it reaches past the block at the sides and above and below, and its strength
    /// (`HEAD_SHADE_X`, `HEAD_SHADE_Y`, `HEAD_SHADE_ALPHA`).
    static let headShadeX = 620.0
    static let headShadeY = 300.0
    static let headShadeAlpha = 0.56
    static let captionSize = 28.0
    static let captionLineHeight = 1.4
    static let captionWidth = 1100.0
    static let captionGap = 26.0
    static let captionLines = 3
    static let labelLineHeight = 1.2
    static let dockShift = 160.0
    static let dockSink = 640.0
    static let tileDimmed = 0.46
    static let labelDimmed = 0.4
    static let scrimPopover = 0.22

    // The popover
    static let popoverRadius = 44.0
    static let popoverPaddingX = 40.0
    static let popoverPaddingY = 30.0
    static let popoverPaddingBottom = 24.0
    static let popoverHead = 64.0
    static let popoverGapAfterHead = 12.0
    static let popoverHelpGap = 18.0
    static let popoverTitle = 30.0
    static let caretWidth = CardCaret.width
    static let caretHeight = CardCaret.depth
    /// The popover's box ends here above the stage's bottom: the card's bottom 734, the caret's tip about 13 above the
    /// sunk tile's ring.
    static let popoverBottom = 322.0
    static let caretMinInset = 72.0
    /// The card's gap to the left, right and top edges of the stage. It clears the Compact statistics notch at the top edge
    /// (bottom edge 64, ``compactStatsBottom(safeTop:scale:)``) by 56, so the notch can stay over the open menu.
    static let popoverMargin = 120.0
    /// A compact stage's popover margin (Android `DockGeometry.COMPACT_MARGIN`): its card keeps the room a short stage has.
    static let compactPopoverMargin = 48.0

    /// The popover's margin on [stage]: the prototype's 120, a compact stage's 48.
    static func popoverMargin(_ stage: Stage) -> Double { stage.compact ? compactPopoverMargin : popoverMargin }
    static let hiddenScale = 0.86

    // The rows
    static let rowHeight = 72.0
    static let rowRadius = 28.0
    /// The gap between two rows (``FocusSpacing``): the focus plate and its ring lie inside the row, which does not grow,
    /// so only the clearance is needed.
    static let rowGap = FocusSpacing.clearance
    /// The gap between two pills of Send keys and Commands: like the rows, their plate lies inside them and they do not
    /// grow, so the clearance is enough; 14 keeps the prototype's look.
    static let pillGap = 14.0
    static let rowSize = 25.0
    static let rowIcon = 32.0
    static let rowIconColumn = 56.0
    static let rowColumnGap = 14.0
    static let rowPaddingStart = 22.0
    static let rowPaddingEnd = 28.0
    static let rowRing = 3.0
    static let sliderWidth = 240.0
    static let sliderHeight = 12.0
    static let knob = 32.0
    static let numberMinWidth = 104.0
    static let choiceValueMinWidth = 170.0
    static let helpSize = 24.0
    static let helpLineHeight = 1.4

    /// The popover's width: wide enough for its rows. More and the pages it opens share one width.
    static func popoverWidth(_ page: MenuPage, stageWidth: Double = Stage.designWidth, margin: Double = popoverMargin) -> Double {
        let natural = switch page {
        case .main: 0.0
        case .brightness: 780.0
        case .overlay: 860.0
        case .bitrate: 860.0
        case .upscaler: 980.0
        case .frameGeneration: 920.0
        case .more, .category, .keys, .commands, .mouse, .rumble, .touch, .touchRumble: 920.0
        }
        // A stage narrower than the card keeps its margins and the card gets what is left
        return min(natural, stageWidth - 2 * margin)
    }

    /// The card's left edge: centered on [anchorX] (the center of the tile that opened it), between the margins.
    static func popoverLeft(anchorX: Double, width: Double, stageWidth: Double, margin: Double = popoverMargin) -> Double {
        min(max(anchorX - width / 2, margin), max(stageWidth - margin - width, margin))
    }

    /// The caret's center from the card's left edge: the anchor kept ``caretMinInset`` from both corners.
    static func caretCenter(anchorX: Double, left: Double, width: Double) -> Double {
        min(max(anchorX - left, caretMinInset), max(width - caretMinInset, caretMinInset))
    }

    /// The lines the popover's help text reserves (`HELP_LINES`).
    static let helpLines = 2

    /// The height of the popover's help box (`popoverHelpHeight`); [size]: the help's as the stage draws it (``Stage/textStagePx(_:)``).
    static func helpHeight(_ size: Double = helpSize) -> Double { size * helpLineHeight * Double(helpLines) }

    /// The height of [rows] rows with the gaps between them.
    static func rowsHeight(_ rows: Int) -> Double {
        rows <= 0 ? 0 : Double(rows) * rowHeight + Double(rows - 1) * rowGap
    }

    /// The card's height with [rows] rows when nothing scrolls, caret excluded; [insetRows]: that many more rows in an open
    /// inset group after the others' gap (``InsetGroup``; Android `StreamMenuLayout.kt:805-811 · popoverCardHeight`).
    static func naturalHeight(rows: Int, insetRows: Int = 0, helpSize: Double = helpSize) -> Double {
        let inset = insetRows > 0 ? rowGap + InsetGroupLayout.height(rows: insetRows, rowHeight: rowHeight) : 0
        return popoverPaddingY + popoverHead + popoverGapAfterHead + rowsHeight(rows) + inset + popoverHelpGap + helpHeight(helpSize)
            + popoverPaddingBottom
    }

    /// The caption's box is this many lines tall: it never grows, nothing scrolls.
    static func captionHeight(_ lines: Int) -> Double { captionSize * captionLineHeight * Double(lines) }

    /// The tallest the card may be on a stage [stageHeight] high: from its bottom edge (``popoverBottom`` and the caret
    /// above the stage's bottom, lifted by [lift]) up to the margin below the stage's top.
    static func maxHeight(stageHeight: Double, lift: Double = 0, top: Double = 0, margin: Double = popoverMargin) -> Double {
        stageHeight - popoverBottom - caretHeight - lift - max(margin, top + margin / 2)
    }
}

/// The geometry of the dock for [count] tiles on a stage [width] stage pixels across.
struct DockGeometry: Equatable, Sendable {
    let count: Int
    let width: Double
    /// The least room kept at each side of a row that scrolls (the ring and its glow stay on the screen).
    static let scrollSide = 80.0
    /// The fade at an edge where the row goes on, from the stage's edge (`DockGeometry.FADE`): it ends before the focused
    /// tile's ring.
    static let fade = 80.0

    var rowWidth: Double { StreamDockLayout.rowWidth(count: count) }

    /// Whether the tiles do not fit the stage: the row scrolls sideways under the focus.
    var scrolls: Bool { rowWidth + 2 * Self.scrollSide > width }

    /// The first tile's left edge on the stage: centered, or the side margin of a scrolling row.
    var tilesLeft: Double { scrolls ? Self.scrollSide : (width - rowWidth) / 2 }

    /// The content's width: as wide as it scrolls, the stage's where it does not.
    var contentWidth: Double { scrolls ? rowWidth + 2 * Self.scrollSide : width }

    /// The center of tile [index] in the row's content.
    func tileCenter(_ index: Int) -> Double { (scrolls ? Self.scrollSide : (width - rowWidth) / 2) + StreamDockLayout.tileLeft(index) + StreamDockLayout.tile / 2 }
}

/// How a tile's label is set under its tile (Android StreamMenuLayout.kt `DockLabelFit`): [width] stage px
/// and [lines]. [broken]: the label had to be narrower than its longest word; it is set at [width] and broken there, with an
/// ellipsis only where even two lines do not hold it.
struct DockLabelFit: Equatable, Sendable {
    let width: Double
    let lines: Int
    var broken = false
}

/// The dock's tile labels (Android `DockLabels`; owner, 2026-12-15: two lines rather than overlapping). Each label is centred on its
/// tile, one tile pitch from the next; neighbouring labels keep ``clearance`` between them. A label stays on one line where that
/// holds; where it does not, the widest label that can wrap goes on two lines (between words, after a hyphen, between CJK
/// characters), until every pair holds; a label that cannot wrap and still does not fit is set narrower and broken.
enum DockLabels {
    /// The least gap between two neighbouring labels, stage px.
    static let clearance = 28.0

    /// The distance between two neighbouring tiles' centres.
    static let pitch = StreamDockLayout.tile + StreamDockLayout.gap

    /// Kana and punctuation a CJK line does not start with: no break before them.
    private static let noLineStart: Set<Character> = Set("ーァィゥェォッャュョヮヵヶぁぃぅぇぉっゃゅょゎ、。，．！？）」』】〕〉》・：；")

    private static func cjk(_ c: Character) -> Bool { (c.unicodeScalars.first?.value ?? 0) >= 0x2E80 }

    /// Whether a line may end between [before] and [at], one of them a CJK character.
    static func breaksCJK(_ before: Character, _ at: Character) -> Bool { (cjk(before) || cjk(at)) && !noLineStart.contains(at) }

    /// Where [text] can go on to a second line: after a space, after a hyphen, between CJK characters. Each is (first line, second line).
    static func breaks(_ text: String) -> [(String, String)] {
        let chars = Array(text)
        var result: [(String, String)] = []
        for i in 1..<max(chars.count, 1) {
            let before = chars[i - 1], at = chars[i]
            let head = String(chars[..<i]), tail = String(chars[i...])
            if before == " " {
                result.append((String(head.reversed().drop(while: { $0 == " " }).reversed()), tail))
            } else if at == " " {
                continue
            } else if before == "-" {
                result.append((head, tail))
            } else if breaksCJK(before, at) {
                result.append((head, tail))
            }
        }
        return result
    }

    /// The narrowest [text] gets on two lines (its wider line), by [width] of a line; nil where it cannot wrap.
    static func twoLineWidth(_ text: String, width: (String) -> Double) -> Double? {
        breaks(text).map { max(width($0.0), width($0.1)) }.min()
    }

    /// The fit of each label of the row, in order, by its one-line width [oneLine] and its [twoLines] width (nil: it cannot wrap).
    static func fit(oneLine: [Double], twoLines: [Double?], pitch: Double = pitch, clearance: Double = clearance) -> [DockLabelFit] {
        var w = oneLine
        var lines = Array(repeating: 1, count: w.count)
        var broken = Array(repeating: false, count: w.count)
        while true {
            let bad = (0..<max(w.count - 1, 0)).filter { pitch - w[$0] / 2 - w[$0 + 1] / 2 < clearance - 0.001 }
            if bad.isEmpty { break }
            let candidates = bad.flatMap { [$0, $0 + 1] }.filter { lines[$0] == 1 && twoLines[$0] != nil && twoLines[$0]! < w[$0] }
            if let wrap = candidates.max(by: { w[$0] < w[$1] }) {
                w[wrap] = twoLines[wrap]!
                lines[wrap] = 2
                continue
            }
            // Nothing left to wrap: the wider of the first pair that does not hold is set as wide as its neighbour leaves it
            let i = bad[0]
            let wide = w[i] >= w[i + 1] ? i : i + 1
            let other = wide == i ? i + 1 : i
            w[wide] = max(2 * (pitch - clearance) - w[other], pitch - clearance)
            lines[wide] = 2
            broken[wide] = true
        }
        return w.indices.map { DockLabelFit(width: w[$0], lines: lines[$0], broken: broken[$0]) }
    }

    /// The lines the row's labels need: the most any of them takes.
    static func lines(_ fits: [DockLabelFit]) -> Int { fits.map(\.lines).max() ?? 1 }

    /// The two lines of a [broken] label set [width] wide (Android: `Hyphens.Auto` on a label narrower than its longest word). SwiftUI
    /// cannot hyphenate, so the label is laid out here: words go on the first line while they fit; the word that does not fit on a line
    /// of its own is split at the last hyphenation point of [locale] (`CFStringGetHyphenationLocationBeforeIndex`) whose head and a
    /// hyphen still fit, the hyphen drawn at the end of the first line; a language without hyphenation data, CJK and a word without a
    /// point that fits are broken between characters, without a hyphen. [width] measures a line, in [width]'s units.
    static func hyphenated(_ text: String, width: Double, locale: Locale, measure: (String) -> Double) -> [String] {
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var first = ""
        for (i, word) in words.enumerated() {
            let joined = first.isEmpty ? word : first + " " + word
            if measure(joined) <= width + 0.01 {
                first = joined
                continue
            }
            let rest = words[(i + 1)...].joined(separator: " ")
            // A word that fits a line of its own goes on to the second line whole
            if !first.isEmpty && measure(word) <= width + 0.01 { return [first, ([word] + words[(i + 1)...]).joined(separator: " ")] }
            let lead = first.isEmpty ? "" : first + " "
            let (head, tail) = split(word, room: { measure(lead + $0) <= width + 0.01 }, locale: locale)
            return [lead + head, [tail, rest].filter { !$0.isEmpty }.joined(separator: " ")]
        }
        return [first]
    }

    /// [word] split where its head fits ([fits]): at a hyphenation point with a hyphen drawn, else between characters.
    private static func split(_ word: String, room fits: (String) -> Bool, locale: Locale) -> (String, String) {
        let chars = Array(word)
        let string = word as NSString
        if !chars.contains(where: cjk), CFStringIsHyphenationAvailableForLocale(locale as CFLocale) {
            var index = CFIndex(string.length)
            while index > 0 {
                let at = CFStringGetHyphenationLocationBeforeIndex(word as CFString, index, CFRange(location: 0, length: string.length),
                                                                   0, locale as CFLocale, nil)
                guard at != kCFNotFound, at > 0 else { break }
                let head = string.substring(to: at)
                if fits(head + "-") { return (head + "-", string.substring(from: at)) }
                index = at
            }
        }
        // No hyphenation point fits: between characters (CJK, a language without hyphenation data, a very narrow box)
        var cut = 1
        while cut < chars.count - 1, fits(String(chars[..<(cut + 1)])) { cut += 1 }
        return (String(chars[..<cut]), String(chars[cut...]))
    }

    /// The label key of [item]'s tile: a console's row has Rest mode for Quit; the DELOS Pearl tile reads Supersampling while the
    /// stream [supersampling].
    static func labelKey(_ item: BarItem, variant: StreamMenuVariant, leavingQuits: Bool = false, supersampling: Bool) -> String {
        switch item {
        case .resume: "stream_menu_tile_resume"
        case .keyboard: "stream_menu_tile_keyboard"
        case .overlay: "stream_menu_tile_overlay"
        case .brightness: "stream_menu_tile_brightness"
        case .bitrate: "stream_menu_tile_bitrate"
        case .upscaler: supersampling ? "stream_menu_tile_supersampling" : "stream_menu_tile_upscaler"
        case .frameGeneration: "stream_menu_tile_frame_gen"
        case .touch: "stream_menu_tile_touch"
        case .more: "stream_menu_tile_more"
        case .disconnect: "stream_menu_tile_disconnect"
        case .quit: variant.quitKey(leavingQuits: leavingQuits)
        }
    }

    /// Each of [labels] set under its tile, measured with the label's font (Figtree SemiBold at the label size).
    @MainActor static func fits(_ labels: [String], stage: Stage) -> [DockLabelFit] {
        let key = Measured(labels: labels, size: stage.tpx(StreamDockLayout.labelSize), scale: stage.scale)
        if let known = measured[key] { return known }
        let width = measure(stage)
        let fits = fit(oneLine: labels.map(width), twoLines: labels.map { twoLineWidth($0, width: width) })
        // A row's two names of the DELOS Pearl tile and the row itself; another menu or stage begins anew
        if measured.count > 7 { measured = [:] }
        measured[key] = fits
        return fits
    }

    private struct Measured: Hashable {
        let labels: [String]
        let size: Double
        let scale: Double
    }
    /// The menu asks at each step of its focus.
    @MainActor private static var measured: [Measured: [DockLabelFit]] = [:]

    @MainActor private static func measure(_ stage: Stage) -> (String) -> Double {
        let font = DelosFonts.figtreeFont(stage.tpx(StreamDockLayout.labelSize), weight: 600)
        return { Double(DelosFonts.width($0, font)) / stage.scale }
    }

    /// The lines the labels of a row of [items] take with either name of the DELOS Pearl tile (Upscaler or Supersampling).
    @MainActor static func lines(_ items: [BarItem], variant: StreamMenuVariant, leavingQuits: Bool = false, stage: Stage) -> Int {
        [false, true].map { supersampling in
            lines(fits(items.map { L(labelKey($0, variant: variant, leavingQuits: leavingQuits, supersampling: supersampling)) }, stage: stage))
        }.max() ?? 1
    }
}
