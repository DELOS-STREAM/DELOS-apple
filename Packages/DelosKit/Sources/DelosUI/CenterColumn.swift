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

    /// How far a row in the column may reach over these margins: to the screen's edges, on iPhone Duo to the rail.
    static func reach(_ stage: Stage) -> RowReach {
        let sides = sides(stage)
        let trailing = stage.duo == nil ? sides.right : Duo.margin
        return RowReach(leading: sides.left, trailing: trailing, width: stage.width - sides.right + trailing)
    }

    /// The scrolling column among what travels between iPhone Duo's layouts (``DuoRoom``).
    static let room = "column"

    /// The column's gap in stage pixels: [gap] times the compact scale, at least [min].
    static func gap(_ gap: Double, min: Double, _ stage: Stage) -> Double { max(gap * stage.compactScale, min) }
}

extension View {
    /// A compact screen's layout variant that stands whole in the content area: CenterColumn's compact column without its scroll
    /// (L12, smaller before scrolling). Put the variants in a `ViewThatFits(in: .vertical)` from the largest down and end it with
    /// the scrolling ``CenterColumn``, used only when no variant fits.
    func compactVariant(_ stage: Stage, pad: Double = CenterColumnLayout.scrollPad) -> some View {
        var reach = CenterColumnLayout.reach(stage)
        if stage.duo == nil {
            reach.leading += CenterColumnLayout.scrollPad
            reach.trailing += CenterColumnLayout.scrollPad
        }
        return fixedSize(horizontal: false, vertical: true)
            .environment(\.rowReach, reach)
            .entranceScope()
            .frame(maxWidth: .infinity)
            .padding(.leading, stage.px(CenterColumnLayout.sides(stage).left + (stage.duo == nil ? CenterColumnLayout.scrollPad : 0)))
            .padding(.trailing, stage.px(CenterColumnLayout.sides(stage).right + (stage.duo == nil ? CenterColumnLayout.scrollPad : 0)))
            .padding(.vertical, stage.px(pad))
            .contentAreaPadding()
    }
}

/// A ``CenterColumn`` of circles. On a compact stage whose height does not hold the column, the circles get smaller before anything is cut or scrolls
/// (L12): [content] is given their factor. The unfolded iPhone Duo does so where a long language needs more lines. There it is one structure closed and
/// unfolded, so what fits in both glides from one to the other; where the rows do not fit the area, all circles stand in one row that scrolls
/// sideways, at their own size (lead, 2026-12-28).
struct CircleColumn<Content: View>: View {
    /// How many circles there are: with another number they start at their own size again.
    let count: Int
    @ViewBuilder let content: (Double) -> Content
    /// The circles' size as a share of their own, worked out from the column's height as laid out.
    @State private var factor = 1.0
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    private static var least: Double { 0.7 }

    var body: some View {
        if let duo {
            let room = stage.contentArea().height, k = stage.scale, factor = duo.unfolded ? factor : 1
            ViewThatFits(in: .vertical) {
                // Until the smallest circles are reached the column stands whole, so it is the same one all along the unfolding
                column(factor, duo)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: Double.self) { $0.size.height / k } action: { height in
                        guard duo.unfolded, height > room + 0.5, self.factor > Self.least else { return }
                        self.factor = max(self.factor - 0.1, Self.least)
                    }
                    .frame(maxHeight: duo.unfolded && factor > Self.least ? stage.px(room) : nil)
                column(1, duo).fixedSize(horizontal: false, vertical: true).environment(\.circlesInOneRow, true)
                FocusScroll(axis: .vertical, fades: FadeEdges(CenterColumnLayout.fade), dissolve: false, room: CenterColumnLayout.room) {
                    column(factor, duo).padding(.vertical, stage.px(CenterColumnLayout.scrollPad)).environment(\.circlesInOneRow, true)
                }
                .leavesFocusToItems()
                // Its mask cuts it, wider while its items travel in from outside
                .scrollClipDisabled()
            }
            .padding(.leading, stage.px(CenterColumnLayout.sides(stage).left))
            .padding(.trailing, stage.px(CenterColumnLayout.sides(stage).right))
            .contentAreaPadding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: duo.pose) { self.factor = 1 }
            .onChange(of: count) { self.factor = 1 }
        } else if stage.compact {
            ViewThatFits(in: .vertical) {
                // Each stands as ``CenterColumn`` stands while it needs no scroll
                ForEach(Self.compactFactors, id: \.self) { factor in
                    VStack(spacing: stage.px(CenterColumnLayout.gap(48, min: 0, stage))) { content(factor) }
                        .environment(\.rowReach, CenterColumnLayout.reach(stage))
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                        .entranceScope()
                        .padding(.horizontal, stage.px(CenterColumnLayout.side(stage)))
                        .contentAreaPadding()
                }
                CenterColumn(gap: 48) { content(Self.compactFactors.last!) }
            }
        } else {
            CenterColumn(gap: 48) { content(1) }
        }
    }

    /// The circles of a compact column, from their own size down.
    private static var compactFactors: [Double] { [1, 0.9, 0.8, 0.7, 0.6, 0.5] }

    private func column(_ factor: Double, _ duo: Duo) -> some View {
        VStack(spacing: stage.px(CenterColumnLayout.gap(48, min: duo.overBig(factor), stage))) { content(factor) }
            .environment(\.rowReach, CenterColumnLayout.reach(stage))
            .frame(maxWidth: .infinity)
            .entranceScope()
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
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        if stage.compact {
            let column = VStack(spacing: stage.px(CenterColumnLayout.gap(gap, min: minGap, stage)), content: content)
                .environment(\.rowReach, CenterColumnLayout.reach(stage))
                .frame(maxWidth: .infinity)
                .entranceScope()
            ViewThatFits(in: .vertical) {
                column
                // The content area's column: the plain fade (Controls.kt:152, `dissolve = false`; whole-screen scroll no)
                FocusScroll(axis: .vertical, fades: FadeEdges(CenterColumnLayout.fade), dissolve: false, room: duo == nil ? nil : CenterColumnLayout.room) {
                    column.padding(.vertical, stage.px(CenterColumnLayout.scrollPad))
                }
                .leavesFocusToItems()
                .scrollClipDisabled(duo != nil)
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
