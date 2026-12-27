import Foundation

/// The tutorial's end page (Android TutorialLessonFit.kt `endPageFit`; audit P1 #22, prototype `build/audit-protos/tutorial` A with
/// fallback C): ``EndLayout/a`` the check and gaps × the compact scale; ``EndLayout/c`` the 64 px check in the kicker's row.
enum EndLayout: Equatable, Sendable { case a, c }

/// The end page's layout, its check's size and the factor of its gaps (stage px).
struct EndFit: Equatable, Sendable {
    let layout: EndLayout
    let check: Double
    let gapScale: Double
}

enum EndSize {
    static let check = 200.0
    static let checkSmall = 64.0
    static let kickerGap = 40.0
    static let titleGap = 20.0
    static let noteGap = 22.0
    static let buttonGap = 60.0
    static let buttonGapMin = 32.0
    static let buttonGapSmall = 40.0
    static let smallRowGap = 20.0
    static let noteMax = 1100.0
    /// The Start button's capsule; on a compact stage its focus reach (``buttonReach``) is the content area's, elsewhere it keeps
    /// today's room round it (``buttonRoom``).
    static let button = 86.0
    static let buttonReach = 9.0
    static let buttonRoom = 44.0
}

/// The end page in a content area [height] high (stage px) at [compactScale] (1 on standard stages), for the measured [kicker],
/// [title] and [note] heights and the button's [buttonRoom] on each side: A with the check and gaps × [compactScale]; otherwise the
/// 64 px check in the kicker row (TutorialLessonFit.kt `endPageFit`).
func endPageFit(height: Double, compactScale: Double, kicker: Double, title: Double, note: Double, buttonRoom: Double) -> EndFit {
    let normal = EndFit(layout: .a, check: EndSize.check * compactScale, gapScale: compactScale)
    return endPageHeight(normal, kicker: kicker, title: title, note: note, buttonRoom: buttonRoom) <= height
        ? normal : EndFit(layout: .c, check: EndSize.checkSmall, gapScale: 1)
}

/// The end page's height in [fit] (TutorialLessonFit.kt `endPageHeight`).
func endPageHeight(_ fit: EndFit, kicker: Double, title: Double, note: Double, buttonRoom: Double) -> Double {
    typealias S = EndSize
    let f = fit.gapScale
    let small = fit.layout == .c
    let mark = small ? max(kicker, fit.check) : fit.check + S.kickerGap * f + kicker
    let buttonGap = small ? S.buttonGapSmall : max(S.buttonGapMin, S.buttonGap * f)
    return mark + S.titleGap * f + title + S.noteGap * f + note + buttonGap + S.button + 2 * buttonRoom
}

/// A compact tutorial lesson page's layout (Android TutorialLessonFit.kt; audit P1 #18, owner 2026-12-15: prototype
/// `build/audit-protos/tutorial` variant C with fallback A2). ``today``: the text with the try pill over the lit stage, the element at
/// its own size. ``c``: stacked without the try pill ("Nice!" shows as a chip on the stage), the element scaled to the stage. ``a2``:
/// the text left (no try pill), the lit stage right. ``side``: a standard stage's page, the text column (``LessonFit/textWidth``, with or
/// without the try pill) left of the 720 px lit stage (``standardLessonFit(width:height:textAt:scene:compactChain:)``).
enum LessonLayout: Equatable, Sendable { case today, c, a2, side }

/// The chosen layout: [textFraction] the text column's share of the width (A2), [elementScale] the element's scale (L7, 1 at its own
/// size), [psColumns] the PlayStation rows in one or two columns.
struct LessonFit: Equatable, Sendable {
    var layout: LessonLayout
    var textFraction = 0.0
    var elementScale = 1.0
    var psColumns = 1
    /// A standard stage's text column (``LessonSize/textWidths``) and whether the try pill shows.
    var textWidth = LessonSize.textWidths[0]
    var pill: Bool

    init(layout: LessonLayout, textFraction: Double = 0, elementScale: Double = 1, psColumns: Int = 1, textWidth: Double = LessonSize.textWidths[0],
         pill: Bool? = nil) {
        self.layout = layout
        self.textFraction = textFraction
        self.elementScale = elementScale
        self.psColumns = psColumns
        self.textWidth = textWidth
        self.pill = pill ?? (layout == .today)
    }

    static let today = LessonFit(layout: .today)
}

/// What a lesson's element needs on the lit stage at its own size (stage px): [width] × [height] (0: the element takes any width, a
/// row that scrolls), [reach] of room on each side, [minScale] the least it may scale to. [todayExtra]: what today's layout spends
/// besides (the cover row's 90 px paddings instead of the reach). [twoColumns]: the arrangement to try when this one does not fit.
struct SceneNeed: Equatable, Sendable {
    var width: Double
    var height: Double
    var minScale: Double
    var reach = 24.0  // LessonSize.reach
    var todayExtra = 0.0
    var twoColumns: [SceneNeed] = []

    /// The element's scale on a stage [width] × [height], or nil when it would go under its least.
    func scale(in width: Double, _ height: Double) -> Double? {
        let byHeight = (height - 2 * reach) / self.height
        let byWidth = self.width > 0 ? (width - 2 * reach) / self.width : .greatestFiniteMagnitude
        let scale = min(1, min(byHeight, byWidth))
        return scale >= minScale - 1e-4 ? scale : nil
    }

    /// The element's scale and columns on a stage, or nil when no arrangement fits.
    func place(in width: Double, _ height: Double) -> (scale: Double, columns: Int)? {
        if let s = scale(in: width, height) { return (s, 1) }
        if let s = twoColumns.first?.scale(in: width, height) { return (s, 2) }
        return nil
    }
}

enum LessonSize {
    /// A standard stage's text column, tried in order (L6): today's 700, then wider while the text is taller than the area.
    static let textWidths = [700.0, 820.0]
    static let widestText = 960.0
    /// A standard stage's lit stage at its tallest, and the room under the text and the stage for the progress dots.
    static let litHeight = 720.0
    static let progressRoom = 54.0
    /// A standard stage's page: 140 px before the text, 70 between it and the lit stage, 110 after it.
    static let sideStart = 140.0
    static let sideBetween = 70.0
    static let sideEnd = 110.0

    /// Between the text, the lit stage and the progress (stacked).
    static let gap = 36.0
    /// Between the text column and the lit stage (side by side).
    static let sideGap = 40.0
    /// The focus reach round the element on its stage, in place of the cover row's 90 px paddings.
    static let reach = 24.0
    /// The side-by-side text column's shares of the width, tried in order: the narrowest that holds the text.
    static let fractions = [0.46, 0.5, 0.55, 0.6, 0.65, 0.7]
    /// The cover lessons: Home's cover at ``TutorialCovers/row``, down to 0.5 of Home's; today 90 px above and below.
    static let covers = SceneNeed(width: 0, height: HomeCompact.coverHeight * TutorialCovers.row, minScale: 0.5 / TutorialCovers.row,
                                  todayExtra: 2 * 90 - 2 * reach)
    /// The game frame (16:9), at least 220 high.
    static let game = SceneNeed(width: 800, height: 450, minScale: 220.0 / 450)

    /// What [lesson]'s element needs on its lit stage (TutorialScreen.kt `sceneNeed`). [narrow]: iPhone Duo's column, where the three covers of a
    /// lesson about one game would be cut at both sides.
    static func need(_ lesson: LessonId, narrow: Bool = false) -> SceneNeed? {
        switch lesson {
        // The small iPhone Duo takes the size of its stage (``PoseLessonPlace``)
        case .open, .book, .clamshell: return nil
        case .back where narrow, .info where narrow:
            var need = covers
            need.width = (3 * HomeCompact.tile + 2 * HomeCompact.coverGap) * TutorialCovers.row
            return need
        case .move, .back, .info: return covers
        case .stream, .leave: return game
        }
    }
}

/// The layout of a compact lesson page in a content area [width] × [height] (stage px): [text] the text's height with the try pill
/// and [textNoPill] without it, [progress] the progress dots' height, [sideText] the text's height (no pill) at a share of the width
/// (nil where the kicker would not stay on one line or the title's longest word would not fit), [scene] the element's need (nil:
/// today's page). Only a [compact] stage changes its page.
func lessonFit(compact: Bool, width: Double, height: Double, text: Double, textNoPill: Double, progress: Double,
               sideText: (Double) -> Double?, scene: SceneNeed?) -> LessonFit {
    guard compact, let scene else { return .today }
    let litToday = height - text - 2 * LessonSize.gap - progress
    if scene.width + 2 * scene.reach <= width && scene.height + 2 * scene.reach + scene.todayExtra <= litToday { return .today }
    let litC = height - textNoPill - 2 * LessonSize.gap - progress
    if let placed = scene.place(in: width, litC) { return LessonFit(layout: .c, elementScale: placed.scale, psColumns: placed.columns) }
    var last: LessonFit?
    for fraction in LessonSize.fractions {
        guard let side = sideText(fraction) else { continue }
        let stageWidth = width - width * fraction - LessonSize.sideGap
        let placed = scene.place(in: stageWidth, height)
        last = LessonFit(layout: .a2, textFraction: fraction, elementScale: placed?.scale ?? scene.minScale, psColumns: placed?.columns ?? 1)
        if placed != nil && side + LessonSize.gap + progress <= height, let last { return last }
    }
    // Nothing fits (the smallest stages at 130 %): the widest stage, the element clipped in it
    return last ?? LessonFit(layout: .a2, textFraction: LessonSize.fractions.last!, elementScale: scene.minScale)
}

/// A standard stage's lesson page in a content area [width] × [height] (stage px, the area under the edge and over the page's hint
/// bar; TutorialLessonFit.kt `standardLessonFit`): the text column at the first of ``LessonSize/textWidths`` where its text ([textAt]:
/// the height at a width, with or without the try pill) fits over the progress, the try pill kept while it fits, and the lit stage beside
/// it holds the [scene]'s element; where no column fits (a long text at 130 %), the compact chain ([compactChain], stacked or side by
/// side without the pill). Text never shrinks (L5).
func standardLessonFit(width: Double, height: Double, textAt: (Double, Bool) -> Double, scene: SceneNeed?,
                       compactChain: () -> LessonFit) -> LessonFit {
    let room = height - LessonSize.progressRoom
    for pill in [true, false] {
        for column in pill ? LessonSize.textWidths : LessonSize.textWidths + [LessonSize.widestText] {
            if textAt(column, pill) > room { continue }
            let litWidth = width - LessonSize.sideStart - LessonSize.sideBetween - LessonSize.sideEnd - column
            let placed: (scale: Double, columns: Int)
            if let scene {
                guard let fits = scene.place(in: litWidth, min(LessonSize.litHeight, room)) else { continue }
                placed = fits
            } else {
                placed = (1, 1)
            }
            return LessonFit(layout: .side, elementScale: placed.scale, psColumns: placed.columns, textWidth: column, pill: pill)
        }
    }
    return compactChain()
}

/// Where a lesson about iPhone Duo's poses stands (docs/DESIGN_SYSTEM.md of DELOS for Android, D6, D14), stage px of its column: its words, with the
/// progress at their end, and the lit stage. Open wide and in the book the words have the leading half and the stage the other one, in the clamshell
/// the stage is under the fold; where there is one display alone the stage is under the words, or beside them where that display is wide.
struct PoseLessonPlace: Equatable {
    /// On the closed display the words start on the line of the camera, which only the kicker comes near.
    static let closedTop = 96.0
    /// The least height of the lit stage under the words; the try pill goes where it leaves less.
    static let least = 300.0

    let words: CGRect, lit: CGRect
    /// The words are in the middle of their half; else at its top, over the stage.
    let centred: Bool
    /// Whether the try pill shows.
    let pill: Bool

    /// [text]: the words' height at a width, with or without the try pill.
    init(stage: Stage, duo: Duo?, text: (Double, Bool) -> Double) {
        let area = stage.contentArea(.edge, .pageHintBar), margin = stage.compactMargin
        let left = margin + stage.safe.leading, right = stage.width - margin - stage.safe.trailing, bottom = stage.height - area.bottom
        /// The progress and the gap over it.
        let dots = LessonSize.gap + TutorialProgress.height
        if let duo, let side = duo.side {
            /// A place in the window on the column's stage.
            func x(_ point: Double) -> Double { (point - duo.column.minX) / duo.unit }
            func y(_ point: Double) -> Double { (point - duo.column.minY) / duo.unit }
            centred = true
            if let lower = duo.lower {
                words = CGRect(x: left, y: area.top, width: right - left, height: bottom - area.top)
                let top = y(lower.minY) + margin
                lit = CGRect(x: left, y: top, width: right - left, height: y(lower.maxY) - duo.stage(in: lower).contentArea(.edge, .hintBar).bottom - top)
            } else {
                // No camera on this half: the content area starts under the display's edge
                let top = ScreenInsets.gapTop
                words = CGRect(x: left, y: top, width: right - left, height: bottom - top)
                // The panel's own margin lies in the fold
                let start = x(side.minX) + Duo.margin + margin
                lit = CGRect(x: start, y: top, width: x(duo.window.maxX) - margin - start, height: bottom - top)
            }
            pill = text(words.width, true) + dots <= words.height
        } else if stage.width > stage.height {
            centred = true
            let half = (right - left - LessonSize.sideBetween) / 2
            words = CGRect(x: left, y: area.top, width: half, height: bottom - area.top)
            lit = CGRect(x: left + half + LessonSize.sideBetween, y: area.top, width: half, height: bottom - area.top)
            pill = text(half, true) + dots <= words.height
        } else {
            centred = false
            let top = duo?.pose == .closed ? Self.closedTop : area.top, width = right - left
            let full = bottom - top - text(width, true) - LessonSize.gap - dots, showsPill = full >= Self.least
            let room = max(showsPill ? full : bottom - top - text(width, false) - LessonSize.gap - dots, 0)
            words = CGRect(x: left, y: top, width: width, height: bottom - top)
            lit = CGRect(x: left, y: bottom - dots - room, width: width, height: room)
            pill = showsPill
        }
    }
}
