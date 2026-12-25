import SwiftUI

/// The numbers of a centred column (`CenterColumn` of DELOS for Android, `ui/Controls.kt`): it stands in the content area
/// (``Stage/contentArea(_:_:reach:)``); on a compact stage the sides keep the compact margin and the scrolling column's cut edges
/// fade over ``fade``.
enum CenterColumnLayout {
    /// The fade at a cut edge (`CENTER_FADE`) and the room inside the scrolling column above its first and under its last element,
    /// for a focused element's growth and ring (`CENTER_RING_ROOM`).
    static let fade = Compact.margin, scrollPad = 24.0

    /// Stage pixels kept clear at each side.
    static func side(_ stage: Stage) -> Double {
        stage.duoSide ?? (stage.compact ? Compact.margin + max(stage.safe.leading, stage.safe.trailing) : 0)
    }

    /// The room kept at the left and the right: ``side(_:)`` at both, on iPhone Duo its content's margins beside the rail.
    static func sides(_ stage: Stage) -> (left: Double, right: Double) {
        stage.duo == nil ? (side(stage), side(stage)) : SettingsHeaderLayout.edges(stage)
    }

    /// The column's gap in stage pixels: [gap] times the compact scale, at least [min].
    static func gap(_ gap: Double, min: Double, _ stage: Stage) -> Double { max(gap * stage.compactScale, min) }
}

extension View {
    /// A compact screen's layout variant that stands whole in the content area: CenterColumn's compact column without its scroll
    /// (L12, smaller before scrolling). Put the variants in a `ViewThatFits(in: .vertical)` from the largest down and end it with
    /// the scrolling ``CenterColumn``, used only when no variant fits.
    func compactVariant(_ stage: Stage) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .entranceScope()
            .frame(maxWidth: .infinity)
            .padding(.leading, stage.px(CenterColumnLayout.sides(stage).left + (stage.duo == nil ? CenterColumnLayout.scrollPad : 0)))
            .padding(.trailing, stage.px(CenterColumnLayout.sides(stage).right + (stage.duo == nil ? CenterColumnLayout.scrollPad : 0)))
            .padding(.vertical, stage.px(CenterColumnLayout.scrollPad))
            .contentAreaPadding()
    }
}

/// A ``CenterColumn`` of circles. On the unfolded iPhone Duo, where a long language needs more lines, the circles get smaller before the column scrolls
/// (L12): [content] is given their factor.
struct CircleColumn<Content: View>: View {
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        if let duo, duo.unfolded {
            ViewThatFits(in: .vertical) {
                ForEach([1, 0.9, 0.8, 0.7], id: \.self) { factor in
                    VStack(spacing: stage.px(CenterColumnLayout.gap(48, min: duo.overBig(factor), stage))) { content(factor) }
                        .frame(maxWidth: .infinity)
                        .entranceScope()
                }
                FocusScroll(axis: .vertical, fades: FadeEdges(CenterColumnLayout.fade), dissolve: false) {
                    VStack(spacing: stage.px(duo.overBig(0.7))) { content(0.7) }
                        .frame(maxWidth: .infinity)
                        .entranceScope()
                        .padding(.vertical, stage.px(CenterColumnLayout.scrollPad))
                }
                .leavesFocusToItems()
            }
            .padding(.leading, stage.px(CenterColumnLayout.sides(stage).left))
            .padding(.trailing, stage.px(CenterColumnLayout.sides(stage).right))
            .contentAreaPadding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            CenterColumn(gap: 48) { content(1) }
        }
    }
}

/// `.center-col`: a centred column in the content area (docs/DESIGN_SYSTEM.md L1–L2 of DELOS for Android: clear of the status and
/// hint bars, which ``BarZoom`` zooms, by the rule's gap). Standard shapes show the whole column at once, never a scrolling
/// one, with its original spacing (owner, 2026-12-14; the start screens never scroll, L10): a block taller than the area overflows
/// visibly instead of clipping its children. A compact stage scales [gap] with the stage, never below [minGap] (the least gap
/// focusable items one above the other need, ``FocusSpacing``), and what is too tall for the area (the avatar picker on an iPhone,
/// large text) scrolls: the focused item is kept in view with room for its ring and glow, and the cut edges fade while there is
/// more beyond them (Android `Controls.kt · CenterColumn`).
struct CenterColumn<Content: View>: View {
    let gap: Double
    var minGap = 0.0
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage

    var body: some View {
        if stage.compact {
            let column = VStack(spacing: stage.px(CenterColumnLayout.gap(gap, min: minGap, stage)), content: content)
                .frame(maxWidth: .infinity)
                .entranceScope()
            ViewThatFits(in: .vertical) {
                column
                // The content area's column: the plain fade (Controls.kt:152, `dissolve = false`; whole-screen scroll no)
                FocusScroll(axis: .vertical, fades: FadeEdges(CenterColumnLayout.fade), dissolve: false) {
                    column.padding(.vertical, stage.px(CenterColumnLayout.scrollPad))
                }
                .leavesFocusToItems()
            }
            .padding(.leading, stage.px(CenterColumnLayout.sides(stage).left))
            .padding(.trailing, stage.px(CenterColumnLayout.sides(stage).right))
            .contentAreaPadding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: stage.px(max(gap, minGap)), content: content)
                .fixedSize(horizontal: false, vertical: true)
                .entranceScope()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentAreaPadding()
        }
    }
}
