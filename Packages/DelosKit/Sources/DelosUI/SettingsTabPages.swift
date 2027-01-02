import DelosData
import DelosMedia
import SwiftUI

/// How a tab's list and its help stand (``SettingsFit``), stage pixels.
enum SettingsArrangement: Equatable, Sendable {
    /// iPhone Duo: the focused row carries its help.
    case alone
    /// The help's panel, [panel] wide, beside a narrow list with rows [rows] wide.
    case beside(rows: Double, panel: Double)
    /// The help in a dock under the list, at most [height] high; [cap]: ``CompactHelpDock/cap``. [upright]: on iPhone Duo held upright.
    case dock(height: Double?, cap: Double?, upright: Bool)
    /// The help's panel, [panel] wide, beside a wide list.
    case wide(panel: Double)
}

/// All that a tab's page shows besides where the focus is.
struct SettingsPageInput: Equatable, Sendable {
    typealias Spot = SettingsSpot<SettingsTab>
    let spot: Spot
    let paged: PagedRows
    let arrangement: SettingsArrangement
    let side: PlatformSide
    let appearance: Appearance
    let ambient: AmbientSettings
    /// What stands in place of the tab's own help (a console's settings).
    let note: String?
    /// What is free beside the list and its help, stage pixels: a finger may swipe there too.
    let margins: Margins
    /// A row to bring into view once the list is laid out.
    let reveal: String?

    struct Margins: Equatable, Sendable { let left: Double, right: Double }
}

/// The life of one tab's page: its rows as they are made, where they are, and whether it stands as the tab opens.
@MainActor @Observable
final class SettingsPageState {
    @ObservationIgnored let frames = SettingsRowFrames()
    @ObservationIgnored let paced: PacedRows
    @ObservationIgnored let sight: PageSight
    /// What it shows. Here and not in its view: the view is in a graph of its own, which is left alone while the page is [asleep].
    fileprivate(set) var input: SettingsPageInput
    /// Nobody sees it: no change of the surroundings reaches it. With other ones it goes (``SettingsTabPages/Surroundings``).
    @ObservationIgnored fileprivate(set) var asleep: Bool
    /// Its help is made.
    fileprivate(set) var helps: Bool
    /// The list is at its top and the help is the first row's. Not after it was shown, until the player rests: nobody sees it meanwhile.
    fileprivate(set) var fresh: Bool

    init(_ input: SettingsPageInput, ahead: Bool) {
        self.input = input
        asleep = ahead
        paced = PacedRows(ahead: ahead)
        sight = PageSight(seen: !ahead)
        helps = !ahead
        fresh = ahead
    }

    var complete: Bool { helps && paced.whole }
}

/// The tabs whose pages stay while another one is shown, so that a change of the tab is the turn alone (``TabTurn``): all of the side. They are made
/// while the player rests (``PlayerRest``), a row at a time, also in Settings that rest under the library.
@MainActor @Observable
final class SettingsKeptTabs {
    typealias Spot = SettingsPageInput.Spot

    private(set) var kept: [Spot] = []
    /// The tab the player chose last, whose page is made while the one before still leaves.
    fileprivate(set) var asked: Spot?
    /// A memory warning came: only the tab shown has views from then on.
    private(set) var short = false
    /// What the kept pages are drawn in.
    private(set) var surroundings: SettingsTabPages.Surroundings?
    @ObservationIgnored private var pages: [Spot: SettingsPageState] = [:]
    /// What the pages showed last: those that nobody sees are not worked out again until the player rests.
    @ObservationIgnored private var inputs: [Spot: SettingsPageInput] = [:]
    /// The rows of pages that have gone: one that fades out may never report that it left.
    @ObservationIgnored private var gone: Set<String> = []

    /// The pages to have with [shown] in front, the nearest first: where B leads from a subpage, then the tabs by the presses of L1 or R1 to them.
    static func wanted(_ shown: Spot, on side: PlatformSide) -> [Spot] {
        let tabs = SettingsTab.on(side), at = tabs.firstIndex(of: shown.tab) ?? 0
        func away(_ index: Int) -> Int { min(abs(index - at), tabs.count - abs(index - at)) }
        let near = tabs.indices.sorted { (away($0), $0) < (away($1), $1) }.map { Spot(tabs[$0]) }
        return [shown] + near.filter { $0 != shown }
    }

    /// The pages there are, in an order that never changes. In other [surroundings] than they were made in, only the shown one.
    fileprivate func mounted(_ shown: Spot, in surroundings: SettingsTabPages.Surroundings, place: (Spot) -> Int) -> [Spot] {
        let kept = surroundings == self.surroundings ? kept : []
        return (kept.contains(shown) ? kept : kept + [shown]).sorted { (place($0), $0.page ?? "") < (place($1), $1.page ?? "") }
    }

    fileprivate func stand(in surroundings: SettingsTabPages.Surroundings) {
        guard surroundings != self.surroundings else { return }
        kept = []
        inputs = [:]
        self.surroundings = surroundings
    }

    fileprivate func keep(_ spot: Spot) { if !short, !kept.contains(spot) { kept.append(spot) } }

    fileprivate func drop(_ spot: Spot) {
        kept.removeAll { $0 == spot }
        inputs[spot] = nil
    }

    fileprivate func release() {
        short = true
        kept = []
        inputs = [:]
    }

    fileprivate func input(_ spot: Spot, live: Bool, _ make: (Spot) -> SettingsPageInput) -> SettingsPageInput {
        if !live, let last = inputs[spot] { return last }
        let input = make(spot)
        inputs[spot] = input
        return input
    }

    /// The page of [spot], which nobody sees, shows [input] from now on. False: it did already.
    fileprivate func refresh(_ spot: Spot, _ input: SettingsPageInput) -> Bool {
        guard let page = pages[spot], page.input != input else { return false }
        inputs[spot] = input
        page.input = input
        return true
    }

    fileprivate func enter(_ page: SettingsPageState) { pages[page.input.spot] = page }
    fileprivate func leave(_ page: SettingsPageState) {
        gone.formUnion(page.frames.frames.keys)
        if pages[page.input.spot] === page { pages[page.input.spot] = nil }
    }
    func page(_ spot: Spot) -> SettingsPageState? { pages[spot] }

    /// Whether [id] is a row of any page that is or was there.
    fileprivate func holds(_ id: AnyHashable) -> Bool {
        guard let row = id as? String else { return false }
        return gone.contains(row) || pages.values.contains { $0.frames.frames[row] != nil }
    }
}

/// The pages of the settings' tabs, one on the other: the one that the turn shows, and those that are kept (``SettingsKeptTabs``), which nobody sees,
/// touches or focuses. Each is in a graph of its own (``ScreenGraph``), so the others cost nothing while one scrolls or anything else moves. None are
/// kept in the light look and on iPhone Duo, whose elements travel between its layouts.
struct SettingsTabPages: View {
    typealias Spot = SettingsPageInput.Spot

    /// What every page is drawn in; with another one the pages that nobody sees go.
    struct Surroundings: Equatable {
        let profile: String, side: PlatformSide, appearance: Appearance, locale: Locale, stage: Stage, scheme: ColorScheme, contrast: ColorSchemeContrast
        let type: DynamicTypeSize, weight: LegibilityWeight?, pixels: Double, still: Bool, opaque: Bool
    }

    let turn: TabTurn<Spot>
    let selected: Spot
    let side: PlatformSide
    let profile: String
    /// How often Settings were closed: each opening's list stands at its top.
    let closings: Int
    let focus: FocusModel
    let actions: SettingsRowActions
    let popups: RowPopupHost
    /// When the player rests, and pages may be made.
    let player: PlayerRest
    let tabs: SettingsKeptTabs
    let input: (Spot) -> SettingsPageInput
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.legibilityWeight) private var weight
    @Environment(\.displayScale) private var pixels
    @Environment(\.reducedMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private struct Rest: Equatable {
        let now: SettingsPageInput, turns: Bool, keeps: Bool, surroundings: Surroundings
    }

    private var keeps: Bool { !LightLook.on && duo == nil && !tabs.short }

    private func place(_ spot: Spot) -> Int { SettingsTab.on(side).firstIndex(of: spot.tab) ?? 0 }

    var body: some View {
        let shown = turn.shown, keeps = keeps, now = input(shown)
        let surroundings = Surroundings(profile: profile, side: side, appearance: now.appearance, locale: locale, stage: stage, scheme: scheme, contrast: contrast,
                                        type: type, weight: weight, pixels: pixels, still: still, opaque: opaque)
        // The rows of a page that is not the selected tab's are out of the controller's reach, also those of a tab that fades out
        let _ = focus.setUnreachable { [tabs, actions] id in tabs.holds(id) && !actions.reaches(id) }
        ZStack(alignment: .topLeading) {
            ForEach(tabs.mounted(shown, in: surroundings, place: place), id: \.self) { spot in
                SettingsTabPage(input: tabs.input(spot, live: spot == shown || spot == selected) { $0 == shown ? now : input($0) }, ahead: spot != shown,
                                turn: turn, focus: focus, actions: actions, popups: popups, player: player, tabs: tabs)
                    .steady()
                    .modifier(PagePlace(turn: turn, spot: spot))
            }
        }
        .onChange(of: surroundings, initial: true) { tabs.stand(in: surroundings) }
        .onChange(of: shown, initial: true) { if keeps { tabs.keep(shown) } }
        .onChange(of: closings) { tabs.page(turn.shown)?.opened(focus) }
        .onReceive(NotificationCenter.default.publisher(for: MemoryWarning.name)) { _ in tabs.release() }
        .onDisappear { focus.setUnreachable(nil) }
        // A tab that has no page yet: in a frame of its own after the press, and its parts in the ones after that, while the tab before leaves
        .task(id: selected) {
            tabs.asked = selected
            guard keeps, selected != turn.shown, !tabs.kept.contains(selected), (try? await Task.sleep(for: .milliseconds(12))) != nil else { return }
            tabs.keep(selected)
        }
        .task(id: Rest(now: now, turns: turn.turning, keeps: keeps, surroundings: surroundings)) {
            guard keeps, !turn.turning else { return }
            await rest(shown)
        }
    }

    /// With the turn over and the player resting: the pages are made ready, subpages that were left go, and the missing ones are made. One thing in a
    /// step, and none once he does something.
    private func rest(_ shown: Spot) async {
        let wanted = SettingsKeptTabs.wanted(shown, on: side)
        func step() async -> Bool {
            try? await Task.sleep(for: PlayerRest.step)
            return await player.wait()
        }
        guard await player.wait() else { return }
        tabs.keep(shown)
        for spot in tabs.kept where !wanted.contains(spot) {
            tabs.drop(spot)
            guard await step() else { return }
        }
        for spot in tabs.kept where spot != shown {
            if let page = tabs.page(spot), !page.fresh {
                page.frames.toTop()
                page.fresh = true
                guard await step() else { return }
            }
            if tabs.refresh(spot, input(spot)) { guard await step() else { return } }
        }
        for spot in wanted where tabs.page(spot)?.complete != true {
            tabs.keep(spot)
            repeat { guard await step() else { return } } while tabs.page(spot)?.complete != true
        }
    }
}

/// Where a page stands: the shown one turns (``TabMotion``), the others lie far beside the screen. Not transparent, for a layer that is not drawn is
/// made and painted again as it shows: all of a list in the one frame of the flip. On its own, so that nothing in the page is drawn or laid out.
private struct PagePlace: ViewModifier {
    let turn: TabTurn<SettingsPageInput.Spot>
    let spot: SettingsPageInput.Spot

    func body(content: Content) -> some View {
        let seen = turn.shown == spot
        content
            .modifier(TabMotion(turn: turn, page: spot))
            .allowsHitTesting(seen)
            .accessibilityHidden(!seen)
    }
}

/// One tab's list and its help, in a graph of its own. Equal while what it shows is: the turn of the tabs draws none of it.
private struct SettingsTabPage: View, Equatable {
    let input: SettingsPageInput
    let turn: TabTurn<SettingsPageInput.Spot>
    let focus: FocusModel
    let actions: SettingsRowActions
    let popups: RowPopupHost
    let player: PlayerRest
    let tabs: SettingsKeptTabs
    @State private var page: SettingsPageState

    /// [ahead]: made while another tab is shown.
    init(input: SettingsPageInput, ahead: Bool, turn: TabTurn<SettingsPageInput.Spot>, focus: FocusModel, actions: SettingsRowActions, popups: RowPopupHost,
         player: PlayerRest, tabs: SettingsKeptTabs) {
        (self.input, self.turn, self.focus, self.actions, self.popups, self.player, self.tabs) = (input, turn, focus, actions, popups, player, tabs)
        _page = State(initialValue: SettingsPageState(input, ahead: ahead))
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.input == b.input && a.turn === b.turn && a.focus === b.focus && a.actions === b.actions && a.tabs === b.tabs
    }

    var body: some View {
        ScreenGraph(asleep: { [page] in page.asleep }) {
            PageContent(page: page, turn: turn, focus: focus, actions: actions, popups: popups, player: player, tabs: tabs)
        }
        // A page made in Settings that rest is there for when they are shown
        .transformEnvironment(\.screenCovered) { [page] in if page.asleep { $0 = false } }
        .transformEnvironment(\.covered) { [page] in if page.asleep { $0 = false } }
        .transformEnvironment(\.aheadParts) { [page] in if page.asleep { $0 = .max } }
        .onChange(of: input) { if page.input != input { page.input = input } }
        .onAppear { tabs.enter(page) }
        .onDisappear { tabs.leave(page) }
    }
}

private struct PageContent: View {
    let page: SettingsPageState
    let turn: TabTurn<SettingsPageInput.Spot>
    let focus: FocusModel
    let actions: SettingsRowActions
    let popups: RowPopupHost
    let player: PlayerRest
    let tabs: SettingsKeptTabs
    @Environment(\.stage) private var stage

    private var input: SettingsPageInput { page.input }
    private var spot: SettingsPageInput.Spot { input.spot }

    var body: some View {
        let _ = BodyCount.note("page", of: focus)
        arranged
            .padding(.leading, stage.px(input.margins.left))
            .padding(.trailing, stage.px(input.margins.right))
            .modifier(TabSwipeTouch(turn: turn, onStep: { [actions] in actions.swipe($0) }))
            .environment(\.pageSight, page.sight)
    }

    /// Makes what is missing of the page: [seen] in the display's frames, the help in the first of them, else while the player rests, the help last.
    private func grow(_ seen: Bool) async {
        if seen, !page.helps {
            guard (try? await Task.sleep(for: .milliseconds(8))) != nil else { return }
            page.helps = true
        }
        await page.paced.grow(total: input.paged.shown.count, ahead: seen ? nil : player, full: { page.frames.full }, holds: {
            // Until the player goes on from where the tab opened
            turn.turning && !page.frames.scrolled && focus.focused == input.paged.shown.first.map { AnyHashable($0.id) }
        })
        if !page.helps, await player.wait() { page.helps = true }
    }

    @ViewBuilder private var arranged: some View {
        switch input.arrangement {
        case .alone:
            list(narrow: nil)
        case .beside(let rows, let panel):
            HStack(alignment: .top, spacing: stage.px(SettingsFit.panelGap)) {
                list(narrow: rows)
                help.frame(width: stage.px(panel))
            }
        case .dock(let height, let cap, let upright):
            VStack(spacing: stage.px(upright ? DuoSettings.dockGap : HelpDockLayout.listGap)) {
                list(narrow: nil).padding(.horizontal, upright ? -stage.px(DuoSettings.listReach(stage)) : 0)
                PageHelp(input: input, dock: .init(cap: cap, upright: upright), turn: turn, focus: focus, actions: actions, page: page)
                    .frame(maxHeight: height.map { stage.px($0) })
            }
        case .wide(let panel):
            HStack(alignment: .top, spacing: stage.px(56)) {
                list(narrow: nil)
                help.frame(width: stage.px(panel))
            }
        }
    }

    private var help: some View { PageHelp(input: input, dock: nil, turn: turn, focus: focus, actions: actions, page: page) }

    private func list(narrow: Double?) -> some View {
        let rows = input.paged.shown, seen = { @MainActor [turn, spot] in turn.shown == spot }
        return ScrollView(.vertical, showsIndicators: false) {
            SettingsRows(rows: rows, focus: focus, seen: seen) {
                // The first rows now, the rest over the next frames (``PacedRows``). On their own: a row that is added draws nothing around
                // the rows, whose surroundings every text in them would be worked out for again
                OwnReads {
                    SettingsPagedRows(rows: input.paged, focus: focus, built: page.paced.built(total: rows.count) { rows.firstIndex { focus.focused == AnyHashable($0.id) } }) { index, row in
                        SettingsListRow(row: row, index: index, focus: focus, actions: actions)
                            .steady()
                            .id(row.id)
                            .rowPlace(row, stage)
                    }
                }
            }
            // Room for the focused row's scale and glow, which the scroll view would cut
            .padding(.horizontal, stage.px(SettingsRowsRoom.side))
            .padding(.top, stage.px(SettingsRowsRoom.top))
            .onGeometryChange(for: Double.self) { [k = stage.scale] in $0.size.height / k } action: { [actions] in actions.measured($0) }
            .padding(.bottom, stage.px(SettingsRowsRoom.bottom))
            .focusDrivenScroll()
            .background(alignment: .topLeading) {
                // On its own: the page is not drawn for a popover
                OwnReads {
                    if turn.shown == spot, let popup = popups.popup {
                        FollowedRow(id: popup.id, screen: actions.place, stands: actions.place.frame(popup.id, focus)) { [popups] frame in DuoMotion.glide { popups.frame = frame } }
                    }
                }
            }
            .settingsListContent()
            // A tab that is made as it is opened starts an entrance (`rememberEntranceStagger(tab)`), its rows at their places' times
            // however many frames they are built after the list (``PacedRows``)
            .entranceScope(anchored: true, closed: page.paced.ahead)
            .rowStack(input.paged.whole, width: narrow)
        }
        .settingsListScroll(
            focus: focus, contains: { [actions] in actions.reaches(AnyHashable($0)) }, headed: input.paged.headed, resetKey: 0,
            fade: SettingsLayout.listFade(stage.compact), compact: stage.compact,
            reveal: Binding(get: { [reveal = input.reveal] in reveal }, set: { [actions] in if $0 == nil { actions.revealed() } }), frames: page.frames, seen: seen)
        .background { PageTurns(turn: turn, spot: spot, page: page, tabs: tabs, grow: grow) { [page, focus, rows] in
            InterfaceTestSignals.note(.list, value: Double(rows.count), extra: Double(SettingsTab.on(input.side).firstIndex(of: spot.tab) ?? 0))
            page.opened(focus)
        } }
        .frame(maxWidth: .infinity)
    }
}

extension SettingsPageState {
    /// The turn shows the page: its list stands as a tab opens, on the focused row (the entry of a subpage that was closed may lie further down).
    fileprivate func opened(_ focus: FocusModel) {
        if !fresh { frames.toTop() }
        fresh = false
        // It was there at once (``PageHelp``), and stays
        helps = true
        paced.shows()
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            if let id = focus.focused as? String { frames.bring(id) }
        }
    }
}

/// Calls [shown] as the turn shows the page of [spot], and makes the rest of it ([grow]), begun anew as it is seen or not: a page that is opened
/// half made, and one that was asked for as its tab was chosen, does not wait for the player to rest. A view of its own: the page does not read which one is shown.
private struct PageTurns: View {
    let turn: TabTurn<SettingsPageInput.Spot>
    let spot: SettingsPageInput.Spot
    let page: SettingsPageState
    let tabs: SettingsKeptTabs
    let grow: (_ seen: Bool) async -> Void
    let shown: () -> Void
    @Environment(\.screenCovered) private var covered

    var body: some View {
        let grows = (turn.shown == spot || tabs.asked == spot) && !covered
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: turn.shown == spot, initial: true) { _, now in
                page.asleep = !now
                page.sight.seen = now
                if now { shown() }
            }
            .task(id: grows) { await grow(grows) }
    }
}

/// The help of a page's focused row: the one part besides the two rows that a step of the focus draws. A page that leaves keeps the help it had,
/// and one that nobody sees has the help of the row its tab opens on.
private struct PageHelp: View {
    struct Dock: Equatable, Sendable { let cap: Double?, upright: Bool }

    let input: SettingsPageInput
    /// Nil: a panel.
    let dock: Dock?
    let turn: TabTurn<SettingsPageInput.Spot>
    let focus: FocusModel
    let actions: SettingsRowActions
    let page: SettingsPageState
    @State private var held = Held()

    @MainActor private final class Held { var row: SettingRow? }

    var body: some View {
        let rows = input.paged.shown, here = rows.first { focus.focused == AnyHashable($0.id) }, seen = turn.shown == input.spot, selected = actions.selected == input.spot
        let row = here ?? (seen && selected ? nil : !seen && page.fresh ? rows.first : rows.first { $0.id == held.row?.id })
        let _ = held.row = row
        AheadPart(order: AheadOrder.help) {
            if page.helps || seen {
                Drawn(input: input, row: row, dock: dock, focus: focus).steady()
            } else {
                Color.clear
            }
        }
    }

    private struct Drawn: View, Equatable {
        let input: SettingsPageInput
        let row: SettingRow?
        let dock: Dock?
        let focus: FocusModel
        @Environment(\.duo) private var duo

        nonisolated static func == (a: Self, b: Self) -> Bool {
            a.row == b.row && a.dock == b.dock && a.input.spot.tab == b.input.spot.tab && a.input.appearance == b.input.appearance && a.input.ambient == b.input.ambient
                && a.input.note == b.input.note && a.input.side == b.input.side && (a.dock == nil || a.input.paged.whole == b.input.paged.whole)
        }

        private func scopeLine(_ row: SettingRow) -> ScopeLine? { SettingsScopes.line(row, input.side, shown: PlatformSide.shown) }

        var body: some View {
            let _ = BodyCount.note("help", of: focus)
            if let dock {
                let upright = dock.upright
                CompactHelpDock(tab: input.spot.tab, row: upright ? row.map(DuoHelp.unnamed) : row, appearance: input.appearance, ambient: input.ambient, note: input.note,
                                scope: row.flatMap(scopeLine), scopes: scopeLine, rows: input.paged.whole.map { upright ? DuoHelp.unnamed($0) : $0 } + [nil], cap: dock.cap)
                    .transition(duo == nil ? .opacity : .opacity.animation(.easeOut(duration: 0.2)))
            } else {
                DescriptionPanel(tab: input.spot.tab, row: row, appearance: input.appearance, ambient: input.ambient, note: input.note, scope: row.flatMap(scopeLine))
            }
        }
    }
}
