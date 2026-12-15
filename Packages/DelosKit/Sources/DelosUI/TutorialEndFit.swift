import Foundation

/// The tutorial's end page (Android TutorialLessonFit.kt `endPageFit`; audit P1 #22, prototype `build/audit-protos/tutorial` A with
/// fallback C): ``EndLayout/a`` the check and gaps × the compact scale, the check shrinking down to 100 where the block is too tall;
/// ``EndLayout/c`` the 64 px check in the kicker's row.
enum EndLayout: Equatable, Sendable { case a, c }

/// The end page's layout, its check's size and the factor of its gaps (stage px).
struct EndFit: Equatable, Sendable {
    let layout: EndLayout
    let check: Double
    let gapScale: Double
}

enum EndSize {
    static let check = 200.0
    static let checkMin = 100.0
    static let checkSmall = 64.0
    static let kickerGap = 40.0
    static let titleGap = 20.0
    static let noteGap = 22.0
    static let buttonGap = 60.0
    static let buttonGapMin = 32.0
    static let buttonGapSmall = 40.0
    static let smallRowGap = 14.0
    static let noteMax = 1100.0
    /// The Start button's capsule; on a compact stage its focus reach (``buttonReach``) is the content area's, elsewhere it keeps
    /// today's room round it (``buttonRoom``).
    static let button = 86.0
    static let buttonReach = 9.0
    static let buttonRoom = 44.0
}

/// The end page in a content area [height] high (stage px) at [compactScale] (1 on standard stages), for the measured [kicker],
/// [title] and [note] heights and the button's [buttonRoom] on each side.
func endPageFit(height: Double, compactScale: Double, kicker: Double, title: Double, note: Double, buttonRoom: Double) -> EndFit {
    typealias S = EndSize
    let f = compactScale
    let rest = S.kickerGap * f + kicker + S.titleGap * f + title + S.noteGap * f + note + max(S.buttonGapMin, S.buttonGap * f) + S.button
        + 2 * buttonRoom
    let check = S.check * f
    if check + rest <= height { return EndFit(layout: .a, check: check, gapScale: f) }
    let smaller = max(S.checkMin, height - rest)
    if smaller + rest <= height + 0.5 { return EndFit(layout: .a, check: smaller, gapScale: f) }
    return EndFit(layout: .c, check: S.checkSmall, gapScale: 1)
}

/// A compact tutorial lesson page's layout (Android TutorialLessonFit.kt; audit P1 #18, owner 2026-12-15: prototype
/// `build/audit-protos/tutorial` variant C with fallback A2). ``today``: the text with the try pill over the lit stage, the element at
/// its own size. ``c``: stacked without the try pill ("Nice!" shows as a chip on the stage), the element scaled to the stage. ``a2``:
/// the text left (no try pill), the lit stage right.
enum LessonLayout: Equatable, Sendable { case today, c, a2 }

/// The chosen layout: [textFraction] the text column's share of the width (A2), [elementScale] the element's scale (L7, 1 at its own
/// size), [psColumns] the PlayStation rows in one or two columns.
struct LessonFit: Equatable, Sendable {
    var layout: LessonLayout
    var textFraction = 0.0
    var elementScale = 1.0
    var psColumns = 1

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
    /// The DualSense touchpad, down to half its size.
    static let touchpad = SceneNeed(width: 800, height: 440, minScale: 0.5)
    /// The game frame (16:9), at least 220 high.
    static let game = SceneNeed(width: 800, height: 450, minScale: 220.0 / 450)
    /// The hold lesson's game frame; where it would be lower than ``game``'s least, the 170 px ring stands alone.
    static let hold = SceneNeed(width: 800, height: 450, minScale: 170.0 / 450)
    /// The game frame's least height: under it the hold lesson shows its ring alone.
    static let gameMinHeight = 220.0
    /// The PlayStation rows: 780 wide in one column, [rowsHeight] high; two columns (each ≥ 380) [gridHeight] high.
    static func psRows(rowsHeight: Double, gridHeight: Double) -> SceneNeed {
        SceneNeed(width: 780, height: rowsHeight, minScale: 1, twoColumns: [SceneNeed(width: 2 * psColumnMin + psGridGap, height: gridHeight, minScale: 1)])
    }
    static let psColumnMin = 380.0
    static let psGridGap = 12.0
    static let psGridMax = 980.0

    /// The need of [scene] (Android TutorialScreen.kt `sceneNeed`); nil: the shell's own element, today's page. The PlayStation
    /// buttons' rows are measured by their page.
    static func need(_ scene: Tutorial.Scene) -> SceneNeed? {
        switch scene {
        case .row, .cover: covers
        case .stream, .leave: game
        case .hold: hold
        case .psTouch: touchpad
        default: nil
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
    // Nothing fits (the PlayStation rows on the smallest stages at 130 %): the widest stage, the element clipped in it
    return last ?? LessonFit(layout: .a2, textFraction: LessonSize.fractions.last!, elementScale: scene.minScale)
}
