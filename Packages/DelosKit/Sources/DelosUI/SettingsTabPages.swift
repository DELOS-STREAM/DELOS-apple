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
    /// How often Settings were closed: each opening's list stands at its top.
    let closings: Int
    /// A row to bring into view once the list is laid out.
    let reveal: String?
}

/// The life of one tab's page: its rows as they are made, where they are, and whether it stands as the tab opens.
@MainActor @Observable
final class SettingsPageState {
    @ObservationIgnored let frames = SettingsRowFrames()
    @ObservationIgnored let paced: PacedRows
    @ObservationIgnored let sight: PageSight
    /// Its help is made.
    fileprivate(set) var helps: Bool
    /// The list is at its top and the help is the first row's. Not after it was shown, until the player rests: nobody sees it meanwhile.
    fileprivate(set) var fresh: Bool

    init(ahead: Bool) {
        paced = PacedRows(ahead: ahead)
        sight = PageSight(seen: !ahead)
        helps = !ahead
        fresh = ahead
    }

    var complete: Bool { helps && paced.whole }
}

/// The tabs whose pages stay while another one is shown, so that a change of the tab is the turn alone (``TabTurn``): the tab shown, its two
/// neighbours and the one shown before. They are made while the player rests (``PlayerRest``), a row at a time.
@MainActor @Observable
final class SettingsKeptTabs {
    typealias Spot = SettingsPageInput.Spot
    static let most = 4

    private(set) var kept: [Spot] = []
    /// A memory warning came: only the tab shown has views from then on.
    private(set) var short = false
    /// Another one: what was kept has gone, and may be made again.
    private(set) var generation = 0
    @ObservationIgnored private var recent: [Spot] = []
    @ObservationIgnored private var pages: [Spot: SettingsPageState] = [:]
    /// What the pages showed last: those that nobody sees are not worked out again.
    @ObservationIgnored private var inputs: [Spot: SettingsPageInput] = [:]
    /// The rows of pages that have gone: one that fades out may never report that it left.
    @ObservationIgnored private var gone: Set<String> = []

    /// The tabs worth their memory with [shown] in front, the most useful first: where B leads from a subpage, L1 and R1, and the one [before].
    static func wanted(_ shown: Spot, before: Spot?, on side: PlatformSide) -> [Spot] {
        var all = [shown]
        for spot in [Spot(shown.tab), Spot(shown.tab.step(1, on: side)), Spot(shown.tab.step(-1, on: side)), before.map { Spot($0.tab) }].compactMap(\.self)
        where !all.contains(spot) { all.append(spot) }
        return Array(all.prefix(most))
    }

    /// The pages there are, in an order that never changes.
    func mounted(_ shown: Spot, place: (Spot) -> Int) -> [Spot] {
        (kept.contains(shown) ? kept : kept + [shown]).sorted { (place($0), $0.page ?? "") < (place($1), $1.page ?? "") }
    }

    var before: Spot? { recent.dropFirst().first }

    fileprivate func showed(_ spot: Spot, keeps: Bool) {
        recent = [spot] + recent.filter { $0 != spot }.prefix(2)
        if !keeps { kept = [] } else if !kept.contains(spot) { kept.append(spot) }
    }

    fileprivate func keep(_ spot: Spot) { if !kept.contains(spot) { kept.append(spot) } }

    fileprivate func drop(_ spot: Spot) {
        kept.removeAll { $0 == spot }
        inputs[spot] = nil
    }

    /// Their surroundings are other ones (``SettingsTabPages/Surroundings``): cheaper made again than drawn anew unseen.
    fileprivate func forget() {
        kept = []
        inputs = [:]
        generation += 1
    }

    fileprivate func release() {
        short = true
        forget()
    }

    fileprivate func input(_ spot: Spot, live: Bool, _ make: (Spot) -> SettingsPageInput) -> SettingsPageInput {
        if !live, let last = inputs[spot] { return last }
        let input = make(spot)
        inputs[spot] = input
        return input
    }

    fileprivate func enter(_ spot: Spot, _ page: SettingsPageState) { pages[spot] = page }
    fileprivate func leave(_ spot: Spot, _ page: SettingsPageState) {
        gone.formUnion(page.frames.frames.keys)
        if pages[spot] === page { pages[spot] = nil }
    }
    func page(_ spot: Spot) -> SettingsPageState? { pages[spot] }

    /// Whether [id] is a row of any page that is or was there.
    fileprivate func holds(_ id: AnyHashable) -> Bool {
        guard let row = id as? String else { return false }
        return gone.contains(row) || pages.values.contains { $0.frames.frames[row] != nil }
    }
}

/// The pages of the settings' tabs, one on the other: the one that the turn shows, and those that are kept (``SettingsKeptTabs``), which nobody sees,
/// touches or focuses. None are kept in the light look and on iPhone Duo, whose elements travel between its layouts.
struct SettingsTabPages: View {
    typealias Spot = SettingsPageInput.Spot

    /// What every page is drawn in; with another one the pages that nobody sees go.
    struct Surroundings: Equatable {
        let profile: String, appearance: Appearance, locale: Locale, width: Double, height: Double, scale: Double
    }

    let turn: TabTurn<Spot>
    let selected: Spot
    let side: PlatformSide
    let profile: String
    let focus: FocusModel
    let actions: SettingsRowActions
    let popups: RowPopupHost
    /// When the player rests, and pages may be made.
    let player: PlayerRest
    let tabs: SettingsKeptTabs
    let input: (Spot) -> SettingsPageInput
    @Environment(\.screenCovered) private var covered
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.locale) private var locale

    private struct Rest: Equatable {
        let shown: Spot, turns: Bool, keeps: Bool, covered: Bool, generation: Int
    }

    private var keeps: Bool { !LightLook.on && duo == nil && !tabs.short }

    private func place(_ spot: Spot) -> Int { SettingsTab.on(side).firstIndex(of: spot.tab) ?? 0 }

    var body: some View {
        let shown = turn.shown, keeps = keeps, now = input(shown)
        // The rows of a page that is not the selected tab's are out of the controller's reach, also those of a tab that fades out
        let _ = focus.setUnreachable { [tabs, actions] id in tabs.holds(id) && !actions.reaches(id) }
        ZStack(alignment: .topLeading) {
            ForEach(tabs.mounted(shown, place: place), id: \.self) { spot in
                let live = spot == shown || spot == selected
                SettingsTabPage(input: tabs.input(spot, live: live) { $0 == shown ? now : input($0) }, ahead: !live, turn: turn, focus: focus, actions: actions, popups: popups, player: player, tabs: tabs)
                    .steady()
                    .modifier(PagePlace(turn: turn, spot: spot))
            }
        }
        .onChange(of: shown, initial: true) { tabs.showed(shown, keeps: keeps) }
        .onChange(of: Surroundings(profile: profile, appearance: now.appearance, locale: locale, width: stage.width, height: stage.height, scale: stage.scale)) { tabs.forget() }
        .onReceive(NotificationCenter.default.publisher(for: MemoryWarning.name)) { _ in tabs.release() }
        .onDisappear { focus.setUnreachable(nil) }
        .task(id: Rest(shown: shown, turns: turn.turning, keeps: keeps, covered: covered, generation: tabs.generation)) {
            guard keeps, !turn.turning else { return }
            if covered { await shed(shown) } else { await rest(shown) }
        }
    }

    /// Settings are closed or under another screen: the painted lists that nobody sees are memory for what is shown, so they go until the next rest.
    private func shed(_ shown: Spot) async {
        for spot in tabs.kept where spot != shown {
            guard await player.wait() else { return }
            tabs.drop(spot)
            try? await Task.sleep(for: PlayerRest.step)
        }
    }

    /// With the turn over and the player resting: the pages are made ready, those that are not [shown]'s neighbours go, and the missing ones are made.
    /// One thing in a step, and none once he does something.
    private func rest(_ shown: Spot) async {
        let wanted = SettingsKeptTabs.wanted(shown, before: tabs.before, on: side)
        tabs.keep(shown)
        for spot in tabs.kept.filter({ !wanted.contains($0) }).prefix(max(tabs.kept.count - SettingsKeptTabs.most, 0)) { tabs.drop(spot) }
        func step() async -> Bool {
            try? await Task.sleep(for: PlayerRest.step)
            return await player.wait()
        }
        guard await player.wait() else { return }
        for spot in tabs.kept where !wanted.contains(spot) {
            tabs.drop(spot)
            guard await step() else { return }
        }
        for spot in tabs.kept where spot != shown {
            guard let page = tabs.page(spot), !page.fresh else { continue }
            page.frames.toTop()
            page.fresh = true
            guard await step() else { return }
        }
        for spot in wanted where !tabs.kept.contains(spot) {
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

/// One tab's list and its help. Equal while what it shows is: the turn of the tabs draws none of it.
private struct SettingsTabPage: View, Equatable {
    let input: SettingsPageInput
    let turn: TabTurn<SettingsPageInput.Spot>
    let focus: FocusModel
    let actions: SettingsRowActions
    let popups: RowPopupHost
    let player: PlayerRest
    let tabs: SettingsKeptTabs
    /// Made while another tab is shown: no entrance of its rows.
    private let ahead: Bool
    @State private var page: SettingsPageState
    @Environment(\.stage) private var stage

    init(input: SettingsPageInput, ahead: Bool, turn: TabTurn<SettingsPageInput.Spot>, focus: FocusModel, actions: SettingsRowActions, popups: RowPopupHost,
         player: PlayerRest, tabs: SettingsKeptTabs) {
        (self.input, self.ahead, self.turn, self.focus, self.actions, self.popups, self.player, self.tabs) = (input, ahead, turn, focus, actions, popups, player, tabs)
        _page = State(initialValue: SettingsPageState(ahead: ahead))
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.input == b.input && a.turn === b.turn && a.focus === b.focus && a.actions === b.actions && a.tabs === b.tabs
    }

    private var spot: SettingsPageInput.Spot { input.spot }

    var body: some View {
        let _ = BodyCount.note("page", of: focus)
        arranged
            .environment(\.pageSight, page.sight)
            .onAppear { tabs.enter(spot, page) }
            .onDisappear { tabs.leave(spot, page) }
    }

    /// Makes what is missing of the page: [seen] in the display's frames, else while the player rests, the help last.
    private func grow(_ seen: Bool) async {
        await page.paced.grow(total: input.paged.shown.count, ahead: seen ? nil : player, full: { page.frames.full }, holds: { turn.turning && !page.frames.scrolled })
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
                        FollowedRow(id: popup.id, space: SettingsScreen.space, stands: actions.stands(popup.id)) { [popups] frame in DuoMotion.glide { popups.frame = frame } }
                    }
                }
            }
            .settingsListContent()
            // A tab that is made as it is opened starts an entrance (`rememberEntranceStagger(tab)`), its rows at their places' times
            // however many frames they are built after the list (``PacedRows``)
            .entranceScope(anchored: true, closed: ahead)
            .rowStack(input.paged.whole, width: narrow)
        }
        .settingsListScroll(
            focus: focus, contains: { [actions] in actions.reaches(AnyHashable($0)) }, headed: input.paged.headed, resetKey: AnyHashable(input.closings),
            fade: SettingsLayout.listFade(stage.compact), compact: stage.compact,
            reveal: Binding(get: { [reveal = input.reveal] in reveal }, set: { [actions] in if $0 == nil { actions.revealed() } }), frames: page.frames, seen: seen)
        .background { PageTurns(turn: turn, spot: spot, sight: page.sight, grow: grow) { [page, focus, rows] in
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
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            if let id = focus.focused as? String { frames.bring(id) }
        }
    }
}

/// Calls [shown] as the turn shows the page of [spot], and makes the rest of it ([grow]), begun anew as it is seen or not: a page that is opened
/// half made does not wait for the player to rest. A view of its own: the page does not read which one is shown.
private struct PageTurns: View {
    let turn: TabTurn<SettingsPageInput.Spot>
    let spot: SettingsPageInput.Spot
    let sight: PageSight
    let grow: (_ seen: Bool) async -> Void
    let shown: () -> Void
    @Environment(\.screenCovered) private var covered

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: turn.shown == spot, initial: true) { _, now in
                sight.seen = now
                if now { shown() }
            }
            .task(id: turn.shown == spot && !covered) { await grow(turn.shown == spot && !covered) }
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
            if page.helps || seen || selected {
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
