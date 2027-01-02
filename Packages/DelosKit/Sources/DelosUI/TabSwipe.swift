import SwiftUI
import DelosInput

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
    /// The content follows the finger this much (damped, owner 2026-12-19: the swipe is felt, the content does not leave with it).
    static let follow = 0.5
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

    /// Where the content stands for a finger [travel] from where the swipe began, in a content [width] wide: ``follow`` of the way
    /// with the finger, at most that share of the width away, or damped by ``rubber`` towards a side without a tab ([canStep] false).
    static func offset(travel: Double, width: Double, canStep: (Int) -> Bool) -> Double {
        if travel == 0 { return 0 }
        return canStep(direction(travel)) ? min(max(travel * follow, -width * follow), width * follow) : travel * rubber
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

    /// Which way the content turns from the tab in place [from] to the one in place [to] of a row of [count] tabs: +1 the new
    /// content comes in from the right (a tab further on), −1 from the left. A swipe says its way itself ([hint], ±1); in a row that
    /// [wraps], the step from the last tab to the first goes on to the right (and back the other way), else the places decide
    /// (Android `TabSwipe.travel`).
    static func travel(from: Int, to: Int, count: Int, wraps: Bool, hint: Int = 0) -> Int {
        if hint != 0 { return hint > 0 ? 1 : -1 }
        func mod(_ value: Int) -> Int { ((value % count) + count) % count }
        if wraps && count > 2 && mod(to - from) == 1 { return 1 }
        if wraps && count > 2 && mod(from - to) == 1 { return -1 }
        return to >= from ? 1 : -1
    }

    /// How a turn of the tab's content looks (Android `TabSwipe.Look`): the old content fades out over [outMs], the new one in over
    /// [inMs], both on the CSS ease, and with [slides] the old one leaves ``Motion/infoSlide`` stage px against the travel on
    /// ``Motion/titleEase`` and the new one comes in from as far on the travel's side over ``Motion/titleIn`` (Directional
    /// fade-through's numbers). Reduced motion: the plain crossfade. Apple TV turns as the iPad does (Android's short TV crossfade is
    /// for its slow boxes only).
    struct Look: Equatable {
        let outMs: Double
        let inMs: Double
        let slides: Bool
    }

    static func look(reducedMotion: Bool) -> Look {
        Look(outMs: Motion.infoOut, inMs: Motion.fade, slides: !reducedMotion)
    }

    /// A control inside the content holds the drag (a slider's track): the swipe leaves it alone (Android: the control consumes it).
    @MainActor static var controlHolds = false
}

/// The turn of a tab row's content (docs/DESIGN_SYSTEM.md L16, "Tab swipe"; Android `TabTurn`): the header shows the selected tab
/// at once, the content keeps ``shown`` (the tab it was drawn for) while it leaves and then takes the selected one, which comes in
/// (Directional fade-through, ``TabSwipe/look(reducedMotion:)``). A screen draws its tab's content and help from ``shown`` and its
/// header, L1 / R1 and taps from the tab it selects; ``SwiftUICore/View/tabSwipe(turn:selected:place:count:wraps:canStep:onStep:)``
/// draws it, follows the selected tab and carries the swipe.
@MainActor @Observable final class TabTurn<Tab: Hashable> {
    /// The tab whose content is drawn: the selected one, or, while a turn leaves, the one before it.
    private(set) var shown: Tab
    /// The finger's offset (points) and the turn's slide.
    var drag = 0.0
    var slide = 0.0
    var fade = 1.0
    /// The content's width (points), which the finger's offset fades it by.
    fileprivate(set) var width = 1.0
    /// A turn is under way: its content slides (``EnvironmentValues/gliding``).
    private(set) var turning = false
    /// The way the swipe let go turns (±1, ``TabSwipe/travel(from:to:count:wraps:hint:)``); 0 for L1 / R1 and a tap.
    @ObservationIgnored var hint = 0
    @ObservationIgnored private var generation = 0

    init(_ first: Tab) { shown = first }

    /// Whether [command] waits while the content of the tab before leaves ([selected] is another): the controller's moves never
    /// land on a leaving row nor, with no row of the new tab in yet, on the header (Android: the focus holder's moves cancel,
    /// `FocusTransferTarget(holds)`). The new tab's rows take the moves once they are in.
    func holds(_ command: MenuCommand, selected: Tab) -> Bool {
        guard shown != selected else { return false }
        switch command {
        case .up, .down, .left, .right: return true
        default: return false
        }
    }

    /// The content is [tab]'s at once, without a turn: a result of the search opened it, and the content was not there to turn.
    func show(_ tab: Tab) {
        generation += 1
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { (shown, drag, slide, fade, turning) = (tab, 0, 0, 1, false) }
    }

    /// The selected tab is [tab] now: the content turns to it, the way from [travel] (``TabSwipe/travel``), [distance] points.
    func select(_ tab: Tab, travel: Int, look: TabSwipe.Look, distance: Double) {
        generation += 1
        let turn = generation
        if tab == shown {
            // Back to the tab that is still leaving (L1 then R1 at once): it comes back where it is
            withAnimation(InfoFade.ease(look.inMs)) { fade = 1 }
            comeIn(turn) { self.slide = 0; self.drag = 0 }
            return
        }
        turning = true
        let way = look.slides ? distance * Double(travel) : 0
        // The old content leaves on from where it stands (where the finger let it go), against the travel
        withAnimation(InfoFade.ease(look.outMs), completionCriteria: .logicallyComplete) {
            fade = 0
            slide -= way
        } completion: { [weak self] in
            guard let self, self.generation == turn else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                self.shown = tab
                self.drag = 0
                self.slide = way
            }
            // In the next frame, so the new content is drawn at its start before it comes in
            DispatchQueue.main.async {
                guard self.generation == turn else { return }
                withAnimation(InfoFade.ease(look.inMs)) { self.fade = 1 }
                if way != 0 { self.comeIn(turn) { self.slide = 0 } } else { self.turning = false }
            }
        }
    }

    /// The content slides in to its place, which ends the [turn].
    private func comeIn(_ turn: Int, _ slide: () -> Void) {
        withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: Motion.titleIn / 1000), slide) { [weak self] in
            if let self, generation == turn { turning = false }
        }
    }
}

extension View {
    /// A tab row's content that turns with [turn] and that a horizontal swipe switches (``TabSwipe``, ``TabTurn``; Android
    /// `rememberTabTurn` + `Modifier.tabSwipe`): when [selected] changes (L1 / R1, a tap, a swipe), the content turns, the way from
    /// [place] (the tab's place in the row of [count]; [wraps]: the row's L1 / R1 go round). While the finger drags, the content follows
    /// it damped (``TabSwipe/follow``) and fades a little; past ``TabSwipe/commit`` of its width or with a flick, [onStep] goes to the
    /// neighbouring tab (−1 previous, +1 next: the screen's own L1 / R1 step) and the content leaves the way the finger went while the
    /// new tab's comes in from the other side; a shorter drag springs back. [canStep]: whether there is a tab that way. The swipe is
    /// touch only (iPhone, iPad): never on Apple TV or with the Mac's pointer; the turn is drawn everywhere. Put it on the content's
    /// area only (under the header), so the tabs themselves stay tappable and scrollable, and around its scroll view: inside of one the
    /// drag takes every touch from the scroll. [starts]: whether a finger put down there (global points) may swipe; a row that scrolls
    /// sideways keeps its own. [depth]: how far inside its tab a view is, for a tab with subpages: deeper comes in from the right.
    /// [pages]: the content is several pages, each of which moves by itself (``TabMotion``).
    func tabSwipe<Tab: Hashable>(
        turn: TabTurn<Tab>, selected: Tab, place: @escaping (Tab) -> Int, count: Int, wraps: Bool = true, depth: @escaping (Tab) -> Int = { _ in 0 },
        canStep: @escaping (Int) -> Bool = { _ in true }, starts: @escaping (CGPoint) -> Bool = { _ in true }, pages: Bool = false, onStep: @escaping (Int) -> Void
    ) -> some View {
        modifier(TabSwipeModifier(turn: turn, selected: selected, place: place, count: count, wraps: wraps, depth: depth, canStep: canStep, starts: starts, pages: pages, onStep: onStep))
    }
}

/// The turn's slide and fade on the content, or on the [page] of it that is shown: the other pages lie far beside the screen and do not hear of it.
struct TabMotion<Tab: Hashable>: ViewModifier {
    let turn: TabTurn<Tab>
    /// Nil: the content is whatever tab is shown.
    let page: Tab?
    var moves = true
    /// Beyond every display, points.
    private static var away: Double { 20_000 }

    func body(content: Content) -> some View {
        let seen = page == nil || turn.shown == page, offset = !moves ? 0 : seen ? turn.drag + turn.slide : Self.away
        moved(content, offset)
            .opacity(moves && seen ? TabSwipe.alpha(offset: offset, width: turn.width) * turn.fade : 1)
    }

    @ViewBuilder private func moved(_ content: Content, _ offset: Double) -> some View {
        if page == nil { content.offset(x: offset) } else { content.modifier(Shift(x: offset)) }
    }

    /// An offset of the finished picture. `offset` moves every view in the content: a list is placed anew for it, row by row, in each frame.
    private struct Shift: GeometryEffect {
        var x: Double
        var animatableData: Double { get { x } set { x = newValue } }
        func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: x, y: 0)) }
    }
}

/// ``EnvironmentValues/gliding``, only where a surface asks for it (``GlidingGlass``): written in every look, it had all texts of the content worked
/// out again as a turn begins and as it ends.
private struct Glides: ViewModifier {
    let on: Bool

    @ViewBuilder func body(content: Content) -> some View { if LightLook.on { content.environment(\.gliding, on) } else { content } }
}

/// The finger's part of ``SwiftUICore/View/tabSwipe(turn:selected:place:count:wraps:depth:canStep:starts:pages:onStep:)``. Pages in graphs of their own
/// each have it inside: a drag begins at what is under the finger, and there the list's scroll and a slider's track are beside it.
struct TabSwipeTouch<Tab: Hashable>: ViewModifier {
    let turn: TabTurn<Tab>
    var on = true
    var canStep: (Int) -> Bool = { _ in true }
    var starts: (CGPoint) -> Bool = { _ in true }
    let onStep: (Int) -> Void
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var axis = TabSwipe.Axis.undecided

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if on {
            content
                .contentShape(Rectangle())
                .onGeometryChange(for: Double.self) { $0.size.width } action: { turn.width = max($0, 1) }
                // Alongside the list's scroll (simultaneous): a vertical drag is the scroll's, a clearly sideways one the swipe's
                .sureDrag(minimumDistance: 0, coordinateSpace: .global, simultaneous: true, onChanged: { value in
                        let dx = value.translation.width
                        if axis == .undecided {
                            axis = TabSwipe.controlHolds || !starts(value.startLocation) ? .other : TabSwipe.axis(dx: dx, dy: value.translation.height)
                        }
                        guard axis == .horizontal else { return }
                        turn.drag = TabSwipe.offset(travel: dx, width: turn.width, canStep: canStep)
                    }, onEnded: { value in
                        defer { axis = .undecided }
                        guard axis == .horizontal else { return }
                        let dir = TabSwipe.step(travel: value.translation.width, velocity: value.velocity.width, width: turn.width, canStep: canStep)
                        if dir != 0 {
                            // The turn takes the content on from where the finger let it go, the way the finger went
                            turn.hint = dir
                            onStep(dir)
                            // The screen did not turn (nothing to go to after all; a turn takes the hint): back in place
                            DispatchQueue.main.async {
                                DispatchQueue.main.async {
                                    guard turn.hint != 0 else { return }
                                    turn.hint = 0
                                    springBack()
                                }
                            }
                        } else {
                            springBack()
                        }
                    }, onCancelled: { onScreen in
                        if axis == .horizontal { if onScreen { springBack() } else { turn.drag = 0 } }
                        axis = .undecided
                    })
        } else {
            content
        }
        #else
        content
        #endif
    }

    private func springBack() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.35, dampingFraction: 0.85)) { turn.drag = 0 }
    }
}

private struct TabSwipeModifier<Tab: Hashable>: ViewModifier {
    let turn: TabTurn<Tab>
    let selected: Tab
    let place: (Tab) -> Int
    let count: Int
    let wraps: Bool
    let depth: (Tab) -> Int
    let canStep: (Int) -> Bool
    let starts: (CGPoint) -> Bool
    let pages: Bool
    let onStep: (Int) -> Void
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .onChange(of: selected) { _, next in
                guard next != turn.shown || turn.fade < 1 else { return }
                let from = place(turn.shown), to = place(next)
                let hint = turn.hint != 0 || from != to ? turn.hint : depth(next) - depth(turn.shown)
                let travel = TabSwipe.travel(from: from, to: to, count: count, wraps: wraps, hint: hint)
                turn.hint = 0
                turn.select(next, travel: travel, look: TabSwipe.look(reducedMotion: reduceMotion), distance: stage.px(Motion.infoSlide))
            }
            .modifier(TabSwipeTouch(turn: turn, on: !pages, canStep: canStep, starts: starts, onStep: onStep))
            // The leaving content is drawn only: no tap or click reaches its rows (their focus: the list's reach, ``SettingsListScroll``)
            .allowsHitTesting(turn.shown == selected)
            .modifier(Glides(on: turn.turning))
            .modifier(TabMotion(turn: turn, page: nil, moves: !pages))
    }
}
