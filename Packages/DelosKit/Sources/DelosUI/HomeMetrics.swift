import Foundation

/// The size of the covers and where the row starts, stage pixels (`CoverGeometry` of DELOS for Android): a cover is
/// ``scale`` times the prototype's 300 × 450 (the wide first one three covers and two gaps wide, so it keeps its ratio too),
/// its gap and corner scale with it, and ``start`` is the first cover's left edge. Everywhere but on a compact stage the
/// scale is 1 and the start 150, which are the prototype's numbers.
struct CoverGeometry: Equatable {
    let scale: Double
    let start: Double
    /// The covers have room for the Game info hint also on a compact stage.
    var roomy = false
    /// The other covers rest this much nearer to the edge than the first one, whose focus grows to the left alone (iPhone Duo).
    var restShift = 0.0
    /// More room after the first cover than between the others: partly open, iPhone Duo's fold lies there.
    var firstExtra = 0.0

    static let prototypeTile = 300.0, prototypeHeight = 450.0, prototypeGap = 44.0, prototypeCorner = 26.0
    static let focusScale = 1.055
    /// The focused cover's ring (``View/focusLook(_:scale:ring:glowBlur:glowY:corner:anchor:sweep:glowSpread:gap:)``): its accent band
    /// and the background's gap inside it, stage pixels (Android `FocusRing()`); the overview's flying ring lands as it.
    static let ring = 5.0, ringGap = 5.0

    var tile: Double { Self.prototypeTile * scale }
    var height: Double { Self.prototypeHeight * scale }
    /// Between two covers: the prototype's 44 scaled, but at least the focus spacing rule's room for a focused cover
    /// (``HomeCompact/coverGap(_:)``: 45.6 at scale 1). The wide first cover keeps the prototype's 44 inside it.
    var gap: Double { HomeCompact.coverGap(scale) }
    var wide: Double { 3 * tile + 2 * Self.prototypeGap * scale }
    var corner: Double { Self.prototypeCorner * scale }

    /// The room after the last cover (`CoverGeometry.endPadding`): the focused wide first cover grows only to the left, so
    /// it ends closer to the edge than the others, which grow evenly; the last cover, focused, is as far from the right
    /// edge as the first one, focused, is from the left one (about 104 px for the first cover's 150 px). [start] is the
    /// row's start including the safe area's inset on that side.
    func endPadding(start: Double) -> Double {
        start - wide * (Self.focusScale - 1) + tile * (Self.focusScale - 1) / 2
    }

    /// Where cover [index] starts in the row, stage pixels from the first one.
    func itemStart(_ index: Int) -> Double {
        index == 0 ? 0 : wide + firstExtra + gap + Double(index - 1) * (tile + gap)
    }

    /// How far the row is scrolled when cover [index] rests at its start, stage pixels.
    func restPlace(_ index: Int) -> Double { itemStart(index) + (index == 0 ? 0 : restShift) }

    /// ``restPlace(_:)`` in a row of [count] covers [room] wide, which scrolls no further than its end.
    func restPlace(_ index: Int, of count: Int, in room: Double) -> Double {
        let content = start + itemStart(count - 1) + (count == 1 ? wide : tile) + endPadding(start: start)
        return min(restPlace(index), max(content - room, 0))
    }

    static let standard = CoverGeometry(scale: 1, start: 150)
}

/// Where the home's blocks stand on the stage shown, stage pixels: the compact family lays everything out top-down
/// (``HomeCompact``), every other shape uses ``HomeLayout`` with the prototype's covers.
struct HomeMetrics: Equatable {
    let compact: Bool
    let titleTop: Double
    let titleBox: Double
    let titleGap: Double
    let infoHeight: Double
    let coverTop: Double
    /// The streaming-time block stands above the badges (a very narrow compact stage).
    let blockAbove: Bool
    /// Variant B (``HomeLayout/beside``): the title and the info row's two-line form side by side.
    let beside: Bool
    /// U2 and B+ (``HomeLayout/inkCentred``): the text title's ink is centred on its box.
    let inkCentred: Bool
    /// A tablet's grown row and its band (``HomeLayout/tablet``, variant A); nil elsewhere.
    let tablet: HomeTablet?
    let covers: CoverGeometry
    /// The room above and below the covers for the focus scale, the ring, the pulse and the glow, which the scroll view would cut.
    let rowPad: Double
    /// The left edge of the title and the info row, and the width the info row may take.
    let infoStart: Double
    let infoWidth: Double
    /// The row's left fade ends this far from the edge.
    let fadeStart: Double
    let fadeStartClear: Double
    /// The row's right fade: opaque up to this far from the edge, clear at the least distance.
    let fadeSolid: Double
    let fadeClear: Double
    /// The row's end padding, including the safe area.
    let rowEnd: Double
    /// The row's viewport ends this far from the stage's trailing edge: at iPhone Duo's rail, else 0.
    let rowInset: Double
    /// iPhone Duo's own layout; nil elsewhere.
    let duo: HomeDuoLayout?

    /// The standard layouts' room above and below the covers, and the compact one's.
    static let standardRowPad = 40.0, compactRowPad = 48.0

    /// [duo]: iPhone Duo's layout, whose covers are larger flat open where the library has nothing to show above them ([rich] false).
    init(stage: Stage, duo pose: Duo? = nil, rich: Bool = true) {
        compact = stage.compact
        duo = HomeDuoLayout(stage: stage, duo: pose, rich: rich)
        rowInset = duo?.rowInset ?? 0
        fadeStart = duo?.fadeStart ?? RowFade.start
        fadeStartClear = duo?.fadeStartClear ?? 0
        if let duo {
            titleTop = duo.top
            titleBox = HomeCompact.titleMax
            titleGap = HomeDuoLayout.gap
            infoHeight = StatLines.row
            coverTop = duo.coverTop
            blockAbove = false
            beside = false
            inkCentred = false
            tablet = nil
            covers = duo.covers
            rowPad = Self.compactRowPad
            infoStart = duo.side
            infoWidth = duo.width
            fadeSolid = duo.fadeEnd
            fadeClear = duo.rowInset > 0 ? 0 : HomeCompact.fadeClear
            rowEnd = covers.endPadding(start: covers.start)
            return
        }
        if stage.compact {
            let home = HomeCompact.layout(
                stageWidth: stage.width, stageHeight: stage.height, safeTop: stage.safe.top, safeBottom: stage.safe.bottom)
            titleTop = home.titleTop
            titleBox = home.titleBox
            titleGap = home.titleGap
            infoHeight = home.infoHeight
            coverTop = home.coverTop
            blockAbove = home.blockAbove
            beside = false
            inkCentred = false
            tablet = nil
            covers = CoverGeometry(scale: home.coverScale, start: HomeCompact.rowStart(home.coverScale))
            rowPad = Self.compactRowPad
            infoStart = HomeCompact.side + stage.safe.leading
            infoWidth = max(stage.width - 2 * HomeCompact.side - stage.safe.leading - stage.safe.trailing, 0)
            fadeSolid = HomeCompact.fadeSolid
            fadeClear = HomeCompact.fadeClear
        } else {
            let layout = HomeLayout(safeTop: stage.safe.top, stageHeight: stage.height, safeBottom: stage.safe.bottom,
                                    stageWidth: stage.width - stage.safe.leading - stage.safe.trailing,
                                    textFloor: stage.textStagePx(0))
            titleTop = layout.titleTop
            titleBox = layout.titleBox
            titleGap = layout.titleGap
            infoHeight = layout.infoHeight
            coverTop = layout.coverTop
            blockAbove = false
            beside = layout.beside
            inkCentred = layout.inkCentred
            tablet = layout.tablet
            // A tablet's covers grow by the room share (HomeStandard.tablet, variant A), their glow's room with them
            covers = layout.tablet.map { CoverGeometry(scale: $0.coverScale, start: HomeLayout.side) } ?? .standard
            rowPad = Self.standardRowPad * covers.scale
            infoStart = HomeLayout.side + stage.safe.leading
            infoWidth = layout.tablet?.column ?? 1620
            fadeSolid = RowFade.endSolid
            fadeClear = RowFade.endClear
        }
        rowEnd = covers.endPadding(start: covers.start + stage.safe.trailing)
    }

    /// The row's content starts here: the covers' start and the safe area's inset.
    func rowStart(safeLeading: Double) -> Double { covers.start + safeLeading }

    /// The logo's air above and below it in the title box: 10 px, 4 in a box that is only as tall as the title.
    var logoPad: Double { compact && titleBox < 100 ? 4 : HomeLayout.logoPad }

    /// The logo's widest.
    func logoWidth(stageWidth: Double) -> Double { compact ? min(HomeLayout.titleMaxBeside, stageWidth - 2 * HomeCompact.side) : HomeLayout.titleMaxBeside }
}
