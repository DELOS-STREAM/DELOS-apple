import SwiftUI

/// Where a ``SettingRowView``'s value stands in a narrow list (``RowStack``): beside its name at the right,
/// exactly as in a wide list, whenever the name and the value fit on one line of that row; else the row stacks: the name, the value in a
/// full-width ``SelectorPill`` under it, the impact chips under the pill (owner, 2026-12-18 and 2026-12-19; Android `ui/RowValueFit.kt`).
/// Stage px at interface size 1; the room keeps the row's side paddings, its icon and the gaps, so the focus air of the list (L11/L13)
/// is untouched.
enum RowValueFit {
    /// The row's side padding (``padding`` × `compactScale`), its top and bottom padding (``verticalPadding`` × `compactScale`), its icon
    /// column (a compact row's narrower) and the gap after the icon and between the name and the value. A stacked row's bottom inset is
    /// ``padding`` too, the same as its trailing inset, so the pill has as much room under it as to its right inside the focus ring
    /// (owner, 2026-12-19; Android RowValueFit.kt:12-18).
    static let padding = 26.0, verticalPadding = 14.0, icon = 52.0, iconCompact = 44.0, gap = 22.0

    /// A choice: its two arrows (a 30 px glyph each) 12 px from its label. In a wide list the label is at most ``choiceLabel`` (a compact
    /// stage ``choiceLabelTight``); in a narrow list it has its natural width, beside the name or in the pill, never cut where the row has room.
    static let arrow = 30.0, valueGap = 12.0, choiceLabel = 360.0, choiceLabelTight = 260.0

    /// A slider: its track (``sliderTrack`` × `compactScale`), 12 px, then its number (``sliderNumber``, a compact stage
    /// ``sliderNumberTight``).
    static let sliderTrack = 220.0, sliderNumber = 160.0, sliderNumberTight = 130.0

    /// A row that does not fit one line stacks (Android RowValueFit.kt:37-50; prototype `build/stacked-row-proto`, variant A "selector
    /// pill"): the name, ``stackGap`` under it the value in a full-width pill ``pillHeight`` high with ``pillPadding`` inside its ends (a
    /// choice's arrows at the ends, a slider's track inset ``pillTrackInset`` more so the focused knob's halo stays inside), ``stackGap``
    /// under it the impact chips. The pill's fill is the text colour at ``pillFill`` (``pillFillFocused`` on the focused row), its edge the
    /// line colour (accent2 at ``pillEdgeFocused`` on the focused row). Stage px, not scaled with a compact stage.
    static let pillHeight = 56.0, pillPadding = 14.0, pillTrackInset = 14.0, stackGap = 10.0
    static let pillFill = 0.06, pillFillFocused = 0.10, pillEdgeFocused = 0.45

    /// A stacked row's inset is ``padding`` on all four sides (owner, 2026-12-19; Android RowValueFit.kt:52-64), measured to what the eye
    /// sees: from the top edge to the name's tallest letters, from the bottom edge to the last line, from the right edge to the pill's
    /// end, from the left edge to the icon's ink. ``stackBottom`` is what the row adds to ``verticalPadding`` over and under its content;
    /// ``nameInk`` is how far the 28 px name's line keeps its tallest letters under its top (Figtree: ascent 950, ascenders and capitals
    /// about 735 of 1000), ``iconInk`` the side bearing of a 34 px Phosphor glyph.
    static let stackBottom = padding - verticalPadding, nameInk = 6.0, iconInk = 3.0
    /// The empty room the impact chips' line keeps under its bars (its 2 px padding and the glyphs' line), part of the bottom inset when
    /// the chips are the last line (Android RowValueFit.kt `CHIPS_INK`).
    static let chipsInk = 3.0

    /// A switch or an action's chevron keeps its small fixed place at the right, so a name too long for the room beside it wraps between
    /// words onto at most this many lines (Android `RowValueFit.NAME_LINES`, lead's decision 2026-12-19): text never shrinks, scrolls or
    /// fades, the switch stays on the name block's centre line and the row grows by the added line only; an ellipsis ends what even two
    /// lines cannot hold.
    static let nameLines = 2

    /// The width the name and the value share in a row [rowWidth] wide: its side paddings, its icon and the gap after the icon taken off.
    static func room(rowWidth: Double, compactScale: Double, compactRow: Bool = false) -> Double {
        rowWidth - (2 * padding + (compactRow ? iconCompact : icon) + gap) * compactScale
    }

    /// True when the name ([name] wide), [gap] (``gap`` × `compactScale`) and the value ([value], at its natural width) do not fit
    /// [room]: the row stacks. Any one unit for all four.
    static func under(room: Double, name: Double, value: Double, gap: Double) -> Bool { name + gap + value > room }

    /// From a custom row's reset pill to the value and to the text before it, stage px.
    static let resetGap = 14.0

    /// Whether a custom row's reset pill with its word ([pill] wide) stands [gap] after the text ([text] wide) in the [room] left of the value.
    static func wholeReset(room: Double, text: Double, gap: Double, pill: Double) -> Bool { text + gap + pill <= room }

    /// Where a one-line row puts its parts (``oneLine(block:value:extra:lineMin:)``): its height, the text column's top and the value's
    /// top, all from the row's top (Android RowValueFit.kt `OneLine`).
    struct OneLine: Equatable {
        let height: CGFloat
        let blockTop: CGFloat
        let valueTop: CGFloat
    }

    /// A one-line ``SettingRowView``'s vertical placement (Android RowValueFit.kt `oneLine`; owner, 2026-12-19): the text column (the
    /// chips, the name, what stands under it; [block] high, its name's lines after the first adding [extra]) and the value ([value] high:
    /// its arrows, a slider, a switch, a reset pill) are both centred on the row, never the value on the name's line. The row is as tall
    /// as the column or the value; a name on two lines adds only its second line to the least content height [lineMin].
    static func oneLine(block: CGFloat, value: CGFloat, extra: CGFloat, lineMin: CGFloat) -> OneLine {
        let base = extra > 0 ? max(block - extra, lineMin) + extra : block
        let height = max(base, value)
        return OneLine(height: height, blockTop: (height - block) / 2, valueTop: (height - value) / 2)
    }
}

/// How the value rows of a settings list stand (``EnvironmentValues/rowStack``; Android RowValueFit.kt `RowStack`; lead's decision
/// 2026-12-19): in a narrow list all of them stack while any of them has to (``RowValueFit/under(room:name:value:gap:)``), a list where
/// every row fits stays on one line. A switch and an action's chevron have no part in it. Worked out from all rows of the list before
/// any of them is drawn (``View/rowStack(_:width:)``), so a list that is still growing (``PacedRows``) never changes its arrangement.
enum RowStack: Equatable {
    /// A wide list, or no list: each value beside its name, a choice's label in its box.
    case wide
    /// A narrow list where every row fits on one line.
    case beside
    /// A narrow list with a row that does not fit.
    case stacked
}

/// What a settings row takes of a line as ``SettingRowView`` draws it, worked out from the row alone, points. The views it speaks for:
/// the name with ``BetaBadge``, ``ScopeBadge`` and the subtitle, ``ChoiceValue``, ``SettingSlider``, ``ReadingView``, ``RowResetButton``;
/// another width there is another one here (RowStackTests compares them).
@MainActor
struct RowWidths {
    let stage: Stage
    /// Pixels in a point (``DrawnText``).
    let displayScale: Double
    var locale = Locale.current

    /// Whether any of [rows] has to stack in a list whose rows are [width] stage px wide.
    func stack(_ rows: [SettingRow], width: Double) -> RowStack { rows.contains { stacks($0, width: width) } ? .stacked : .beside }

    func stacks(_ row: SettingRow, width: Double) -> Bool {
        !row.value.wrapsName && RowValueFit.under(room: room(row, width: width), name: name(row), value: value(row), gap: stage.cpx(RowValueFit.gap))
    }

    /// What [row] leaves its name and its value in a list whose rows are [width] stage px wide: an advanced row stands in an
    /// ``InsetGroup``, an attached one is indented and compact.
    func room(_ row: SettingRow, width: Double) -> Double {
        let own = width - (row.inset ? 2 * InsetGroupLayout.paddingX : 0) - (row.attached ? AttachedConnector.indent : 0)
        return stage.px(RowValueFit.room(rowWidth: own, compactScale: stage.compactScale, compactRow: row.attached))
    }

    /// The name with its badges behind it, or its subtitle where that is longer.
    func name(_ row: SettingRow) -> Double {
        var line = text(row.label, 28, weight: 600)
        if row.isBeta {
            let badge = L("setting_badge_beta").uppercased(with: locale)
            line += stage.px(14) + text(badge, 14, weight: 800, tracking: 0.06) + stage.px(2 * 11)
        }
        for scope in row.scopes { line += stage.px(14) + stage.px(8) + symbol(21) + stage.px(7) + text(scope.label, 16, weight: 700) + stage.px(11) }
        return max(line, row.productSubtitle.map { text($0, 21) } ?? 0)
    }

    /// The value with the benchmark's dot and, on touch, a custom row's reset before it. Elsewhere the reset stands in its own place
    /// beside the text (``RowBodyLayout``).
    func value(_ row: SettingRow) -> Double {
        var width = content(row)
        if row.gpuFit != nil, StreamSettingsForm.showsGpuFitDot(row.id) { width += stage.px(14) + stage.cpx(RowValueFit.gap) }
        if RowResetButton.touch, row.customLine != nil { width += stage.px(52) + stage.cpx(RowValueFit.gap) }
        return width
    }

    private func content(_ row: SettingRow) -> Double {
        let gap = stage.px(RowValueFit.valueGap)
        switch row.value {
        case .toggle:
            return stage.px(74)
        case .choice(let label, _, _):
            return 2 * (symbol(RowValueFit.arrow) + gap) + (row.swatch == nil ? 0 : stage.px(26) + gap) + text(label, 25)
        case .slider:
            return stage.px(RowValueFit.sliderTrack * stage.compactScale) + gap
                + stage.px(stage.compact ? RowValueFit.sliderNumberTight : RowValueFit.sliderNumber)
        case .action(let label):
            return opening(label)
        case .text(let value):
            return opening(StreamSettingsForm.textValueLabel(row.id, value))
        case .appSettings(let language):
            return opening(language)
        case let .list(label, reading):
            let texts = reading.map { $0.widest + [$0.text].compactMap(\.self) }
            return opening(label) + (texts.map { ($0.map { text($0, 25, tabular: true) }.max() ?? 0) + gap } ?? 0)
        case .info(let fact):
            let bar = row.progress == nil ? 0 : stage.px(stage.compact ? 120 : 160) + stage.px(8) + stage.cpx(RowValueFit.gap)
            return bar + (fact.split(separator: "\n").map { text(String($0), 25) }.max() ?? 0)
        }
    }

    /// A value before the chevron of a row that opens something.
    private func opening(_ label: String?) -> Double {
        symbol(30) + (label.map { min(text($0, 25), stage.px(stage.compact ? 180 : 220)) + stage.px(12) } ?? 0)
    }

    private func text(_ text: String, _ size: Double, weight: Double = 400, tabular: Bool = false, tracking: Double = 0) -> Double {
        let size = stage.tpx(size)
        return DrawnText.width(text, .init(size: size, weight: weight, tabular: tabular), tracking: size * tracking, displayScale: displayScale)
    }

    /// A glyph of the icon font is as wide as it is large.
    private func symbol(_ size: Double) -> Double { DrawnText.whole(stage.tpx(size), displayScale: displayScale) }
}

extension EnvironmentValues {
    /// How the value rows of the list around a ``SettingRowView`` stand (``View/rowStack(_:width:)``; Android `ui/Rows.kt · LocalRowStack`).
    @Entry var rowStack = RowStack.wide
}

extension View {
    /// The settings list [rows] is narrow, its rows [width] stage px wide (the help panel stands beside a compact list,
    /// ``SettingsFit/Variant/beside``): its value rows stack while any of them does not fit on one line. Nil: a wide list.
    func rowStack(_ rows: [SettingRow], width: Double?) -> some View { modifier(StacksRows(rows: rows, width: width)) }
}

private struct StacksRows: ViewModifier {
    let rows: [SettingRow]
    let width: Double?
    @Environment(\.stage) private var stage
    @Environment(\.displayScale) private var displayScale
    @Environment(\.locale) private var locale
    @State private var last = Last()

    /// The answer of the last drawing, kept while nothing it follows from changes. Not observed: only this modifier reads it.
    @MainActor private final class Last {
        struct Key: Equatable {
            let rows: [SettingRow], width: Double, scale: Double, minimumText: Double, compactScale: Double, compact: Bool, displayScale: Double, locale: Locale
        }

        private var made: (key: Key, stack: RowStack)?

        func stack(_ rows: [SettingRow], width: Double, widths: RowWidths) -> RowStack {
            let stage = widths.stage
            let key = Key(rows: rows, width: width, scale: stage.scale, minimumText: stage.minimumText, compactScale: stage.compactScale,
                          compact: stage.compact, displayScale: widths.displayScale, locale: widths.locale)
            if let made, made.key == key { return made.stack }
            BodyCount.note("rows measured")
            let stack = widths.stack(rows, width: width)
            made = (key, stack)
            return stack
        }
    }

    func body(content: Content) -> some View {
        content.environment(\.rowStack, width.map {
            last.stack(rows, width: $0, widths: RowWidths(stage: stage, displayScale: displayScale, locale: locale))
        } ?? .wide)
    }
}

/// The chips, the name's line, the value and what stands under the name (a subtitle, the notes) of a ``SettingRowView`` beside its icon,
/// on one line (Android Rows.kt `oneLineRow`): the text column takes what the value (at its natural width, at the right) leaves; the
/// column and the value are both centred on the row (owner, 2026-12-19, replacing the same day's "the name line's centre", which put
/// the value high in a row with a note under its name: every trailing element of a one-line row sits on the whole text column's centre,
/// with equal room above and below inside the focus ring), the row growing where a tall value would reach past it. The chips stand
/// [chipsGap] over the name and the notes [noteGap] under it when they show anything.
struct RowBodyLayout: Layout {
    let gap: CGFloat
    let chipsGap: CGFloat
    let noteGap: CGFloat
    /// The content's least height in the row (the row's least height less its vertical padding): a name on two lines
    /// (``RowValueFit/nameLines``) adds its second line to it, so the row keeps the insets it has with the name on one line
    /// (Rows.kt `oneLineRow` `lineMin`).
    var minHeight: CGFloat = 0
    /// From the reset pill to what is beside it. A custom row's pill comes twice after the other parts, with its word and without it: where the text leaves
    /// the room it has its word; where the word would lie over the text it is the icon and the button's glyph alone and the text gives it that room, focused
    /// or not, so nothing moves when the focus arrives (Rows.kt `ResetSlots`).
    var resetGap: CGFloat = 0

    /// What the parts and the row measured so far: a part is asked once for each width, however often the row is laid out. SwiftUI
    /// starts an empty one when a part or the row changes.
    struct Cache {
        fileprivate var parts: [(part: Int, width: CGFloat?, size: CGSize)] = []
        fileprivate var rows: [(width: CGFloat?, size: CGSize, frames: [CGRect])] = []

        fileprivate mutating func size(_ part: Int, _ width: CGFloat?, _ subviews: Subviews) -> CGSize {
            if let known = parts.first(where: { $0.part == part && $0.width == width }) { return known.size }
            let size = subviews[part].sizeThatFits(ProposedViewSize(width: width, height: nil))
            parts.append((part, width, size))
            return size
        }
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func arrange(_ proposed: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> (size: CGSize, frames: [CGRect]) {
        if let known = cache.rows.first(where: { $0.width == proposed }) { return (known.size, known.frames) }
        let chips = 0, name = 1, value = 2, notes = 3
        let valueIdeal = cache.size(value, nil, subviews)
        let width = proposed ?? (cache.size(name, nil, subviews).width + gap + valueIdeal.width)
        // The value hugs its content (a choice's label never spreads its arrows apart), never wider than the row
        let valueSize = cache.size(value, min(valueIdeal.width, width), subviews)
        let free = max(width - valueSize.width - gap, 0)
        var textWidth = free, pills: [CGRect] = []
        if subviews.count > 5 {
            let sizes = (4...5).map { cache.size($0, nil, subviews) }
            let text = max(cache.size(name, nil, subviews).width, cache.size(notes, nil, subviews).width)
            let whole = RowValueFit.wholeReset(room: free, text: text, gap: resetGap, pill: sizes[0].width)
            if !whole { textWidth = max(free - sizes[1].width - resetGap, 0) }
            // The other one is out of sight
            pills = sizes.enumerated().map { i, size in
                CGRect(x: (i == 0) == whole ? free + gap - resetGap - size.width : -100_000, y: 0, width: size.width, height: size.height)
            }
        }
        let c = cache.size(chips, textWidth, subviews), n = cache.size(name, textWidth, subviews), o = cache.size(notes, textWidth, subviews)
        let chipsH = c.height > 0 ? c.height + chipsGap : 0
        let column = chipsH + n.height + (o.height > 0 ? noteGap + o.height : 0)
        // What the name's lines after its first add (0 on one line): the row grows by them over its one-line height
        let extra = max(0, n.height - cache.size(name, nil, subviews).height)
        // The column and the value centred on the row, which grows where the value is taller
        let at = RowValueFit.oneLine(block: column, value: valueSize.height, extra: extra, lineMin: minHeight)
        let top = at.blockTop
        let size = CGSize(width: width, height: at.height), frames = [
            CGRect(x: 0, y: top, width: textWidth, height: c.height),
            CGRect(x: 0, y: top + chipsH, width: textWidth, height: n.height),
            CGRect(x: width - valueSize.width, y: at.valueTop, width: valueSize.width, height: valueSize.height),
            CGRect(x: 0, y: top + column - o.height, width: textWidth, height: o.height),
        ] + pills.map { $0.offsetBy(dx: 0, dy: at.valueTop + (valueSize.height - $0.height) / 2) }
        // A window that is resized asks for one width after another
        if cache.rows.count >= 8 { cache = Cache() }
        cache.rows.append((proposed, size, frames))
        return (size, frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        arrange(proposal.width, subviews, &cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (subview, frame) in zip(subviews, arrange(bounds.width, subviews, &cache).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}
