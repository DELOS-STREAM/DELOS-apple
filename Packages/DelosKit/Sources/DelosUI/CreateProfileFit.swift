import Foundation

/// How "Who's playing?" (create or edit a profile) fits its content area (owner, 2026-12-15; prototype
/// `build/layout-protos2/a/p3-profile.html`, variant A; docs/DESIGN_SYSTEM.md L4–L6 of DELOS for Android; Android
/// `screens/CreateProfileFit.kt`). Today's layout (two rows of eight avatars, a compact stage four rows of four in a scrolling
/// column) stays wherever it fits; else all sixteen avatars in one row that scrolls sideways (``Layout/row``), and where even that is
/// too tall, the name and both buttons on one line (``Layout/rowLine``). The column's gap is the design's while there is room and the
/// focus floor when needed. The parts are measured as drawn (``Parts``); text never shrinks. Stage pixels.
enum CreateProfileFit {
    enum Layout: Hashable, Sendable {
        /// The heading, the avatars in rows (8, a compact stage 4 in a scrolling column), the name with Change name, Create / Save.
        case today
        /// The heading, all avatars in one row scrolling sideways, the name with Change name, Create / Save.
        case row
        /// ``row`` with the name, Change name and Create / Save on one line.
        case rowLine
    }

    /// The column's gap (prototype: 40; a compact stage scales it), never under the focus rule's for its pills (``floor``).
    static let designGap = 40.0
    static let floor = FocusSpacing.pillMinGap()

    /// Between two rows of avatars on a standard stage; the room a compact stage's scrolling column keeps above and under its content.
    static let rowGap = 26.0, ringRoom = 24.0

    /// Avatars in a row of today's layout: a standard stage's and a compact one's.
    static let columns = 8, compactColumns = 4, avatars = 16

    /// The parts as measured: the [heading] (title and note), one row of avatars ([avatar]: a circle with its label), the [name] row
    /// (the name pill and Change name, [nameWidth] wide), [create] (the button) and the one-line [actions] row ([actionsWidth] wide).
    struct Parts: Equatable, Sendable {
        var heading: Double, avatar: Double, name: Double, nameWidth: Double, create: Double, actions: Double, actionsWidth: Double
    }

    /// The stage: [compact], its [compactScale], the gap between a compact stage's rows of avatars ([compactRowGap]), the content
    /// area's height without and with the buttons' focus reach ([areaToday], [area]: today's column is centred without it) and the
    /// room across for a row of pills ([width]: the content area's width less the pills' focus reach at both ends).
    struct Stage: Equatable, Sendable {
        var compact: Bool, compactScale: Double, compactRowGap: Double, areaToday: Double, area: Double, width: Double
    }

    /// A layout and the column's [gap].
    struct Fit: Equatable, Sendable {
        var layout: Layout
        var gap: Double
    }

    /// The column's design gap on [stage].
    static func gap(_ stage: Stage) -> Double { max(designGap * (stage.compact ? stage.compactScale : 1), floor) }

    /// Today's column: two rows of eight on a standard stage, four rows of four in the compact stage's scrolling column.
    static func todayHeight(_ parts: Parts, _ stage: Stage) -> Double {
        let gap = gap(stage)
        let fixed = parts.heading + parts.name + parts.create + 3 * gap
        if !stage.compact { return fixed + 2 * parts.avatar + rowGap }
        let rows = Double(avatars / compactColumns)
        return fixed + rows * parts.avatar + (rows - 1) * stage.compactRowGap + 2 * ringRoom
    }

    /// [layout]'s height with the column's [gap] (one row of avatars; today's is ``todayHeight(_:_:)``).
    static func height(_ layout: Layout, _ parts: Parts, gap: Double) -> Double {
        switch layout {
        case .today, .row: parts.heading + parts.avatar + parts.name + parts.create + 3 * gap
        case .rowLine: parts.heading + parts.avatar + parts.actions + 2 * gap
        }
    }

    /// Whether [layout]'s widest row of pills fits across.
    static func fitsAcross(_ layout: Layout, _ parts: Parts, _ stage: Stage) -> Bool {
        switch layout {
        case .today: true
        case .row: parts.nameWidth <= stage.width + 0.5
        case .rowLine: parts.actionsWidth <= stage.width + 0.5
        }
    }

    /// The first layout that fits: today's, else ``Layout/row`` and ``Layout/rowLine``, each with the design gap and then the floor.
    /// When none fits, the one-row layout whose pills fit across at the floor (it runs past the area, never squeezed).
    static func choose(_ parts: Parts, _ stage: Stage) -> Fit {
        let design = gap(stage)
        if todayHeight(parts, stage) <= stage.areaToday + 0.01 { return Fit(layout: .today, gap: design) }
        let rows: [Layout] = [.row, .rowLine]
        for layout in rows where fitsAcross(layout, parts, stage) {
            for gap in [design, floor] where height(layout, parts, gap: gap) <= stage.area + 0.01 { return Fit(layout: layout, gap: gap) }
        }
        return Fit(layout: rows.last { fitsAcross($0, parts, stage) } ?? .row, gap: floor)
    }
}
