import DelosData
import DelosHost
import DelosInput
import DelosMedia
import SwiftUI

/// The settings of one app (the game's menu → App settings; `GameSettingsScreen` of DELOS for Android, docs/PER_APP_SETTINGS.md):
/// the eyebrow and the app's name over the game background, how many settings are custom for it and Reset all; the Stream /
/// Display / Audio / Controls tabs centred under it like the global settings, each with its custom count, and the rows of
/// those tabs in Settings' sections and order less the app-wide ones (``GameSettingsModel/appWide``), with the gliding
/// plate; and the description panel with where the focused value comes from. A row the app overrides carries the CUSTOM
/// badge and the profile's value and resets with X (or its round button on touch). Changes are stored at once and apply
/// to the next stream.
struct GameSettingsScreen: View {
    /// What the hint bar's adjust, reset and popover hints depend on.
    private struct HintKey: Equatable {
        let focus: AnyHashable?
        let custom: Int
        let popup: RowPopupKind?
        let opensPage: Bool
    }

    let hostID: String
    let app: HostApp
    let focus: FocusModel
    let navigator: Navigator
    let actions: ShellActions
    @Environment(\.delosColors) private var colors
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(HostStore.self) private var hosts
    @State private var model: GameSettingsModel
    @State private var popup: RowPopupState?
    @State private var gpuFit = GpuFitAsk()
    /// Where the popover's row went while it is open; nil: nowhere yet.
    @State private var popupFrame: CGRect?
    @State private var screenPlace = ScreenPlace()
    /// The row last focused, which Reset all gives the focus back to.
    @State private var lastRow: String?
    /// The compact help dock's laid-out height (points; 0 before it is laid out): the list ends over it.
    @State private var dockShown: CGFloat = 0

    static let resetAllID = "game-reset-all"
    nonisolated static let space = "game-settings"

    static func firstFocus() -> String { StreamSettingsForm.aspectRatio }

    init(hostID: String, app: HostApp, focus: FocusModel, navigator: Navigator, actions: ShellActions, profileID: String) {
        self.hostID = hostID
        self.app = app
        self.focus = focus
        self.navigator = navigator
        self.actions = actions
        _model = State(initialValue: GameSettingsModel(
            hostID: hostID, app: app, profileID: profileID, device: .current, host: { [hosts = actions.hosts] in hosts.host($0) }))
        // The banner blurs the app's art like the app's background
        _heroBlur = State(initialValue: AppearanceStore().load(profile: profileID).heroBlur)
    }

    @State private var tab = SettingsTab.stream
    /// The content's turn to the selected [tab] (L16, ``TabTurn``): the header follows [tab] at once, the list and its help ``TabTurn/shown``.
    @State private var turn = TabTurn(SettingsSpot(SettingsTab.stream))
    /// Where the player stands inside the tab (``SettingsPages``).
    @State private var place = SettingsPlace()
    @State private var heroBlur: Int
    private var spot: SettingsSpot<SettingsTab> { SettingsSpot(tab, place.page) }
    private var rows: [SettingRow] { paged(spot).shown }
    /// Controls lists its subpages, as in Settings: a page of app-wide rows alone is not here.
    private func paged(_ spot: SettingsSpot<SettingsTab>) -> PagedRows {
        PagedRows(model.rows(spot.tab, compact: stage.compact), pages: ControlsPages.of(spot.tab), page: spot.page, open: place.advanced) {
            SettingsPageText.custom(model.customCount($0))
        }
    }
    private var focusedRow: SettingRow? { rows.first { focus.focused == AnyHashable($0.id) } }

    var body: some View {
        let compact = stage.compact
        let right = 150 + stage.safe.trailing
        let margin = SettingsLayout.margin(stage)
        let edges = SettingsHeaderLayout.edges(stage)
        let bottom = SettingsLayout.bottom(stage)
        let headTop = GameSettingsLayout.headTop(stage)
        // GameSettingsScreen.kt:118-139: the shown tab's rows once, and every tab's custom count for its badge.
        // A stored GPU measurement redraws the rows (GpuFitRunner)
        let _ = GpuFitRunner.shared.revision
        // The header follows the selected tab at once, the content (rows, help) the one it shows (``TabTurn``)
        let current = turn.shown
        let paged = paged(current), rows = paged.shown
        let focusedRow = current == spot ? rows.first { focus.focused == AnyHashable($0.id) } : nil
        let count = model.overrides.count
        let counts = model.customCounts
        // One header row on the banner (``SettingsHeader``: the name, the tabs and Reset all as a circle); compact: the list at full
        // width under it and the description as a dock under the list
        let listTop = GameSettingsLayout.listTop(stage)
        let dockHeight = HelpDockLayout.height(
            stageHeight: stage.height, rowsTop: listTop + GameSettingsLayout.innerTop(compact),
            bottom: bottom, rowHeight: SettingsLayout.tallRow(stage))
        let besideList = compact && SettingsFit.variant(stage, rowsTop: listTop + GameSettingsLayout.compactListInnerTop) == .beside
        let docked = compact && !besideList
        let tall = duo?.pose == .tall
        let info = { (row: SettingRow) in (tall ? DuoHelp.unnamed(row) : row, model.isCustom(row.id), model.profileLabel(row.id), GameSettingsModel.valueLabel(row)) }
        // The compact dock measures every row's help for its one height
        let panel = GameSettingsPanel(app: app.title, row: focusedRow.map(info), counts: counts, docked: docked,
                                      rows: docked ? paged.whole.map { Optional(info($0)) } + [nil] : [nil])
        ZStack(alignment: .topLeading) {
            GameBanner(hostID: hostID, app: app, blur: heroBlur)
                .modifier(DuoBannerEdge())
            // The banner glides with the screen; what stands on it travels to its places in another layout of iPhone Duo
            ZStack(alignment: .topLeading) {
                // The eyebrow and the app's name (it keeps at least ``GameSettingsLayout/titleMin`` where the tabs need the room), the
                // tabs with their custom counts and Reset all as a circle, its accent badge the count of custom settings
                SettingsHeader(
                    tabs: GameSettingsModel.tabs.enumerated().map { index, tab in TabSpec(id: tab, icon: tab.icon, label: tab.label, badge: counts[index]) },
                    selected: tab, focus: focus, focusID: { "game-tab-\($0)" }, height: GameSettingsLayout.headHeight(stage),
                    titleKeeps: place.page == nil ? GameSettingsLayout.titleMin : .infinity, buttonID: Self.resetAllID,
                    // Choosing a tab moves the focus silently into its rows, as in Settings (Android `selectTab`)
                    onSelect: { next in select(next, sound: .select, intoRows: true) },
                    title: { title }, button: { resetCircle(count: count, size: SettingsLayout.searchSize(stage)) })
                    .offset(y: stage.px(headTop))
                // The content under the header row turns with the tab and switches it with a horizontal swipe (L16, ``TabSwipe``): the same as L1 / R1
                ZStack(alignment: .topLeading) {
                    if duo?.listAlone == true {
                        // iPhone Duo and its tent: the list alone, as in Settings; unfolded, its help and where a value comes from stand in the panel
                        list(paged, current: current)
                            .environment(\.rowCarriesHelp, true)
                            .padding(.leading, stage.px(edges.left - DuoSettings.listReach(stage)))
                            .padding(.trailing, stage.px(edges.right - DuoSettings.listReach(stage)))
                            .padding(.bottom, stage.px(bottom))
                            .background { DuoHelpSource(help: duoHelp(focusedRow, tab: current.tab, counts: counts), pick: { index in if let focusedRow { pick(focusedRow.id, index) } }) }
                            .duoSwap()
                    } else if besideList {
                        // The panel beside the list where the dock leaves fewer than three whole rows, the rows on two lines (SettingsFit)
                        let panelWidth = SettingsFit.panelWidth(stage)
                        let listWidth = stage.width - 2 * margin - panelWidth - SettingsFit.panelGap + 18
                        list(paged, current: current, narrow: listWidth - 2 * SettingsRowsRoom.side)
                            .frame(width: stage.px(listWidth))
                            .padding(.leading, stage.px(margin - 18))
                            .tvFocusSection(alignment: .leading)
                            .padding(.bottom, stage.px(bottom))
                        panel
                            .frame(width: stage.px(panelWidth))
                            .padding(.trailing, stage.px(margin))
                            .padding(.bottom, stage.px(bottom))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    } else if compact {
                        let reach = tall ? DuoSettings.listReach(stage) : 18
                        list(paged, current: current)
                            .frame(width: stage.px(stage.width - 2 * (margin - reach)))
                            .padding(.leading, stage.px(margin - reach))
                            .tvFocusSection(alignment: .leading)
                            // The dock has one height per list (its longest help): the list ends listGap over its top (GameSettingsScreen.kt `listBox`)
                            .padding(.bottom, stage.px(bottom + (tall ? DuoSettings.dockGap : HelpDockLayout.listGap)) + (dockShown > 0 ? dockShown : stage.px(dockHeight)))
                            .duoSwap()
                        panel
                            .frame(maxHeight: stage.px(tall ? DuoSettings.gameDock : dockHeight), alignment: .bottom)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockShown = $0 }
                            .padding(.horizontal, stage.px(margin))
                            .padding(.bottom, stage.px(bottom))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .background { if tall { DuoHelpSource(help: duoHelp(focusedRow, tab: current.tab, counts: counts), pick: { index in if let focusedRow { pick(focusedRow.id, index) } }) } }
                        .duoSwap()
                    } else {
                        // The list spans from 132 to 38 short of the panel, which starts where the global settings' panel does
                        list(paged, current: current)
                            .frame(width: stage.px(GameSettingsLayout.listWidth(stage)))
                            .padding(.leading, stage.px(GameSettingsLayout.listX + stage.safe.leading))
                            // tvOS: the list's focus section spans the stage, under the help too, so Down from any tab lands on its
                            // nearest row (as in Settings)
                            .tvFocusSection(alignment: .leading)
                            .padding(.bottom, stage.px(bottom))
                        panel
                            .frame(width: stage.px(SettingsFit.widePanel(stage)))
                            .padding(.trailing, stage.px(right))
                            .padding(.top, stage.px(GameSettingsLayout.panelTop(stage) - listTop))
                            .padding(.bottom, stage.px(bottom))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
                .erased()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .tabSwipe(turn: turn, selected: spot, place: { GameSettingsModel.tabs.firstIndex(of: $0.tab) ?? 0 }, count: GameSettingsModel.tabs.count, depth: SettingsSpot.depth) {
                    select(GameSettingsModel.step(tab, by: $0), sound: .tab)
                }
                .padding(.top, stage.px(listTop))
                if let popup, let row = rows.first(where: { $0.id == popup.id }) {
                    RowPopover(
                        row: row, kind: popup.kind, focus: popup.focus, anchor: popupFrame ?? screenPlace.frame(row.id, focus) ?? .zero, slider: popup.slider,
                        onPick: { index in pick(row.id, index) },
                        onReset: model.isCustom(row.id) ? { @MainActor in resetFromPopup(row.id) } : nil, onClose: { closePopup() })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .duoTravels(.shell)
        }
        .erased()
        .coordinateSpace(.named(Self.space))
        .tells(screenPlace)
        // DELOS Pearl and DELOS Tide that this GPU cannot fit grey out: the sizes of the app's settings are measured in the background
        .task(id: model.form.gpuSize) { await gpuFit.measure(model.form.gpuSize) }
        // A Pearl or Tide that is on but too slow for these settings is turned off (owner, 2026-12-14; GameSettingsScreen.kt:211-212)
        .onChange(of: model.form.gpuVerdict, initial: true) { _, verdict in if let verdict { model.turnOffWhatDoesNotFit(verdict) } }
        // The mark on the game's cover
        .onChange(of: model.overrides.isEmpty) { actions.customized.changed() }
        .wavesStill(under: popup != nil)
        .screenModal(popup?.focus)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            navigator.takeInput(focus) { command in capture(command) }
            if focusedRow == nil { focus.focus(Self.firstFocus()) }
        }
        .erased()
        // iPhone Duo folded or unfolded: Automatic resolution and Device native describe the display the app is on now
        .onChange(of: WindowPixels.of(CGSize(width: stage.width, height: stage.height), scale: stage.scale)) { model.device = .current }
        .onChange(of: duo?.rail == nil) { if popup != nil { closePopup() } }
        .onDisappear { navigator.releaseInput(focus) }
        // iPhone Duo: Reset all is a button of the rail while anything is the app's own
        .duoRailActions(model.overrides.isEmpty ? [] : [DuoRailAction(id: Self.resetAllID, icon: Symbols.reset, label: L("settings_game_reset_all"), run: resetAll)])
        .onChange(of: HintKey(focus: focus.focused, custom: model.overrides.count, popup: popup?.kind, opensPage: focusedRow.map { SettingsPage.isEntry($0.id) } == true), initial: true) {
            navigator.setHints(ScreenHints(
                adjustable: ShellHints.adjustable(focusedRow),
                rowOptions: RowOptions.of(focusedRow, custom: focusedRow.map { model.isCustom($0.id) } ?? false).opens,
                opensPage: focusedRow.map { SettingsPage.isEntry($0.id) } == true,
                rowPopup: popup?.kind), from: focus)
        }
        .onChange(of: focus.focused) { _, now in
            if let id = now as? String, rows.contains(where: { $0.id == id }) { lastRow = id }
        }
    }

    /// Another tab: the focus goes to its first row. [intoRows]: the tab was chosen on the tab itself, so the focus moves
    /// silently into the rows: a new tab's first row, the already selected tab's remembered row (Android `selectTab`).
    private func select(_ next: SettingsTab, sound: Cue, intoRows: Bool = false) {
        var target: String?
        if next != tab {
            actions.feedback?.play(.tab)
            tab = next
            place.leave()
            target = rows.first?.id
        } else if intoRows {
            target = lastRow.flatMap { id in rows.contains { $0.id == id } ? id : nil } ?? rows.first?.id
        } else {
            return
        }
        guard let target else { return }
        if intoRows { actions.feedback?.silenceNextFocus() }
        focus.focus(AnyHashable(target))
    }

    /// What iPhone Duo's panel says: the focused row's, or how many settings are the app's own.
    private func duoHelp(_ row: SettingRow?, tab: SettingsTab, counts: [Int]) -> DuoHelp {
        guard let row else {
            var help = DuoHelp(id: "game", icon: Symbols.tune, place: app.title, title: L("settings_game_panel_title"), about: L("settings_game_only_this_game", app.title), foot: L("settings_game_saved_note"))
            help.source = .init(custom: !model.overrides.isEmpty, title: GameSettingsText.customLabel(model.overrides.count), text: GameSettingsText.summary(counts))
            return help
        }
        var help = DuoHelp.settings(row, tab: tab, form: model.form, appearance: nil)
        if SettingsPage.isPart(row.id) {
            help.foot = L("settings_game_saved_note")
            help.source = .init(custom: !model.overrides.isEmpty, title: GameSettingsText.customLabel(model.overrides.count), text: GameSettingsText.summary(counts))
            return help
        }
        // The app's value goes back to the profile's, with the row's own Reset
        help.standard = nil
        help.foot = L("settings_game_saved_note")
        help.source = model.isCustom(row.id)
            ? .init(custom: true, title: L("settings_game_custom_title"), text: L("settings_game_profile_value_touch", model.profileLabel(row.id)))
            : .init(custom: false, title: L("settings_game_from_profile"), text: duo == nil ? L("settings_game_currently", GameSettingsModel.valueLabel(row)) : L("settings_game_only_this_game", app.title))
        return help
    }

    // MARK: Header

    /// Reset all as a glass circle (the header row's), dimmed and out of the focus while nothing is custom.
    private func resetCircle(count: Int, size: Double) -> some View {
        ZStack(alignment: .topTrailing) {
            if count > 0 {
                // Down returns to the row focused last (Android: `focusProperties { down = … }`)
                FocusItem(id: Self.resetAllID, model: focus, moves: [.down: AnyHashable(lastRow ?? Self.firstFocus())], action: { resetAll() }) { focused in
                    CircleIconButton(icon: Symbols.reset, focused: focused, size: size)
                }
                .accessibilityLabel(L("settings_game_reset_all") + " · " + GameSettingsText.customLabel(count))
                Text("\(count)")
                    .font(DelosFonts.figtree(stage.tpx(18), .bold))
                    .foregroundStyle(colors.onAccent.color)
                    .padding(.horizontal, stage.px(8))
                    .frame(minWidth: stage.px(30), minHeight: stage.px(30))
                    .background(Capsule().fill(colors.accent.color))
                    .offset(y: stage.px(-10))
                    .allowsHitTesting(false)
            } else {
                CircleIconButton(icon: Symbols.reset, focused: false, size: size).opacity(0.4)
            }
        }
    }

    /// The eyebrow ("App settings · the PC") over the app's name (`GameTitle`); on a subpage the app and the tab over the page's.
    private var title: some View {
        SettingsTitle(page: place.page, over: SettingsPageText.joined([app.title, tab.label])) {
            EyebrowTitle(eyebrow: L("settings_game_eyebrow", hosts.host(hostID)?.name ?? ""), name: app.title)
        }
    }

    // MARK: List

    /// [narrow]: how wide the rows of a narrow list are (``RowStack``).
    private func list(_ paged: PagedRows, current: SettingsSpot<SettingsTab>, narrow: Double? = nil) -> some View {
        // Reached by the controller: the selected tab's rows only; the leaving tab's are drawn, never reached (``TabTurn``)
        let rows = paged.shown, reachable = current == spot ? rows : self.rows
        return ScrollView(.vertical, showsIndicators: false) {
            SettingsRows(rows: rows, focus: focus) {
                SettingsPagedRows(rows: paged, focus: focus) { index, row in
                    FocusItem(
                        id: row.id, model: focus, moves: SettingsHeaderLayout.rowMoves(index: index, button: Self.resetAllID),
                        menu: { model.isCustom(row.id) ? resetMenu(row) : nil },
                        clickCue: row.value.pressCue, action: { activate(row) }, tap: { wasFocused in tapped(row, wasFocused: wasFocused) }
                    ) { focused in
                        SettingRowView(row: row, focused: focused, hostedPlate: true, entrance: min(index, Motion.staggerCap), onSlide: { value in
                            focus.focus(AnyHashable(row.id))
                            model.slide(row.id, to: value)
                        }, onStep: { direction in steppedByTouch(row, direction) }, onReset: { resetRow(row.id) })
                    }
                    .accessibilityStepper(row.adjustable) { direction in steppedByTouch(row, direction) }
                    .id(row.id)
                    .rowPlace(row, stage)
                }
            }
            .padding(.horizontal, stage.px(SettingsRowsRoom.side))
            .padding(.top, stage.px(stage.duo == nil ? GameSettingsLayout.innerTop(stage.compact) : SettingsRowsRoom.top))
            .padding(.bottom, stage.px(SettingsRowsRoom.bottom))
            .focusDrivenScroll()
            .background(alignment: .topLeading) {
                if let popup { FollowedRow(id: popup.id, space: Self.space, stands: screenPlace.frame(popup.id, focus)) { frame in DuoMotion.glide { popupFrame = frame } } }
            }
            .settingsListContent()
            // A tab that is switched starts a new entrance
            .entranceScope()
            // Inside the tab's identity: the rows of the tab before never hear how the new ones stand
            .rowStack(paged.whole, width: narrow)
            .id(current)
        }
        .settingsListScroll(
            focus: focus, contains: { id in reachable.contains { $0.id == id } }, headed: paged.headed, resetKey: AnyHashable(current),
            fade: SettingsLayout.listFade(stage.compact),
            compact: stage.compact)
        .frame(maxWidth: .infinity)
    }

    /// The right-menu / long-press menu of a custom row (`ContextMenu` with "Reset to profile value"); a slider's also opens its
    /// popover, which Options opens on a row that is not custom.
    private func resetMenu(_ row: SettingRow) -> ContextMenu {
        let adjust = RowPopupKind.of(row) == .slider && row.enabled
            ? [MenuItem(icon: Symbols.tune, label: L("shell_hint_adjust")) { openPopup(row) }] : []
        return ContextMenu(title: row.label, items: adjust + [
            MenuItem(icon: Symbols.reset, label: L("settings_game_reset_menu")) { resetRow(row.id) },
        ])
    }

    // MARK: Input

    /// The controller's and the keyboard's commands, before the focus gets them.
    private func capture(_ command: MenuCommand) -> Bool {
        if let popup { popup.capture(command, navigator: navigator, feedback: actions.feedback, close: closePopup); return true }
        // The tab before is still leaving: the moves wait for the new tab's rows (``TabTurn/holds(_:selected:)``)
        if turn.holds(command, selected: spot) { return true }
        switch command {
        case .previousTab, .nextTab:
            select(GameSettingsModel.step(tab, by: command == .nextTab ? 1 : -1), sound: .tab)
            return true
        case .left, .right:
            guard let row = focusedRow else { return false }
            if Self.stepHorizontally(row, by: command == .right ? 1 : -1, repeatCount: navigator.commandRepeat, change: {
                model.step(row.id, by: $0)
            }) { actions.feedback?.play(.step) }
            return true
        case .up:
            // A held Up stops at the first row; only a new press there goes on to Reset all
            return navigator.commandRepeat > 0 && focusedRow?.id == rows.first?.id
        case .options:
            // Options opens the popover a second tap opens (a custom choice's list ends with its reset); a custom slider or
            // a custom row without a popover leaves it to the router, which opens the row's menu
            guard let row = focusedRow else { return false }
            switch RowOptions.of(row, custom: model.isCustom(row.id)) {
            case .popup:
                actions.feedback?.play(.menuOpen)
                openPopup(row)
            case .refuse:
                actions.feedback?.play(.error)
            case .menu, .none:
                return false
            }
            return true
        case .back:
            // A subpage closes on its entry; a second B leaves
            guard let entry = place.close() else { return false }
            actions.feedback?.play(.back)
            actions.feedback?.silenceNextFocus()
            focus.focus(AnyHashable(entry))
            return true
        case .down, .accept, .menu, .toastAction, .mute, .previousSubTab, .nextSubTab:
            return false
        }
    }

    /// An entry opens its subpage on the first row, the switch shows the advanced rows; false: [row] is a setting.
    private func turned(_ row: SettingRow) -> Bool {
        if row.id == SettingsPage.advancedID {
            place.advanced.toggle()
            actions.feedback?.play(.toggle)
        } else if let page = ControlsPages.of(tab).first(where: { $0.entry == row.id }) {
            place.open(page)
            if let first = rows.first {
                actions.feedback?.silenceNextFocus()
                focus.focus(AnyHashable(first.id))
            }
        } else {
            return false
        }
        return true
    }

    /// Disabled rows consume the arrows without changing, as Android's `GameSettingsScreen` enabled rows do.
    static func stepHorizontally(_ row: SettingRow, by direction: Int, repeatCount: Int, change: (Int) -> Bool) -> Bool {
        guard row.enabled else { return false }
        if case .toggle = row.value { return false }
        var direction = direction
        if case let .slider(_, range, step, _, _) = row.value {
            direction *= StreamSettingsForm.sliderAcceleration(steps: (range.upperBound - range.lowerBound) / step, repeatCount: repeatCount)
        }
        return change(direction)
    }

    private func activate(_ row: SettingRow) {
        guard row.enabled else {
            actions.feedback?.play(.error)
            return
        }
        if turned(row) { return }
        // A text row opens the same dialog as in Settings and writes this app's value
        if case .text = row.value {
            openTextDialog(row)
            return
        }
        if model.step(row.id, by: 1) { actions.feedback?.play(row.value.changeCue) }
    }

    /// A text row's dialog, as Settings' (`SettingsScreen.openTextDialog`): the row's name, its help, one field with the
    /// value, Save. A value that does not fit says why in a toast and keeps the dialog open.
    private func openTextDialog(_ row: SettingRow) {
        guard case .text(let value) = row.value else { return }
        actions.layers.openDialog(DialogSpec(
            title: row.label, note: SettingsCatalog.spec(row.id)?.help ?? "",
            fields: [DialogField(icon: row.icon, initial: value, maxLength: 32)],
            confirm: L("settings_actions_save")
        ) { [model, actions] values in
            if let error = model.setText(row.id, values.first ?? "") {
                actions.feedback?.play(.error)
                actions.toasts.show(error, icon: Symbols.error)
                return false
            }
            return true
        })
    }

    /// A tap on a row (rules in ``RowTouch/of(_:wasFocused:enabled:canPopup:)``): the first tap focuses it and shows its help, a
    /// tap on the focused row flips it, or opens its options / its slider popover.
    private func tapped(_ row: SettingRow, wasFocused: Bool) {
        switch RowTouch.of(row.value, wasFocused: wasFocused, enabled: row.enabled, canPopup: RowPopupKind.of(row) != nil) {
        case .focusOnly:
            actions.feedback?.play(.move)
        case .activate:
            activate(row)
        case .pick, .adjust:
            actions.feedback?.play(.menuOpen)
            popupFrame = nil
            popup = RowPopupState.open(row) { value in model.slide(row.id, to: value) }
        case .error:
            actions.feedback?.play(.error)
        case .none:
            break
        }
    }

    /// A touch on a choice's arrow or on a switch: the row is focused for its help and changes at once.
    private func steppedByTouch(_ row: SettingRow, _ direction: Int) {
        focus.focus(AnyHashable(row.id))
        guard row.enabled else {
            actions.feedback?.play(.error)
            return
        }
        if turned(row) { return }
        if model.step(row.id, by: direction) { actions.feedback?.play(row.value.changeCue) }
    }

    private func pick(_ id: String, _ index: Int) {
        actions.feedback?.play(.select)
        model.pick(id, option: index)
        closePopup()
    }

    private func openPopup(_ row: SettingRow) {
        popupFrame = nil
        popup = RowPopupState.open(row) { value in model.slide(row.id, to: value) }
    }

    /// "Reset to profile value", the last item of a custom row's list.
    private func resetFromPopup(_ id: String) {
        actions.feedback?.play(.select)
        closePopup()
        resetRow(id)
    }

    private func closePopup() {
        if popup != nil { actions.feedback?.play(.menuClose) }
        withAnimation(.easeOut(duration: 0.2)) { popup = nil }
    }

    // MARK: Resets

    /// A reset never asks: it acts, says so, and the toast's Undo writes back what it removed.
    private func resetRow(_ id: String) {
        let backup = model.reset(id)
        actions.toasts.show(
            L("settings_game_reset_row_toast"), icon: Symbols.reset,
            action: ToastAction(label: L("settings_game_undo")) { model.restore(backup) })
    }

    private func resetAll() {
        guard !model.overrides.isEmpty else { return }
        let backup = model.resetAll()
        actions.toasts.show(
            L("settings_game_reset_all_toast"), icon: Symbols.reset,
            action: ToastAction(label: L("settings_game_undo")) { model.restore(backup) })
        // The pill dims now that nothing is custom: the focus goes back to the list, where it was
        focus.focus(AnyHashable(lastRow ?? Self.firstFocus()))
    }
}

/// The glass panel on the right (`GameSettingsPanel`): the focused row's icon on an accent disc, its name, where its value
/// comes from (custom for this app with the profile's value, or the profile's), its help and the autosave note. With
/// nothing focused it sums up how many settings the app customises. On a compact stage it is the dock under the list
/// (`HelpDock`): one scrolling body under the name, where the value comes from first, then the help, what the impact chips
/// mean and the autosave note.
private struct GameSettingsPanel: View {
    typealias RowInfo = (row: SettingRow, custom: Bool, profile: String, current: String)
    let app: String
    let row: RowInfo?
    /// The custom counts of Stream, Display, Audio and Controls.
    let counts: [Int]
    /// The compact dock under the list; otherwise the panel beside it (16:9, or a compact stage's ``SettingsFit`` beside; Android
    /// GameSettingsScreen.kt `GameSettingsPanel(dock)`).
    let docked: Bool
    /// Every row the compact dock may show (nil: nothing focused): the dock takes the height of the longest help (Android `HelpDock`).
    var rows: [RowInfo?] = [nil]
    @State private var tallest = 0.0
    private var count: Int { counts.reduce(0, +) }
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if docked { dock } else { panel }
    }

    /// The same room on all sides on iPhone Duo's upright inner display.
    private var padY: Double { duo?.pose == .tall ? HelpDockLayout.padX : HelpDockLayout.padY }

    private var dock: some View {
        VStack(alignment: .leading, spacing: stage.px(HelpDockLayout.bodyGap)) {
            HStack(spacing: stage.px(HelpDockLayout.titleGap)) {
                ZStack {
                    Circle().fill(colors.fill.color)
                    SymbolView(symbol: row?.row.icon ?? Symbols.tune, size: 28, color: colors.onFill, filled: true)
                }
                .frame(width: stage.px(HelpDockLayout.disc), height: stage.px(HelpDockLayout.disc))
                Text(row?.row.label ?? L("settings_game_panel_title"))
                    .font(DelosFonts.unbounded(stage.tpx(22)))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: stage.px(HelpDockLayout.disc))
            AutoScrollingHelp(identity: "\(row?.row.id ?? "game"):\(row?.row.help ?? "")", edgeFade: HelpDockLayout.fade) {
                area(row)
            }
            // The tallest help of the list, measured hidden at the area's width: the dock's one height (Android `HelpDock`)
            .background(alignment: .top) {
                TallestHelp(count: rows.count, height: $tallest) { area(rows[$0]) }
            }
        }
        .padding(.horizontal, stage.px(HelpDockLayout.padX))
        .padding(.vertical, stage.px(padY))
        // ONE height per list (Android `HelpDock`): the longest help of [rows], up to the dock's height; the list above follows its top
        .frame(maxHeight: HelpDockLayout.fitHeight(tallest, stage: stage, padY: padY))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .duoHelpDock()
    }

    /// The autosave note, under the help.
    private var savedNote: some View {
        HStack(spacing: stage.px(8)) {
            SymbolView(symbol: Symbols.checkCircle, size: 20, color: colors.text3)
            Text(L("settings_game_saved_note"))
                .font(DelosFonts.figtree(stage.tpx(17)))
                .foregroundStyle(colors.text3.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var panel: some View {
        SettingsHelpPanel(icon: row?.row.icon ?? Symbols.tune, identity: "\(row?.row.id ?? "game"):\(row?.row.help ?? "")",
                          title: row?.row.label ?? L("settings_game_panel_title"), gpuFit: row?.row.gpuFit, source: AnyView(sourceBox(row))) {
            Text(helpText(row))
                .font(DelosFonts.figtree(stage.tpx(22)))
                .lineSpacing(stage.tpx(22) * 0.45)
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            // A compact stage's narrow panel keeps the chips' legend right under the help
            if stage.compact, row?.row.impact != nil { ImpactLegend() }
        } foot: {
            // What the three chips of the focused row mean
            if !stage.compact, row?.row.impact != nil { ImpactLegend() }
            savedNote
                .padding(.top, stage.px(10))
        }
    }

    /// The dock's scrolling area of [row]: the benchmark's result, where the value comes from, the help, the chips' legend, the note.
    private func area(_ row: RowInfo?) -> some View {
        VStack(alignment: .leading, spacing: stage.px(HelpDockLayout.rowGap)) {
            if let note = row?.row.gpuFit { GpuFitHelp(note: note) }
            sourceBox(row)
            Text(helpText(row))
                .font(DelosFonts.figtree(stage.tpx(21)))
                .lineSpacing(stage.tpx(21) * 0.45)
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row?.row.impact != nil {
                ImpactLegend(sentence: false)
                ImpactLegendSentence()
            }
            savedNote
        }
    }

    private func helpText(_ row: RowInfo?) -> String {
        let help = row?.row.help ?? ""
        return help.isEmpty ? L("settings_game_only_this_game", app) : help
    }

    /// The panel's source box (`.src`): a quiet frame, violet while the value is custom.
    private func sourceBox(_ info: RowInfo?) -> some View {
        let row = info.flatMap { SettingsPage.isPart($0.row.id) ? nil : $0 }
        let custom = row?.custom ?? (count > 0)
        let tint = colors.accent3
        let icon = row == nil ? (count > 0 ? Symbols.tune : Symbols.checkCircle) : custom ? Symbols.tune : Symbols.accountCircle
        let title = row == nil ? GameSettingsText.customLabel(count)
            : custom ? L("settings_game_custom_title") : L("settings_game_from_profile")
        let body = row.map { source in
            if source.custom {
                #if os(iOS)
                L("settings_game_profile_value_touch", source.profile)
                #else
                L("settings_game_profile_value_button", source.profile, ControllerGlyphs.shared.mark(.west).text ?? "X")
                #endif
            } else {
                // Upright on iPhone Duo the dock never repeats the row's value
                duo?.pose == .tall ? L("settings_game_only_this_game", app) : L("settings_game_currently", source.current)
            }
        } ?? GameSettingsText.summary(counts)
        let shape = RoundedRectangle(cornerRadius: stage.px(20))
        return VStack(alignment: .leading, spacing: stage.px(8)) {
            HStack(spacing: stage.px(10)) {
                SymbolView(symbol: icon, size: 24, color: custom ? colors.accent3Text : colors.text2, filled: true)
                Text(title)
                    .font(DelosFonts.figtree(stage.tpx(20), .bold))
                    .foregroundStyle((custom ? colors.accent3Text : colors.text2).color)
            }
            Text(body)
                .font(DelosFonts.figtree(stage.tpx(20)))
                .foregroundStyle(colors.text2.color)
        }
        .padding(.horizontal, stage.px(20))
        .padding(.vertical, stage.px(16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(shape.fill(custom ? tint.opacity(0.22).color : colors.text.opacity(0.06).color))
        .overlay(shape.strokeBorder(custom ? tint.opacity(0.5).color : colors.line.color, lineWidth: stage.px(1)))
    }
}

// MARK: Custom marks of a row

/// The CUSTOM badge of a row the app overrides (`CustomBadge`), in capitals in every language.
struct CustomBadge: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(6)) {
            SymbolView(symbol: Symbols.tune, size: 17, color: colors.onAccent3, filled: true)
            Text(L("row_badge_custom").uppercased(with: .current))
                .font(DelosFonts.figtree(stage.tpx(14), .heavy))
                .tracking(stage.tpx(14) * 0.06)
                .foregroundStyle(colors.onAccent3.color)
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.leading, stage.px(7))
        .padding(.trailing, stage.px(10))
        .frame(height: stage.px(BetaBadge.height(stage)))
        .background(Capsule().fill(colors.accent3.color))
    }
}

/// The reset of a custom row (`RowResetButton`): a round button on touch, always there; otherwise a pill that shows on the
/// focused row (the controller's X resets it too).
struct RowResetButton: View {
    let focused: Bool
    var word = true
    let onReset: () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let tint = colors.accent3, visible = Self.touch || focused
        let look = HStack(spacing: stage.px(10)) {
            SymbolView(symbol: Symbols.reset, size: Self.touch ? 28 : 24, color: colors.accent3Text)
            if !Self.touch, word {
                Text(L("row_reset"))
                    .font(DelosFonts.figtree(stage.tpx(19), .bold))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, stage.px(Self.touch ? 0 : 16))
        .frame(minWidth: stage.px(Self.touch ? 52 : 0), minHeight: stage.px(Self.touch ? 52 : 46))
        .background(GlassShape(Capsule(), tint: tint.opacity(0.22), share: 1))
        .overlay(Capsule().strokeBorder(tint.opacity(0.5).color, lineWidth: stage.px(1)))
        Group {
            // On an Apple TV it only says what the controller's button does: a button of its own would take the focus
            #if os(tvOS)
            look
            #else
            Button(action: onReset) { look }.pressButton()
            #endif
        }
        .fixedSize()
        .accessibilityLabel(L("row_reset_to_profile"))
        // On the focused row alone; its room is always kept
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    static var touch: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
}

/// Where the App settings screen puts its banner, header row, list and panel (`GameSettingsLayout` of DELOS for Android), stage
/// pixels. The header row (``SettingsHeader``: the title block, the tabs and Reset all) starts at the settings family's top
/// (``SettingsLayout/top(_:)``); the list and the panel keep the global settings' distances under it.
enum GameSettingsLayout {
    /// The title block: the eyebrow (Figtree at its own line, 1.2 em: figtree.ttf hhea), ``titleGap`` and the game's name (Unbounded,
    /// the header row's title size).
    static let eyebrowSize = 16.0, eyebrowLine = 1.2, titleGap = 4.0, nameSize = SettingsHeaderLayout.titleSize, nameLine = 1.35
    /// From the header row's bottom to the list's top edge, and the list's padding over its first row: its first row 44 px under
    /// the row (compact 20), as in the global settings.
    static let headToList = 14.0, listInnerTop = 30.0, compactListInnerTop = 20.0, listX = 132.0
    /// The list's right edge stays this far from the panel.
    static let listGap = 38.0
    /// The wide layout's list, from ``listX`` to ``listGap`` short of the panel, whatever the panel's width is
    /// (``SettingsFit/widePanel(_:)``): 1080 at 1920, where the panel is 520 wide (`GameSettingsLayout.LIST_WIDTH_LESS`).
    static func listWidth(_ stage: Stage) -> Double {
        stage.width - stage.safe.leading - stage.safe.trailing - listX - listGap - SettingsFit.widePanel(stage) - SettingsLayout.titleX
    }
    /// The 520 px panel's top under the list's: level with the list's first row less the 14 px the global settings' list keeps.
    static let panelBelowList = listInnerTop - 14
    /// The banner reaches this far under the header row (its art fades out under the list's top); compact: a shorter banner.
    static let bannerBelowHead = 84.0, compactBannerBelowHead = 8.0
    /// The app's name keeps at least this much of the header row where the tabs need the room; the tabs scroll in the rest.
    static let titleMin = 240.0

    /// The padding above the list's first row.
    static func innerTop(_ compact: Bool) -> Double { compact ? compactListInnerTop : listInnerTop }

    /// The header's top: the settings family's.
    static func headTop(_ stage: Stage) -> Double { SettingsLayout.top(stage) }

    /// The title block's height: the eyebrow's line, the gap and the name's line, both lines zoomed with the interface size
    /// (Android `GameSettingsLayout.TITLE_HEIGHT`; here at the sizes ``Stage/tpx(_:)`` really draws, Apple TV's smallest text included).
    static func titleHeight(_ stage: Stage) -> Double {
        stage.textStagePx(eyebrowSize) * eyebrowLine + stage.textStagePx(SettingsHeaderLayout.titleSize(stage)) * nameLine + titleGap
    }

    /// The header row's height: the tab row's, or the title block's where that is taller.
    static func headHeight(_ stage: Stage) -> Double {
        if stage.duo != nil { return titleHeight(stage) + DuoSettings.tabsGap + DuoSettings.tabsHeight }
        return max(SettingsLayout.tabsHeight, titleHeight(stage))
    }

    /// The list's top edge, under the header row.
    static func listTop(_ stage: Stage) -> Double { headTop(stage) + headHeight(stage) + (stage.duo != nil ? DuoSettings.listGap : stage.compact ? 0 : headToList) }

    /// The 520 px panel's top on the taller shapes.
    static func panelTop(_ stage: Stage) -> Double { listTop(stage) + panelBelowList }

    /// The banner's height: it holds the header row.
    static func bannerHeight(_ stage: Stage) -> Double {
        headTop(stage) + headHeight(stage) + (stage.compact ? compactBannerBelowHead : bannerBelowHead)
    }
}

/// The banner (`GameBanner`): the app's artwork blurred like the app's background (the hero, else the cover, else the PC's box
/// art), the top of the hero's area; the placeholder art while there is no image. A scrim keeps the title legible on bright art,
/// and the strip fades into the page towards its bottom.
///
/// The hero's area is the one of a stage no taller than 16:9 (``bannerStageHeight``), so a 4:3 stage shows the same crop, band
/// and diagonal fade of the art as DELOS for Android's 16:9 stage: the art stays as dark and as blurred, relative to the
/// banner, instead of the taller area's larger band and weaker fade bringing it forward.
private struct GameBanner: View {
    let hostID: String
    let app: HostApp
    let blur: Int
    @Environment(HomeArt.self) private var art
    @Environment(HostStore.self) private var hosts
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @State private var lens: CGImage?

    var body: some View {
        let placeholder = GameArt(hostID: hostID, app: app)
        let height = GameSettingsLayout.bannerHeight(stage)
        let heroStageHeight = Self.bannerStageHeight(stageWidth: stage.width, stageHeight: stage.height)
        let area = HeroArea.of(stageWidth: stage.width, stageHeight: heroStageHeight)
        ZStack(alignment: .top) {
            PlaceholderArt(hue: placeholder.hue, hue2: placeholder.hue2, icon: placeholder.icon, glyphSize: 420, glyphRight: 84, glyphTop: -0.14, glyphAlpha: 0.14)
            // The stage-wide top of the hero's overscanned area (2100 x 1260 at 16:9), as the dashboard shows it at 16:9. An
            // overlay, so the wider picture overflows the banner evenly on both sides (Android's `requiredSize`) instead of
            // widening it, and the whole screen with it, the moment the art arrives
            Color.clear.overlay(alignment: .top) {
                // The dashboard's render of the same art (same area: a stage of 16:9 or wider) is usually in memory already: it
                // shows from the first frame, without a fade (Android's `HeroBitmaps.cached`), so the banner never starts on the
                // placeholder and swaps in the art later
                if let lens = lens ?? cachedLens(area: area) {
                    Image(decorative: lens, scale: 1)
                        .resizable()
                        .interpolation(.low)
                        .frame(width: stage.px(area.width), height: stage.px(area.height))
                        .offset(y: stage.px(-(area.height - heroStageHeight) / 2))
                        .transition(.opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)))
                }
            }
            LinearGradient(stops: [
                .init(color: colors.bg.opacity(0.7).color, location: 0), .init(color: colors.bg.opacity(0.2).color, location: 0.5),
                .init(color: colors.bg.opacity(0).color, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [colors.bg.opacity(0.15).color, colors.bg.opacity(0.55).color], startPoint: .top, endPoint: .bottom)
        }
        .frame(maxWidth: .infinity)
        .frame(height: stage.px(height), alignment: .top)
        .clipped()
        // The strip fades into the page over its lower 65 %. Opaque from its very top: Android's mask starts clear for one
        // stage pixel, a hairline on the Odin but a seam of the animated background on a denser screen
        .mask {
            LinearGradient(stops: [
                .init(color: .black, location: 0), .init(color: .black, location: 0.35), .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .task(id: "\(GameArt.key(hostID, app.id))#\(art.artwork.revision(hostID: hostID, appID: app.id))/\(blur)/\(area.width)x\(area.height)") {
            let image = await bannerImage()
            guard !Task.isCancelled, let image else { return }
            let result = await art.background(GameArt(hostID: hostID, app: app, image: image), blur: blur, area: area)
            guard !Task.isCancelled else { return }
            if result === lens || result === cachedLens(area: area) { lens = result; return }
            withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)) { lens = result }
        }
    }

    /// The stage height the banner's hero area is worked out for: the stage's own, at most 16:9 of its width (DELOS for
    /// Android's 1920 × 1080 stage), so a taller stage keeps the wide stage's crop.
    static func bannerStageHeight(stageWidth: Double, stageHeight: Double) -> Double {
        min(stageHeight, stageWidth * 1080 / 1920)
    }

    /// The banner's render if it is in memory already, from the same picks as ``bannerImage()`` in the same order.
    private func cachedLens(area: HeroArea) -> CGImage? {
        var sources: [CGImage?] = []
        if art.artwork.enabled {
            sources.append(art.cachedImage(hostID: hostID, appID: app.id, kind: .hero))
            sources.append(art.cachedImage(hostID: hostID, appID: app.id, kind: .cover))
        }
        sources.append(art.cachedBoxArt(hostID: hostID, appID: app.id))
        guard let image = sources.lazy.compactMap({ $0 }).first else { return nil }
        return art.cachedBackground(GameArt(hostID: hostID, app: app, image: image), blur: blur, area: area)
    }

    /// The hero as the dashboard picks it (the SteamGridDB hero, else its cover, else the PC's artwork).
    private func bannerImage() async -> CGImage? {
        if art.artwork.enabled {
            if let hero = await art.image(hostID: hostID, appID: app.id, kind: .hero) { return hero }
            if let cover = await art.image(hostID: hostID, appID: app.id, kind: .cover) { return cover }
        }
        return await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts)
    }
}

/// iPhone Duo beside its rail: the banner ends softly at the side of the other half, closed and while it opens the leading one, unfolded the
/// panel's. Nothing, and no layer, on any other device.
private struct DuoBannerEdge: ViewModifier {
    @Environment(\.duo) private var duo

    private func edge(soft: Bool, from side: UnitPoint) -> some View {
        LinearGradient(stops: [.init(color: soft ? .clear : .black, location: 0), .init(color: .black, location: 0.3)], startPoint: side,
                       endPoint: side == .leading ? .trailing : .leading)
    }

    func body(content: Content) -> some View {
        if let duo {
            let railed = duo.rail != nil, unfolded = duo.unfolded
            // The side the banner moves away from is soft as the glide begins, the one it moves to stays soft until it is there
            content
                .mask {
                    edge(soft: railed && !unfolded, from: .leading)
                        .animation(DuoMotion.current == nil ? nil : .easeOut(duration: 0.3).delay(unfolded ? 0.55 : 0), value: unfolded)
                }
                .mask { edge(soft: railed && unfolded, from: .trailing).animation(DuoMotion.current == nil ? nil : .easeOut(duration: 0.15), value: unfolded) }
        } else {
            content
        }
    }
}
