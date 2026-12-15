import SwiftUI

/// The dashboard cover row's scrolling, shared by every horizontal row that behaves like it (the dashboard, the overview's
/// carousel and similar games; Android `ui/AnchorRow.kt`): each focus step glides the focused item to the row's anchor, so
/// the previous item peeks in through the start fade; at the end the row stops by itself with the last item resting before
/// the end padding.
///
/// Off a TV the glide is the library filter's spring (``GlideSpring/Pace/list``, Android `ListScrollDriver` through
/// `FocusScroller`; owner, 2026-12-15): a step adds its distance to what the running glide still has to go and keeps its
/// speed, so holding an arrow glides on at a steady pace and slows down softly at the last item; ``ScrollGlide`` aims no
/// further than the row's end (Android `AnchorRow.aim`), so it lands there instead of stopping hard. A TV keeps the short
/// step (Android `AnchorRow.Glide`, 200 ms; Apple's spring settling in 250 ms keeps the row's speed across steps).
///
/// Android's `AnchorRow.reach` (5f9b7dffc: a step to an item a lazy row has not laid out) has no Apple counterpart: every
/// Apple anchored row targets its items by their computed place, laid out or not.
enum AnchorRow {
    /// A TV's focus step: settles within 2 % in 250 ms.
    static let tvPace = GlideSpring.Pace.fixed(settle: 0.25)

    /// The focus steps' spring: the filter's off a TV, ``tvPace`` on one.
    static var pace: GlideSpring.Pace {
        #if os(tvOS)
        tvPace
        #else
        .list
        #endif
    }

    /// How far (points, forward positive) the row still glides past where a long-pressed item of it is drawn now, so its
    /// context menu opens at once where the item comes to rest (its frame moved back by that); nil: wait a frame (Android
    /// `AnchorRow.menuRest`). [asked]: the row has taken the press's focus step; [laidOut]: the item has been laid out since,
    /// with [restAtLayout] still to glide at that layout (its frame is that layout's); [restNow]: what is left to glide now.
    /// [frames]: frames waited: once nothing glides, an item the step did not move (already at the anchor), moved at once
    /// (reduced motion) or that no step follows (the pointer's focus) rests where it is drawn after ``menuFrames``.
    static func menuRest(asked: Bool, laidOut: Bool, restAtLayout: Double, restNow: Double, frames: Int) -> Double? {
        if asked && laidOut { return restAtLayout }
        if abs(restNow) < 1 && frames >= menuFrames { return 0 }
        return nil
    }

    /// Frames a long press waits before an item nothing glides takes the place it is drawn at as its resting place.
    static let menuFrames = 2

    /// A long press in an anchored row: the longest it waits for the row's focus step before its menu opens where the item is;
    /// a safety net past the longest glide to rest (Android `MENU_SETTLE_MAX_MS`).
    static let menuSettleMax = Duration.milliseconds(2200)
}

/// One anchored row (``AnchorRow``; Android `RowAnchor`): the glide of its focus steps, what it still has to go and how many
/// steps it has taken, so a long press can tell that its own step has been taken (``View/anchoredRow(_:)``).
@MainActor
final class RowAnchor {
    let glide = ScrollGlide(pace: AnchorRow.pace)

    /// Focus steps taken so far (``anchor(at:unit:reduced:)`` calls).
    private(set) var steps = 0

    /// Points the running focus glide still has to go (forward positive): where the row comes to rest, relative to where it is.
    var remaining: Double { glide.remaining }

    /// What the row still glided and how many steps it had taken at each item's last layout (Android `focusEffects`' laidRest /
    /// laidStep), by focus id.
    private(set) var laid: [AnyHashable: (rest: Double, steps: Int)] = [:]

    /// Item [id] was laid out now.
    func laidOut(_ id: AnyHashable) { laid[id] = (remaining, steps) }

    /// Brings the item that starts at [x] (points from the content's start) to the anchor; with [reduced] at once. A drag,
    /// a fling or the wheel takes over and ends the glide (``ScrollGlide``).
    func anchor(at x: Double, unit: Double, reduced: Bool) {
        steps += 1
        if reduced {
            // Before the scroll view reported its geometry its end is not known: no clamp there
            let end = glide.geometry.maxOffset
            glide.jump(to: end > 0 ? min(max(x, 0), end) : max(x, 0))
        } else {
            glide.glide(to: x, unit: unit)
        }
    }
}

extension EnvironmentValues {
    /// The anchored row an item sits in (Android `LocalAnchoredRow`): a long press opens its context menu where the item
    /// comes to rest.
    @Entry var anchoredRow: RowAnchor?
}

extension View {
    /// The anchored row of [row]: its items open a long-pressed menu where they come to rest, and [row] moves the scroll view.
    func anchoredRow(_ row: RowAnchor, position: Binding<ScrollPosition>) -> some View {
        scrollGlide(row.glide, axis: .horizontal, position: position)
            .environment(\.anchoredRow, row)
    }
}
