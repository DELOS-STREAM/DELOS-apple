import QuartzCore
import SwiftUI

/// A settings list's scroll and the frames of its rows in its content. Not observed, and nothing here runs at every frame of a player's scroll:
/// a row reports its frame when it is laid out (``FocusSpace``), and where the content stands is asked when it is needed.
@MainActor
final class SettingsRowFrames: FocusSpace {
    let glide = ScrollGlide()
    private(set) var frames: [String: CGRect] = [:]
    /// A row got another frame (iPhone Duo: the focused row opens a moment after it has the focus).
    var moved: ((String) -> Void)?
    /// The row a popover stands at (``FollowedRow``).
    let followed = Followed()

    @Observable final class Followed {
        fileprivate(set) var id: String?
        fileprivate(set) var frame: CGRect?
    }

    /// Brings a row into view at once, and the list to its top (``SettingsListScroll``).
    fileprivate(set) var bring: (String) -> Void = { _ in }
    fileprivate(set) var toTop: () -> Void = {}
    /// The player scrolls the list, or has.
    fileprivate(set) var scrolled = false
    /// The rows there are reach past the list's end.
    var full: Bool { height > 0 && frames.values.contains { $0.maxY > height } }

    /// How far from the viewport's ends a row may dissolve (``fade``), points.
    private var fade = 0.0
    /// How high the list is, points.
    private var height = 0.0
    private var sights: [AnyHashable: DissolveSight] = [:]
    /// What the content may scroll on (points) before the rows are told of it: a fling's frame or two.
    private static let slack = 120.0
    /// How far the content scrolls (points) between two looks.
    nonisolated static let step = 30.0

    init() {
        glide.axis = .vertical
        #if !os(tvOS)
        glide.asks = true
        #endif
    }

    var space: AnyHashable { SettingsListScroll.contentSpace }
    var viewport: CGRect { glide.viewport }
    var origin: CGPoint { CGPoint(x: glide.viewport.minX, y: glide.viewport.minY - glide.geometry.offset) }

    func placed(_ id: AnyHashable, _ frame: CGRect) {
        guard let row = id as? String else { return }
        frames[row] = frame
        if followed.id == row { followed.frame = frame }
        if let sight = sights[id] { show(sight, frame) }
        moved?(row)
    }

    func follow(_ id: String) {
        followed.id = id
        followed.frame = frames[id]
    }

    /// Whether the row [id] is near a faded edge.
    func sight(_ id: AnyHashable) -> DissolveSight {
        if let sight = sights[id] { return sight }
        let sight = DissolveSight()
        sights[id] = sight
        return sight
    }

    /// The edges of the list fade over [fade] points, the blur's reach and a row's room counted.
    func fades(over fade: Double) {
        guard self.fade != fade else { return }
        self.fade = fade
        look()
    }

    /// The list is [height] points high.
    func shows(_ height: Double) {
        guard self.height != height else { return }
        self.height = height
        look()
    }

    /// The list scrolled: tells the rows that came near a faded edge or left it.
    func look() {
        for (id, sight) in sights { if let row = id as? String, let frame = frames[row] { show(sight, frame) } }
    }

    private func show(_ sight: DissolveSight, _ frame: CGRect) {
        guard fade > 0, height > 0 else { return }
        sight.show(Self.near(frame, offset: glide.geometry.offset, viewport: height, fade: fade))
    }

    /// Whether a row at [frame] in the content may dissolve at one of the edges that fade over [fade], in a list [viewport] high that shows its
    /// content from [offset]: it is in sight, or soon will be, and not clear of both edges.
    static func near(_ frame: CGRect, offset: Double, viewport: Double, fade: Double) -> Bool {
        let top = offset, bottom = offset + viewport
        let sees = frame.maxY > top - fade - slack && frame.minY < bottom + fade + slack
        return sees && (frame.minY < top + fade + slack || frame.maxY > bottom - fade - slack)
    }
}

/// Where the row a popover stands at is, in its screen ([screen]), while it stands there: the one row whose place is read
/// while the list scrolls. In the list's content, at its start.
struct FollowedRow: View {
    let id: String
    let screen: ScreenPlace
    /// Where it stood when the popover opened: [moved] hears of it once it is elsewhere.
    let stands: CGRect?
    let moved: (CGRect) -> Void
    @State private var left = false
    @Environment(\.settingsRowFrames) private var frames

    var body: some View {
        let frame = frames?.followed.frame ?? .zero
        Color.clear
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seen in
                let now = seen.offsetBy(dx: -screen.origin.x, dy: -screen.origin.y)
                guard frames?.followed.id == id, now.height > 0 else { return }
                if !left, let stands, abs(now.minY - stands.minY) < 0.5, abs(now.minX - stands.minX) < 0.5, abs(now.height - stands.height) < 0.5 { return }
                left = true
                moved(now)
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: id, initial: true) { frames?.follow(id) }
    }
}

/// Where a screen stands (global points), for what is asked of its rows' places in it. Not observed.
@MainActor
final class ScreenPlace {
    fileprivate var origin = CGPoint.zero

    /// The item [id] of [focus] in the screen, as it stands now.
    func frame(_ id: String, _ focus: FocusModel) -> CGRect? { focus.frameNow(AnyHashable(id))?.offsetBy(dx: -origin.x, dy: -origin.y) }
}

extension View {
    /// Tells [place] where this screen stands.
    func tells(_ place: ScreenPlace) -> some View {
        onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { place.origin = $0 }
    }

    /// The content of a settings list, inside its scroll view: the space its rows' frames are in (``SettingsRowFrames``).
    func settingsListContent() -> some View { modifier(SettingsListContent()) }
}

private struct SettingsListContent: ViewModifier {
    @Environment(\.settingsRowFrames) private var frames

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(SettingsListScroll.contentSpace))
            #if !os(tvOS)
            // Not on tvOS: the system's focus engine moves that scroll view too, and the list came to rest with its focused row out of view
            // The rows of the tab before leave the window after the new ones have come, in the same scroll view
            .nativeScroll { [weak frames] in if let scroll = $0 { frames?.glide.native = scroll } }
            #endif
    }
}

/// A settings list built over a few frames, first rows first (iPhone, iPad, Apple TV): the frame a tab's list appeared in made and
/// laid out every row of it at once, a frame of 50 to 150 ms on an iPad Pro (the Controls tab the longest), so the tab switch's
/// fade-through stuttered. The list shows its first row in the frame it appears in and, in each frame the display shows after it, as many more as
/// ``budget`` lets it make, until the screen is full; the rest waits until the turn of the tabs is over. Its rows are still hidden then (their
/// staggered entrance starts ``Motion/rowDelay`` after the list appears, at their places' times however late they are made:
/// ``View/entranceScope(lateAfterMs:anchored:closed:)``), so the player sees the same entrance; the focused row is always built. A Mac makes the
/// whole list at once. One built [ahead] gets a row in each step the player rests (``PlayerRest``).
@MainActor @Observable
final class PacedRows {
    /// How long one frame may make rows, milliseconds: what is left of a 120 Hz frame beside the turn itself.
    nonisolated static let budget = 4.0
    /// The rows after the focused one that iPhone Duo's display has room for.
    static let seen = 8

    /// How many rows are made; ``Int/max`` once all are (rows that come later, a switch turned on that shows more rows, are made at once).
    private var count: Int
    @ObservationIgnored let ahead: Bool
    /// iPhone Duo's other arrangement of a list: as many as may be seen of it come with the ones they were.
    @ObservationIgnored private let turned = DuoMotion.rebuilds
    /// What a row took last, milliseconds.
    private static var cost: Double?

    init(ahead: Bool = false) {
        self.ahead = ahead
        #if os(macOS)
        count = ahead ? 0 : .max
        #else
        count = ahead ? 0 : 1
        #endif
    }

    var whole: Bool { count == .max }

    /// How many of [total] rows are made now: also those through the one after the focused row at [through], asked for only while rows are missing: the finished
    /// list does not follow the focus.
    func built(total: Int, through: () -> Int?) -> Int {
        if count >= total { return total }
        // Nothing of it is asked for yet
        if count == 0 { return 0 }
        return min(total, max(count, through().map { $0 + 2 + (turned ? Self.seen : 0) } ?? 0))
    }

    /// The list is seen: its focused row is there from now on.
    func shows() { if count == 0 { count = 1 } }

    /// The rows the next frame makes if one took [cost] milliseconds last.
    nonisolated static func batch(cost: Double?) -> Int { cost.map { min(max(Int(budget / max($0, 0.1)), 1), 8) } ?? 1 }

    /// Makes the missing rows of [total]. [full]: those there are fill the screen; the others wait while the screen [holds] them back. [player]: nobody
    /// sees the list, which grows only while he rests; whoever shows it cancels this and grows it anew.
    func grow(total: Int, ahead player: PlayerRest?, full: () -> Bool, holds: () -> Bool) async {
        if let player {
            while count < total {
                guard (try? await Task.sleep(for: PlayerRest.step)) != nil, await player.wait() else { return }
                count += 1
            }
        } else if count < total {
            let display = DisplayFrames()
            defer { display.stop() }
            var frames = display.frames()?.makeAsyncIterator()
            while count < total, frames != nil {
                guard await frames?.next() != nil, !Task.isCancelled else { return }
                if full(), holds() { continue }
                let rows = min(Self.batch(cost: Self.cost), total - count), began = CACurrentMediaTime()
                count += rows
                // What the turn of the run loop took that made them
                MainTurn.ends { Self.cost = (CACurrentMediaTime() - began) * 1000 / Double(rows) }
            }
        }
        count = .max
    }
}

/// The end of this turn of the main run loop: SwiftUI's update and the commit are part of it.
@MainActor enum MainTurn {
    static func ends(_ then: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, .max) { _, _ in
            MainActor.assumeIsolated { then() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}

extension EnvironmentValues {
    /// The ``settingsListScroll(focus:contains:resetKey:fade:compact:reveal:)`` list around: its rows register their frames in its content.
    @Entry var settingsRowFrames: SettingsRowFrames?
}

extension View {
    /// The scrolling of a list of settings rows (`SettingRowList` and `rememberMarginBringIntoView` of DELOS for Android), on the
    /// `ScrollView` that holds them, its content marked with ``settingsListContent()``: the focused row is kept clear of the faded edges and only scrolls when it would leave
    /// them, on a critically damped spring (``SettingsScrollMotion``); the top and bottom edges fade alike ([fade],
    /// ``SettingsLayout/listFade(_:)``) only while rows continue behind them. [contains] says whether an id is one of the list's rows, [resetKey] scrolls it back to the top when it changes
    /// (another tab), [reveal] brings a row into view once its list is laid out (a result of the search). [frames], [seen]: of one of several lists
    /// that lie on each other, whose screen says which rows the controller reaches (``SettingsTabPages``).
    func settingsListScroll(
        focus: FocusModel, contains: @escaping (String) -> Bool, headed: Set<String> = [], resetKey: AnyHashable, fade: Double,
        compact: Bool, reveal: Binding<String?> = .constant(nil), frames: SettingsRowFrames? = nil, seen: (@MainActor () -> Bool)? = nil
    ) -> some View {
        modifier(SettingsListScroll(focus: focus, contains: contains, headed: headed, resetKey: resetKey, fade: fade, compact: compact, reveal: reveal, given: frames, seen: seen))
    }
}

/// Gives a settings list all the room it is offered without asking it. The stacks around a scroll view ask it for its size at several widths, and
/// it lays out every row at each of them, again for every row a growing list gets (``PacedRows``): most of a tab change's time.
struct SettingsListRoom: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

struct SettingsListScroll: ViewModifier {
    nonisolated static let contentSpace = "settings-list-content"
    /// The list among what travels between iPhone Duo's layouts (``DuoRoom``).
    static let room = "list"

    let focus: FocusModel
    let contains: (String) -> Bool
    /// The rows right under a heading, which stays in view with them.
    let headed: Set<String>
    let resetKey: AnyHashable
    let fade: Double
    let compact: Bool
    @Binding var reveal: String?
    let given: SettingsRowFrames?
    /// Nil: always.
    let seen: (@MainActor () -> Bool)?
    @State private var position = ScrollPosition(y: 0)
    @State private var state = ScrollState()
    @State private var own = SettingsRowFrames()
    @State private var travel = SettingsListTravel()
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.rowCarriesHelp) private var rowCarriesHelp
    @Environment(\.duo) private var duo
    @Environment(\.edgeBlur) private var edgeBlur

    private var frames: SettingsRowFrames { given ?? own }
    private var glide: ScrollGlide { frames.glide }
    /// How far from the list's ends a row may dissolve: the fade, the blur's reach inwards and the room a row's layer has.
    private var dissolves: Double { edgeBlur > 0 ? stage.px(fade + EdgeDissolve.focusRoom + EdgeDissolve.reach * edgeBlur) : 0 }

    /// Not observed: only the next move of the focus reads it.
    @MainActor private final class ScrollState {
        /// How high the list and its content are; where it stands the glide says (``ScrollGlide/asks``).
        var metrics = SettingsScrollMetrics()
        /// Where the list went last, and when: a new focus is judged against it while the list is on its way there, not against where the spring
        /// is now.
        var goal: Double? { didSet { set = .now } }
        private var set = ContinuousClock.now

        /// The offset a new focus is judged against, in a list that [glide] moves; a jump shows with the next layout.
        func heading(_ glide: ScrollGlide) -> Double {
            if let goal, glide.isGliding || .now - set < .milliseconds(100) { return goal }
            return glide.geometry.offset
        }
        /// The list follows the focused row while it opens; the player's own scroll ends it.
        var follows = false
        /// The focus has moved since the list appeared: until then it goes to its row at once, not on a glide.
        var moved = false
    }

    func body(content: Content) -> some View {
        // A row this list drew but no longer shows (another tab's, fading out or never reporting its leaving) is out of the
        // controller's reach: Down from the last row must not land on the tab before
        let _ = given == nil ? focus.setUnreachable { [frames, contains] id in
            guard let row = id as? String else { return false }
            return frames.frames[row] != nil && !contains(row)
        } : ()
        let _ = frames.bring = { bringIntoView($0, jumps: true) }
        let _ = frames.toTop = {
            state.goal = nil
            frames.scrolled = false
            if abs(glide.geometry.offset) > 0.5 { glide.jump(to: 0) }
        }
        let _ = frames.moved = duo == nil ? nil : { [state, focus] id in
            if state.follows, focus.focused == AnyHashable(id) { bringIntoView(id) }
        }
        SettingsListRoom { scrolling(content) }
    }

    private func scrolling(_ content: Content) -> some View {
        content
            .scrollGlide(glide, axis: .vertical, position: $position)
            // Where the list stands is told only where the rows' layout scrolls it (``DuoRows``): a player's scroll then costs nothing here
            .onScrollGeometryChange(for: SettingsScrollMetrics.self) { [rowCarriesHelp] geometry in
                SettingsScrollMetrics(offset: rowCarriesHelp ? geometry.contentOffset.y + geometry.contentInsets.top : 0,
                                      viewport: geometry.containerSize.height, content: geometry.contentSize.height)
            } action: { [state, frames] old, now in
                state.metrics = now
                if rowCarriesHelp { travel.report(now) }
                frames.shows(now.viewport)
                // iPhone Duo: the list has got its height, or its rows
                if duo != nil, state.follows, old.viewport != now.viewport || old.content != now.content, let id = focus.focused as? String, contains(id) {
                    if !state.moved { state.goal = nil }
                    bringIntoView(id)
                }
            }
            .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.y / SettingsRowFrames.step).rounded(.down)) } action: { [frames] _, _ in frames.look() }
            .onChange(of: dissolves, initial: true) { _, now in frames.fades(over: now) }
            .leavesFocusToItems()
            .scrollClipDisabled()
            // The top and bottom edges fade only while rows continue behind them, so the first and the last row's plate are
            // never dimmed; the mask reaches to the sides for the plate's glow
            .scrollEdgeFade(.vertical, FadeEdges(fade), travel: rowCarriesHelp ? travel : nil, room: duo == nil ? nil : Self.room)
            .environment(\.settingsRowFrames, frames)
            .environment(\.settingsListTravel, rowCarriesHelp ? travel : nil)
            // A row whose dissolve is switched on is not drawn for two or three frames: here rows move into the faded edge at every step
            .environment(\.dissolveStays, rowCarriesHelp && !DuoTravel.shared.travelling)
            .onDisappear {
                if given == nil { focus.setUnreachable(nil) }
                GpuFitRunner.shared.playerScrolls = false
            }
            // A list that opens on a row further down goes to it once the row stands open
            .onAppear {
                guard duo != nil else { return }
                state.follows = true
                // A list made whole at once (another pose's) was laid out before this: nothing more of it changes, so it goes there itself
                Task { if state.follows, let id = focus.focused as? String, contains(id) { bringIntoView(id) } }
            }
            .onFocusChange(focus) { now in
                // The pointer's move leaves the list where it is (``FocusModel/pointerMoved``)
                guard let id = now as? String, contains(id), !focus.pointerMoved else { return state.follows = false }
                state.follows = true
                state.moved = true
                bringIntoView(id, jumps: seen?() == false)
            }
            // The rows' layout moved the scroll view: SwiftUI's position learns it, else a later jump to the one it last had would do nothing
            .onChange(of: travel.distance) { position.scrollTo(y: travel.offset) }
            // The player scrolls (a finger, the trackpad, a wheel): a later focus is judged from where the list is then
            .onScrollPhaseChange { [state, frames] _, phase in
                let players = ScrollGlide.isPlayers(phase)
                GpuFitRunner.shared.playerScrolls = players
                if players { frames.scrolled = true; state.goal = nil; state.follows = false; travel.playerScrolls() }
            }
            .onChange(of: resetKey) { _, _ in
                state.goal = nil
                if rowCarriesHelp {
                    // The new list goes to its focused row as one that appears
                    state.moved = false
                    travel.leads = false
                }
                glide.jump(to: 0)
                // One that opens on a row further down (a subpage's entry, its page closed) is there before it has come in
                Task {
                    try? await Task.sleep(for: .milliseconds(30))
                    if let id = focus.focused as? String, contains(id) { bringIntoView(id, jumps: true) }
                }
            }
            .task(id: reveal) {
                guard let id = reveal else { return }
                // The rows of the tab are laid out a moment later
                try? await Task.sleep(for: .milliseconds(150))
                bringIntoView(id)
                reveal = nil
            }
    }

    /// Keeps the focused row inside the list with room for the faded edges, only when it would leave it.
    private func bringIntoView(_ id: String, jumps: Bool = false) {
        // Where the focused row opens, the rows' layout does it from the first move on (``DuoRows``)
        if rowCarriesHelp, state.moved, !jumps { return }
        let metrics = state.metrics
        guard let frame = frames.frames[id], metrics.viewport > 0 else { return }
        let scale = stage.scale
        let current = state.heading(glide)
        guard let next = SettingsScrollMotion.target(
            rowTop: frame.minY, rowBottom: frame.maxY, current: current, viewport: metrics.viewport, maxOffset: metrics.maxOffset,
            room: SettingsLayout.listRoom(compact) * scale, heading: headed.contains(id) ? SettingsLayout.headingRoom(compact) * scale : 0, opens: rowCarriesHelp)
        else { return }
        state.goal = next
        if jumps || reduced || (duo != nil && !state.moved) {
            glide.jump(to: next)
        } else {
            // One glide: a new focus while it runs retargets it and keeps its speed
            glide.glide(to: next, unit: scale)
        }
    }
}
