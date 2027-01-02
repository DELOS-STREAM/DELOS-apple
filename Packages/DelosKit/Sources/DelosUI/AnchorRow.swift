import SwiftUI

/// The dashboard cover row's scrolling, shared by every horizontal row that behaves like it (the dashboard, the overview's
/// carousel and similar games; Android `ui/AnchorRow.kt`): each focus step glides the focused item to the row's anchor, so
/// the previous item peeks in through the start fade; at the end the row stops by itself with the last item resting before
/// the end padding.
///
/// The glide is the library filter's spring (``GlideSpring``'s lists' pace, Android `ListScrollDriver` through `FocusScroller`;
/// owner, 2026-12-15): a step adds its distance to what the running glide still has to go and keeps its speed, so holding an
/// arrow glides on at a steady pace and slows down softly at the last item; ``ScrollGlide`` aims no further than the row's end
/// (Android `AnchorRow.aim`), so it lands there instead of stopping hard. Apple TV glides the same: Android's TV keeps the short
/// `AnchorRow.Glide` step for its slow boxes, which an Apple TV is not (owner, 2026-12-16).
///
/// Android's `AnchorRow.reach` (5f9b7dffc: a step to an item a lazy row has not laid out) has no Apple counterpart: every
/// Apple anchored row targets its items by their computed place, laid out or not.
enum AnchorRow {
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

/// The content of a scroll view whose items register their frames in it (``FocusModel``): a scroll does not change them, and where an item is
/// on the screen is worked out when it is asked for, so a scroll costs no work per item and frame.
@MainActor
protocol FocusSpace: AnyObject {
    /// The name of the content's coordinate space.
    var space: AnyHashable { get }
    /// Where the content starts now and the scroll view's frame, global points.
    var origin: CGPoint { get }
    var viewport: CGRect { get }
    /// The item [id] got the [frame] in the content.
    func placed(_ id: AnyHashable, _ frame: CGRect)
}

extension FocusSpace {
    func placed(_ id: AnyHashable, _ frame: CGRect) {}
}

/// One anchored row (``AnchorRow``; Android `RowAnchor`): the glide of its focus steps, what it still has to go and how many
/// steps it has taken, so a long press can tell that its own step has been taken (``View/anchoredRow(_:)``).
@MainActor
final class RowAnchor: FocusSpace {
    let glide = ScrollGlide()
    var viewport: CGRect { glide.viewport }

    /// Focus steps taken so far (``anchor(at:unit:reduced:)`` calls).
    private(set) var steps = 0

    /// Points the running focus glide still has to go (forward positive): where the row comes to rest, relative to where it is.
    var remaining: Double { glide.remaining }

    /// The coordinate space of the row's content (``View/anchoredRowContent(_:)``): its items report their frames in it, which a
    /// scroll does not change, so a glide costs no work per item and frame (#102: 64 covers each reporting a global frame on
    /// every frame of a glide took the Mac's whole main thread).
    let space = AnyHashable(UUID())

    /// Where the row's content starts, global points: an item's global frame is its frame in ``space`` moved by this. A layered
    /// glide (``ScrollGlide/layered``) moves the content where SwiftUI does not see it: its travel is taken off what was measured.
    var origin: CGPoint { CGPoint(x: measured.x - glide.travel, y: measured.y) }

    /// Where SwiftUI last measured the content's start, global points.
    var measured = CGPoint.zero {
        didSet { if measured != oldValue { moved() } }
    }

    /// The content moved (``origin``): what follows an item's global frame learns it here.
    var moved: () -> Void = {}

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

/// An anchored row's scroll position, held apart from the screen that owns the row: the glide sets it on every frame, and it
/// is the state of the row's own small host view, so a glide does not run the whole screen's body once per refresh (#102: on
/// the Mac at 144 Hz the dashboard re-ran its title, info, ratings and facts 144 times a second and the moving row stuttered
/// while a focus step that did not scroll stayed smooth). An observable model in its place hung: the scroll view writes its
/// position back while it updates, and an observed write invalidates the host inside that update.
@MainActor
final class RowPosition {
    let initial: ScrollPosition
    /// The host's way to its state, once it appeared.
    fileprivate var scroll: ((Double) -> Void)?
    /// A scroll asked for before the host appeared.
    fileprivate var pending: Double?

    init(_ initial: ScrollPosition) {
        self.initial = initial
    }

    /// Scrolls the row to [x] points from the content's start, in the current transaction (an animation around the call
    /// animates it).
    func scrollTo(x: Double) {
        if let scroll { scroll(x) } else { pending = x }
    }
}

extension View {
    /// The anchored row of [row]: its items open a long-pressed menu where they come to rest, and [row] moves the scroll view
    /// to [position]. Its content inside the scroll view carries ``anchoredRowContent(_:)``.
    func anchoredRow(_ row: RowAnchor, position: RowPosition) -> some View {
        AnchoredRowHost(content: self, row: row, position: position)
    }

    /// The content of anchored row [row], inside its scroll view: the coordinate space its items' frames are in, and where it is.
    func anchoredRowContent(_ row: RowAnchor) -> some View {
        coordinateSpace(.named(row.space))
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { row.measured = $0 }
            .nativeScroll(row.glide)
    }
}

/// The view that owns an anchored row's scroll position (``RowPosition``): a glide frame re-runs this body alone.
private struct AnchoredRowHost<Content: View>: View {
    let content: Content
    let row: RowAnchor
    let position: RowPosition
    @State private var value: ScrollPosition

    init(content: Content, row: RowAnchor, position: RowPosition) {
        self.content = content
        self.row = row
        self.position = position
        _value = State(initialValue: position.initial)
    }

    var body: some View {
        content
            .scrollGlide(row.glide, axis: .horizontal, position: $value)
            .environment(\.anchoredRow, row)
            .onAppear {
                let value = $value
                position.scroll = { x in value.wrappedValue.scrollTo(x: x) }
                if let x = position.pending {
                    position.pending = nil
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { value.wrappedValue.scrollTo(x: x) }
                }
            }
            .onDisappear { position.scroll = nil }
    }
}
