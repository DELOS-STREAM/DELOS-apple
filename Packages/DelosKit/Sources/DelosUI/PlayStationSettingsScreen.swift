import AVFAudio
import DelosData
import DelosInput
import DelosMedia
import enum DelosMedia.UpscalerMode
import DelosPlayStation
import SwiftUI

/// What the settings of a console differ in (`PsSettingsScreen.kt · ConsoleSettingsKind`); everything else is the same for every console.
@MainActor
struct ConsoleSettingsKind {
    /// Where a console's bitrate slider and its zones end, in kbit/s: [most] with the lock open or not, [sure] and [reported] by the picture's lines.
    struct Bitrate {
        let most: (_ unlocked: Bool) -> Int
        let sure: (Int) -> Int
        let reported: (Int) -> Int
        /// What the help says besides the zones.
        var note: String?
    }

    struct Tab {
        let label: String
        let icon: String
        let sections: [PlayStationSettingsScreen.Section]
        /// Its rows are settings, saved as they change; an account's are not, so its help has no autosave note.
        var saves = true
        /// Its subpages, whose rows are the [sections]' (none: the tab lists its rows itself).
        var pages: [SettingsPage] = []
    }

    let tabs: [Tab]
    /// Its own wording of a row's help, by the row's key.
    var help: [String: String] = [:]
    let bitrate: Bitrate
    /// "While L2": how the gyro's middle choice is named.
    let gyroAimHeld: String
    /// The help with nothing focused.
    let note: String
    /// A row only this console has; nil: one of the shared rows.
    var own: (_ key: String) -> SettingRow? = { _ in nil }
    /// The list such a row opens (``SettingValue/list(label:reading:)``).
    var list: (_ row: SettingRow) -> RowList? = { _ in nil }
    /// Changes such a row by [step], or to the option [pick]; false: a shared row.
    var change: (_ row: SettingRow, _ step: Int, _ pick: Int?) -> Bool = { _, _, _ in false }

    static var playStation: ConsoleSettingsKind {
        let icons = [Symbols.cast, Symbols.monitor, Symbols.networkCheck, Symbols.sportsEsports, Symbols.graphicEq, SettingsTab.appearance.icon]
        return ConsoleSettingsKind(
            // Appearance last, after Controls and Audio, as in Settings on a PC, with its name and icon
            tabs: zip([L("settings_tab_stream"), L("ps_settings_tab_picture"), L("ps_settings_tab_network"), L("settings_tab_controls"), L("settings_tab_audio"),
                       L("settings_tab_appearance")], zip(icons, PlayStationSettingsScreen.tabSections)).map { Tab(label: $0, icon: $1.0, sections: $1.1, pages: $1.0 == Symbols.sportsEsports ? ControlsPages.console : []) },
            bitrate: Bitrate(most: { $0 ? PlayStationSettings.unlockedMaxBitrateKbps : 50000 }, sure: PlayStationSettings.idealBitrateKbps(height:),
                             reported: PlayStationSettings.autoCeilingKbps(height:)),
            gyroAimHeld: L("ps_settings_gyro_aim_l2"), note: L("ps_settings_note"))
    }
}

/// The console's settings (`PsSettingsScreen` of DELOS for Android) with Settings' rules: a first tap focuses a row and shows
/// its help, a second flips a switch or opens the row's popover (a choice's options, a slider); Left and Right step a row,
/// Options opens its popover.
struct PlayStationSettingsScreen: View {
    let focus: FocusModel
    let navigator: Navigator
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(Toasts.self) private var toasts: Toasts?
    @Environment(Layers.self) private var layers: Layers?
    /// One store for the screen's life: the controller's commands run in a closure installed once, and a store made anew
    /// with every view value left them writing to one the screen no longer showed (Left and Right did not seem to work). It
    /// is made on its first read, not here: the root makes this view value again with every focus step, and a store made
    /// each time (it registers the console's defaults) took about 50 ms a step, which a held D-pad turned into a stutter.
    @State private var store: Store
    private var settings: PlayStationSettings { store.settings }
    @State private var tab = 0
    /// The content's turn to the selected [tab] (L16, ``TabTurn``): the header follows [tab] at once, the list and its help ``TabTurn/shown``.
    @State private var turn = TabTurn(SettingsSpot(0))
    /// Where the player stands inside the tab (``SettingsPages``).
    @State private var place = SettingsPlace()
    @State private var popup: RowPopupState?
    @State private var rowFrames: [String: CGRect] = [:]
    /// Internet play is on: switched on with a PSN sign-in kept (``PSNTokenStore``); follows its changes.
    @State private var internetPlay = PSNTokenStore.shared.isOn
    /// A PSN sign-in is kept, also while internet play is off: the switch reuses it, Sign out of PSN deletes it.
    @State private var psnSignedIn = PSNTokenStore.shared.isSignedIn
    /// One switch at a time: turning on may wait for PSN's refresh.
    @State private var switching = false
    /// The device the rows are for, as read last and again once the screen appears (not with every view value): it hides the rows a device has
    /// no use for, as Settings on a PC (PsSettingsScreen.kt:230, caps.hidden).
    @State private var device = StreamDevice.last
    /// The row focused first: the internet play switch after its sign-in screen, else the tab's first.
    @State private var startRow: String?
    /// The search, as in Settings (Android `Screen.PsSettingsSearch`): its own focus while it is open, the query and the row to
    /// return to.
    @State private var searchFocus: FocusModel?
    @State private var search = SettingsSearchModel()
    @State private var focusBeforeSearch: AnyHashable?
    /// The row focused last: Down from the search circle returns to it.
    @State private var lastRow: String?

    /// Where the settings return after internet play's sign-in screen (Android's `Screen.PsSettings` startTab and startRow):
    /// the Network tab and the switch.
    static var returnTo: (tab: Int, row: String)?

    /// The device shows and decodes HDR (``PlayStationStreamTarget/supportsHDR``).
    private let supportsHDR: Bool
    /// A PS5's settings, else a PS4's (#180): each model has its own, and a PS4's hide what it cannot stream.
    private let ps5: Bool
    private let kind: ConsoleSettingsKind
    /// The profile's appearance, for Appearance → Interface → Edge blur: the profile's one value, shared with Settings →
    /// Appearance on a PC (PsSettingsScreen.kt:107-113, `edgeBlurValue`); saved under [profileID].
    @Binding private var appearance: Appearance
    private let profileID: String

    init(focus: FocusModel, navigator: Navigator, ps5: Bool = true, kind: ConsoleSettingsKind? = nil, settings: PlayStationSettings? = nil,
         supportsHDR: Bool = PlayStationStreamTarget.supportsHDR, profileID: String = "", appearance: Binding<Appearance> = .constant(Appearance())) {
        self.focus = focus
        self.navigator = navigator
        self.ps5 = ps5
        self.kind = kind ?? .playStation
        self.supportsHDR = supportsHDR
        self.profileID = profileID
        _appearance = appearance
        _store = State(wrappedValue: Store { settings ?? PlayStationSettings(ps5: ps5) })
        if let back = Self.returnTo {
            Self.returnTo = nil
            _tab = State(wrappedValue: back.tab)
            _turn = State(wrappedValue: TabTurn(SettingsSpot(back.tab)))
            _startRow = State(wrappedValue: back.row)
        }
    }

    nonisolated static let space = "ps-settings"

    /// Holds the screen's ``PlayStationSettings``, made on the first read: cheap to make with every view value.
    @MainActor final class Store {
        private let make: () -> PlayStationSettings
        private(set) lazy var settings = make()
        init(_ make: @escaping () -> PlayStationSettings) { self.make = make }
    }

    private var tabs: [TabSpec<Int>] {
        kind.tabs.enumerated().map { TabSpec(id: $0.offset, icon: $0.element.icon, label: $0.element.label) }
    }
    private var spot: SettingsSpot<Int> { SettingsSpot(tab, place.page) }
    private func paged(_ spot: SettingsSpot<Int>) -> PagedRows { PagedRows(rows(tab: spot.tab), pages: kind.tabs[spot.tab].pages, page: spot.page, open: place.advanced) }
    private var focused: SettingRow? { rows.first { AnyHashable($0.id) == focus.focused } }
    static let searchID = "ps-settings-search"

    var body: some View {
        Group {
            if let searchFocus {
                // Every tab's rows; a result opens its tab on that row
                let found = searchRows, tabs = tabs
                let key = SettingsSearchModel.Key(source: .rows(found.map { .init(row: $0.row, place: tabs[$0.tab].label) }),
                                                  sizes: SettingsSearchView.sizes(stage))
                SettingsSearchView(model: search, focus: searchFocus, navigator: navigator) { row in
                    openResult(row, tab: found.first { $0.row.id == row.id }?.tab ?? tab)
                }
                .task(id: key) { await search.prepare(key, urgent: true) }
            } else {
                content
            }
        }
        .erased()
        .coordinateSpace(.named(Self.space))
        .wavesStill(under: popup != nil)
        .screenModal(searchFocus ?? popup?.focus)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: focus.focused) { _, now in
            if let id = now as? String, rows.contains(where: { $0.id == id }) { lastRow = id }
        }
        .onChange(of: HintKey(focus: focus.focused, popup: popup?.kind, searching: searchFocus != nil,
                            opensPage: focused.map { SettingsPage.isEntry($0.id) } == true), initial: true) {
            navigator.setHints(ScreenHints(adjustable: searchFocus == nil && ShellHints.adjustable(focused), opensPage: searchFocus == nil && focused.map { SettingsPage.isEntry($0.id) } == true,
                                           settingsSearch: searchFocus != nil, rowPopup: popup?.kind), from: focus)
        }
        .task {
            let now = StreamDevice.current
            if device != now { device = now }
            try? await Task.sleep(for: .milliseconds(150))
            if let row = startRow, rows.contains(where: { $0.id == row }) { focus.focus(row) }
            else if let first = rows.first { focus.focus(first.id) }
            navigator.takeInput(focus, capture: capture)
        }
        .onChange(of: appearance) { _, now in if !profileID.isEmpty { AppearanceStore().save(now, profile: profileID) } }
        .onReceive(NotificationCenter.default.publisher(for: PSNTokenStore.changed).receive(on: DispatchQueue.main)) { _ in
            internetPlay = PSNTokenStore.shared.isOn
            psnSignedIn = PSNTokenStore.shared.isSignedIn
        }
        .erased()
        // DELOS Pearl and DELOS Tide that this GPU cannot fit grey out: the sizes of these settings are measured in the background
        .task(id: gpuForm.gpuSize) { await GpuFitRunner.shared.measure(gpuForm.gpuSize) }
        // A Pearl or Tide that is on but too slow for these settings is turned off (owner, 2026-12-14; PsSettingsScreen.kt:233-234)
        .onChange(of: gpuForm.gpuVerdict, initial: true) { _, verdict in
            guard let verdict else { return }
            var form = gpuForm
            guard form.turnOffWhatDoesNotFit(verdict) else { return }
            settings.set(SettingKey.upscaler.rawValue, form.settings.bool(.upscaler))
            settings.set(SettingKey.frameGeneration.rawValue, form.settings.text(.frameGeneration))
        }
        .onDisappear { navigator.releaseInput(focus) }
        .onChange(of: duo?.rail == nil) { if popup != nil { closePopup() } }
        .duoRailActions(searchFocus == nil ? [DuoRailAction(id: Self.searchID, icon: Symbols.search, label: L("settings_screen_search"), run: openSearch)] : [])
    }

    /// Where Down from the header's circle goes: the row focused last on this tab, else its first row.
    private var downFromHeader: AnyHashable? {
        let rows = self.rows
        return (lastRow.flatMap { id in rows.contains { $0.id == id } ? id : nil } ?? rows.first?.id).map { AnyHashable($0) }
    }

    /// Every tab's rows with the tab they are on, for the search.
    private var searchRows: [(tab: Int, row: SettingRow)] {
        tabs.indices.flatMap { index in PagedRows.searched(rows(tab: index), kind.tabs[index].pages).map { (tab: index, row: $0) } }
    }

    private var content: some View {
        let (left, right) = SettingsHeaderLayout.edges(stage)
        let bottom = SettingsLayout.bottom(stage)
        let top = SettingsLayout.listTop(stage)
        return ZStack(alignment: .topLeading) {
            // "Settings", as on PC; the header row (``SettingsHeader``) with the search circle. tvOS: the tabs and the list below are
            // each a focus section across the stage, so Up and Down always find the other
            SettingsHeader(tabs: tabs, selected: tab, focus: focus, focusID: { "ps-tab-\($0)" },
                           buttonID: Self.searchID, onSelect: { select($0) },
                           title: { SettingsTitle(page: place.page, over: tabs[tab].label) },
                           button: { SearchCircle(focus: focus, id: Self.searchID, down: downFromHeader, action: openSearch) })
                .offset(y: stage.px(SettingsLayout.top(stage)))
                .erased()
            // The help beside a compact list where its dock leaves fewer than three whole rows, the rows on two lines (SettingsFit)
            let beside = SettingsFit.variant(stage, rowsTop: top + 14) == .beside
            if duo?.listAlone == true {
                // iPhone Duo and its tent: the list alone, as in Settings
                list
                    .environment(\.rowCarriesHelp, true)
                    .padding(.horizontal, -stage.px(DuoSettings.listReach(stage)))
                    .frame(width: stage.px(stage.width - left - right), height: stage.px(stage.height - top - bottom))
                    .tabSwipe(turn: turn, selected: spot, place: \.tab, count: tabs.count, depth: SettingsSpot.depth) { select(tab + $0) }
                    .offset(x: stage.px(left), y: stage.px(top))
                    .background { DuoHelpSource(help: duoHelp, pick: { index in if let focused { pick(focused, index) } }) }
                    .erased()
                    .duoSwap()
            } else {
            VStack(spacing: stage.px(16)) {
                HStack(alignment: .top, spacing: stage.px(beside ? SettingsFit.panelGap : 36)) {
                    list.erased().environment(\.rowValueUnder, beside).padding(.horizontal, duo?.pose == .tall ? -stage.px(DuoSettings.listReach(stage)) : 0)
                    if !stage.compact { help().frame(width: stage.px(SettingsFit.widePanel(stage))) }
                    if beside { help(beside: true).frame(width: stage.px(SettingsFit.panelWidth(stage))) }
                }
                if stage.compact && !beside {
                    help().frame(maxHeight: tall ? nil : stage.px(HelpDockLayout.height(stageHeight: stage.height,
                        rowsTop: top, bottom: bottom, rowHeight: SettingsLayout.tallRow(stage))))
                }
            }
            .frame(width: stage.px(stage.width - left - right), height: stage.px(stage.height - top - bottom))
            .tvFocusSection(alignment: .leading)
            // The content under the header turns with the tab and switches it with a horizontal swipe (L16, ``TabSwipe``): the same as L1 / R1
            .tabSwipe(turn: turn, selected: spot, place: \.tab, count: tabs.count, depth: SettingsSpot.depth) { select(tab + $0) }
            .offset(x: stage.px(left), y: stage.px(top))
            .background { if tall { DuoHelpSource(help: duoHelp, pick: { index in if let focused { pick(focused, index) } }) } }
            .erased()
            .duoSwap()
            }
            if let popup, let row = rows.first(where: { $0.id == popup.id }) {
                RowPopover(
                    row: row, kind: popup.kind, focus: popup.focus, anchor: rowFrames[row.id] ?? .zero, slider: popup.slider, list: popup.list,
                    onPick: { index in pick(row, index) }, onClose: closePopup)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .duoTravels(.shell)
    }
    private var list: some View {
        // Worked out once per body; a heading opens each section (PsSettingsScreen.kt:160-166). The list is Settings' own
        // (`SettingRowList` on Android, PsSettingsScreen.kt:160-170): one plate glides between the rows, the same padding, fades
        // and scroll margins; the rows report their frames in the content, where the scroll reads them
        let paged = paged(turn.shown), rows = paged.shown
        // Reached by the controller: the selected tab's rows only; the leaving tab's are drawn, never reached (``TabTurn``)
        let reachable = turn.shown == spot ? rows : self.rows
        return ScrollView(.vertical, showsIndicators: false) {
            SettingsRows(rows: rows, focus: focus) {
                SettingsPagedRows(rows: paged) { index, row in
                    FocusItem(id: row.id, model: focus, moves: SettingsHeaderLayout.rowMoves(index: index, button: Self.searchID),
                              clickCue: row.value.pressCue, action: { activate(row) },
                              tap: { wasFocused in tapped(row, wasFocused: wasFocused) }) { on in
                        SettingRowView(row: row, focused: on, hostedPlate: true, entrance: min(index, Motion.staggerCap), onSlide: { value in
                            focus.focus(AnyHashable(row.id))
                            slide(row.id, value)
                        }, onStep: { direction in steppedByTouch(row, direction) })
                    }
                    .accessibilityStepper(row.adjustable) { direction in steppedByTouch(row, direction) }
                    .id(row.id)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in DuoMotion.glide { rowFrames[row.id] = frame } }
                    .reportsRowFrame(row.id)
                    .rowPlace(row, stage)
                }
            }
            // Room for the focused row's scale and glow, which the scroll view would cut
            .padding(.horizontal, stage.px(18))
            .padding(.top, stage.px(SettingsRowsRoom.top))
            .padding(.bottom, stage.px(SettingsRowsRoom.bottom))
            .focusDrivenScroll()
            .coordinateSpace(.named(SettingsListScroll.contentSpace))
            // A tab that is switched starts a new entrance
            .entranceScope()
            .id(turn.shown)
        }
        .settingsListScroll(
            focus: focus, contains: { id in reachable.contains { $0.id == id } }, resetKey: AnyHashable(turn.shown),
            fade: SettingsLayout.listFade(stage.compact),
            compact: stage.compact)
        .frame(maxWidth: .infinity)
        // The rows stand on the side's background itself
    }
    /// iPhone Duo's upright inner display, whose dock holds the autosave note too.
    private var tall: Bool { duo?.pose == .tall }
    /// The shown tab's rows are settings.
    private var saves: Bool { kind.tabs[min(turn.shown.tab, kind.tabs.count - 1)].saves }
    private func noted(_ row: SettingRow) -> SettingRow {
        var row = DuoHelp.unnamed(row)
        if saves { row.help += "\n\n" + L("settings_game_saved_note") }
        return row
    }
    /// The help: the compact dock under the list, else the panel beside it (16:9, or a compact stage's beside column, [beside]).
    private func help(beside: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: stage.px(10)) {
            if stage.compact && !beside {
                // One height for the list: the longest of its rows' help (Android `HelpDock`)
                CompactHelpDock(tab: .stream, row: tall ? noted(helpRow) : helpRow, appearance: Appearance(), ambient: settings.streamSettings.ambientSettings,
                                rows: (paged(turn.shown).whole + [tabHelpRow]).map { tall ? noted($0) : $0 }, cap: tall ? DuoSettings.gameDock : nil)
            } else {
                // The autosave note at the panel's foot, in its scroll (Android PsSettingsScreen.kt `PsSettingsPanel`)
                DescriptionPanel(tab: .stream, row: helpRow, appearance: Appearance(), ambient: settings.streamSettings.ambientSettings,
                                 savedNote: saves)
            }
            if stage.compact && !beside && !tall && saves {
                let ink = colors.text3
                HStack(spacing: stage.px(8)) {
                    SymbolView(symbol: Symbols.checkCircle, size: 18, color: ink)
                    Text(L("settings_game_saved_note")).font(DelosFonts.figtree(stage.tpx(17)))
                }.foregroundStyle(ink.color).padding(.horizontal, stage.px(24))
            }
        }
    }
    /// What iPhone Duo's panel says about the focused row, or about the shown tab.
    private var duoHelp: DuoHelp {
        let row = helpRow, tab = tabs[min(turn.shown.tab, tabs.count - 1)].label
        guard row.id != "ps-tab-help" else { return DuoHelp(id: "ps-\(turn.shown.tab)", icon: row.icon, place: L("settings_screen_title"), title: tab, about: row.help, foot: saves ? L("settings_game_saved_note") : nil) }
        // Not the catalog's texts: they speak of a PC
        var help = DuoHelp.row(row, tab: tab, foot: saves ? L("settings_game_saved_note") : nil)
        if AmbientPreview.rows.contains(row.id) { help.preview = .ambient(settings.streamSettings.ambientSettings, reduced: false) }
        return help
    }
    private var helpRow: SettingRow {
        // The content that is drawn (``TabTurn/shown``): the help leaves with the old tab's content
        (turn.shown == spot ? focused : nil) ?? tabHelpRow
    }
    /// The help with nothing focused: the shown tab's name over the console's note.
    private var tabHelpRow: SettingRow {
        let shown = min(turn.shown.tab, tabs.count - 1)
        return SettingRow(id: "ps-tab-help", tab: .stream, section: "", icon: tabs[shown].icon ?? "",
                          label: tabs[shown].label, value: .toggle(false), help: kind.note)
    }
    private func select(_ value: Int) {
        let next = (value + tabs.count) % tabs.count
        guard next != tab else { return }
        layers?.feedback?.play(.tab)
        tab = next
        place.leave()
        if let first = rows.first { focus.focus(first.id) }
    }
    private func capture(_ command: MenuCommand) -> Bool {
        if let searchFocus { return captureSearch(command, searchFocus) }
        if let popup { popup.capture(command, navigator: navigator, feedback: layers?.feedback, close: closePopup); return true }
        // The tab before is still leaving: the moves wait for the new tab's rows (``TabTurn/holds(_:selected:)``)
        if turn.holds(command, selected: spot) { return true }
        switch command {
        case .previousTab, .nextTab: select(tab + (command == .nextTab ? 1 : -1)); return true
        case .toastAction:
            // Y opens the search, as in Settings, unless the toast that is shown has its own action
            guard toasts?.current?.action == nil else { return false }
            openSearch()
            return true
        case .left, .right:
            guard let focused else { return false }
            // A disabled row takes the arrows without changing; a held arrow speeds a slider up, as in Settings
            _ = GameSettingsScreen.stepHorizontally(focused, by: command == .right ? 1 : -1, repeatCount: navigator.commandRepeat) { direction in
                change(focused, direction)
                return true
            }
            return true
        case .options:
            guard let focused, focused.enabled, RowPopupKind.of(focused) != nil else { return false }
            layers?.feedback?.play(.menuOpen)
            popup = RowPopupState.open(focused, list: kind.list(focused)) { value in slide(focused.id, value) }
            return true
        case .back:
            // A subpage closes on its entry; a second B leaves
            guard let entry = place.close() else { return false }
            layers?.feedback?.play(.back)
            layers?.feedback?.silenceNextFocus()
            focus.focus(AnyHashable(entry))
            return true
        default: return false
        }
    }

    // MARK: Search

    /// Y, or the search circle: the field, the letter picker and the rows of every tab (Android `Screen.PsSettingsSearch`); the
    /// row focused now is kept for the way back.
    private func openSearch() {
        layers?.feedback?.play(.open)
        search.clear()
        focusBeforeSearch = focus.focused
        searchFocus = FocusModel(initial: AnyHashable(SettingsSearchView.initialFocus))
    }

    /// The commands while the search is open: B goes back to the row it was opened from, the focus has the rest; typing in the
    /// field takes the keys (Settings' `captureSearch`).
    private func captureSearch(_ command: MenuCommand, _ searchFocus: FocusModel) -> Bool {
        if navigator.isEditingText {
            if command == .back { navigator.isEditingText = false }
            return true
        }
        switch command {
        case .back:
            layers?.feedback?.play(.back)
            self.searchFocus = nil
            if let row = focusBeforeSearch { focus.focus(row) }
        case .accept:
            guard !navigator.swallowsAccept() else { break }
            if let feedback = layers?.feedback { feedback.activate(searchFocus.acceptCue) { searchFocus.handle(.accept) } } else { searchFocus.handle(.accept) }
        case .up, .down, .left, .right:
            if searchFocus.handle(command) { layers?.feedback?.play(.move) }
        case .previousTab, .nextTab, .previousSubTab, .nextSubTab, .menu, .options, .toastAction, .mute:
            break
        }
        return true
    }

    /// A result: its tab opens with the focus on that row.
    private func openResult(_ row: SettingRow, tab next: Int) {
        tab = next
        place.reveal(row.id, kind.tabs[next].pages)
        turn.show(spot)
        searchFocus = nil
        focus.focus(AnyHashable(row.id))
    }

    /// A or a click: a switch flips, a choice or a slider steps on.
    private func activate(_ row: SettingRow) {
        guard row.enabled else { layers?.feedback?.play(.error); return }
        if case .list = row.value {
            layers?.feedback?.play(.menuOpen)
            popup = RowPopupState.open(row, list: kind.list(row)) { _ in }
            return
        }
        change(row, 1)
    }

    /// A tap (``RowTouch``): the first focuses the row, a second flips a switch or opens the options / the slider.
    private func tapped(_ row: SettingRow, wasFocused: Bool) {
        switch RowTouch.of(row.value, wasFocused: wasFocused, enabled: row.enabled, canPopup: RowPopupKind.of(row) != nil) {
        case .focusOnly: layers?.feedback?.play(.move)
        case .activate: activate(row)
        case .pick, .adjust:
            layers?.feedback?.play(.menuOpen)
            popup = RowPopupState.open(row) { value in slide(row.id, value) }
        case .error: layers?.feedback?.play(.error)
        case .none: break
        }
    }

    /// A touch on a choice's arrow or on a switch: the row is focused for its help and changes at once.
    private func steppedByTouch(_ row: SettingRow, _ direction: Int) {
        focus.focus(AnyHashable(row.id))
        guard row.enabled else { layers?.feedback?.play(.error); return }
        change(row, direction)
    }

    private func pick(_ row: SettingRow, _ index: Int) {
        if kind.change(row, 0, index) {
            layers?.feedback?.play(.select)
            return closePopup()
        }
        if row.id == AppearanceForm.edgeBlur {
            var form = AppearanceForm(appearance: appearance)
            form.pick(row.id, option: index)
            appearance = form.appearance
        }
        let values = choices(row.id)
        if values.indices.contains(index) { settings.choose(row.id, values[index]) }
        layers?.feedback?.play(.select)
        closePopup()
    }

    private func slide(_ id: String, _ value: Int) {
        if id == "seekbar_bitrate_kbps" { settings.bitrateKbps = value }
        else if id == "ps_metered_bitrate" { settings.meteredBitrateKbps = value }
        else { settings.set(id, value) }
    }

    private func closePopup() {
        if popup != nil { layers?.feedback?.play(.menuClose) }
        withAnimation(.easeOut(duration: 0.2)) { popup = nil }
    }

    private struct HintKey: Equatable {
        let focus: AnyHashable?
        let popup: RowPopupKind?
        let searching: Bool
        let opensPage: Bool
    }
    private func change(_ row: SettingRow, _ direction: Int) {
        guard row.enabled else { return }
        if row.id == SettingsPage.advancedID {
            place.advanced.toggle()
            layers?.feedback?.play(.toggle)
            return
        }
        if let page = kind.tabs[tab].pages.first(where: { $0.entry == row.id }) {
            place.open(page)
            if let first = rows.first {
                layers?.feedback?.silenceNextFocus()
                focus.focus(first.id)
            }
            return
        }
        if kind.change(row, direction, nil) {
            layers?.feedback?.play(row.value.changeCue)
            return
        }
        switch row.value {
        case .toggle(let value):
            if row.id == "ps_microphone", !value {
                Task { @MainActor in
                    if await AVAudioApplication.requestRecordPermission() {
                        settings.microphone = true
                        layers?.feedback?.play(.toggle)
                    } else { toasts?.show(L("ps_microphone_denied"), icon: Symbols.warning, kind: .warning) }
                }
            } else if row.id == Self.internetPlayKey {
                switchInternetPlay(on: !value, row: row.id)
            } else { settings.set(row.id, !value); layers?.feedback?.play(.toggle) }
        case .action where row.id == Self.psnSignOutKey:
            confirmSignOut()
        case .action where row.id == DeviceBenchmarkSetting.id:
            // The device benchmark again, as on PC; back returns to these settings on this row (PsSettingsScreen.kt:366-372)
            Self.returnTo = (tab, row.id)
            layers?.feedback?.play(.select)
            navigator.push(.deviceBenchmark)
        case .choice where row.id == AppearanceForm.edgeBlur:
            var form = AppearanceForm(appearance: appearance)
            guard form.step(row.id, by: direction) else { return }
            appearance = form.appearance
            layers?.feedback?.play(.step)
        case .choice(_, _, let selected):
            let values = choices(row.id)
            guard !values.isEmpty else { return }
            settings.choose(row.id, values[((selected ?? 0) + direction + values.count) % values.count])
            layers?.feedback?.play(.step)
        case let .slider(value, range, step, _, _):
            let next = min(max(value + direction * step, range.lowerBound), range.upperBound)
            guard next != value else { return }
            settings.set(row.id, next)
            layers?.feedback?.play(.step)
        default: break
        }
    }
    /// The internet play switch (PsSettingsScreen.kt internetPlayRows, PsSettingsLogic.switchInternetPlay; owner, 2026-12-12:
    /// sign in once): off keeps the PSN sign-in; on reuses the kept one, refreshed silently when needed, and only without one,
    /// or when PSN refuses it, opens pairing's sign-in screen.
    private func switchInternetPlay(on want: Bool, row: String) {
        guard !switching else { return }
        switching = true
        let signedIn = psnSignedIn
        Task { @MainActor in
            let done = await Task.detached {
                PlayStationSettingsHelp.switchInternetPlay(want: want, signedIn: signedIn,
                    turnOn: { PSNTokenStore.shared.turnOn() }, turnOff: { PSNTokenStore.shared.turnOff() })
            }.value
            switching = false
            internetPlay = PSNTokenStore.shared.isOn
            psnSignedIn = PSNTokenStore.shared.isSignedIn
            switch done {
            case .off:
                layers?.feedback?.play(.toggle)
                toasts?.show(L("ps_internet_play_off"), icon: Symbols.public)
            case .on:
                layers?.feedback?.play(.toggle)
                toasts?.show(L("ps_internet_play_on"), icon: Symbols.public, kind: .success)
            case .signIn:
                Self.returnTo = (tab, row)
                layers?.feedback?.play(.select)
                navigator.push(.playStationInternetSignIn)
            }
        }
    }

    /// Sign out of PSN, after a confirmation: the kept sign-in and every console's PSN id go, internet play turns off.
    private func confirmSignOut() {
        layers?.feedback?.play(.open)
        layers?.openDialog(DialogSpec(title: L("ps_psn_sign_out_confirm_title"), note: L("ps_psn_sign_out_confirm_note"), fields: [],
                                      confirm: L("ps_psn_sign_out_confirm_action")) { _ in
            PSNTokenStore.shared.signOut()
            toasts?.show(L("ps_psn_signed_out"), icon: Symbols.logout)
            return true
        })
    }

    private func choices(_ key: String) -> [String] {
        switch key {
        case "list_resolution": PlayStationSettingsHelp.resolutions
        case "list_fps": ["30", "60"]
        case "video_format": ["neverh265", "forceh265"]
        case "ps_audio_buffer": ["low", "normal", "high"]
        case "ps_video_queue": ["few", "normal", "many"]
        case "ps_gyro_aim": ["off", "aim", "always"]
        case "frame_pacing": PlayStationSettings.framePacingChoices
        case "list_rumble_feel": RumblePreset.allCases.map(\.rawValue)
        default:
            if case .choice(let values) = SettingsCatalog.all.first(where: { $0.id == key })?.kind { values.map(\.value) } else { [] }
        }
    }
    private func toggle(_ key: String, _ name: String, _ help: String) -> SettingRow {
        let icon: String = switch key {
        case "ps_auto_bitrate": Symbols.networkCheck
        case "ps_unlock_bitrate": Symbols.manualBitrate
        case "ps_metered_auto_bitrate": Symbols.meteredNetwork
        case "ps_internet_handover": Symbols.wifiOff
        case "ps_keyframe_on_loss": Symbols.refresh
        case "ps_visible_loss": Symbols.highQuality
        case "ps_swap_channels": Symbols.swapHoriz
        case "ps_sound_on_device": Symbols.playerVolumeLow
        case "ps_microphone": Symbols.graphicEq
        case "ps_touchscreen_touchpad": Symbols.padDualsenseTouchpad
        default: Symbols.sportsEsports
        }
        return SettingRow(id: key, tab: .stream, section: "", icon: icon, label: L(name), value: .toggle(settings.bool(key)), help: L(help))
    }
    private func psChoice(_ key: String, _ name: String, _ description: String, _ labels: [String]) -> SettingRow {
        let index = choices(key).firstIndex(of: settings.string(key)) ?? 0
        return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.sportsEsports, label: L(name), value: .choice(label: labels[index], options: labels, selected: index), help: "\(labels[index])\n\n\(kind.help[key] ?? L(description))")
    }
    /// One titled group of a tab's rows (`PsSettingsSection`, PsSettingsLayout.kt:7).
    struct Section: Equatable {
        let titleKey: String
        let keys: [String]
    }

    /// Each tab's sections and rows in Android's order (`PsSettingsTab`, PsSettingsLayout.kt:10-87; presentation only, the
    /// console's settings keep their own store and dependencies). Android rows DELOS for Apple does not have are left out:
    /// `ps_video_queue` (Network; frames go straight from the receive queue to the decoder, there is no queue to size) and
    /// `ps_dualsense_usb` (Controllers; no USB DualSense driver). Sound on device shows on iPhone and iPad only (a USB
    /// DualSense is an audio output only there); the microphone is left out on Apple TV, which has none.
    static let tabSections: [[Section]] = [
        // Stream, as on PC (PsSettingsLayout.kt:12-25, owner's order): bitrate with its automatic switch right after it,
        // codec, HDR, then the bitrate extra; timing in its own section
        [
            Section(titleKey: "settings_section_video", keys: [
                "list_resolution", "list_fps", "seekbar_bitrate_kbps", "ps_auto_bitrate", "video_format", "checkbox_enable_hdr",
                "ps_unlock_bitrate", "ps_metered_bitrate", "ps_metered_auto_bitrate",
            ]),
            Section(titleKey: "settings_section_timing", keys: ["frame_pacing"]),
        ],
        // Picture
        [
            Section(titleKey: "settings_section_picture", keys: ["list_video_scale_mode", "list_display_cutout"]),
            Section(titleKey: "settings_section_enhancement", keys: [
                "checkbox_sgsr", "list_sgsr_quality", "list_pearl_net", "seekbar_sgsr_sharpness", "list_sgsr_supersampling_level", "list_frame_generation",
                // As on PC (owner, 2026-12-14; PsSettingsLayout.kt:41-43): the device benchmark again, then ignoring its limits
                DeviceBenchmarkSetting.id, SettingKey.ignoreGpuFit.rawValue,
            ]),
            Section(titleKey: "settings_native_section_displays", keys: ["checkbox_enable_pip"]),
            Section(titleKey: "settings_native_section_statistics", keys: ["checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite", SettingKey.statsSize.rawValue]),
        ],
        // Network
        [
            Section(titleKey: "settings_section_network", keys: ["checkbox_prevent_packet_loss", "ps_keyframe_on_loss", "ps_visible_loss"]),
            // Internet play (a PS5; not on Apple TV, which has no web view for Sony's sign-in): the opt-in, the handover of a
            // home stream to it, and the sign-out of the PSN sign-in it keeps
            Section(titleKey: "ps_settings_section_internet", keys: [internetPlayKey, "ps_internet_handover", psnSignOutKey]),
        ],
        // Controller, page by page (``ControlsPages``)
        ControlsPages.console.flatMap { page in
            page.groups.map { Section(titleKey: $0.titleKey ?? page.labelKey, keys: $0.keys) }
                + (page.advanced.isEmpty ? [] : [Section(titleKey: "debug_advanced_label", keys: page.advanced)])
        },
        // Audio
        [Section(titleKey: "settings_section_stream_audio", keys: ["ps_sound_on_device", "ps_audio_buffer", "ps_swap_channels", "ps_microphone"])],
        // Appearance: Ambient mode (DELOS-android #174), the same section as Settings → Appearance on a PC, with the console's own
        // values; then Interface → Edge blur, the profile's one value (PsSettingsLayout.kt:104-107; no row on Apple TV)
        [
            Section(titleKey: "title_ambient_mode", keys: [
                "checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur",
                "checkbox_ambient_remove_letterbox",
            ]),
            Section(titleKey: "settings_native_section_interface", keys: [AppearanceForm.edgeBlur]),
        ],
    ]

    /// Each tab's rows in order.
    static var tabKeys: [[String]] { tabSections.map { $0.flatMap(\.keys) } }

    private var rows: [SettingRow] { paged(spot).shown }

    /// The rows the GPU verdict decides on (StreamSettingsStore.kt:64-70).
    private static let gpuRows: Set<String> = [
        SettingKey.upscaler.rawValue, SettingKey.upscalerMode.rawValue, SettingKey.pearlNet.rawValue, SettingKey.upscalerSupersampling.rawValue,
        SettingKey.frameGeneration.rawValue,
    ]

    /// The console's settings as Settings sees them, for this device's GPU verdict (``StreamSettingsForm/gpuVerdict``).
    private var gpuForm: StreamSettingsForm {
        var form = StreamSettingsForm(settings: settings.streamSettings, device: device ?? .current)
        form.gpuTesting = GpuFitRunner.shared.testing(form.gpuSize)
        return form
    }

    /// The rows of the tab [tab], each in its section.
    func rows(tab: Int) -> [SettingRow] {
        let sensa = RazerHaptics.sensaConnected
        let gpu = gpuForm
        let mode = UpscalerMode(value: settings.string(SettingKey.upscalerMode.rawValue))
        return kind.tabs[tab].sections.flatMap { section in
            section.keys.compactMap { key -> SettingRow? in
                guard device.map({ Self.shows(key, device: $0) }) ?? true, Self.shows(key, sensa: sensa),
                      StreamSettingsForm.shown(key, mode: mode) else { return nil }
                guard Self.shows(key, supportsHDR: supportsHDR, hdr: settings.hdr), Self.shows(key, ps5: ps5),
                      ps5 || !PlayStationSettings.ps5Only.contains(key), var row = row(key) else { return nil }
                row.section = L(section.titleKey)
                // DELOS Pearl and DELOS Tide follow the one GPU verdict of Settings (PsSettingsScreen.kt:265-268): greyed out
                // when they do not fit, the benchmark's result on the row and in its help
                if Self.gpuRows.contains(key), let spec = SettingsCatalog.spec(key) {
                    row.enabled = row.enabled && gpu.isEnabled(spec)
                    row.gpuFit = gpu.gpuFit(key)
                }
                return row
            }
        }
    }

    /// Whether `key` has a row while a Kishi V3 Pro XL is connected ([sensa]): it plays the DualSense haptics as Sensa HD
    /// frames, which the Rumble feel presets do not shape, so that row is left out; the strength stays.
    static func shows(_ key: String, sensa: Bool) -> Bool {
        !(sensa && key == "list_rumble_feel")
    }

    /// The internet play switch's row id: not a stored setting (``PSNTokenStore``).
    static let internetPlayKey = "ps_internet_play"
    /// Sign out of PSN's row id: an action, shown while a PSN sign-in is kept.
    static let psnSignOutKey = "ps_psn_sign_out"

    /// Internet play's rows show for a PS5 only (a PS4 keeps the LAN path), and not on Apple TV: it has no web view for
    /// Sony's sign-in (a technical limit; docs/ARCHITECTURE.md).
    static func shows(_ key: String, ps5: Bool) -> Bool {
        guard key == internetPlayKey || key == "ps_internet_handover" || key == psnSignOutKey else { return true }
        #if os(tvOS)
        return false
        #else
        return ps5
        #endif
    }

    /// Whether `key` has a row on `device`: a catalog row the device hides on a PC (``StreamDevice/hides(_:)``, Android's
    /// `SettingsCapabilities.hidden`: Camera cutout without a cutout, the device's motion and vibration without them, Picture in
    /// Picture where there is none) is left out here too.
    static func shows(_ key: String, device: StreamDevice) -> Bool {
        guard let spec = SettingsCatalog.all.first(where: { $0.id == key }) else { return true }
        return !device.hides(spec)
    }

    /// Whether `key` has a row on this device. HDR only where the device shows and decodes it, as Android leaves out the rows
    /// `SettingsCapabilities` hides (PsSettingsScreen.kt:221, SettingsCapabilities.kt:135), and as on PC also while it is
    /// stored as on (``StreamSettingsForm``), so the switch that asked for it can turn it off.
    static func shows(_ key: String, supportsHDR: Bool, hdr: Bool) -> Bool {
        key != "checkbox_enable_hdr" || supportsHDR || hdr
    }

    private func row(_ key: String) -> SettingRow? {
        if let own = kind.own(key) { return own }
        switch key {
        case AppearanceForm.edgeBlur: return AppearanceForm(appearance: appearance).edgeBlurRow
        case "ps_auto_bitrate": return toggle(key, "ps_settings_auto_bitrate_title", "ps_settings_auto_bitrate_description")
        case "ps_unlock_bitrate":
            var row = toggle(key, "ps_settings_unlock_bitrate_title", "ps_settings_unlock_bitrate_description")
            row.enabled = !settings.autoBitrate
            return row
        case "ps_keyframe_on_loss": return toggle(key, "ps_settings_keyframe_title", "ps_settings_keyframe_description")
        case "ps_metered_bitrate":
            let help = kind.help[key] ?? L("ps_settings_metered_bitrate_description"), most = kind.bitrate.most(false)
            return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.meteredNetwork, label: L("title_seekbar_metered_bitrate"),
                              value: .slider(value: min(settings.meteredBitrateKbps, most), range: 2000...most, step: PlayStationSettings.meteredBitrateStepKbps,
                                             divisor: 1000, unit: " Mbit/s"), help: help)
        case "ps_metered_auto_bitrate":
            return toggle(key, "ps_settings_metered_auto_bitrate_title", "ps_settings_metered_auto_bitrate_description")
        case Self.internetPlayKey:
            return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.public, label: L("ps_settings_internet_play_title"),
                              value: .toggle(internetPlay), help: L("ps_settings_internet_play_description"))
        case "ps_internet_handover":
            var row = toggle(key, "ps_settings_internet_handover_title", "ps_settings_internet_handover_description")
            row.enabled = internetPlay
            return row
        case DeviceBenchmarkSetting.id:
            // Where DELOS Pearl and DELOS Tide run, as Settings → Display (Apple TV offers them, unlike Android's TV)
            guard device?.upscaler ?? true else { return nil }
            return DeviceBenchmarkSetting.rows(.display, offered: true).first
        case Self.psnSignOutKey:
            guard psnSignedIn else { return nil }
            return SettingRow(id: key, tab: .stream, section: "", icon: Symbols.logout, label: L("ps_settings_psn_sign_out_title"),
                              value: .action(label: nil), help: L("ps_settings_psn_sign_out_description"))
        case "ps_visible_loss": return toggle(key, "ps_settings_visible_loss_title", "ps_settings_visible_loss_description")
        case "ps_touchscreen_touchpad": return toggle(key, "ps_settings_touchscreen_touchpad_title", "ps_settings_touchscreen_touchpad_description")
        case "ps_gyro_aim":
            return psChoice(key, "ps_settings_gyro_aim_title", "ps_settings_gyro_aim_description",
                            [L("ps_settings_gyro_aim_off"), kind.gyroAimHeld, L("ps_settings_gyro_aim_always")])
        case "ps_gyro_aim_h", "ps_gyro_aim_v":
            let axis = key.suffix(1)
            return SettingRow(id: key, tab: .controls, section: "", icon: Symbols.sportsEsports, label: L("ps_settings_gyro_aim_\(axis)_title"),
                              value: .slider(value: settings.integer(key), range: 25...300, step: 5, divisor: 1, unit: " %"),
                              help: L("ps_settings_gyro_aim_\(axis)_description"))
        case "ps_audio_buffer":
            return psChoice(key, "ps_settings_audio_buffer_title", "ps_settings_audio_buffer_description",
                            [L("ps_settings_audio_buffer_low"), L("ps_settings_audio_buffer_normal"), L("ps_settings_audio_buffer_high")])
        case "ps_swap_channels": return toggle(key, "ps_settings_swap_channels_title", "ps_settings_swap_channels_description")
        case "ps_sound_on_device":
            #if os(iOS)
            return toggle(key, "title_checkbox_sound_on_device", "summary_checkbox_sound_on_device")
            #else
            return nil
            #endif
        case "ps_microphone":
            #if os(tvOS)
            return nil
            #else
            return toggle(key, "ps_settings_microphone_title", "ps_settings_microphone_description")
            #endif
        default: return catalogRow(key)
        }
    }

    private var maximumBitrate: Int { kind.bitrate.most(settings.unlockBitrate) }

    private func catalogRow(_ key: String) -> SettingRow? {
        guard let spec = SettingsCatalog.all.first(where: { $0.id == key }) else { return nil }
        let value: SettingValue
        if key == "seekbar_bitrate_kbps" { value = .slider(value: min(settings.bitrateKbps, maximumBitrate), range: 2000...maximumBitrate, step: 1000, divisor: 1000, unit: " Mbit/s") }
        else if !choices(key).isEmpty {
            let options = choices(key)
            let labels: [String]
            if key == "video_format" { labels = ["H.264", "HEVC"] }
            else if key == "frame_pacing" { labels = [L("pacing_fast_vsync"), L("pacing_latency"), L("pacing_balanced"), L("pacing_smoothness")] }
            else if key == "list_rumble_feel" { labels = RumblePreset.allCases.map { L($0.labelKey) } }
            else if key == "list_resolution" { labels = options }
            else if case .choice(let catalog) = spec.kind { labels = catalog.map(\.label) }
            else { labels = options }
            let index = options.firstIndex(of: settings.string(key)) ?? 0
            value = .choice(label: labels[index], options: labels, selected: index)
        } else if case let .slider(range, step, divisor, unit) = spec.kind { value = .slider(value: settings.integer(key), range: range, step: step, divisor: divisor, unit: unit) }
        else { value = .toggle(settings.bool(key)) }
        var help = key == "seekbar_bitrate_kbps" ? ([L("ps_settings_bitrate_zones")] + [kind.bitrate.note].compactMap(\.self)).joined(separator: "\n\n") : PlayStationSettingsHelp.key(for: key).map { L($0) } ?? spec.help ?? L("ps_settings_note")
        if key == "frame_pacing", let chosen = PlayStationSettingsHelp.pacing(settings.string(key)) { help = "\(chosen)\n\n\(help)" }
        if case .choice(let current, _, _) = value { help = "\(current)\n\n\(help)" }
        var row = SettingRow(id: key, tab: .stream, section: "", icon: spec.icon, label: spec.label, value: value, help: help, enabled: (key != "seekbar_bitrate_kbps" || !settings.autoBitrate) && (spec.dependency.map { settings.bool($0) } ?? true))
        if key == "seekbar_bitrate_kbps" {
            row.sliderZones = [
                SliderZone(limit: kind.bitrate.sure(settings.height), color: colors.status.online),
                SliderZone(limit: kind.bitrate.reported(settings.height), color: colors.status.high),
                SliderZone(limit: kind.bitrate.most(true), color: colors.status.over)
            ]
        }
        return row
    }
}

/// Console-specific descriptions from Android's PsSettingsScreen.
enum PlayStationSettingsHelp {
    static let resolutions = ["640x360", "1280x720", "1920x1080"]
    static func key(for setting: String) -> String? {
        switch setting {
        case "list_resolution": "ps_help_list_resolution"
        case "list_fps": "ps_help_list_fps"
        case "video_format": "ps_help_video_format"
        case "checkbox_enable_hdr": "ps_help_checkbox_enable_hdr"
        case "frame_pacing": "ps_help_frame_pacing"
        // The PC's texts say that the stream menu keeps a change for that app: a console's go to its settings, for every game
        case "checkbox_sgsr": "ps_help_checkbox_sgsr"
        case "list_sgsr_supersampling_level": "ps_help_list_sgsr_supersampling_level"
        default: nil
        }
    }

    /// What the chosen frame pacing does on a console: the PC's text where that is true of both.
    static func pacing(_ mode: String) -> String? {
        switch FramePacing(rawValue: mode) {
        case .fastVSync: L("ps_help_frame_pacing_fast_vsync")
        case .lowestLatency: L("help_frame_pacing_latency")
        case .balanced: L("help_frame_pacing_balanced")
        case .smoothness: L("help_frame_pacing_smoothness")
        default: nil
        }
    }

    /// What setting the internet play switch did (`PsSettingsLogic.InternetSwitch`): off, on with the kept sign-in, or a
    /// sign-in is needed first.
    enum InternetSwitch: Sendable { case off, on, signIn }

    /// The internet play switch set to [want] (`PsSettingsLogic.switchInternetPlay`; owner, 2026-12-12: sign in once): off
    /// keeps the PSN sign-in ([turnOff]); on reuses the kept one ([signedIn]; [turnOn] refreshes it when needed), and only
    /// without one, or when PSN refuses it, the sign-in opens. Blocking ([turnOn] may ask PSN).
    static func switchInternetPlay(want: Bool, signedIn: Bool, turnOn: () -> Bool, turnOff: () -> Void) -> InternetSwitch {
        if !want { turnOff(); return .off }
        return signedIn && turnOn() ? .on : .signIn
    }
}
