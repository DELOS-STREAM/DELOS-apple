import SwiftUI

/// The touch swipe between the tabs of a tab row (docs/DESIGN_SYSTEM.md L16 of DELOS for Android, `screens/TabSwipe.kt`): a clearly
/// horizontal drag over a screen's content goes to the neighbouring tab, as L1 / R1 do. Pure arithmetic in points (finger travel and
/// velocity positive to the right), the same rule as Android's `TabSwipe`.
enum TabSwipe {
    /// A drag is the tab swipe only when it is at least this many times as wide as it is high once it passes the touch slop.
    static let axisRatio = 2.0
    /// A drag of this share of the content's width turns the tab, without a flick (the start screen's pager, owner 2026-12-16).
    static let commit = 0.2
    /// A flick turns the tab when the finger still moves this share of the content's width per second.
    static let fling = 0.3
    /// Past the last (or before the first) tab the content follows the finger this much, and springs back.
    static let rubber = 0.25
    /// The new tab's content slides in from this share of the width on the side the finger pulled it from.
    static let enter = 0.25
    /// At the full width away the content is this transparent.
    static let fade = 0.6
    /// The touch slop, points (Android's 8 dp).
    static let slop = 8.0

    enum Axis { case undecided, horizontal, other }

    /// What a drag of ([dx], [dy]) from its start is: undecided within the touch [slop], the swipe if clearly sideways, else something else.
    static func axis(dx: Double, dy: Double, slop: Double = slop) -> Axis {
        if max(abs(dx), abs(dy)) <= slop { return .undecided }
        return abs(dx) >= axisRatio * abs(dy) ? .horizontal : .other
    }

    /// The tab a drag of [travel] heads to: the next one (+1) for a finger moving left, the previous one (−1) for one moving right.
    static func direction(_ travel: Double) -> Int { travel < 0 ? 1 : -1 }

    /// Where the content stands for a finger [travel] from where the swipe began, in a content [width] wide: with the finger, at most a
    /// width away, or damped by ``rubber`` towards a side without a tab ([canStep] false).
    static func offset(travel: Double, width: Double, canStep: (Int) -> Bool) -> Double {
        if travel == 0 { return 0 }
        return canStep(direction(travel)) ? min(max(travel, -width), width) : travel * rubber
    }

    /// The step a let-go swipe takes: a flick ([velocity] faster than ``fling`` widths a second) its way, unless it goes back towards
    /// where the drag began; otherwise a drag of ``commit`` of the [width] turns the tab; a side without a tab ([canStep]) never does.
    static func step(travel: Double, velocity: Double, width: Double, canStep: (Int) -> Bool) -> Int {
        let flick = abs(velocity) > width * fling
        let dir: Int
        if flick && travel != 0 && direction(velocity) != direction(travel) { dir = 0 }
        else if flick { dir = direction(velocity) }
        else if abs(travel) >= width * commit - 1e-3 { dir = direction(travel) }
        else { dir = 0 }
        return dir != 0 && canStep(dir) ? dir : 0
    }

    /// The content's opacity [offset] from its place in a content [width] wide.
    static func alpha(offset: Double, width: Double) -> Double { 1 - fade * min(max(abs(offset) / max(width, 1), 0), 1) }

    /// A control inside the content holds the drag (a slider's track): the swipe leaves it alone (Android: the control consumes it).
    @MainActor static var controlHolds = false
}

extension View {
    /// A tab row's content that a horizontal swipe switches (``TabSwipe``; Android `Modifier.tabSwipe`): the content follows the finger
    /// and, past ``TabSwipe/commit`` of its width or with a flick, [onStep] goes to the neighbouring tab (−1 previous, +1 next: the
    /// screen's own L1 / R1 step) while the new content slides in from the side the finger pulled it from; a shorter drag springs back.
    /// [canStep]: whether there is a tab that way. Touch only (iPhone, iPad): never on Apple TV or with the Mac's pointer. Put it on the
    /// content's area only (under the header), so the tabs themselves stay tappable and scrollable.
    func tabSwipe(canStep: @escaping (Int) -> Bool = { _ in true }, onStep: @escaping (Int) -> Void) -> some View {
        #if os(iOS)
        modifier(TabSwipeModifier(canStep: canStep, onStep: onStep))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct TabSwipeModifier: ViewModifier {
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var offset = 0.0
    @State private var axis = TabSwipe.Axis.undecided
    @State private var width = 1.0

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = max($0, 1) }
            // Alongside the list's scroll (simultaneous): a vertical drag is the scroll's, a clearly sideways one the swipe's
            .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    let dx = value.translation.width
                    if axis == .undecided {
                        axis = TabSwipe.controlHolds ? .other : TabSwipe.axis(dx: dx, dy: value.translation.height)
                    }
                    guard axis == .horizontal else { return }
                    offset = TabSwipe.offset(travel: dx, width: width, canStep: canStep)
                }
                .onEnded { value in
                    defer { axis = .undecided }
                    guard axis == .horizontal else { return }
                    let dir = TabSwipe.step(travel: value.translation.width, velocity: value.velocity.width, width: width, canStep: canStep)
                    if dir != 0 {
                        onStep(dir)
                        // The new tab's content comes in from the side the finger pulled it from (reduced motion: in place)
                        offset = reduceMotion ? 0 : Double(dir) * width * TabSwipe.enter
                        // In the next frame, so the new content is drawn at its start before it slides
                        DispatchQueue.main.async {
                            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: reduceMotion ? 0.1 : 0.26)) { offset = 0 }
                        }
                    } else {
                        withAnimation(reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.35, dampingFraction: 0.85)) { offset = 0 }
                    }
                })
            .offset(x: offset)
            .opacity(TabSwipe.alpha(offset: offset, width: width))
    }
}
#endif
