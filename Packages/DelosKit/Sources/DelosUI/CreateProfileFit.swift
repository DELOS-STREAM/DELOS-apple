import Foundation

/// How "Who's playing?" (create or edit a profile) fits its content area (owner, 2026-12-15; prototype
/// `build/layout-protos2/a/p3-profile.html`, variant A; docs/DESIGN_SYSTEM.md L4–L6 of DELOS for Android; Android
/// `screens/CreateProfileFit.kt`). Today's layout (two rows of eight avatars, a compact stage four rows of four in a scrolling
/// column) stays wherever it fits; else all sixteen avatars in one row that scrolls sideways (``Layout/row``), and where even that is
/// too tall, the name and both buttons on one line (``Layout/rowLine``); where neither fits with the heading's note, the same without it
/// (the title stays; Thor's lower screen at 130 %; owner 2026-12-15, prototype `build/focus-air-protos/profile`, variant C). Every gap
/// keeps the focus air: the column's design gap, never under the pills' least gap, and above the avatars a focused avatar's reach and
/// the air (``headGap(_:)``). The parts are measured as drawn (``Parts``); text never shrinks. Stage pixels.
enum CreateProfileFit {
    enum Layout: Hashable, Sendable {
        /// The heading, the avatars in rows (8, a compact stage 4 in a scrolling column), the name with Change name, Create / Save.
        case today
        /// The heading, all avatars in one row scrolling sideways, the name with Change name, Create / Save.
        case row
        /// ``row`` with the name, Change name and Create / Save on one line.
        case rowLine
    }

    /// The column's gap (prototype: 40; a compact stage scales it), never under the focus rule's for its pills with the focus air
    /// (Android `CreateProfileFit.GAP`).
    static let designGap = 40.0
    static let floor = FocusSpacing.pillMinGap()

    /// An avatar's circle on a standard stage (a compact one scales it).
    static let avatar = 144.0

    /// Between a row of avatars of [side] and what stands above it (the names of the row above, the heading's note): a focused
    /// avatar's growth and ring (``CircleRowLayout/reach(_:)``) and the focus air.
    static func rowGap(_ side: Double) -> Double { (CircleRowLayout.reach(side) + FocusSpacing.air).rounded(.up) }

    /// Between two rows of avatars on a standard stage; the room a compact stage's scrolling column keeps above and under its content.
    static let rowGap = rowGap(avatar), ringRoom = 24.0

    /// Avatars in a row of today's layout: a standard stage's and a compact one's.
    static let columns = 8, compactColumns = 4, avatars = 16

    /// The name pill's width, and the least it narrows to when its row of pills is wider than the area (its value then ellipsizes).
    static let namePill = 520.0, namePillMin = 360.0

    /// The parts as measured: the [heading] (title and note), the [title] alone, one row of avatars ([avatar]: a circle with its
    /// label), the [name] row (the name pill and Change name, [nameWidth] wide), [create] (the button) and the one-line [actions] row
    /// ([actionsWidth] wide), both rows with the name pill ``namePill`` wide.
    struct Parts: Equatable, Sendable {
        var heading: Double, title: Double, avatar: Double, name: Double, nameWidth: Double, create: Double, actions: Double, actionsWidth: Double
    }

    /// The stage: [compact], its [compactScale], the gap between a compact stage's rows of avatars ([compactRowGap]), the content
    /// area's height without and with the buttons' focus reach ([areaToday], [area]: today's column is centred without it) and the
    /// room across for a row of pills ([width]: the content area's width less the pills' focus reach at both ends).
    struct Stage: Equatable, Sendable {
        var compact: Bool, compactScale: Double, compactRowGap: Double, areaToday: Double, area: Double, width: Double
        /// An avatar's circle.
        var avatar = CreateProfileFit.avatar
    }

    /// A layout, the column's [gap], the [headGap] above the avatars, whether the heading shows its [note], the [pill]'s width, and
    /// whether the column [scrolls] (only the last layout when none fits, L12: the Retroid Mini and the Pocket Micro, lead's call
    /// 2026-12-18; Android `CreateProfileFit.Fit.scrolls`).
    struct Fit: Equatable, Sendable {
        var layout: Layout
        var gap: Double
        var headGap: Double
        var note = true
        var pill = CreateProfileFit.namePill
        var scrolls = false
    }

    /// The column's design gap on [stage].
    static func gap(_ stage: Stage) -> Double { max(designGap * (stage.compact ? stage.compactScale : 1), floor) }

    /// The heading → avatars gap on [stage]: the column's gap, at least a focused avatar's reach and the focus air from the note.
    static func headGap(_ stage: Stage) -> Double { max(gap(stage), rowGap(stage.avatar * (stage.compact ? stage.compactScale : 1))) }

    /// Today's column: two rows of eight on a standard stage, four rows of four in the compact stage's scrolling column.
    static func todayHeight(_ parts: Parts, _ stage: Stage) -> Double {
        let fixed = parts.heading + parts.name + parts.create + headGap(stage) + 2 * gap(stage)
        if !stage.compact { return fixed + 2 * parts.avatar + rowGap }
        let rows = Double(avatars / compactColumns)
        return fixed + rows * parts.avatar + (rows - 1) * stage.compactRowGap + 2 * ringRoom
    }

    /// [layout]'s height (one row of avatars) with the column's [gap], the [headGap] and the heading with or without its [note];
    /// today's is ``todayHeight(_:_:)``.
    static func height(_ layout: Layout, _ parts: Parts, gap: Double, headGap: Double, note: Bool = true) -> Double {
        let heading = note ? parts.heading : parts.title
        switch layout {
        case .today, .row: return heading + headGap + parts.avatar + gap + parts.name + gap + parts.create
        case .rowLine: return heading + headGap + parts.avatar + gap + parts.actions
        }
    }

    /// The width of [layout]'s widest row of pills with the name pill ``namePill`` wide.
    private static func rowWidth(_ layout: Layout, _ parts: Parts) -> Double {
        switch layout {
        case .today: 0
        case .row: parts.nameWidth
        case .rowLine: parts.actionsWidth
        }
    }

    /// The name pill's width in [layout]: ``namePill``, narrower as far as its row is wider than the room across, at least
    /// ``namePillMin``.
    static func pill(_ layout: Layout, _ parts: Parts, _ stage: Stage) -> Double {
        max(namePill - max(rowWidth(layout, parts) - stage.width, 0), namePillMin)
    }

    /// Whether [layout]'s widest row of pills fits across, the name pill narrowed to ``namePillMin`` at most.
    static func fitsAcross(_ layout: Layout, _ parts: Parts, _ stage: Stage) -> Bool {
        layout == .today || rowWidth(layout, parts) - (namePill - namePillMin) <= stage.width + 0.5
    }

    /// The first layout that fits: today's, else ``Layout/row`` and ``Layout/rowLine`` with the heading's note, then both without it
    /// (Android `CreateProfileFit.choose`). When none fits, the one-row layout whose pills fit across, without the note (it runs past
    /// the area, never squeezed).
    static func choose(_ parts: Parts, _ stage: Stage) -> Fit {
        let gap = gap(stage)
        let head = headGap(stage)
        if todayHeight(parts, stage) <= stage.areaToday + 0.01 { return Fit(layout: .today, gap: gap, headGap: head) }
        let rows = [Layout.row, .rowLine].filter { fitsAcross($0, parts, stage) }
        for note in [true, false] {
            for layout in rows where height(layout, parts, gap: gap, headGap: head, note: note) <= stage.area + 0.01 {
                return Fit(layout: layout, gap: gap, headGap: head, note: note, pill: pill(layout, parts, stage))
            }
        }
        let last = rows.last ?? .row
        return Fit(layout: last, gap: gap, headGap: head, note: false, pill: pill(last, parts, stage),
                   scrolls: height(last, parts, gap: gap, headGap: head, note: false) > stage.area + 0.01)
    }
}
