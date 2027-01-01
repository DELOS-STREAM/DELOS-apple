import SwiftUI

/// The frames of the rows of a settings list in its content, which the list reads when the focus moves (not observed: they change
/// with every scrolled frame).
@MainActor
final class SettingsRowFrames {
    private(set) var frames: [String: CGRect] = [:]
    /// A row got another frame (iPhone Duo: the focused row opens a moment after it has the focus).
    var moved: ((String) -> Void)?

    func place(_ id: String, _ frame: CGRect) {
        frames[id] = frame
        moved?(id)
    }
}

/// A settings list built over a few frames, first rows first (iPhone, iPad, Apple TV): the frame a tab's list appeared in made and
/// laid out every row of it at once, a frame of 50 to 150 ms on an iPad Pro (the Controls tab the longest), so the tab switch's
/// fade-through stuttered. The list shows ``first`` rows in the frame it appears in and ``perFrame`` more in each frame the display
/// shows after it. Its rows are still hidden then (their staggered entrance starts ``Motion/rowDelay`` after the list appears, at
/// their places' times however late they are made: ``View/entranceScope(lateAfterMs:anchored:)``), so the player sees the same
/// entrance; the focused row is always built. A Mac makes the whole list at once, as before.
@MainActor @Observable
final class PacedRows {
    /// The rows made in the frame a list appears in: the first rows on screen, which enter first.
    static let first = 4
    /// The rows added in each frame after it: about 3.5 ms each to make and lay out on an iPad Pro, one keeps a 120 Hz frame.
    static let perFrame = 1
    /// The rows after the focused one that iPhone Duo's display has room for.
    static let seen = 8

    /// The list being built and how many of its rows are; ``Int/max`` once all are (rows that come later, a switch turned on
    /// that shows more rows, are made at once).
    private var key: AnyHashable?
    private var count = 0
    @ObservationIgnored private let display = DisplayFrames()
    /// Which ``grow(_:total:)`` is the last one: a cancelled one ends after the next has begun.
    @ObservationIgnored private var turn = 0
    /// How many rows the list that is drawn now began with.
    @ObservationIgnored private var start = PacedRows.first

    /// How many of the [total] rows of the list [key] are built now: at least the first ``first`` and the rows through the
    /// focused one at [through], asked for only while rows are missing: the finished list does not follow the focus.
    func built(_ key: AnyHashable, total: Int, through: () -> Int?) -> Int {
        #if os(macOS)
        return total
        #else
        if self.key == key, count >= total { return total }
        // iPhone Duo's other arrangement of a list: as many as may be seen of it come with the ones they were
        let turns = self.key != key && DuoMotion.rebuilds
        let now = min(total, max(self.key == key ? count : Self.first, (through() ?? -1) + 1 + (turns ? Self.seen : 0)))
        start = turns ? now : Self.first
        return now
        #endif
    }

    /// Builds the list [key] of [total] rows, ``perFrame`` more in each frame the display shows, none while it [waits] (one built ahead of its
    /// opening, ``PlayerRest``).
    func grow(_ key: AnyHashable, total: Int, waits: () -> Bool = { false }) async {
        #if !os(macOS)
        self.key = key
        count = start
        turn += 1
        let mine = turn
        guard total > count, let frames = display.frames() else {
            count = .max
            return
        }
        for await _ in frames {
            while waits(), !Task.isCancelled { try? await Task.sleep(for: PlayerRest.step) }
            guard !Task.isCancelled, mine == turn else { break }
            if count + Self.perFrame >= total {
                count = .max
                break
            }
            count += Self.perFrame
        }
        // Another list builds on this clock already (iPhone Duo in another pose): its frames go on
        if mine == turn { display.stop() }
        #endif
    }

    /// The lists on screen: iPhone Duo turned or half folded shows another list for a moment beside the one that leaves.
    @ObservationIgnored private var lists = 0

    func enter() { lists += 1 }

    /// The list left the screen (the search opened over it): drawn again, it is built anew, over a few frames. Not while another list took its
    /// place: that one is being built already.
    func leave() {
        lists = max(lists - 1, 0)
        if lists == 0, !DuoMotion.rebuilds { key = nil }
    }
}

extension EnvironmentValues {
    /// Where the rows of a ``settingsListScroll(focus:contains:resetKey:fade:compact:reveal:)`` list report their frames
    /// in the list's content (see ``View/reportsRowFrame(_:)``).
    @Entry var settingsRowFrames: SettingsRowFrames?
}

extension View {
    /// Reports the frame of the row [id] in the content of the surrounding settings list (the content must be marked with
    /// ``SettingsListScroll/contentSpace``).
    func reportsRowFrame(_ id: String) -> some View { modifier(ReportsRowFrame(id: id)) }

    /// The scrolling of a list of settings rows (`SettingRowList` and `rememberMarginBringIntoView` of DELOS for Android), on the
    /// `ScrollView` that holds them: the focused row is kept clear of the faded edges and only scrolls when it would leave
    /// them, on a critically damped spring (``SettingsScrollMotion``); the top and bottom edges fade alike ([fade],
    /// ``SettingsLayout/listFade(_:)``) only while rows continue behind them. [contains] says whether an id is one of the list's rows, [resetKey] scrolls it back to the top when it changes
    /// (another tab), [reveal] brings a row into view once its list is laid out (a result of the search).
    func settingsListScroll(
        focus: FocusModel, contains: @escaping (String) -> Bool, headed: Set<String> = [], resetKey: AnyHashable, fade: Double,
        compact: Bool, reveal: Binding<String?> = .constant(nil)
    ) -> some View {
        modifier(SettingsListScroll(focus: focus, contains: contains, headed: headed, resetKey: resetKey, fade: fade, compact: compact, reveal: reveal))
    }
}

private struct ReportsRowFrame: ViewModifier {
    let id: String
    @Environment(\.settingsRowFrames) private var sink

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SettingsListScroll.contentSpace)) } action: { sink?.place(id, $0) }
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
    @State private var position = ScrollPosition(y: 0)
    @State private var glide = ScrollGlide()
    @State private var state = ScrollState()
    @State private var frames = SettingsRowFrames()
    @State private var travel = SettingsListTravel()
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.rowCarriesHelp) private var rowCarriesHelp
    @Environment(\.duo) private var duo

    /// Not observed: it changes at every frame of a scroll and only the next move of the focus reads it. As the view's state it had the
    /// interface updated a second time in each of those frames.
    private final class ScrollState {
        var metrics = SettingsScrollMetrics()
        /// Where the list is scrolling to (nil: at rest): a new focus is judged against it, not against where the spring is now.
        var goal: Double?
        /// The list follows the focused row while it opens; the player's own scroll ends it.
        var follows = false
        /// The focus has moved since the list appeared: until then it goes to its row at once, not on a glide.
        var moved = false
    }

    func body(content: Content) -> some View {
        // A row this list drew but no longer shows (another tab's, fading out or never reporting its leaving) is out of the
        // controller's reach: Down from the last row must not land on the tab before
        let _ = focus.setUnreachable { [frames, contains] id in
            guard let row = id as? String else { return false }
            return frames.frames[row] != nil && !contains(row)
        }
        let _ = frames.moved = duo == nil ? nil : { [state, focus] id in
            if state.follows, focus.focused == AnyHashable(id) { bringIntoView(id) }
        }
        SettingsListRoom { scrolling(content) }
    }

    private func scrolling(_ content: Content) -> some View {
        content
            .scrollGlide(glide, axis: .vertical, position: $position)
            .onScrollGeometryChange(for: SettingsScrollMetrics.self) { geometry in
                SettingsScrollMetrics(offset: geometry.contentOffset.y + geometry.contentInsets.top, viewport: geometry.containerSize.height, content: geometry.contentSize.height)
            } action: { [state] old, now in
                state.metrics = now
                if rowCarriesHelp { travel.report(now) }
                if let goal = state.goal, abs(goal - now.offset) < 1 { state.goal = nil }
                // iPhone Duo: the list has got its height, or its rows
                if duo != nil, state.follows, old.viewport != now.viewport || old.content != now.content, let id = focus.focused as? String, contains(id) {
                    if !state.moved { state.goal = nil }
                    bringIntoView(id)
                }
            }
            .leavesFocusToItems()
            .scrollClipDisabled()
            // The top and bottom edges fade only while rows continue behind them, so the first and the last row's plate are
            // never dimmed; the mask reaches to the sides for the plate's glow
            .scrollEdgeFade(.vertical, FadeEdges(fade), travel: rowCarriesHelp ? travel : nil, room: duo == nil ? nil : Self.room)
            .environment(\.settingsRowFrames, frames)
            .environment(\.settingsListTravel, rowCarriesHelp ? travel : nil)
            // A row whose dissolve is switched on is not drawn for two or three frames: here rows move into the faded edge at every step
            .environment(\.dissolveStays, rowCarriesHelp && !DuoTravel.shared.travelling)
            .onDisappear { focus.setUnreachable(nil) }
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
                bringIntoView(id)
            }
            // The rows' layout moved the scroll view: SwiftUI's position learns it, else a later jump to the one it last had would do nothing
            .onChange(of: travel.distance) { position.scrollTo(y: travel.offset) }
            // The player scrolls (a finger, the trackpad, a wheel): a later focus is judged from where the list is then
            .onScrollPhaseChange { [state] _, phase in if ScrollGlide.isPlayers(phase) { state.goal = nil; state.follows = false; travel.playerScrolls() } }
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
        let current = state.goal ?? metrics.offset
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
