import SwiftUI

/// Where a ``SettingRowView``'s value stands in a narrow list (``EnvironmentValues/rowValueUnder``): beside its name at the right,
/// exactly as in a wide list, whenever the name and the value fit on one line of that row; under the name only when they do not
/// (owner, 2026-12-18; Android `ui/RowValueFit.kt`). Stage px at interface size 1; the room keeps the row's side paddings, its icon
/// and the gaps, so the focus air of the list (L11/L13) is untouched.
enum RowValueFit {
    /// The row's side padding, its icon column (a compact row's narrower) and the gap after the icon and between the name and the value.
    static let padding = 26.0, icon = 52.0, iconCompact = 44.0, gap = 22.0

    /// A choice: its two arrows (a 30 px glyph each) 12 px from its label. In a wide list the label is at most ``choiceLabel`` (a compact
    /// stage ``choiceLabelTight``); in a narrow list it has its natural width, beside the name or under it, never cut where the row has room.
    static let arrow = 30.0, valueGap = 12.0, choiceLabel = 360.0, choiceLabelTight = 260.0

    /// A slider: its track (``sliderTrack`` × `compactScale`), 12 px, then its number (``sliderNumber``, a compact stage
    /// ``sliderNumberTight``).
    static let sliderTrack = 220.0, sliderNumber = 160.0, sliderNumberTight = 130.0

    /// The width the name and the value share in a row [rowWidth] wide: its side paddings, its icon and the gap after the icon taken off.
    static func room(rowWidth: Double, compactScale: Double, compactRow: Bool = false) -> Double {
        rowWidth - (2 * padding + (compactRow ? iconCompact : icon) + gap) * compactScale
    }

    /// True when the name ([name] wide), [gap] (``gap`` × `compactScale`) and the value ([value], at its natural width) do not fit
    /// [room]: the value goes under the name. Any one unit for all four.
    static func under(room: Double, name: Double, value: Double, gap: Double) -> Bool { name + gap + value > room }
}

/// The name, the value and the notes of a ``SettingRowView`` beside its icon. Beside: the name and the notes take what the value (at its
/// natural width, at the right) leaves, both centred on the row. Under (a [narrow] list where ``RowValueFit/under(room:name:value:gap:)``):
/// the name's line, the value's line [underGap] under it at the right edge, then the notes. The notes stand [noteGap] under what is above
/// them when they show anything.
struct RowBodyLayout: Layout {
    let narrow: Bool
    let gap: CGFloat
    let underGap: CGFloat
    let noteGap: CGFloat

    private struct Arrangement {
        var size: CGSize
        var frames: [CGRect]
    }

    private func arrange(_ proposed: CGFloat?, _ subviews: Subviews) -> Arrangement {
        let name = subviews[0], value = subviews[1], notes = subviews[2]
        let valueIdeal = value.sizeThatFits(.unspecified)
        let nameIdeal = narrow ? name.sizeThatFits(.unspecified).width : 0
        let width = proposed ?? (name.sizeThatFits(.unspecified).width + gap + valueIdeal.width)
        let under = narrow && RowValueFit.under(room: width, name: nameIdeal, value: valueIdeal.width, gap: gap)
        // The value hugs its content (a choice's label never spreads its arrows apart), never wider than the row
        let valueSize = value.sizeThatFits(ProposedViewSize(width: min(valueIdeal.width, width), height: nil))
        if under {
            let n = name.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let o = notes.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let valueY = n.height + underGap
            let notesY = valueY + valueSize.height + (o.height > 0 ? noteGap : 0)
            return Arrangement(size: CGSize(width: width, height: notesY + o.height), frames: [
                CGRect(x: 0, y: 0, width: width, height: n.height),
                CGRect(x: width - valueSize.width, y: valueY, width: valueSize.width, height: valueSize.height),
                CGRect(x: 0, y: notesY, width: width, height: o.height),
            ])
        }
        let textWidth = max(width - valueSize.width - gap, 0)
        let n = name.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        let o = notes.sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
        let column = n.height + (o.height > 0 ? noteGap + o.height : 0)
        let height = max(column, valueSize.height)
        let top = (height - column) / 2
        return Arrangement(size: CGSize(width: width, height: height), frames: [
            CGRect(x: 0, y: top, width: textWidth, height: n.height),
            CGRect(x: width - valueSize.width, y: (height - valueSize.height) / 2, width: valueSize.width, height: valueSize.height),
            CGRect(x: 0, y: top + column - o.height, width: textWidth, height: o.height),
        ])
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(bounds.width, subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}
