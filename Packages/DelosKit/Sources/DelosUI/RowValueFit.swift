import SwiftUI

/// Where a ``SettingRowView``'s value stands in a narrow list (``EnvironmentValues/rowValueUnder``): beside its name at the right,
/// exactly as in a wide list, whenever the name and the value fit on one line of that row; else the row stacks: the name, the value in a
/// full-width ``SelectorPill`` under it, the impact chips under the pill (owner, 2026-12-18 and 2026-12-19; Android `ui/RowValueFit.kt`).
/// Stage px at interface size 1; the room keeps the row's side paddings, its icon and the gaps, so the focus air of the list (L11/L13)
/// is untouched.
enum RowValueFit {
    /// The row's side padding, its icon column (a compact row's narrower) and the gap after the icon and between the name and the value.
    static let padding = 26.0, icon = 52.0, iconCompact = 44.0, gap = 22.0

    /// A choice: its two arrows (a 30 px glyph each) 12 px from its label. In a wide list the label is at most ``choiceLabel`` (a compact
    /// stage ``choiceLabelTight``); in a narrow list it has its natural width, beside the name or in the pill, never cut where the row has room.
    static let arrow = 30.0, valueGap = 12.0, choiceLabel = 360.0, choiceLabelTight = 260.0

    /// A slider: its track (``sliderTrack`` × `compactScale`), 12 px, then its number (``sliderNumber``, a compact stage
    /// ``sliderNumberTight``).
    static let sliderTrack = 220.0, sliderNumber = 160.0, sliderNumberTight = 130.0

    /// A row that does not fit one line stacks (Android RowValueFit.kt:29-42; prototype `build/stacked-row-proto`, variant A "selector
    /// pill"): the name, ``stackGap`` under it the value in a full-width pill ``pillHeight`` high with ``pillPadding`` inside its ends (a
    /// choice's arrows at the ends, a slider's track inset ``pillTrackInset`` more so the focused knob's halo stays inside), ``stackGap``
    /// under it the impact chips. The pill's fill is the text colour at ``pillFill`` (``pillFillFocused`` on the focused row), its edge the
    /// line colour (accent2 at ``pillEdgeFocused`` on the focused row). Stage px, not scaled with a compact stage.
    static let pillHeight = 56.0, pillPadding = 14.0, pillTrackInset = 14.0, stackGap = 10.0
    static let pillFill = 0.06, pillFillFocused = 0.10, pillEdgeFocused = 0.45

    /// The width the name and the value share in a row [rowWidth] wide: its side paddings, its icon and the gap after the icon taken off.
    static func room(rowWidth: Double, compactScale: Double, compactRow: Bool = false) -> Double {
        rowWidth - (2 * padding + (compactRow ? iconCompact : icon) + gap) * compactScale
    }

    /// True when the name ([name] wide), [gap] (``gap`` × `compactScale`) and the value ([value], at its natural width) do not fit
    /// [room]: the row stacks. Any one unit for all four.
    static func under(room: Double, name: Double, value: Double, gap: Double) -> Bool { name + gap + value > room }
}

/// The chips, the name, the value and the notes of a ``SettingRowView`` beside its icon, on one line (Android Rows.kt `SettingRow`'s
/// Layout, beside): the chips over the name over the notes take what the value (at its natural width, at the right) leaves, all centred on
/// the row; the chips stand [chipsGap] over the name and the notes [noteGap] under it when they show anything. Its ideal width is the
/// name's, [gap] and the value's, so in a narrow list a `ViewThatFits` over it and the stacked body picks the stacked one exactly where
/// ``RowValueFit/under(room:name:value:gap:)`` holds.
struct RowBodyLayout: Layout {
    let gap: CGFloat
    let chipsGap: CGFloat
    let noteGap: CGFloat

    private func arrange(_ proposed: CGFloat?, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let chips = subviews[0], name = subviews[1], value = subviews[2], notes = subviews[3]
        let valueIdeal = value.sizeThatFits(.unspecified)
        let width = proposed ?? (name.sizeThatFits(.unspecified).width + gap + valueIdeal.width)
        // The value hugs its content (a choice's label never spreads its arrows apart), never wider than the row
        let valueSize = value.sizeThatFits(ProposedViewSize(width: min(valueIdeal.width, width), height: nil))
        let textWidth = max(width - valueSize.width - gap, 0)
        let c = chips.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        let n = name.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        let o = notes.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        let chipsH = c.height > 0 ? c.height + chipsGap : 0
        let column = chipsH + n.height + (o.height > 0 ? noteGap + o.height : 0)
        let height = max(column, valueSize.height)
        let top = (height - column) / 2
        return (CGSize(width: width, height: height), [
            CGRect(x: 0, y: top, width: textWidth, height: c.height),
            CGRect(x: 0, y: top + chipsH, width: textWidth, height: n.height),
            CGRect(x: width - valueSize.width, y: (height - valueSize.height) / 2, width: valueSize.width, height: valueSize.height),
            CGRect(x: 0, y: top + column - o.height, width: textWidth, height: o.height),
        ])
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(bounds.width, subviews).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}
