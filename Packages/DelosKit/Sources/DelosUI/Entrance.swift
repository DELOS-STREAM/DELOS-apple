import SwiftUI

extension Motion {
    /// How an element of a staggered entrance comes in.
    static let rowEntrance = Animation.timingCurve(0.16, 1, 0.3, 1, duration: rowIn / 1000)
    /// An element that appears this long after its screen did (a row that shows up when data arrives, a PC found by the
    /// discovery) is not part of the entrance: it is just there (`Motion.STAGGER_WINDOW`).
    static let staggerWindow = 700.0

    /// When the element at place [index] starts its entrance, milliseconds after it appeared (`Motion.staggerDelay`).
    static func staggerDelay(_ index: Int, base: Double = rowDelay, step: Double = staggerRow) -> Double {
        base + Double(max(index, 0)) * step
    }
}

/// The time one screen's entrance takes elements in (`lateAfterMs` of `EntranceStagger` of DELOS for Android): an element
/// that appears more than [lateAfterMs] after the screen did is not part of the entrance. The places are the elements' own,
/// handed out top-down by the screen: the order SwiftUI makes views appear in is not the order they stand in.
@MainActor
final class EntranceWindow {
    private let lateAfterMs: Double
    /// The places' times count from when the window opened, not from when each element appears: a list built over a few
    /// frames (``PacedRows``) enters as one made at once.
    private let anchored: Bool
    private let clock: () -> Double
    private let created: Double

    /// [clock]: the time in milliseconds.
    init(lateAfterMs: Double = Motion.staggerWindow, anchored: Bool = false, clock: @escaping () -> Double = EntranceWindow.uptime) {
        self.lateAfterMs = lateAfterMs
        self.anchored = anchored
        self.clock = clock
        created = clock()
    }

    nonisolated static func uptime() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

    /// Whether an element that appears now still takes part in the entrance.
    var isOpen: Bool { clock() - created <= lateAfterMs }

    /// How long an element appearing now waits for its entrance that starts [delayMs] after it appears: in an ``anchored``
    /// window, after the window opened.
    func wait(_ delayMs: Double) -> Double { anchored ? max(delayMs - (clock() - created), 0) : delayMs }
}

/// What an element of a staggered entrance looks like at [progress] (0…1, already eased): it fades in and rises
/// [distance] stage pixels; with reduced motion it only fades.
struct EntranceLook: Equatable {
    let opacity: Double
    let offset: Double

    init(progress: Double, distance: Double, reduced: Bool) {
        opacity = min(max(progress, 0), 1)
        offset = reduced ? 0 : distance * (1 - progress)
    }
}

/// A decoration outside an item's render subtree cannot inherit its entrance effect. Keep it inside the item until
/// SwiftUI finishes that effect, then transfer it to the shared host without starting another opacity animation.
@MainActor @Observable
final class EntrancePresentation {
    private(set) var active = true
    /// When the element comes in (``EntranceWindow/uptime()``); nil until it has appeared. A host may make what it draws for the element after that is
    /// decided: it needs the time, the element's own animation has begun without it.
    private(set) var starts: Double?
    @ObservationIgnored private var waiting: [@MainActor () -> Void] = []

    func enter(at time: Double) { starts = time }

    func finish() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        let told = waiting
        waiting = []
        withTransaction(transaction) {
            active = false
            told.forEach { $0() }
        }
    }

    /// Tells a host outside the element's own tree that the entrance has ended ([then], once; at once where it has). Reading ``active`` alone now and
    /// then missed it: the settings' focus plate stayed hidden after quick tab changes.
    func whenFinished(_ then: @escaping @MainActor () -> Void) {
        if active { waiting.append(then) } else { then() }
    }
}

extension EnvironmentValues {
    /// The entrance window of the screen around; nil: every element with a place enters, whenever it appears (a menu, a dialog).
    @Entry var entranceWindow: EntranceWindow?
    @Entry var entrancePresentation: EntrancePresentation?
}

private struct EntranceScope: ViewModifier {
    @State private var window: EntranceWindow

    init(lateAfterMs: Double, anchored: Bool, closed: Bool) {
        // Built anew for iPhone Duo's other pose it is the same screen: closed from the start
        _window = State(initialValue: EntranceWindow(lateAfterMs: closed || DuoMotion.rebuilds ? -1 : lateAfterMs, anchored: anchored))
    }

    func body(content: Content) -> some View {
        content.environment(\.entranceWindow, window)
    }
}

private enum EntranceState {
    /// Not appeared yet: hidden while the screen's entrance is still going on.
    case undecided
    /// Appeared and hidden until its turn.
    case waiting
    case shown
}

private struct StaggerEntrance: ViewModifier {
    let index: Int?
    let base: Double
    let step: Double
    let rises: Bool
    @Environment(\.entranceWindow) private var window
    @Environment(\.entrancePresentation) private var inheritedPresentation
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.stage) private var stage
    @State private var state = EntranceState.undecided
    @State private var presentation = EntrancePresentation()

    /// Whether an element appearing now takes part in the entrance.
    /// A layer (it has no window) made anew for iPhone Duo's other pose is the same one.
    private var enters: Bool { index != nil && (window?.isOpen ?? !DuoMotion.rebuilds) }

    func body(content: Content) -> some View {
        // Hidden from the first frame while it will take part: no flash of the finished element before its turn. An
        // element appearing late is shown at once
        let hidden = state == .waiting || (state == .undecided && enters)
        content
            .environment(\.entrancePresentation, index != nil && (state != .undecided || enters) ? presentation : inheritedPresentation)
            .modifier(EntranceEffect(look: EntranceLook(progress: hidden ? 0 : 1, distance: rises ? stage.px(Motion.rise) : 0, reduced: reduced)))
            .onAppear {
                guard state == .undecided else { return }
                guard let index, enters else {
                    presentation.finish()
                    state = .shown
                    return
                }
                state = .waiting
                let planned = Motion.staggerDelay(index, base: base, step: step)
                let delay = (window?.wait(planned) ?? planned) / 1000
                presentation.enter(at: EntranceWindow.uptime() + delay * 1000)
                withAnimation(Motion.rowEntrance.delay(delay), completionCriteria: .removed) {
                    state = .shown
                } completion: {
                    // On the main queue's next turn, not inside the frame that completed the animation: there each hand-off
                    // updated and laid out the whole screen at once, and the rows of a long list that end their entrance
                    // together made one frame of 50 to 100 ms; queued, they are one update
                    DispatchQueue.main.async { presentation.finish() }
                }
            }
    }
}

/// The look of an entering element as a render effect (`graphicsLayer { alpha; translationY }` of DELOS for Android): the
/// animation interpolates the opacity and the offset where the view is drawn, so no body is evaluated again and nothing is
/// laid out again while it rises.
private struct EntranceEffect: ViewModifier {
    let look: EntranceLook

    func body(content: Content) -> some View {
        content.visualEffect { [look] effect, _ in
            effect
                .opacity(look.opacity)
                .offset(y: look.offset)
        }
    }
}

extension View {
    /// Makes this the root of a screen or a page whose elements enter one after the other: an element inside that appears
    /// later than [lateAfterMs] after this was made (a PC found by the discovery, a row revealed by a switch) just appears.
    /// [anchored]: the elements enter at their places' times from when this was made, however late within the window they
    /// appear (a list built over a few frames, ``PacedRows``).
    /// [closed]: nothing enters (a page that is made before it is seen).
    func entranceScope(lateAfterMs: Double = Motion.staggerWindow, anchored: Bool = false, closed: Bool = false) -> some View {
        modifier(EntranceScope(lateAfterMs: lateAfterMs, anchored: anchored, closed: closed))
    }

    /// The entrance of one element of a staggered list: it rises ``Motion/rise`` stage pixels and fades in over
    /// ``Motion/rowIn`` ms, starting [base] ms after it appears plus [step] ms for every place before [index]. The places
    /// run top-down as on DELOS for Android (`staggerEntrance(index)`); nil leaves the element alone. The element is usable
    /// all the time, the entrance is only what it looks like. With [rises] false it only fades.
    func staggerEntrance(index: Int?, base: Double = Motion.rowDelay, step: Double = Motion.staggerRow, rises: Bool = true) -> some View {
        modifier(StaggerEntrance(index: index, base: base, step: step, rises: rises))
    }
}

extension View {
    /// ``staggerEntrance(index:base:step:rises:)``'s place and length, but the element pops in instead of rising (Android
    /// `popEntrance`, owner 2026-12-06: the start screen's settings buttons): it fades in and grows from ``Motion/popFromScale``
    /// on the spring curve, so it springs a little past its size. With reduced motion it only fades. An explicit [base] and
    /// [step] put it in a slide's own stagger (MotionKit.kt `popEntrance(index, baseDelay, step)`, owner 2026-12-14: the
    /// benchmark slides' buttons rose from below and looked cut off at first).
    func popEntrance(index: Int, base: Double = Motion.rowDelay, step: Double = Motion.staggerRow) -> some View {
        modifier(PopEntrance(index: index, base: base, step: step))
    }
}

extension AnyTransition {
    /// An element popping out of [anchor] and back (`popEnter` / `popExit` of DELOS for Android, `ui/MotionKit.kt`): it fades in over
    /// ``Motion/cardFadeIn`` while it grows from ``Motion/popFromScale`` on the overshooting spring over ``Motion/popIn``, and shrinks
    /// back over ``Motion/exit``, faster than it came. Reduced motion only fades.
    static func pop(anchor: UnitPoint = .center, reduced: Bool) -> AnyTransition {
        let fade = { (ms: Double) in AnyTransition.opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: ms / 1000)) }
        if reduced { return .asymmetric(insertion: fade(Motion.fade), removal: fade(Motion.exit)) }
        return .asymmetric(
            insertion: fade(Motion.cardFadeIn)
                .combined(with: .scale(scale: Motion.popFromScale, anchor: anchor).animation(Motion.spring(Motion.popIn))),
            removal: fade(Motion.exit)
                .combined(with: .scale(scale: Motion.popFromScale, anchor: anchor).animation(.timingCurve(0.5, 0, 0.75, 0, duration: Motion.exit / 1000))))
    }
}

private struct PopEntrance: ViewModifier {
    let index: Int
    let base: Double
    let step: Double
    @Environment(\.entranceWindow) private var window
    @Environment(\.reducedMotion) private var reduced
    @State private var state = EntranceState.undecided

    func body(content: Content) -> some View {
        let hidden = state == .waiting || (state == .undecided && window?.isOpen != false)
        let scale = hidden && !reduced ? Motion.popFromScale : 1
        content.visualEffect { effect, _ in effect.opacity(hidden ? 0 : 1).scaleEffect(scale) }
            .onAppear {
                guard state == .undecided else { return }
                guard window?.isOpen != false else { state = .shown; return }
                state = .waiting
                let delay = Motion.staggerDelay(index, base: base, step: step) / 1000
                // EaseSpring (0.34, 1.56, 0.64, 1) over the row entrance's length
                withAnimation(.timingCurve(0.34, 1.56, 0.64, 1, duration: Motion.rowIn / 1000).delay(delay)) { state = .shown }
            }
    }
}

extension View {
    /// Bubble (docs/DESIGN_SYSTEM.md, Motion "Bubble", M1; `MotionKit.kt · bubble`): while [shown] turns true the view taps into place
    /// out of [tip] (its pointer's tip in its own box; ``UnitPoint/center`` without a pointer) from ``Motion/bubbleFrom`` on
    /// ``Motion/bubbleSpring``, opaque after ``Motion/bubbleAlphaIn``; turning false while [leaving] it shrinks to ``Motion/bubbleOutTo``
    /// and fades over ``Motion/bubbleOut``. The ripple and the rim's shimmer are the hint layer's (``HintRipple``, ``LiquidGlass``).
    /// Reduced motion fades. Apple TV draws the full bubble (no reduced TV look on Apple).
    func bubble(_ shown: Bool, tip: UnitPoint, leaving: Bool = false) -> some View {
        modifier(BubbleLook(shown: shown, tip: tip, leaving: leaving))
    }
}

private struct BubbleLook: ViewModifier {
    let shown: Bool
    let tip: UnitPoint
    var leaving = false
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        let leave = Animation.timingCurve(0.5, 0, 0.75, 0, duration: (reduced ? Motion.exit : Motion.bubbleOut) / 1000)
        content
            .scaleEffect(shown || reduced ? 1 : leaving ? Motion.bubbleOutTo : Motion.bubbleFrom, anchor: tip)
            .animation(reduced ? nil : shown ? Motion.bubbleSpring : leave, value: shown)
            .opacity(shown ? 1 : 0)
            .animation(shown ? .timingCurve(0.25, 0.1, 0.25, 1, duration: (reduced ? Motion.fade : Motion.bubbleAlphaIn) / 1000) : leave, value: shown)
    }
}
