import DelosInput
import Observation
import SwiftUI

/// A direction of focus movement.
public enum FocusDirection: Sendable {
    case up, down, left, right
}

/// Android's `RowFirst.kt` candidate, beam and weighted-distance search. Vertical moves resolve the hit's row to its
/// remembered item or its first visible left edge. Horizontal moves use Compose's ordinary 2-D search.
public enum FocusGeometry {
    public static func next<ID: Hashable>(
        from current: CGRect, direction: FocusDirection, candidates: [ID: CGRect], clips: [ID: CGRect] = [:],
        remembered: ID? = nil, grids: Set<ID> = []
    ) -> ID? {
        guard let hit = nearest(from: current, direction: direction, candidates: candidates) else { return nil }
        guard direction == .up || direction == .down, !grids.contains(hit), let band = candidates[hit] else { return hit }
        return rowStart(of: hit, band: band, from: current, direction: direction, candidates: candidates,
                        clips: clips, remembered: remembered, grids: grids)
    }

    /// The row-first resolution of Android's `RowFirst.resolve`, excluding grid items from ordinary rows.
    static func rowStart<ID: Hashable>(
        of hit: ID, band: CGRect, from current: CGRect, direction: FocusDirection, candidates: [ID: CGRect],
        clips: [ID: CGRect] = [:], remembered: ID? = nil, grids: Set<ID> = []
    ) -> ID {
        func inRow(_ id: ID, _ frame: CGRect) -> Bool {
            !grids.contains(id) && frame.midY >= band.minY && frame.midY <= band.maxY
                && measure(frame, from: current, direction) != nil
        }
        if let remembered, let frame = candidates[remembered], inRow(remembered, frame) { return remembered }
        var first: (id: ID, frame: CGRect)?
        for (id, frame) in candidates where inRow(id, frame) && leftEdgeShown(frame, clip: clips[id]) {
            if let first {
                let offset = abs(frame.midY - band.midY), bestOffset = abs(first.frame.midY - band.midY)
                if frame.minX > first.frame.minX
                    || (frame.minX == first.frame.minX && (offset > bestOffset || (offset == bestOffset && "\(id)" >= "\(first.id)"))) { continue }
            }
            first = (id, frame)
        }
        return first?.id ?? hit
    }

    /// Android's `RowNavigation.leftEdgeShown`: clipping by the row matters, not just the window's origin.
    static func leftEdgeShown(_ frame: CGRect, clip: CGRect?) -> Bool {
        guard let clip else { return frame.minX >= 0 }
        let shown = frame.intersection(clip)
        if !shown.isNull, shown.width > 0, shown.height > 0 { return max(0, shown.minX) <= frame.minX + 1 }
        return frame.minX >= 0 && frame.minX < clip.maxX
    }

    static func nearest<ID: Hashable>(from current: CGRect, direction: FocusDirection, candidates: [ID: CGRect]) -> ID? {
        var best: (id: ID, frame: CGRect, weight: CGFloat)?
        for (id, frame) in candidates {
            guard let (major, minor, _) = measure(frame, from: current, direction) else { continue }
            // Android truncates distances to whole pixels before applying the weight.
            let a = major.rounded(.towardZero), b = minor.rounded(.towardZero)
            let weight = 13 * a * a + b * b
            if let best {
                if beamBeats(best.frame, frame, from: current, direction: direction) { continue }
                if !beamBeats(frame, best.frame, from: current, direction: direction),
                   weight > best.weight || (weight == best.weight && "\(id)" >= "\(best.id)") { continue }
            }
            best = (id, frame, weight)
        }
        return best?.id
    }

    /// Compose's beam preference, including Android's `jAhead` and `jFar` checks for vertical moves.
    private static func beamBeats(_ i: CGRect, _ j: CGRect, from current: CGRect, direction: FocusDirection) -> Bool {
        guard let a = measure(i, from: current, direction), let b = measure(j, from: current, direction),
              a.inBeam, !b.inBeam else { return false }
        switch direction {
        case .left, .right: return true
        case .down:
            let jAhead = current.maxY <= j.minY
            return !jAhead || a.major < max(1, j.maxY - current.maxY)
        case .up:
            let jAhead = current.minY >= j.maxY
            return !jAhead || a.major < max(1, current.minY - j.minY)
        }
    }

    private static func measure(_ frame: CGRect, from current: CGRect, _ direction: FocusDirection)
        -> (major: CGFloat, minor: CGFloat, inBeam: Bool)?
    {
        switch direction {
        case .right:
            guard (current.minX < frame.minX || current.maxX <= frame.minX), current.maxX < frame.maxX else { return nil }
            return (max(frame.minX - current.maxX, 0), abs(frame.midY - current.midY),
                    frame.maxY > current.minY && frame.minY < current.maxY)
        case .left:
            guard (current.maxX > frame.maxX || current.minX >= frame.maxX), current.minX > frame.minX else { return nil }
            return (max(current.minX - frame.maxX, 0), abs(frame.midY - current.midY),
                    frame.maxY > current.minY && frame.minY < current.maxY)
        case .down:
            guard (current.minY < frame.minY || current.maxY <= frame.minY), current.maxY < frame.maxY else { return nil }
            return (max(frame.minY - current.maxY, 0), abs(frame.midX - current.midX),
                    frame.maxX > current.minX && frame.minX < current.maxX)
        case .up:
            guard (current.maxY > frame.maxY || current.minY >= frame.maxY), current.minY > frame.minY else { return nil }
            return (max(current.minY - frame.maxY, 0), abs(frame.midX - current.midX),
                    frame.maxX > current.minX && frame.minX < current.maxX)
        }
    }
}

extension FocusGeometry {
    /// The candidate nearest to [rect] (by the distance of the centers), or without a rect the first in reading order: the
    /// top one, the leftmost of those at the same height. Ties go to the smaller id, so the result never depends on the
    /// order a dictionary hands its keys out.
    public static func fallback<ID: Hashable>(near rect: CGRect?, candidates: [ID: CGRect]) -> ID? {
        func key(_ pair: (key: ID, value: CGRect)) -> (Double, Double, String) {
            if let rect {
                let dx = pair.value.midX - rect.midX, dy = pair.value.midY - rect.midY
                return (Double(dx * dx + dy * dy), Double(pair.value.minY), "\(pair.key)")
            }
            return (Double(pair.value.minY.rounded()), Double(pair.value.minX), "\(pair.key)")
        }
        return candidates.min { a, b in
            let (ka, kb) = (key(a), key(b))
            return ka < kb
        }?.key
    }

    /// The candidate under the pointer at [point] (global points): of those whose frame holds it, the smallest (an item laid
    /// over a bigger one is the one seen), ties to the smaller id. Nil over no item.
    public static func item<ID: Hashable>(at point: CGPoint, candidates: [ID: CGRect]) -> ID? {
        candidates.filter { $0.value.contains(point) }.min { a, b in
            let (sa, sb) = (a.value.width * a.value.height, b.value.width * b.value.height)
            return sa != sb ? sa < sb : "\(a.key)" < "\(b.key)"
        }?.key
    }
}

/// The focus of one screen on iPhone, iPad and Mac, where a game controller does not move SwiftUI's focus: the items
/// report their frames, ``MenuInput`` reports commands, and the model moves the focus with ``FocusGeometry``.
/// On tvOS the system focus engine is used instead (``FocusItem``).
@MainActor
@Observable
public final class FocusModel {
    /// The focused item. A view that reads it is redrawn at every move of the focus; an item asks ``isFocused(_:)`` instead.
    public private(set) var focused: AnyHashable?
    /// The frames as registered: global points, or the content space of the anchored row the item is in (``spaces``).
    @ObservationIgnored private var placed: [AnyHashable: CGRect] = [:]
    /// The anchored row or the settings list of each item that registers in its content space (``FocusSpace/origin``): its frame does not
    /// change while the content scrolls, so the items report nothing per frame of a glide (#102) or of a finger's scroll.
    @ObservationIgnored private var spaces: [AnyHashable: any FocusSpace] = [:]
    @ObservationIgnored private var actions: [AnyHashable: @MainActor () -> Void] = [:]
    @ObservationIgnored private var moves: [AnyHashable: [FocusDirection: AnyHashable]] = [:]
    /// Moves set apart from the items' own (``link(_:_:to:)``).
    @ObservationIgnored private var links: [AnyHashable: [FocusDirection: AnyHashable]] = [:]
    @ObservationIgnored private var menus: [AnyHashable: @MainActor () -> ContextMenu?] = [:]
    @ObservationIgnored private var cues: [AnyHashable: Cue?] = [:]
    @ObservationIgnored private var flags: [AnyHashable: FocusFlag] = [:]
    /// The restoring group of each item that is in one (``restoreFocus(in:items:)``) and the item of each group that had the
    /// focus last.
    @ObservationIgnored private var groups: [AnyHashable: AnyHashable] = [:]
    @ObservationIgnored private var lastInGroup: [AnyHashable: AnyHashable] = [:]
    /// The items of the 2-D grids (``keepColumn(in:items:)``) and the grid each is in.
    @ObservationIgnored private var grids: [AnyHashable: AnyHashable] = [:]
    @ObservationIgnored private var remembered: (id: AnyHashable, direction: FocusDirection)?
    @ObservationIgnored private var placedClips: [AnyHashable: CGRect] = [:]
    @ObservationIgnored private var gridItems: Set<AnyHashable> = []
    /// The drawings of each item that are on screen, with the frame each reported (``FocusItem``'s ``FocusOwner``). Two can
    /// be there at once under one id: a rebuilt list's new row appears before the old one goes, and a column that may scroll
    /// (``CenterColumn``) lays its content out twice. The item stays registered until its last drawing goes.
    @ObservationIgnored private var owners: [AnyHashable: [ObjectIdentifier: Drawing]] = [:]

    /// All that one drawing of an item registered: when another drawing of it leaves, this one counts whole, not its frame alone.
    private struct Drawing {
        var frame: CGRect, clip: CGRect?, row: (any FocusSpace)?
        var moves: [FocusDirection: AnyHashable], menu: (@MainActor () -> ContextMenu?)?, cue: Cue?
        var action: @MainActor () -> Void
    }
    /// Whether the pointer made the last move of the focus (``point(to:)``). The item is under the pointer, where it is: no
    /// scroll view follows that move (docs/ARCHITECTURE.md, "Pointer"), so the trackpad's or the wheel's own scroll is the
    /// only one and a hover never runs a row away under the pointer. Every scroll that follows the focus asks it first.
    @ObservationIgnored private(set) var pointerMoved = false
    /// Another screen is on top of this one's (``Navigator``): its items leave with the screen transition, and the focus
    /// must stay where it was for the way back instead of falling to a neighbour that is still fading out (a cover two to
    /// the right of the game left for Settings, because the top navigation's items had gone first).
    @ObservationIgnored var parked = false {
        didSet {
            guard oldValue, !parked else { return }
            // tvOS: a screen that stayed (``KeptScreen``) has its item there at once, and the system's focus first lands on any other
            returnedSince = .now
            // The screen's items register again as it comes back: asked once its entrance has settled
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(ScreenMotion.enter))
                guard let self, !parked else { return }
                returnFocus()
            }
        }
    }
    /// Where the focused item was when it left while the screen was parked (``unregister(_:)``).
    @ObservationIgnored private var departed: CGRect?
    /// The item with the system focus (tvOS), nil: none of this model's.
    @ObservationIgnored var systemFocused: AnyHashable?
    /// tvOS: whether the system focus has to be put on the focused item by its focus engine. Not while the item has it already: asked to
    /// look for the default focus then, the engine leaves it for the first row of the list (closing a row's list of values or the
    /// settings search moved the focus there).
    var needsSystemFocus: Bool { focused == nil || systemFocused != focused }
    /// The screen comes back from under another one: its focus is the item it had, not a first one.
    var returning: Bool { departed != nil }

    /// The screen is on top again (after a launch, a stream or a screen above it): the focused item keeps the focus; when it
    /// left meanwhile (the started game's cover left the row during the stream), the item nearest to where it was takes it,
    /// so the controller is never left without a focus (Android `FocusTracker.returnFocus`, ShellState.kt:306-313).
    func returnFocus() {
        guard let focused, frames[focused] == nil else { departed = nil; return }
        guard let next = fallback(near: departed) else { return }
        departed = nil
        move(to: next)
    }

    public init(initial: AnyHashable? = nil) {
        focused = initial
    }

    public func focus(_ id: AnyHashable) {
        watchingForFirst = false
        awaitedSince = frames[id] == nil ? .now : nil
        move(to: id)
    }

    /// When the focus was given to an item that was not on screen yet (another tab's first row); nil once the system's focus is on it.
    @ObservationIgnored private var awaitedSince: ContinuousClock.Instant?
    /// When the screen was shown again (``parked``); nil once the system's focus is on its item.
    @ObservationIgnored private var returnedSince: ContinuousClock.Instant?
    /// How long the focus waits for the system's to come to that item before it follows the system's.
    static let arrival: Duration = .seconds(1)

    /// Whether the system's focus is still on its way to the focused item. tvOS moves it as soon as the item that had it leaves, to a tab
    /// above the list, and once more shortly after the new item appeared: neither is a press of the player's (DELOS-apple#107).
    func awaitsSystemFocus(now: ContinuousClock.Instant = .now) -> Bool {
        [awaitedSince, returnedSince].contains { $0.map { now - $0 < Self.arrival } ?? false }
    }

    /// The system's focus came to [id].
    func systemFocusArrived(at id: AnyHashable) {
        if id == focused { (awaitedSince, returnedSince) = (nil, nil) }
    }

    /// The pointer moved over [id] or clicked it: it takes the focus where it is, and nothing scrolls for that move
    /// (``pointerMoved``).
    func point(to id: AnyHashable) {
        watchingForFirst = false
        move(to: id, byPointer: true)
    }

    /// Whether [id] has the focus. Observes only that item's own state: a move of the focus redraws the item that loses it
    /// and the one that gains it, not every item of the screen (a row of covers re-evaluated as a whole at every step of a
    /// held arrow costs the frames of its scroll).
    func isFocused(_ id: AnyHashable) -> Bool {
        if let flag = flags[id] { return flag.on }
        // The stored value, unobserved: the asking view must not depend on every move of the focus
        let flag = FocusFlag(on: _focused == id)
        flags[id] = flag
        return flag.on
    }

    /// Moves the focus to [id]; nothing changes, and nothing is redrawn, when it is there already. [byPointer]: the
    /// pointer's move (``pointerMoved``); every other move is followed by its scroll view.
    private func move(to id: AnyHashable?, byPointer: Bool = false) {
        guard focused != id else { return }
        pointerMoved = byPointer
        if let old = focused { flags[old]?.on = false }
        focused = id
        if let id {
            flags[id]?.on = true
            if let group = groups[id] { lastInGroup[group] = id }
        }
    }

    /// Makes [items] a group that gives the focus back to the item of it that had the focus last whenever the focus enters
    /// it from outside by a direction (the library row: Down from the top navigation returns to the cover the focus went
    /// up from, not to the cover under the button). Calling it again replaces the group's items. [entry]: the item the focus
    /// enters on while none of the group's items has had it yet (a TV's tab row: its first tab, Android's row-first rule).
    func restoreFocus(in group: AnyHashable, items: [AnyHashable], entry: AnyHashable? = nil) {
        groups = groups.filter { $0.value != group }
        for item in items { groups[item] = group }
        if let focused, groups[focused] == group {
            lastInGroup[group] = focused
        } else if let entry, groups[entry] == group, lastInGroup[group].map({ groups[$0] != group }) ?? true {
            lastInGroup[group] = entry
        }
    }

    /// Where a move of the focus from [from] to [target] lands: the last focused item of [target]'s restoring group when the
    /// move enters that group from outside and that item is still there, else [target].
    func restored(_ target: AnyHashable, from: AnyHashable?) -> AnyHashable {
        guard let group = groups[target], from.flatMap({ groups[$0] }) != group, let last = lastInGroup[group],
              last != target, groups[last] == group, frames[last] != nil else { return target }
        return last
    }

    /// Makes [items] a 2-D grid (the artwork tiles, the avatars, a keyboard's keys): Up and Down inside it keep the column
    /// instead of landing on the first item of the next row (docs/ENGINEERING_RULES.md, "A new row starts at its first
    /// item"). Calling it again replaces the grid's items.
    func keepColumn(in grid: AnyHashable, items: [AnyHashable]) {
        grids = grids.filter { $0.value != grid }
        for item in items { grids[item] = grid }
        gridItems = Set(grids.keys)
    }

    /// [direction] from [item] leads to [target] from now on (nil: wherever its own moves or the geometry say), before the item's own
    /// moves: for a target that changes with every move of the focus (the row the focus went up to the search circle from), which the
    /// item then need not be drawn again for.
    func link(_ item: AnyHashable, _ direction: FocusDirection, to target: AnyHashable?) {
        links[item, default: [:]][direction] = target
    }

    /// The item a direction leads to from [item] in a list that makes only the rows around its view (the settings search's results), also
    /// while the list has yet to scroll there; nil: not its concern. A step to a row that is not made yet waits: the nearest item that
    /// way would be outside the list.
    @ObservationIgnored var nextRow: ((_ item: AnyHashable, _ direction: FocusDirection) -> AnyHashable?)?

    /// Asked before a direction moves the focus away from [item]: nil, it moves as always; true, the screen brings it on itself, later (the
    /// library takes its row round to the other end first, ``GameLibrary``); false, nothing moves.
    @ObservationIgnored var carry: ((_ item: AnyHashable, _ direction: FocusDirection) -> Bool?)?

    /// While set, the focus is on the first item in reading order of those registered so far (``focusFirstItem()``).
    @ObservationIgnored private var watchingForFirst = false

    /// The screen has nothing the first focus it was opened with could be (an empty or loading library): until the player moves
    /// the focus, or the screen focuses an item itself, the focus is on the first registered item in reading order. It follows
    /// the items as they register, so the answer does not depend on which one the layout reported first.
    func focusFirstItem() {
        watchingForFirst = true
        if let first = fallback(near: nil) { move(to: first) }
    }

    /// - Parameters:
    ///   - moves: where a direction leads from this item instead of the nearest item that way (a grid whose rows
    ///     continue in the next row).
    ///   - menu: the item's context menu, built when it opens.
    ///   - row: the anchored row or the list whose content space [frame] is in (its viewport is the clip); nil: [frame] is global.
    func register(
        _ id: AnyHashable, frame: CGRect, moves: [FocusDirection: AnyHashable] = [:], menu: (@MainActor () -> ContextMenu?)? = nil,
        cue: Cue? = .select, clip: CGRect? = nil, owner: ObjectIdentifier? = nil, row: (any FocusSpace)? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        if let owner { owners[id, default: [:]][owner] = Drawing(frame: frame, clip: clip, row: row, moves: moves, menu: menu, cue: cue, action: action) }
        placed[id] = frame
        spaces[id] = row
        actions[id] = action
        cues[id] = cue
        self.moves[id] = moves
        menus[id] = menu
        placedClips[id] = clip
        row?.placed(id, frame)
        if watchingForFirst, let first = fallback(near: nil) {
            move(to: first)
        } else if focused == nil {
            move(to: id)
        }
    }

    /// [id] was drawn again: A, its cue, its context menu and its D-pad exits are the ones of this drawing, not of the last
    /// time its frame moved (a settings row's A flips the value it shows now and knows whether it is switched on now). The
    /// frame is reported apart (``register(_:frame:moves:menu:cue:clip:action:)``), only when it changes.
    func refresh(
        _ id: AnyHashable, moves: [FocusDirection: AnyHashable], menu: (@MainActor () -> ContextMenu?)?, cue: Cue?,
        owner: ObjectIdentifier? = nil, action: @escaping @MainActor () -> Void
    ) {
        guard placed[id] != nil else { return }
        if let owner, var drawing = owners[id]?[owner] {
            (drawing.moves, drawing.menu, drawing.cue, drawing.action) = (moves, menu, cue, action)
            owners[id]?[owner] = drawing
        }
        actions[id] = action
        cues[id] = cue
        self.moves[id] = moves
        menus[id] = menu
    }

    /// The drawing [owner] of [id] went away (nil: the item itself). Another drawing of it still on screen keeps it registered
    /// as that drawing has it: an old row leaving after its rebuilt one had come must not take the new one out of reach.
    func unregister(_ id: AnyHashable, owner: ObjectIdentifier? = nil) {
        if let owner, var drawings = owners[id] {
            drawings[owner] = nil
            if let other = drawings.first?.value {
                owners[id] = drawings
                placed[id] = other.frame
                spaces[id] = other.row
                placedClips[id] = other.clip
                moves[id] = other.moves
                menus[id] = other.menu
                cues[id] = other.cue
                actions[id] = other.action
                return
            }
        }
        owners[id] = nil
        let last = frame(id)
        placed[id] = nil
        spaces[id] = nil
        actions[id] = nil
        moves[id] = nil
        menus[id] = nil
        cues[id] = nil
        placedClips[id] = nil
        if remembered?.id == id { remembered = nil }
        guard focused == id else { return }
        if parked { departed = last }
        // A screen that leaves unregisters all its items one after the other: its focus must stay on the item it had, for
        // the way back. So the focus moves on only if other items are still there once the layout has settled.
        Task { [weak self] in
            // iPhone Duo bends or closes: the same item comes back in the other layout a few frames later
            var tries = 0
            while DuoDevice.shared.settling, tries < 10, self?.placed[id] == nil {
                tries += 1
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self, !parked, focused == id, placed[id] == nil, let next = fallback(near: last) else { return }
            move(to: next)
        }
    }

    /// The item the focus falls to when the one it names is not there (the screen's first item is still being loaded, or the
    /// focused item was removed): the registered item nearest to [rect], else the first in reading order. Never an arbitrary
    /// one: the same screen gives the same answer every time.
    func fallback(near rect: CGRect?) -> AnyHashable? {
        FocusGeometry.fallback(near: rect, candidates: reachableFrames).map { AnyHashable($0) }
    }

    /// The items that are registered and where they are (global points): what the navigation audit's tests walk.
    var registeredFrames: [AnyHashable: CGRect] { frames }

    /// Where [id] is now, global points: ``frame(_:)``, for the overview's flight.
    func frameNow(_ id: AnyHashable) -> CGRect? { frame(id) }

    /// Where [id] is now, global points (an anchored row's item: its place in the row's content, moved by where the content is).
    private func frame(_ id: AnyHashable) -> CGRect? {
        guard let frame = placed[id] else { return nil }
        guard let row = spaces[id] else { return frame }
        return frame.offsetBy(dx: row.origin.x, dy: row.origin.y)
    }

    /// Every registered item where it is now, global points.
    private var frames: [AnyHashable: CGRect] {
        guard !spaces.isEmpty else { return placed }
        return Dictionary(uniqueKeysWithValues: placed.keys.compactMap { id in frame(id).map { (id, $0) } })
    }

    /// The scroll viewport of each registered item inside one, global points.
    private var clips: [AnyHashable: CGRect] {
        guard !spaces.isEmpty else { return placedClips }
        var clips = placedClips
        for (id, row) in spaces { clips[id] = row.viewport }
        return clips
    }

    /// Registered items a list no longer shows (``setUnreachable(_:)``): the rows of a settings tab switched away from stay
    /// registered while they fade out, and a drawing may not report its leaving at all, but the controller never lands on them.
    @ObservationIgnored private var unreachable: (@MainActor (AnyHashable) -> Bool)?

    /// The list on screen names the items that are not its current ones ([test]; nil: none).
    func setUnreachable(_ test: (@MainActor (AnyHashable) -> Bool)?) { unreachable = test }

    /// Whether the pointer over [id] may focus it. AppKit tells every view of the pointer that is under it, seen or not: not a screen that is parked,
    /// nor the rows of a settings tab that is not shown.
    func takesPointer(_ id: AnyHashable) -> Bool { !parked && unreachable?(id) != true }

    /// The registered items the focus may move to.
    var reachableFrames: [AnyHashable: CGRect] {
        guard let unreachable else { return frames }
        return frames.filter { !unreachable($0.key) }
    }
    /// The scroll viewports the registered items lie in (global points), for the items inside one.
    var registeredClips: [AnyHashable: CGRect] { clips }

    /// The cue of A on the focused item (``FocusItem/init(id:model:moves:clickCue:action:tap:content:)``): SELECT unless
    /// the item names another or none. Whoever routes A plays it with ``Feedback/activate(_:_:)``.
    var acceptCue: Cue? {
        guard let focused, let cue = cues[focused] else { return .select }
        return cue
    }

    /// Whether the focused item has a context menu (the hint bar's options hint). Reads ``focused``, so a view that asks is
    /// redrawn when the focus moves.
    var focusedHasMenu: Bool {
        guard let focused else { return false }
        return menus[focused] != nil
    }

    /// The focused item's context menu and its frame (global points); nil when it has none.
    func contextMenu() -> (ContextMenu, CGRect)? {
        guard let focused, let frame = frame(focused), let menu = menus[focused]?() else { return nil }
        return (menu, frame)
    }

    /// The item under the pointer at [point] (global points) and its frame; nil over none (``FocusGeometry/item(at:candidates:)``).
    func item(at point: CGPoint) -> (id: AnyHashable, frame: CGRect)? {
        guard let id = FocusGeometry.item(at: point, candidates: reachableFrames), let frame = frame(id) else { return nil }
        return (id, frame)
    }

    /// Whether [id] registered a context menu (it may still build none when it opens).
    func hasMenu(_ id: AnyHashable) -> Bool { menus[id] != nil }

    /// Waits until [id]'s frame stops moving (the focus scrolled it into view: the library row glides the focused cover to
    /// its place), at most [limit]; a menu opened at once would stand where the item was before the scroll.
    func settled(_ id: AnyHashable, limit: Duration = .milliseconds(900)) async {
        let clock = ContinuousClock(), end = clock.now + limit
        var last = frame(id), still = 0
        while clock.now < end, still < 4 {
            try? await Task.sleep(for: .milliseconds(16))
            let now = frame(id)
            still = now == last ? still + 1 : 0
            last = now
        }
    }

    /// Handles a command: moves the focus or activates the focused item. Returns false when nothing happened.
    @discardableResult
    public func handle(_ command: MenuCommand) -> Bool {
        let direction: FocusDirection
        switch command {
        case .up: direction = .up
        case .down: direction = .down
        case .left: direction = .left
        case .right: direction = .right
        case .accept:
            guard let focused, let action = actions[focused] else { return false }
            action()
            return true
        case .back, .previousTab, .nextTab, .previousSubTab, .nextSubTab, .menu, .options, .toastAction, .mute:
            return false
        }
        watchingForFirst = false
        guard let focused, let current = frame(focused) else {
            move(to: fallback(near: nil))
            return self.focused != nil
        }
        if let carried = carry?(focused, direction) { return carried }
        let row = nextRow?(focused, direction)
        if let row, placed[row] == nil { return true }
        if let target = links[focused]?[direction] ?? moves[focused]?[direction] ?? row, placed[target] != nil, unreachable?(target) != true {
            move(to: target)
            if direction == .up || direction == .down {
                remembered = (focused, direction == .up ? .down : .up)
            }
            return true
        }
        let memo = remembered.flatMap { $0.direction == direction ? $0.id : nil }
        guard let next = FocusGeometry.next(
            from: current, direction: direction, candidates: reachableFrames, clips: clips, remembered: memo, grids: gridItems
        ) else { return false }
        move(to: restored(next, from: focused))
        if direction == .up || direction == .down {
            remembered = (focused, direction == .up ? .down : .up)
        }
        return true
    }
}

/// Whether one item has the focus (``FocusModel/isFocused(_:)``).
@MainActor
@Observable
private final class FocusFlag {
    var on: Bool

    init(on: Bool) {
        self.on = on
    }
}

extension EnvironmentValues {
    /// True for a moment after the item was activated (``Motion/pressHold``): it squeezes to ``Motion/pressScale``.
    @Entry var pressed = false
    /// Whether the ``FocusModel`` has its focus on the ``FocusItem`` around, also while the system's is on its way (tvOS); nil outside of one.
    @Entry var itemFocused: Bool?
}

/// What a scroll view that follows the focus gives its items: ``FocusItem`` asks for itself to be brought into view when
/// it gains the focus (a controller or the Siri Remote moves the focus; a custom focus does not scroll on its own), with its
/// frame in the global space when it has been laid out.
@MainActor
final class FocusReveal {
    /// [anchor]: ``anchor`` at that moment.
    typealias Scroll = (_ id: AnyHashable, _ frame: CGRect?, _ anchor: Double?, _ animated: Bool) -> Void
    var scrollTo: Scroll?
    /// ``FocusScroll/anchor`` as the layout has it now (it changes with iPhone Duo's pose).
    var anchor: Double?
    private var pending: AnyHashable?
    /// The middle of the item last centred and the length of the content, from the content's start: while iPhone Duo's pose gives the scroll
    /// view another length, the item stays in its middle in every frame.
    var middle: (item: Double, content: Double)?
    /// The item last brought into view and where it is laid out now: when the viewport changes its length (the keyboard
    /// shortened a dialog's card), the item is brought into view again in the new room.
    private var last: (id: AnyHashable, frame: @MainActor () -> CGRect?)?
    /// Where the item last brought into view is laid out now.
    var lastFrame: CGRect? { last?.frame() }

    func reveal(_ id: AnyHashable, frame: CGRect?, animated: Bool, current: @escaping @MainActor () -> CGRect?) {
        last = (id, current)
        if let scrollTo { scrollTo(id, frame, anchor, animated) } else { pending = id }
    }

    /// On iPhone Duo, whose poses lay a scroll view out anew: [jump] brings the item [id] to its line as soon as it is laid out outside the
    /// viewport ([hides] its frame), and once more when it is at rest, its entrance over.
    func settle(_ id: AnyHashable, hides: @escaping (CGRect) -> Bool, jump: @escaping (CGRect) -> Void) {
        settling?.cancel()
        settling = Task { @MainActor [weak self] in
            var last: CGRect?, still = 0, shown = false
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled, let item = self.last, item.id == id else { return }
                guard let frame = item.frame() else { continue }
                if !shown, hides(frame) { jump(frame) }
                shown = true
                still = frame == last ? still + 1 : 0
                last = frame
                if still == 8 { return jump(frame) }
            }
        }
    }

    private var settling: Task<Void, Never>?

    /// The viewport changed its length: the last revealed item is brought into view again, from where it is laid out now.
    func viewportResized() {
        guard let last, let scrollTo else { return }
        scrollTo(last.id, last.frame(), anchor, true)
    }

    func attach(_ scroll: @escaping Scroll) {
        scrollTo = scroll
        guard let id = pending else { return }
        pending = nil
        scroll(id, nil, anchor, false)
    }
}

extension EnvironmentValues {
    @Entry var focusReveal: FocusReveal?
}

private struct ScrollRoom: ViewModifier {
    let name: String?

    @ViewBuilder func body(content: Content) -> some View {
        if let name { content.duoRoom(name) } else { content }
    }
}

/// A scroll view whose focused item stays in view: the item is centered, so the next one always peeks in at the edge
/// (Android's focus margin). The scroll is one continuous glide on the spring of the focus-driven lists (``ScrollGlide``,
/// `FocusScroller` of DELOS for Android): every move of the focus retargets it and it keeps its speed, so a held arrow
/// glides on instead of stepping. Not animated for reduced motion. The focus is the only thing that scrolls it: the
/// content switches the keyboard scrolling of the scroll view off (``View/focusDrivenScroll()``). The edges fade where
/// content is scrolled away behind them (``FadeEdges``, stage pixels), the mask reaching [bleed] beyond them along the
/// axis and [outset] across it for the rings and glows of the items.
struct FocusScroll<Content: View>: View {
    var axis: Axis = .horizontal
    var fades = FadeEdges.row
    var bleed = 0.0
    var outset = 400.0
    /// The items dissolve in the faded edges (``EdgeDissolve``); false for a whole-screen or content-area column (inside elements
    /// yes, whole-screen scroll no).
    var dissolve = true
    /// What of the content is drawn into a layer to dissolve.
    var dissolves = DissolveScope.whole
    /// Where the focused item's start rests, stage pixels from the viewport's start (the home row's anchor, Android
    /// `AnchorBringIntoView`); nil centres it.
    var anchor: Double?
    /// The first item under a head that scrolls along: with the focus on it the content's start shows, as far as the item is then whole in view.
    var start: AnyHashable?
    /// Its name among what travels between iPhone Duo's layouts (``DuoRoom``).
    var room: String?
    @ViewBuilder let content: () -> Content
    @State private var reveal = FocusReveal()
    @State private var glide = ScrollGlide()
    @State private var position = ScrollPosition()
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.stage) private var stage
    /// The dissolving fade of a scroll view this one lies in (a row in a list), whose item it would be if it were not a scroll view.
    @Environment(\.scrollDissolve) private var around

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(axis == .horizontal ? .horizontal : .vertical, showsIndicators: false) {
                let whole = dissolves == .whole
                content()
                    .environment(\.dissolveMirrored, dissolves == .parts)
                    // The scroll view around this one cannot dissolve it as an item (a layer draws no scroll view): its content
                    // dissolves by that fade too
                    .edgeDissolveItem(across: whole && around?.axis != axis ? around : nil, room: EdgeDissolve.focusRoom)
                    .edgeDissolveItem(room: whole ? EdgeDissolve.focusRoom : 0, whole: whole)
                    .modifier(ScrollRoom(name: room))
                    .focusDrivenScroll()
            }
                .scrollGlide(glide, axis: axis, position: $position)
                .scrollEdgeFade(axis, fades, bleed: bleed, outset: outset, dissolve: dissolve, room: room)
                .environment(\.focusReveal, reveal)
                // A shorter or longer viewport (the keyboard came up under a dialog's card) brings the focused item into view
                // again, once its own frame has followed the move: centred in the new room, never left in an edge fade
                .onGeometryChange(for: Double.self) { axis == .horizontal ? $0.size.width : $0.size.height } action: { old, new in
                    guard abs(new - old) > 1 else { return }
                    let reveal = reveal
                    let settling = DuoDevice.shared.settling
                    if anchor == nil, settling, let middle = reveal.middle {
                        return glide.turn(to: min(max(middle.item - new / 2, 0), max(middle.content - new, 0)))
                    }
                    let glide = glide, horizontal = axis == .horizontal, unit = stage.scale
                    Task { @MainActor in
                        // Another pose of iPhone Duo has other gaps: the item stands on its line with the next frame, no glide to be seen
                        if settling, let anchor {
                            try? await Task.sleep(for: .milliseconds(16))
                            if let frame = reveal.lastFrame {
                                glide.jump(to: glide.geometry.anchoring(itemStart: horizontal ? frame.minX : frame.minY,
                                                                        viewStart: (horizontal ? glide.viewport.minX : glide.viewport.minY) + anchor * unit))
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(60))
                        reveal.viewportResized()
                    }
                }
                // The scroll view goes no further than its last layout allowed: once a narrower one allows more, the item comes to the middle
                .onScrollGeometryChange(for: Double.self) { [axis] in GlideGeometry($0, axis: axis).maxOffset } action: { old, now in
                    guard anchor == nil, DuoDevice.shared.settling, now > old + 1, let middle = reveal.middle else { return }
                    let room = middle.content - now
                    let target = min(max(middle.item - room / 2, 0), now)
                    if abs(target - glide.geometry.offset) > 1 { glide.turn(to: target) }
                }
                .onChange(of: anchor, initial: true) { _, now in reveal.anchor = now }
                .onAppear {
                    let glide = glide, horizontal = axis == .horizontal, unit = stage.scale
                    reveal.attach { [start] id, frame, anchor, animated in
                        if let start, id == start {
                            let view = glide.viewport
                            let end = frame.map { Double(glide.geometry.offset) + Double(horizontal ? $0.maxX - view.minX : $0.maxY - view.minY) } ?? 0.0
                            if end <= (horizontal ? view.width : view.height) {
                                if animated, !reducedMotion { glide.glide(to: 0, unit: unit) } else { glide.stop(); glide.jump(to: 0) }
                                return
                            }
                        }
                        guard animated, !reducedMotion, let frame else {
                            glide.stop()
                            let jump = { (frame: CGRect, anchor: Double) in
                                glide.jump(to: glide.geometry.anchoring(
                                    itemStart: horizontal ? frame.minX : frame.minY,
                                    viewStart: (horizontal ? glide.viewport.minX : glide.viewport.minY) + anchor * unit))
                            }
                            if let anchor, DuoDevice.shared.window != nil {
                                reveal.settle(id) { !glide.viewport.contains($0) } jump: { jump($0, reveal.anchor ?? anchor) }
                            } else if let anchor, let frame {
                                jump(frame, anchor)
                            } else {
                                proxy.scrollTo(id, anchor: .center)
                            }
                            return
                        }
                        let view = glide.viewport
                        if let anchor {
                            glide.glide(to: glide.geometry.anchoring(
                                itemStart: horizontal ? frame.minX : frame.minY,
                                viewStart: (horizontal ? view.minX : view.minY) + anchor * unit), unit: unit)
                            return
                        }
                        let start = horizontal ? view.minX : view.minY, room = horizontal ? view.width : view.height
                        reveal.middle = (glide.geometry.offset + (horizontal ? frame.midX : frame.midY) - start, glide.geometry.maxOffset + room)
                        glide.glide(
                            to: horizontal
                                ? glide.geometry.centering(itemStart: frame.minX, itemEnd: frame.maxX, viewStart: view.minX, viewEnd: view.maxX)
                                : glide.geometry.centering(itemStart: frame.minY, itemEnd: frame.maxY, viewStart: view.minY, viewEnd: view.maxY),
                            unit: unit)
                    }
                }
        }
    }
}

/// Calls an action at each move of a model's focus from a view of its own (``View/onFocusChange(_:perform:)``).
private struct FocusChangeObserver: View {
    let model: FocusModel
    let action: (AnyHashable?) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: model.focused) { _, now in action(now) }
    }
}

extension View {
    /// Calls [perform] with the new focus at each move of [model]'s focus. The focus is read in a view of its own, so the
    /// view this is put on does not depend on it: a screen that only scrolls along is not rebuilt, with all its items, at
    /// every step of a held arrow.
    func onFocusChange(_ model: FocusModel, perform: @escaping (AnyHashable?) -> Void) -> some View {
        background(FocusChangeObserver(model: model, action: perform))
    }
}

extension EnvironmentValues {
    /// The focus of the layer or the side menu that is open (tvOS): the items of every other focus cannot take the
    /// system focus meanwhile. Nil: nothing is open.
    @Entry var modalFocus: FocusModel?
}

extension EnvironmentValues {
    /// The focus scope of the root (tvOS): items name their model's focused item as the preferred one in it.
    @Entry var focusNamespace: Namespace.ID?
}

/// Marks the item as the preferred default focus of the root's scope, when there is one.
private struct PreferredFocus: ViewModifier {
    let preferred: Bool
    let namespace: Namespace.ID?
    @Environment(\.screenCovered) private var covered

    func body(content: Content) -> some View {
        #if os(tvOS)
        if let namespace { content.prefersDefaultFocus(preferred && !covered, in: namespace) } else { content }
        #else
        content
        #endif
    }
}

/// One drawing of a ``FocusItem``: its identity tells the model's registry which drawing reported or left (``FocusModel``).
final class FocusOwner {}

/// Makes a view a focusable item: on tvOS through the system focus engine, elsewhere through a ``FocusModel``.
/// The content gets whether it is focused.
public struct FocusItem<ID: Hashable, Content: View>: View {
    let id: ID
    let model: FocusModel
    let moves: [FocusDirection: AnyHashable]
    /// The item's context menu. It may come and go while the item is shown (the tutorial's options step), so the body never
    /// branches on it: two branches would be two drawings with one ``owner``, and the branch leaving would unregister the item
    /// the other had just registered (``FocusModel/unregister(_:owner:)``).
    let menu: (@MainActor () -> ContextMenu?)?
    let action: @MainActor () -> Void
    let tap: (@MainActor (_ wasFocused: Bool) -> Void)?
    let clickCue: Cue?
    let content: (Bool) -> Content
    /// The item holds a text field (``holdingField()``).
    private var holdsField = false
    /// A first tap only focuses the item (``focusingOnFirstTap()``).
    private var firstTapFocuses = false
    @Environment(Layers.self) private var layers: Layers?
    @Environment(\.focusReveal) private var reveal
    @State private var pressed = false
    @State private var release: Task<Void, Never>?
    @Environment(\.modalFocus) private var modalFocus
    /// The anchored row the item sits in (a long press opens its menu where the item comes to rest).
    @Environment(\.anchoredRow) private var anchoredRow
    /// The settings list the item is a row of.
    @Environment(\.settingsRowFrames) private var list
    @Environment(\.focusPlace) private var place
    @State private var activation = PendingFocusActivation()
    /// This drawing of the item in the model's registry (``FocusModel/unregister(_:owner:)``).
    @State private var owner = FocusOwner()

    /// A layer or the side menu is open and it is not this item's: the item cannot take the focus (tvOS: the system
    /// focus; elsewhere the pointer's hover).
    private var blocked: Bool {
        #if os(tvOS)
        let modal = modalFocus
        #else
        // Only the pointer asks, as it gets here (``ModalFocus``)
        let modal = modalFocus ?? layers?.modalFocus?()
        #endif
        return modal != nil && modal !== model
    }

    /// The content the item's frame is registered in; nil: global points.
    private var space: (any FocusSpace)? { anchoredRow ?? list }

    /// - Parameters:
    ///   - moves: where a direction leads from this item instead of the nearest item that way (iPhone, iPad and Mac;
    ///     on tvOS the system focus engine decides).
    ///   - tap: what a tap does instead of [action] (A): it gets whether the item had the focus before the tap and plays its
    ///     own cue. A settings row's first tap only focuses it, its second changes it.
    ///   - clickCue: the cue of an activation (A or a tap), the same for both: SELECT, another for an item that goes
    ///     back or opens something, nil for one that is silent (or whose action plays its own: a cue played by the action
    ///     replaces this one, see ``Feedback/activate(_:_:)``).
    public init(
        id: ID, model: FocusModel, moves: [FocusDirection: AnyHashable] = [:], clickCue: Cue? = .select,
        action: @escaping @MainActor () -> Void, tap: (@MainActor (_ wasFocused: Bool) -> Void)? = nil, @ViewBuilder content: @escaping (Bool) -> Content
    ) {
        self.init(id: id, model: model, moves: moves, menu: nil, clickCue: clickCue, action: action, tap: tap, content: content)
    }

    /// - Parameter menu: the item's context menu (the right menu button, X, or a long press on touch), built when it
    ///   opens so it shows what is true then.
    init(
        id: ID, model: FocusModel, moves: [FocusDirection: AnyHashable] = [:], menu: (@MainActor () -> ContextMenu?)?,
        clickCue: Cue? = .select, action: @escaping @MainActor () -> Void, tap: (@MainActor (_ wasFocused: Bool) -> Void)? = nil, @ViewBuilder content: @escaping (Bool) -> Content
    ) {
        self.id = id
        self.model = model
        self.moves = moves
        self.menu = menu
        self.action = action
        self.tap = tap
        self.clickCue = clickCue
        self.content = content
    }

    /// The item holds a text field: VoiceOver reaches the field itself instead of one button made of the item's content.
    func holdingField() -> Self {
        var item = self
        item.holdsField = true
        return item
    }

    /// Touch: a tap on the item while it has no focus only focuses it (the move cue), a tap on the focused item activates it
    /// as A does, so a tap meant to look at something never starts it. A pointer's click activates at once (its hover focused
    /// the item); A, keys and the long press are unchanged.
    func focusingOnFirstTap() -> Self {
        var item = self
        item.firstTapFocuses = true
        return item
    }

    /// What VoiceOver sees of the item (``FocusItemAccessibility``).
    private var accessibility: FocusItemAccessibility {
        FocusItemAccessibility(field: holdsField, menu: menu != nil, activate: {
            model.focus(AnyHashable(id))
            activate(action)
        }, openMenu: {
            model.focus(AnyHashable(id))
            layers?.openContextMenu(of: model)
        })
    }

    /// The squeeze of an activation (``View/pressLook(_:)``): in ``Motion/press`` ms, held ``Motion/pressHold`` ms more, then
    /// back; a new activation restarts it.
    private func pulse() {
        release?.cancel()
        pressed = true
        release = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(Motion.press + Motion.pressHold)))
            guard !Task.isCancelled else { return }
            pressed = false
        }
    }

    /// What A does (the model's accept): the squeeze and the action; the cue is the router's (``FocusModel/acceptCue``).
    private var pressAction: @MainActor () -> Void {
        { pulse(); action() }
    }

    /// A tap or a click: the squeeze and, once it has landed, the action with the same cue as A.
    private func activate(_ run: @escaping @MainActor () -> Void) {
        if layers?.userPress?() == true { return }
        let feedback = layers?.feedback, cue = clickCue
        afterPress {
            if let feedback {
                feedback.activate(cue) { run(); return true }
            } else {
                run()
            }
        }
    }

    /// The squeeze and, once it has landed (``Motion/press``), [run]: the press of a tap or a click is seen before what it
    /// does changes the screen (a cover's game starts, a row opens its popover, a button opens a page).
    private func afterPress(_ run: @escaping @MainActor () -> Void) {
        activation.schedule(after: .milliseconds(Int(Motion.press)), prepare: pulse, run: run)
    }

    /// The item gained the focus: its scroll view brings it into view, from where the item is laid out now. Not for a move of
    /// the pointer's (``FocusModel/pointerMoved``): the item is under the pointer and stays where it is; the item appearing
    /// in a new scroll view with the focus is still placed.
    private func revealed(_ now: AnyHashable?, animated: Bool = true) {
        let key = AnyHashable(id)
        guard now == key, !animated || !model.pointerMoved else { return }
        reveal?.reveal(key, frame: model.registeredFrames[key], animated: animated, current: { [model] in model.registeredFrames[key] })
    }

    #if os(tvOS)
    @FocusState private var systemFocused: Bool
    @Environment(\.focusNamespace) private var scope
    @Environment(\.resetFocus) private var resetFocus

    /// Asks the focus engine for the focus on this item, and again a moment later: it ignores a request made while the
    /// item has just appeared or the item that had the focus is going away (a layer opened), and then keeps the old
    /// focus until the next press.
    private func requestFocus() {
        guard model.focused == AnyHashable(id) else { return }
        systemFocused = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard model.focused == AnyHashable(id), !blocked else { return }
            systemFocused = true
            // A row of another tab is refused while the list changes and the tabs scroll: asked again until the engine gives in, by turns
            // for this item and for the preferred one, as at the root when another screen shows
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard model.focused == AnyHashable(id), !blocked, model.awaitsSystemFocus(), let scope else { return }
                resetFocus(in: scope)
                try? await Task.sleep(for: .milliseconds(100))
                guard model.focused == AnyHashable(id), !blocked, model.awaitsSystemFocus() else { return }
                systemFocused = false
                systemFocused = true
            }
        }
    }

    public var body: some View {
        let _ = BodyCount.note("item", of: model)
        // A and the menu are this drawing's: the frame is registered only when it moves (``FocusModel/refresh``)
        let _ = model.refresh(AnyHashable(id), moves: moves, menu: menu, cue: clickCue, owner: ObjectIdentifier(owner), action: pressAction)
        // Only this item's own focus: a move redraws the item that loses the focus and the one that gains it. Reading the model's
        // focused item had every item of the screen drawn again at every move (DELOS-apple#93)
        let focused = model.isFocused(AnyHashable(id))
        // Lit only where the model has the focus too: on the way back into a restoring group (the tabs) the system's focus first lands on
        // the nearest item, which flashed before the remembered one took over. The element a layer belongs to keeps its focus look
        // while the layer has the system focus
        let item = content(focused && (systemFocused || blocked))
            .pressLook(pressed)
            // The frames and actions are registered as on the other platforms: a context menu is placed beside its
            // item, and the root's commands (Play/Pause, a controller's X) open the focused item's menu
            .modifier(FocusFrameReport(row: space, place: place) { geometry in
                model.register(AnyHashable(id), frame: geometry.frame, moves: moves, menu: menu, cue: clickCue, clip: geometry.clip,
                               owner: ObjectIdentifier(owner), row: space, action: pressAction)
            })
            .onDisappear { activation.cancel(); model.unregister(AnyHashable(id), owner: ObjectIdentifier(owner)) }
            .focusable(!blocked)
            .focusEffectDisabled()
            .focused($systemFocused)
            .modifier(PreferredFocus(preferred: focused && !blocked, namespace: scope))
            .onChange(of: systemFocused) { _, now in
                if now { model.systemFocused = AnyHashable(id) } else if model.systemFocused == AnyHashable(id) { model.systemFocused = nil }
                guard now else { return }
                model.systemFocusArrived(at: AnyHashable(id))
                if model.awaitsSystemFocus() {
                    // Should it never get to the awaited item, the focus is where the system has it. Another item may be awaited
                    // meanwhile (quick presses of R1): each gets its own time
                    Task { @MainActor in
                        while model.awaitsSystemFocus() { try? await Task.sleep(for: .milliseconds(100)) }
                        if systemFocused, model.systemFocused == AnyHashable(id) { model.focus(AnyHashable(id)) }
                    }
                    return
                }
                // The focus engine moved the focus (the model did not ask for it): the move cue. Into a restoring group from
                // outside, the group's last focused item takes it instead (``FocusModel/restored(_:from:)``)
                let target = model.restored(AnyHashable(id), from: model.focused)
                if model.focused != target { layers?.feedback?.play(.move) }
                model.focus(target)
            }
            // The model moves the focus too (to the next step of a form, or the first item of a screen)
            .onChange(of: focused) { _, now in
                guard now else { return }
                // Given the focus while the system's is still on its way to a screen that came back (from the top navigation to the game),
                // it asks until it has it
                if model.awaitsSystemFocus() { requestFocus() } else { systemFocused = true }
                revealed(AnyHashable(id))
            }
            // When the layer closes, the item that had the focus gets it back
            .onChange(of: blocked) { _, now in if !now { requestFocus() } }
            .onScreenCovered { if !$0 { requestFocus() } }
            .onAppear {
                requestFocus()
                revealed(model.focused, animated: false)
            }
            // The Siri Remote's select is A, not a touch
            .onTapGesture { activate(action) }
            .modifier(accessibility)
            .environment(\.pressed, pressed)
            .environment(\.itemFocused, focused)
            .id(id)
        // A long press on the Siri Remote's touch surface opens the context menu, as Play/Pause does at the root (an optional
        // gesture, not a branch: ``menu``)
        item.gesture(menu == nil ? nil : LongPressGesture(minimumDuration: 0.6).onEnded { _ in
            if layers?.userPress?() == true { return }
            model.focus(AnyHashable(id))
            layers?.openContextMenu(of: model)
        })
    }
    #else
    public var body: some View {
        let _ = BodyCount.note("item", of: model)
        // A and the menu are this drawing's: the frame is registered only when it moves (``FocusModel/refresh``)
        let _ = model.refresh(AnyHashable(id), moves: moves, menu: menu, cue: clickCue, owner: ObjectIdentifier(owner), action: pressAction)
        // Only this item's own focus: a move redraws the item that loses the focus and the one that gains it
        let focused = model.isFocused(AnyHashable(id))
        let item = content(focused)
            // Every item's press, the same squeeze whatever its own focus look (docs/ARCHITECTURE.md, "Press and hover")
            .pressLook(pressed)
            // In a scroll view's faded edge the item dissolves (``EdgeDissolve``)
            .edgeDissolveItem(room: list == nil ? EdgeDissolve.focusRoom : SettingsRowsRoom.layer, sight: list?.sight(AnyHashable(id)))
            // In an anchored row the frame is the row content's (``RowAnchor/content()``): it does not move while the row glides.
            // A global frame here made every cover of the dashboard report on every frame of a glide, and SwiftUI's graph took
            // the whole main thread (#102: the row stuttered on the Mac only while it scrolled)
            .modifier(FocusFrameReport(row: space, place: place) { geometry in
                model.register(AnyHashable(id), frame: geometry.frame, moves: moves, menu: menu, cue: clickCue, clip: geometry.clip,
                               owner: ObjectIdentifier(owner), row: space, action: pressAction)
            })
            .onDisappear { activation.cancel(); model.unregister(AnyHashable(id), owner: ObjectIdentifier(owner)) }
            .contentShape(Rectangle())
            .onChange(of: focused) { _, now in if now { revealed(AnyHashable(id)) } }
            .onAppear { revealed(model.focused, animated: false) }
            .onTapGesture { tapped() }
            #if os(iOS)
            // A finger's press squeezes the item from its touch down until it lifts or a drag takes the touch over
            // (``TouchPress``); a first tap that only focuses the item does not squeeze it
            .gesture(TouchPressGesture(squeezes: {
                TouchPress.squeezes(ItemTouch.of(focused: model.focused == AnyHashable(id), kind: .touch, ownTap: tap != nil,
                                                 firstTapFocuses: firstTapFocuses))
            }, onChange: { now in
                release?.cancel()
                pressed = now
            }))
            #endif
            #if DEBUG
            // The demo harness's `tap`: the focused item's own tap (``DemoHarness/tap(router:)``)
            .onReceive(NotificationCenter.default.publisher(for: DemoHarness.tapNotification)) { note in
                if note.userInfo?["id"] as? AnyHashable == AnyHashable(id) { tapped() }
            }
            // The demo harness's `hover-<direction>`: the focused item hands the focus on as the pointer would
            .onReceive(NotificationCenter.default.publisher(for: DemoHarness.hoverNotification)) { note in
                guard model.focused == AnyHashable(id), let direction = note.userInfo?["direction"] as? FocusDirection else { return }
                var frames = model.reachableFrames
                guard let current = frames.removeValue(forKey: AnyHashable(id)),
                      let beside = FocusGeometry.nearest(from: current, direction: direction, candidates: frames) else { return }
                model.point(to: beside)
            }
            #endif
            // The pointer moving over the item focuses it (docs/ARCHITECTURE.md, "Pointer"): global points, so content that
            // scrolls under a pointer at rest does not take the focus; the item stays where it is, no scroll follows
            .onContinuousHover(coordinateSpace: .global) { phase in
                // A screen that stays unseen hears the pointer too (AppKit asks every view under it), and the first to hear it uses the move up
                guard case .active(let point) = phase, model.takesPointer(AnyHashable(id)), !blocked, layers?.userPress == nil, PointerHover.shared.moved(to: point) else { return }
                let key = AnyHashable(id)
                guard model.focused != key else { return }
                model.point(to: key)
                if PointerHover.shared.cues(at: .now) { layers?.feedback?.play(.move) }
            }
            .modifier(accessibility)
            .environment(\.pressed, pressed)
            .environment(\.itemFocused, focused)
            .id(id)
        // A long press is the touch way to the context menu; simultaneous, so a scroll view around still scrolls (an optional
        // gesture, not a branch: ``menu``)
        item.simultaneousGesture(menu == nil ? nil : LongPressGesture(minimumDuration: ItemTouch.menuHold).onEnded { _ in menuHeld() })
    }

    /// The long press on the item ended: its context menu opens. An item that had no focus is scrolled into view first: the
    /// menu opens where the item comes to rest.
    private func menuHeld() {
        if layers?.userPress?() == true { return }
        let key = AnyHashable(id), hadFocus = model.focused == key
        model.focus(key)
        if hadFocus {
            layers?.openContextMenu(of: model)
        } else if let row = anchoredRow {
            // In an anchored row the focus glides the item to its place (RowAnchor): the menu opens at once where the item
            // will rest, its frame at the last layout moved back by what the row still glides from there, and the item lands
            // under it (Android Focus.kt focusEffects, AnchorRow.menuRest); menuSettleMax only guards a step that never comes
            let before = row.steps
            Task { @MainActor in
                let clock = ContinuousClock(), end = clock.now + AnchorRow.menuSettleMax
                var frames = 0
                while true {
                    // The item's frame is the row content's, moved by where the content is now: it is laid out at every frame
                    let rest = AnchorRow.menuRest(asked: row.steps > before, laidOut: true, restAtLayout: row.remaining,
                                                  restNow: row.remaining, frames: frames)
                    if rest != nil || clock.now >= end {
                        guard model.focused == key else { return }
                        layers?.openContextMenu(of: model, shift: -(rest ?? 0))
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                    frames += 1
                }
            }
        } else {
            // A list's margin scroll: the menu opens once the item stands still (at most 0.9 s, 4 still frames)
            Task { @MainActor in
                await model.settled(key)
                guard model.focused == key else { return }
                layers?.openContextMenu(of: model)
            }
        }
    }

    /// A tap or a click on the item (``ItemTouch/of(focused:kind:ownTap:firstTapFocuses:)``).
    private func tapped() {
        if layers?.userPress?() == true { return }
        let key = AnyHashable(id), kind = ControllerGlyphs.shared.kind
        let touch = ItemTouch.of(focused: model.focused == key, kind: kind, ownTap: tap != nil, firstTapFocuses: firstTapFocuses)
        // A click takes the focus where the item is, as the hover does: nothing scrolls for it
        if kind == .pointer { model.point(to: key) } else { model.focus(key) }
        switch touch {
        case .own(let wasFocused): afterPress { tap?(wasFocused) }
        // A first touch on a library cover only focuses it (`focusingOnFirstTap()`)
        case .focusOnly: layers?.feedback?.play(.move)
        case .activate: activate(action)
        }
    }
    #endif
}

extension EnvironmentValues {
    /// A ``FocusItem``'s frame in its anchored row's content space, known from the row's own layout (the dashboard's covers,
    /// ``CoverGeometry``): the item registers it without a geometry reader. Any geometry reader inside a scroll view's content
    /// is evaluated again on every frame the content scrolls, even one in the content's own space; 64 covers with one each
    /// took the Mac's whole main thread while the row glided (#102: idle 27 % with them, 76 % without).
    @Entry var focusPlace: CGRect?
}

/// Reports a ``FocusItem``'s frame when it changes: [place] in its anchored row's content space when the row knows it, else
/// read in that space ([row]; the row's viewport is the clip), else global points with the nearest scroll viewport.
private struct FocusFrameReport: ViewModifier {
    let row: (any FocusSpace)?
    let place: CGRect?
    let report: (FocusItemGeometry) -> Void
    /// Where its row shows the item, when that is not at its place (``ScrollSpot/restShift``).
    @Environment(\.scrollSpot) private var spot
    @State private var last = Last()

    /// What this drawing reported last. One that leaves and comes back with its state (a variant of `ViewThatFits`, turned away from and back)
    /// has the frame it had, so its geometry never changes, and the item would stay on screen unregistered, out of the controller's reach.
    private final class Last {
        var geometry: FocusItemGeometry?
        var left = false
    }

    private func reported(_ geometry: FocusItemGeometry) {
        last.geometry = geometry
        last.left = false
        report(geometry)
    }

    func body(content: Content) -> some View {
        reporting(content)
            .onAppear { if last.left, let geometry = last.geometry { reported(geometry) } }
            .onDisappear { last.left = true }
    }

    @ViewBuilder
    private func reporting(_ content: Content) -> some View {
        if row != nil, let laid = place {
            let place = laid.offsetBy(dx: spot?.restShift ?? 0, dy: 0)
            content
                .onAppear { reported(FocusItemGeometry(frame: place, clip: nil)) }
                .onChange(of: place) { _, now in reported(FocusItemGeometry(frame: now, clip: nil)) }
        } else if let row {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(row.space)) } action: { reported(FocusItemGeometry(frame: $0, clip: nil)) }
        } else {
            content.onGeometryChange(for: FocusItemGeometry.self) { FocusItemGeometry($0) } action: { reported($0) }
        }
    }
}

/// The nearest scroll viewport's bounds in global points, including rows inset from the window's left edge.
private struct FocusItemGeometry: Equatable {
    let frame: CGRect
    let clip: CGRect?

    init(frame: CGRect, clip: CGRect?) {
        self.frame = frame
        self.clip = clip
    }

    init(_ proxy: GeometryProxy) {
        let frame = proxy.frame(in: .global)
        self.frame = frame
        clip = proxy.bounds(of: .scrollView).map { $0.offsetBy(dx: frame.minX, dy: frame.minY) }
    }
}

/// One pending touch activation per item. Repeated taps during the press do not queue another action.
@MainActor
final class PendingFocusActivation {
    private var task: Task<Void, Never>?

    @discardableResult
    func schedule(after delay: Duration, prepare: () -> Void = {}, run: @escaping @MainActor () -> Void) -> Bool {
        guard task == nil else { return false }
        prepare()
        task = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self else { return }
            run()
            task = nil
        }
        return true
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// What VoiceOver sees of a ``FocusItem``: one button made of the item's texts (icons are hidden, an icon-only item labels
/// itself), whose activation is A, so a settings row that a first tap only focuses changes at once. An item with a
/// context menu offers it as a named action; an item that holds a text field keeps the field reachable. The menu's action is
/// offered inside one drawing, not as a branch: an item whose menu comes or goes keeps its registration (``FocusItem/menu``).
private struct FocusItemAccessibility: ViewModifier {
    let field: Bool
    let menu: Bool
    let activate: @MainActor () -> Void
    let openMenu: @MainActor () -> Void

    func body(content: Content) -> some View {
        if field {
            content.accessibilityElement(children: .contain)
        } else {
            button(content).accessibilityActions {
                if menu { Button(L("shell_hint_menu")) { openMenu() } }
            }
        }
    }

    private func button(_ content: Content) -> some View {
        content
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { activate() }
    }
}


extension View {
    /// tvOS: the view spans the full width and is a focus section, so Up or Down from an item beside it reaches the items
    /// inside: the focus engine only moves to a view that overlaps the focused one along the other axis, and the top
    /// navigation, the profile chip and the tabs are narrower than the items below them. [alignment] keeps the view where it
    /// stands within that width (the profile chip stays in its corner). No effect elsewhere.
    @ViewBuilder func tvFocusSection(alignment: Alignment = .center) -> some View {
        #if os(tvOS)
        frame(maxWidth: .infinity, alignment: alignment).focusSection()
        #else
        self
        #endif
    }
}
