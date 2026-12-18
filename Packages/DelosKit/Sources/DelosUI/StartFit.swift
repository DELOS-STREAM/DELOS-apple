import Foundation

/// How the start screen's PC and PlayStation sides fit their content area (Android `screens/StartFit.kt`; owner, 2026-12-15,
/// prototype `build/audit-protos/start/index.html`, variant B; docs/DESIGN_SYSTEM.md L10 of DELOS for Android: the start screens
/// never scroll). Today's column (the heading, the 220 px circles with their labels under them, the pill with the notice under it)
/// stays wherever it fits; else the labels stand beside 176 px circles (``Layout/beside``), then beside 144 px ones with the gaps at
/// their floor (``Layout/besideSmall``), then with the notice beside the pill (``Layout/besideNotice``), its circles smaller down to
/// ``minCircle`` (L12: smaller before scrolling); where even that is too tall, that layout in a column that scrolls (``Layout/scroll``). The parts are measured as drawn on both sides and the taller of each is
/// used, so both sides always take the same layout and stand level (#179). Text never shrinks. Stage pixels.
enum StartFit {
    enum Layout: Hashable, Sendable {
        /// Today's column: the labels under 220 px circles; a standard stage's notice hangs in ``StartBlock/noticeRoom``.
        case today
        /// The labels beside 176 px circles, the notice under the pill.
        case beside
        /// The labels beside 144 px circles, the column's gaps at their floor.
        case besideSmall
        /// ``besideSmall`` with the notice beside the pill.
        case besideNotice
        /// ``besideNotice`` in a column that scrolls (the last resort).
        case scroll
    }

    /// The circles beside their labels: the regular circle and the avatar picker's.
    static let midCircle = CircleRowLayout.circle
    static let smallCircle = 144.0

    /// The least circle of ``Layout/besideNotice`` (L12): ``smallCircle`` as the smallest stage (the Pocket Micro's 720 px height)
    /// draws it, 96 px. Smaller than that, the column scrolls (`StartFit.MIN_CIRCLE`).
    static let minCircle = smallCircle * DelosUI.Stage.minStageHeight / DelosUI.Stage.designHeight

    /// The notice beside the pill: at most this wide (and at least ``noticeBesideMin``), ``noticeBesideGap`` from the pill.
    static let noticeBesideMax = 780.0
    static let noticeBesideMin = 360.0
    static let noticeBesideGap = 40.0

    /// The column's gap (today's 48; a compact stage scales it) and the least gap a variant keeps between two blocks.
    static let gap = 48.0
    static let floor = 32.0

    /// A compact stage's variants start this far under the PC | PlayStation switch (the content's first row).
    static let switchGap = 32.0

    /// The heading's status line: its gap under the heading and today's room for one line of 20 px text.
    static let statusGap = 16.0
    static let statusLine = 28.0

    /// The room the compact stage's scrolling column keeps above and under its content (`CENTER_RING_ROOM`).
    static let ringRoom = 24.0

    /// A pill's focus reach.
    static var pillReach: Double { FocusSpacing.pillReach() }

    /// The parts as measured, each the taller of the two sides: the [heading] (title and note), the PlayStation side's internet
    /// play [status] line (0 without one), the texts of an item under its circle ([below]) and beside it ([beside]), the notice
    /// under the pill ([notice]) and beside it ([noticeBeside], at ``noticeWidth(_:pill:)``).
    struct Parts: Equatable, Sendable {
        var heading: Double, status: Double, below: Double, beside: Double, notice: Double, noticeBeside: Double
    }

    /// The stage: [compact] and its [compactScale], the content area's [area] height, the room a compact stage keeps for the
    /// PC | PlayStation switch above its column ([inset], ``StartBlock/compactInset(_:)``).
    struct Stage: Equatable, Sendable {
        var compact: Bool, compactScale: Double, area: Double, inset: Double
    }

    /// A layout with its circle's [side], the gaps between the heading and the circles ([gapTop]) and between the circles and the
    /// pill ([gapPill]), the heading's [statusRoom], and the [height] of the block it was chosen by.
    struct Fit: Equatable, Sendable {
        var layout: Layout, side: Double, gapTop: Double, gapPill: Double, statusRoom: Double, height: Double
        /// Today's column gap before a compact stage scales it: ``gap``, or less down to ``floor`` where that keeps today's column
        /// (``todayGap(_:_:)``).
        var todayGap: Double = StartFit.gap
        /// The notice's gap under the pill (``StartBlock/noticeGap``, today's tightened ``todayGap``) and the room a standard stage
        /// keeps for it.
        var noticeGap: Double = StartBlock.noticeGap
        var noticeRoom: Double = StartBlock.noticeRoom

        /// The labels stand beside their circles.
        var beside: Bool { layout != .today }

        /// The notice stands beside the pill.
        var noticeBeside: Bool { layout == .besideNotice || layout == .scroll }
    }

    /// The notice's width beside a pill [pill] wide on a stage whose content is [width] wide (both sides use the wider pill).
    static func noticeWidth(_ width: Double, pill: Double) -> Double {
        min(max(width - pill - noticeBesideGap - 2 * pillReach, noticeBesideMin), noticeBesideMax)
    }

    /// The circle's diameter in [layout] on [stage].
    static func side(_ layout: Layout, _ stage: Stage) -> Double {
        stage.compactScale * (layout == .today ? CircleRowLayout.bigCircle : layout == .beside ? midCircle : smallCircle)
    }

    /// Today's gap [base] (48 px unless ``todayGap(_:_:)`` tightens it), scaled on a compact stage.
    private static func gap(_ stage: Stage, base: Double = gap) -> Double { base * (stage.compact ? stage.compactScale : 1) }

    /// Today's row of circles: its items and, on a compact stage, the air above and below it (``CircleRowLayout/ringAir``).
    private static func row(_ item: Double, _ stage: Stage) -> Double { item + (stage.compact ? 2 * CircleRowLayout.ringAir : 0) }

    /// Today's block, heading to pill; a compact stage's holds the notice under the pill.
    static func todayHeight(_ parts: Parts, _ stage: Stage, base: Double = gap) -> Double {
        let side = side(.today, stage)
        let item = side + CircleRowLayout.labelGap(side) + parts.below
        let block = parts.heading + statusGap + statusLine + 2 * gap(stage, base: base) + row(item, stage) + FocusSpacing.pillHeight
        return stage.compact ? block + noticeGap(base) + parts.notice : block
    }

    /// The notice's gap under today's pill: ``StartBlock/noticeGap``, tightened with today's gap [base].
    private static func noticeGap(_ base: Double) -> Double { base >= gap ? StartBlock.noticeGap : base }

    /// The room a standard stage keeps under today's block for the notice: ``StartBlock/noticeRoom`` (set on the Odin with its ink
    /// slack) at today's gap, else exactly the tightened gap and the notice.
    static func noticeRoom(_ parts: Parts, base: Double = gap) -> Double { base >= gap ? StartBlock.noticeRoom : base + parts.notice }

    /// Whether today's column fits: a standard stage's block centred above its notice's room (``noticeRoom(_:base:)``) with its
    /// heading in the area and its hanging notice ending in it; a compact stage's column (with its ring room) inside its viewport
    /// under the switch.
    static func todayFits(_ parts: Parts, _ stage: Stage, base: Double = gap) -> Bool {
        let block = todayHeight(parts, stage, base: base)
        if stage.compact { return block + 2 * ringRoom <= stage.area - stage.inset - StartBlock.compactLift + 0.5 }
        let air = (stage.area - noticeRoom(parts, base: base) - block) / 2
        return air >= -0.5 && air + block + noticeGap(base) + parts.notice <= stage.area + 0.5
    }

    /// Today's column gap on [stage]: ``gap`` where today's column fits with it, else the largest whole gap down to ``floor`` that
    /// keeps it (L4: a gap gives way to its floor before the layout changes, L6; owner, 2026-12-18: the Odin keeps its labels under
    /// the circles with the larger bars); nil where not even the floor does (`StartFit.todayGap`).
    static func todayGap(_ parts: Parts, _ stage: Stage) -> Double? {
        var base = gap
        while base >= floor {
            if todayFits(parts, stage, base: base) { return base }
            base -= 1
        }
        return nil
    }

    /// The room a variant's column has: the area, on a compact stage under the switch and ``switchGap``.
    static func region(_ stage: Stage) -> Double { stage.area - (stage.compact && stage.inset > 0 ? stage.inset + switchGap : 0) }

    /// [layout]'s geometry and the height of its block on [stage] (a variant: the labels beside the circles) with circles [side]
    /// across.
    static func fit(_ layout: Layout, _ parts: Parts, _ stage: Stage, side: Double? = nil) -> Fit {
        let side = side ?? Self.side(layout, stage)
        if layout == .today {
            return Fit(layout: layout, side: side, gapTop: gap(stage), gapPill: gap(stage), statusRoom: statusLine, height: todayHeight(parts, stage))
        }
        let reach = CircleRowLayout.reach(side)
        let floored = layout != .beside
        let floorTop = max(floor, (reach + FocusSpacing.clearance).rounded(.up))
        let gapTop = floored ? floorTop : max(gap(stage), floorTop)
        // The circle is the row's lowest part: above the pill it keeps both focus reaches and the clear 8 px
        let gapPill = floored ? max(floor, (reach + pillReach + FocusSpacing.clearance).rounded(.up)) : gap(stage)
        let statusRoom = max(statusLine, parts.status)
        let pill: Double
        if layout == .besideNotice || layout == .scroll {
            let line = max(FocusSpacing.pillHeight, parts.noticeBeside)
            // The pill stands in the middle of the notice's lines: its focus reach must not leave the area under them
            pill = line + max(0, pillReach - (line - FocusSpacing.pillHeight) / 2)
        } else {
            pill = FocusSpacing.pillHeight + StartBlock.noticeGap + parts.notice
        }
        let height = parts.heading + statusGap + statusRoom + gapTop + max(side, parts.beside) + gapPill + pill
        return Fit(layout: layout, side: side, gapTop: gapTop, gapPill: gapPill, statusRoom: statusRoom, height: height)
    }

    /// The first layout that fits; then ``Layout/besideNotice`` with the largest whole circle down to ``minCircle`` that fits (L12);
    /// ``Layout/scroll`` when none does.
    static func choose(_ parts: Parts, _ stage: Stage) -> Fit {
        if let base = todayGap(parts, stage) {
            let gap = Self.gap(stage, base: base)
            return Fit(layout: .today, side: side(.today, stage), gapTop: gap, gapPill: gap, statusRoom: statusLine,
                       height: todayHeight(parts, stage, base: base), todayGap: base, noticeGap: noticeGap(base),
                       noticeRoom: noticeRoom(parts, base: base))
        }
        for layout in [Layout.beside, .besideSmall, .besideNotice] {
            let fit = fit(layout, parts, stage)
            if fit.height <= region(stage) + 0.5 { return fit }
        }
        var side = Self.side(.besideNotice, stage).rounded(.up) - 1
        while side >= minCircle {
            let fit = fit(.besideNotice, parts, stage, side: side)
            if fit.height <= region(stage) + 0.5 { return fit }
            side -= 1
        }
        return fit(.scroll, parts, stage)
    }
}
