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
    }

    let hostID: String
    let app: HostApp
    let focus: FocusModel
    let navigator: Navigator
    let actions: ShellActions
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(HostStore.self) private var hosts
    @State private var model: GameSettingsModel
    @State private var popup: RowPopupState?
    @State private var rowFrames: [String: CGRect] = [:]
    /// The row last focused, which Reset all gives the focus back to.
    @State private var lastRow: String?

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
    @State private var heroBlur: Int
    @State private var tabsX = 0.0
    /// Reset all's width (stage px), for the room the chip gives up while it has the focus.
    @State private var resetWidth = 0.0
    private var rows: [SettingRow] { model.rows(tab, compact: stage.compact) }
    private var focusedRow: SettingRow? { rows.first { focus.focused == AnyHashable($0.id) } }

    var body: some View {
        let compact = stage.compact
        let left = 150 + stage.safe.leading, right = 150 + stage.safe.trailing
        let margin = SettingsLayout.margin(stage)
        let bottom = SettingsLayout.bottom(stage)
        let headTop = GameSettingsLayout.headTop(stage)
        // GameSettingsScreen.kt:118-139: the shown tab's rows once, and every tab's custom count for its badge.
        // A stored GPU measurement redraws the rows (GpuFitRunner)
        let _ = GpuFitRunner.shared.revision
        let current = tab
        let rows = model.rows(current, compact: compact)
        let focusedRow = rows.first { focus.focused == AnyHashable($0.id) }
        let count = model.overrides.count
        let counts = model.customCounts
        // Compact (GameSettingsScreen.kt:231-246): one header row on a shorter banner, the list at full width under it and the
        // description as a dock under the list
        let listTop = GameSettingsLayout.listTop(stage)
        let dockHeight = HelpDockLayout.height(
            stageHeight: stage.height, rowsTop: listTop + GameSettingsLayout.innerTop(compact),
            bottom: bottom, rowHeight: SettingsLayout.tallRow(stage))
        let panel = GameSettingsPanel(
            app: app.title, row: focusedRow.map { row in
                (row, model.isCustom(row.id), model.profileLabel(row.id), GameSettingsModel.valueLabel(row))
            }, counts: counts)
        ZStack(alignment: .topLeading) {
            GameBanner(hostID: hostID, app: app, blur: heroBlur)
            if compact {
                compactHeader(count: count, counts: counts, current: current, margin: margin)
                    .frame(height: stage.px(GameSettingsLayout.headHeight(stage)))
                    .offset(y: stage.px(headTop))
            } else {
                header(count: count)
                    .frame(height: stage.px(GameSettingsLayout.headHeight(stage)))
                    .padding(.leading, stage.px(left))
                    .padding(.trailing, stage.px(right))
                    .padding(.top, stage.px(headTop))
                // Centred on the stage, like the global settings' tabs
                tabRow(counts: counts, current: current, left: SettingsLayout.titleX, right: stage.width - SettingsLayout.titleX)
                    .frame(height: stage.targetPx(SettingsLayout.tabsHeight))
                    .frame(maxWidth: .infinity)
                    .tvFocusSection()
                    .offset(y: stage.px(GameSettingsLayout.tabsTop(stage)))
                    // A TV's focused tab opens the gap under the header (the tab row moves down)
                    .breathingOffset(GameSettingsLayout.headTabs, beforeLit: false, afterLit: SettingsTabs.hasFocus(focus))
            }
            if compact, SettingsFit.variant(stage, rowsTop: listTop + GameSettingsLayout.compactListInnerTop) == .beside {
                // The panel beside the list where the dock leaves fewer than three whole rows, the rows on two lines (SettingsFit)
                let panelWidth = SettingsFit.panelWidth(stage)
                list(rows, current: current)
                    .environment(\.rowValueUnder, true)
                    .frame(width: stage.px(stage.width - 2 * margin - panelWidth - SettingsFit.panelGap + 18))
                    .padding(.leading, stage.px(margin - 18))
                    .tvFocusSection(alignment: .leading)
                    .padding(.top, stage.px(listTop))
                    .padding(.bottom, stage.px(bottom))
                panel
                    .frame(width: stage.px(panelWidth))
                    .padding(.trailing, stage.px(margin))
                    .padding(.top, stage.px(listTop))
                    .padding(.bottom, stage.px(bottom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            } else if compact {
                list(rows, current: current)
                    .frame(width: stage.px(stage.width - 2 * (margin - 18)))
                    .padding(.leading, stage.px(margin - 18))
                    .tvFocusSection(alignment: .leading)
                    .padding(.top, stage.px(listTop))
                    .padding(.bottom, stage.px(bottom + dockHeight + HelpDockLayout.listGap))
                panel
                    .frame(height: stage.px(dockHeight))
                    .padding(.horizontal, stage.px(margin))
                    .padding(.bottom, stage.px(bottom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            } else {
                // The list spans from 132 to 38 short of the panel, which starts where the global settings' panel does
                list(rows, current: current)
                    .frame(width: stage.px(stage.width - GameSettingsLayout.listWidthLess - stage.safe.leading - stage.safe.trailing))
                    .padding(.leading, stage.px(GameSettingsLayout.listX + stage.safe.leading))
                    // tvOS: the list's focus section spans the stage, under the help too, so Down from any tab lands on its
                    // nearest row (as in Settings)
                    .tvFocusSection(alignment: .leading)
                    .padding(.top, stage.px(listTop))
                    .padding(.bottom, stage.px(bottom))
                panel
                    .frame(width: stage.px(SettingsFit.widePanel(stage.width)))
                    .padding(.trailing, stage.px(right))
                    .padding(.top, stage.px(GameSettingsLayout.panelTop(stage)))
                    .padding(.bottom, stage.px(bottom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if let popup, let row = rows.first(where: { $0.id == popup.id }) {
                RowPopover(
                    row: row, kind: popup.kind, focus: popup.focus, anchor: rowFrames[row.id] ?? .zero, slider: popup.slider,
                    onPick: { index in pick(row.id, index) },
                    onReset: model.isCustom(row.id) ? { @MainActor in resetFromPopup(row.id) } : nil, onClose: { closePopup() })
            }
        }
        .coordinateSpace(.named(Self.space))
        // DELOS Pearl and DELOS Tide that this GPU cannot fit grey out: the sizes of the app's settings are measured in the background
        .task(id: model.form.gpuSize) { await GpuFitRunner.shared.measure(model.form.gpuSize) }
        // A Pearl or Tide that is on but too slow for these settings is turned off (owner, 2026-12-14; GameSettingsScreen.kt:211-212)
        .onChange(of: model.form.gpuVerdict, initial: true) { _, verdict in if let verdict { model.turnOffWhatDoesNotFit(verdict) } }
        .screenModal(popup?.focus)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            navigator.takeInput(focus) { command in capture(command) }
            if focusedRow == nil { focus.focus(Self.firstFocus()) }
        }
        // iPhone Duo folded or unfolded: Automatic resolution and Device native describe the display the app is on now
        .onChange(of: WindowPixels.of(CGSize(width: stage.width, height: stage.height), scale: stage.scale)) { model.device = .current }
        .onDisappear { navigator.releaseInput(focus) }
        .onChange(of: HintKey(focus: focus.focused, custom: model.overrides.count, popup: popup?.kind), initial: true) {
            navigator.setHints(ScreenHints(
                adjustable: ShellHints.adjustable(focusedRow),
                rowOptions: RowOptions.of(focusedRow, custom: focusedRow.map { model.isCustom($0.id) } ?? false).opens,
                rowPopup: popup?.kind), from: focus)
        }
        .onChange(of: focus.focused) { _, now in
            if let id = now as? String, rows.contains(where: { $0.id == id }) { lastRow = id }
        }
    }

    /// Another tab: the focus goes to its first row. [intoRows]: the tab was chosen on the tab itself, so the focus moves
    /// silently into the rows: a new tab's first row, the already selected tab's remembered row (Android `selectTab`).
    private func select(_ next: SettingsTab, sound: Cue, intoRows: Bool = false) {
        let rows = model.rows(next)
        var target = rows.first?.id
        if next != tab {
            actions.feedback?.play(.tab)
            tab = next
        } else if intoRows {
            if let lastRow, rows.contains(where: { $0.id == lastRow }) { target = lastRow }
        } else {
            return
        }
        guard let target else { return }
        if intoRows { actions.feedback?.silenceNextFocus() }
        focus.focus(AnyHashable(target))
    }

    // MARK: Header

    /// The tabs with their custom counts (`TabPill`s with `tabCustom`), collapsed on a compact stage.
    private func tabRow(counts: [Int], current: SettingsTab, left: Double, right: Double,
                        onPlace: ((TabRowLayout.Placement) -> Void)? = nil) -> some View {
        TabRow(
            tabs: GameSettingsModel.tabs.enumerated().map { index, tab in
                TabSpec(id: tab, icon: tab.icon, label: tab.label, badge: counts[index])
            }, selected: current,
            focus: focus, focusID: { "game-tab-\($0)" }, collapse: stage.compact, left: left, right: right, onPlace: onPlace
        ) { next in
            // Choosing a tab moves the focus silently into its rows, as in Settings (Android `selectTab`)
            select(next, sound: .select, intoRows: true)
        }
    }

    /// The compact header row (`CompactGameHeader`): the title block at the left, the tabs and Reset all as a circle flush with
    /// the content's right edge, its accent badge the count of custom settings. The tabs are exactly centred on the stage while
    /// the name leaves them room (it keeps at least ``GameSettingsLayout/titleMin``), else their R1 badge sits
    /// ``SettingsLayout/searchGap`` before the circle; the name has what is left of them.
    private func compactHeader(count: Int, counts: [Int], current: SettingsTab, margin: Double) -> some View {
        let size = SettingsLayout.searchSize(stage)
        let gap = 24.0
        let titleWidth = max(tabsX + ShoulderLabel.outset - gap - margin, 0)
        return ZStack(alignment: .leading) {
            tabRow(counts: counts, current: current, left: margin + GameSettingsLayout.titleMin + gap,
                   right: stage.width - margin - size - SettingsLayout.searchGap) { tabsX = $0.x }
                .frame(height: stage.targetPx(SettingsLayout.tabsHeight))
                .tvFocusSection()
                // The circle's focus keeps the focus air from the R1 badge: the tabs give way toward the start (SettingsLayout.circleGive)
                .breathingOffset(SettingsLayout.circleGive(size, gap: SettingsLayout.searchGap), beforeLit: false,
                                 afterLit: focus.focused == AnyHashable(Self.resetAllID), axis: .horizontal, sign: -1)
            title
                .frame(width: stage.px(titleWidth), alignment: .leading)
                .offset(x: stage.px(margin))
            resetCircle(count: count, size: size)
                .offset(x: stage.px(stage.width - margin - size))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Reset all as a glass circle (the compact header's), dimmed and out of the focus while nothing is custom.
    private func resetCircle(count: Int, size: Double) -> some View {
        ZStack(alignment: .topTrailing) {
            if count > 0 {
                FocusItem(id: Self.resetAllID, model: focus, action: { resetAll() }) { focused in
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

    private func header(count: Int) -> some View {
        HStack(spacing: 0) {
            title
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer().frame(width: stage.px(16))
            // ``GameSettingsLayout/chipToReset`` before Reset all, more while it has the focus: the name gives up the room
            CustomChip(count: count)
                .padding(.trailing, stage.px(GameSettingsLayout.chipToReset))
                .breathingSpace(BreathingPair(before: nil, beforeSize: 0, after: FocusSpacing.pill, afterSize: resetWidth, gap: GameSettingsLayout.chipToReset),
                                beforeLit: false, afterLit: focus.focused == AnyHashable(Self.resetAllID), edge: .trailing)
            if count > 0 {
                FocusItem(id: Self.resetAllID, model: focus, action: { resetAll() }) { focused in
                    ToolbarPill(label: L("settings_game_reset_all"), icon: Symbols.reset, focused: focused)
                }
                .onGeometryChange(for: Double.self) { $0.size.width } action: { resetWidth = $0 / stage.px(1) }
            } else {
                // Nothing to reset: dimmed and out of the focus
                ToolbarPill(label: L("settings_game_reset_all"), icon: Symbols.reset, focused: false).opacity(0.4)
            }
        }
    }

    /// The eyebrow ("App settings · the PC") over the app's name (`GameTitle`), with the prototype's text shadows, which keep
    /// the text legible on a bright game background.
    private var title: some View {
        let shadow = colors.dark ? Color.black.opacity(0.5) : .clear
        return VStack(alignment: .leading, spacing: stage.px(GameSettingsLayout.titleGap)) {
            Text(L("settings_game_eyebrow", hosts.host(hostID)?.name ?? "").uppercased(with: .current))
                .font(DelosFonts.figtree(stage.tpx(GameSettingsLayout.eyebrowSize), .bold))
                .tracking(stage.tpx(GameSettingsLayout.eyebrowSize) * 0.14)
                .foregroundStyle(colors.accent2.color)
                .lineLimit(1)
                .shadow(color: shadow, radius: stage.px(12), y: stage.px(3))
            MarqueeLabel(text: app.title, active: true)
                .font(DelosFonts.unbounded(stage.tpx(GameSettingsLayout.nameSize)))
                .foregroundStyle(colors.text.color)
                .shadow(color: shadow, radius: stage.px(12), y: stage.px(3))
        }
    }

    // MARK: List

    private func list(_ rows: [SettingRow], current: SettingsTab) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: stage.px(SettingsLayout.rowGap)) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    // Settings' section headings, over the first row of each section (GameSettingsScreen.kt:300-306)
                    if index == 0 || rows[index - 1].section != row.section {
                        SectionHeading(label: row.section)
                    }
                    FocusItem(
                        id: row.id, model: focus,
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
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { rowFrames[row.id] = $0 }
                    .reportsRowFrame(row.id)
                }
            }
            .backgroundPreferenceValue(SettingsRowAnchors.self) { anchors in
                GeometryReader { proxy in
                    let anchor = (focus.focused as? String).flatMap { anchors[$0] }
                    SettingsFocusPlate(anchor: anchor, in: proxy)
                        .id(current)
                }
            }
            .padding(.horizontal, stage.px(18))
            .padding(.top, stage.px(GameSettingsLayout.innerTop(stage.compact)))
            .padding(.bottom, stage.px(140))
            .focusDrivenScroll()
            .coordinateSpace(.named(SettingsListScroll.contentSpace))
            // A tab that is switched starts a new entrance
            .entranceScope()
            .id(current)
        }
        .settingsListScroll(
            focus: focus, contains: { id in rows.contains { $0.id == id } }, resetKey: AnyHashable(current),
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
        case .down, .accept, .back, .menu, .toastAction, .mute, .previousSubTab, .nextSubTab:
            return false
        }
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
        if model.step(row.id, by: direction) { actions.feedback?.play(row.value.changeCue) }
    }

    private func pick(_ id: String, _ index: Int) {
        actions.feedback?.play(.select)
        model.pick(id, option: index)
        closePopup()
    }

    private func openPopup(_ row: SettingRow) {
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

/// How many settings are custom for the app (`Chip` on the banner): the accent3 chip, or a check when it follows the profile.
private struct CustomChip: View {
    let count: Int
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        // `Chip`: an info pill in the glass style; only its icon takes the violet of a custom app
        HStack(spacing: stage.px(8)) {
            SymbolView(symbol: count == 0 ? Symbols.checkCircle : Symbols.tune, size: 22, color: count == 0 ? colors.text2 : colors.accent3)
            Text(GameSettingsText.customLabel(count))
                .font(DelosFonts.figtree(stage.tpx(19)))
                .foregroundStyle(colors.text2.color)
                .lineLimit(1)
        }
        .padding(.horizontal, stage.px(16))
        .padding(.vertical, stage.px(6))
        .background {
            GlassShape(Capsule(), tint: colors.surface)
                .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
}

/// The glass panel on the right (`GameSettingsPanel`): the focused row's icon on an accent disc, its name, where its value
/// comes from (custom for this app with the profile's value, or the profile's), its help and the autosave note. With
/// nothing focused it sums up how many settings the app customises. On a compact stage it is the dock under the list
/// (`HelpDock`): one scrolling body under the name, where the value comes from first, then the help, what the impact chips
/// mean and the autosave note.
private struct GameSettingsPanel: View {
    let app: String
    let row: (row: SettingRow, custom: Bool, profile: String, current: String)?
    /// The custom counts of Stream, Display, Audio and Controls.
    let counts: [Int]
    private var count: Int { counts.reduce(0, +) }
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if stage.compact { dock } else { panel }
    }

    private var dock: some View {
        VStack(alignment: .leading, spacing: stage.px(HelpDockLayout.bodyGap)) {
            HStack(spacing: stage.px(HelpDockLayout.titleGap)) {
                ZStack {
                    Circle().fill(colors.accent.color)
                    SymbolView(symbol: row?.row.icon ?? Symbols.tune, size: 28, color: colors.onAccent, filled: true)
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
                VStack(alignment: .leading, spacing: stage.px(HelpDockLayout.rowGap)) {
                    if let note = row?.row.gpuFit { GpuFitHelp(note: note) }
                    sourceBox
                    Text(helpText)
                        .font(DelosFonts.figtree(stage.tpx(21)))
                        .lineSpacing(stage.tpx(21 * 0.45))
                        .foregroundStyle(colors.text2.color)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if row?.row.impact != nil {
                        ImpactLegend(sentence: false)
                        ImpactLegendSentence()
                    }
                    savedNote
                }
            }
        }
        .padding(.horizontal, stage.px(HelpDockLayout.padX))
        .padding(.vertical, stage.px(HelpDockLayout.padY))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            GlassShape(RoundedRectangle(cornerRadius: stage.px(28)), tint: colors.surface, role: .panel)
                .overlay(RoundedRectangle(cornerRadius: stage.px(28)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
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
        SettingsHelpPanel(icon: row?.row.icon ?? Symbols.tune, identity: "\(row?.row.id ?? "game"):\(row?.row.help ?? "")") {
            // The benchmark's result between the disc and the title (owner, 2026-12-14; GPU_FIT_HELP_GAP)
            if let note = row?.row.gpuFit { GpuFitHelp(note: note).padding(.top, stage.px(GpuFitHelp.gap)) }
            Text(row?.row.label ?? L("settings_game_panel_title"))
                .font(DelosFonts.unbounded(stage.tpx(30)))
                .foregroundStyle(colors.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, stage.px(8))
            sourceBox
        } help: {
            Text(helpText)
                .font(DelosFonts.figtree(stage.tpx(22)))
                .lineSpacing(stage.tpx(22 * 0.45))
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

    private var helpText: String {
        let help = row?.row.help ?? ""
        return help.isEmpty ? L("settings_game_only_this_game", app) : help
    }

    /// The panel's source box (`.src`): a quiet frame, violet while the value is custom.
    private var sourceBox: some View {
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
                L("settings_game_currently", source.current)
            }
        } ?? GameSettingsText.summary(counts)
        let shape = RoundedRectangle(cornerRadius: stage.px(20))
        return VStack(alignment: .leading, spacing: stage.px(8)) {
            HStack(spacing: stage.px(10)) {
                SymbolView(symbol: icon, size: 24, color: custom ? tint : colors.text2, filled: true)
                Text(title)
                    .font(DelosFonts.figtree(stage.tpx(20), .bold))
                    .foregroundStyle((custom ? tint : colors.text2).color)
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
        .frame(height: stage.px(26))
        .background(Capsule().fill(colors.accent3.color))
    }
}

/// The reset of a custom row (`RowResetButton`): a round button on touch, always there; otherwise a pill that shows on the
/// focused row (the controller's X resets it too).
struct RowResetButton: View {
    let focused: Bool
    let onReset: () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let tint = colors.accent3
        #if os(iOS)
        let visible = true
        #else
        let visible = focused
        #endif
        if visible {
            Button(action: onReset) {
                HStack(spacing: stage.px(10)) {
                    SymbolView(symbol: Symbols.reset, size: touch ? 28 : 24, color: tint)
                    if !touch {
                        Text(L("row_reset"))
                            .font(DelosFonts.figtree(stage.tpx(19), .bold))
                            .foregroundStyle(colors.text.color)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, stage.px(touch ? 0 : 16))
                .frame(minWidth: stage.px(touch ? 52 : 0), minHeight: stage.px(touch ? 52 : 46))
                .background(GlassShape(Capsule(), tint: tint.opacity(0.22), share: 1))
                .overlay(Capsule().strokeBorder(tint.opacity(0.5).color, lineWidth: stage.px(1)))
            }
            .pressButton()
            .fixedSize()
            .accessibilityLabel(L("row_reset_to_profile"))
        }
    }

    private var touch: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
}

/// Where the App settings screen puts its banner, title block, list and panel (`GameSettingsLayout` of DELOS for Android), stage
/// pixels.
enum GameSettingsLayout {
    /// The header starts at the settings family's top (``SettingsLayout/top(_:)``: the content area under the status bar); the
    /// banner reaches ``bannerBelowHead`` under it (its art fades out under the tabs), the tabs, the list and the panel keep their
    /// distances under it (GameSettingsScreen.kt · GameSettingsLayout).
    /// The header's height at interface size 1 is ``headHeight``; it grows where the title block needs more
    /// (``headHeight(_:)``), and the tabs, the list, the panel and the banner move down by as much.
    static let headHeight = 92.0
    /// The header over the tab row: a breathing gap (Android `GameSettingsLayout.HEAD_TABS`; docs/DESIGN_SYSTEM.md "Breathing row")
    /// resting at the focus air under the title block, opening while a TV's tab has the focus (the tab row moves down). Reset all is
    /// centred on the header, so its focus edge keeps the focus air from the tabs without opening it.
    static let headTabs = BreathingPair(before: nil, beforeSize: 0, after: TabFocus.look, afterSize: SettingsLayout.tabsHeight, gap: FocusSpacing.air)
    static let headToTabs = headHeight + headTabs.rest
    /// The banner reaches this far under the header's top (its art fades out under the tabs, 84 px under their top).
    static let bannerBelowHead = headToTabs + 84
    /// The custom-settings chip beside Reset all at rest, a breathing gap along the header: the chip gives way toward the name
    /// while Reset all has the focus (Android `CHIP_TO_RESET`).
    static let chipToReset = FocusSpacing.air
    /// The title block: the eyebrow (Figtree at its own line, 1.2 em: figtree.ttf hhea), ``titleGap`` and the game's name (Unbounded).
    static let eyebrowSize = 16.0, eyebrowLine = 1.2, titleGap = 4.0, nameSize = 46.0, nameLine = 1.35
    /// The list's top edge under the header's (its top fade is 14 px) and the padding inside it.
    /// The list's top edge under the header's (90 px under the tabs' top) and the padding inside it.
    static let headToList = headToTabs + 90, listInnerTop = 30.0, listX = 132.0
    /// The list spans from ``listX`` to the panel's left edge (38 px short of it): the stage width less this, 1080 at 1920.
    static let listWidthLess = 840.0
    static let headToPanel = headToTabs + 106
    /// The compact stage: a shorter banner and ONE header row at the content area's top (the name, the 66 px tabs and the Reset all
    /// circle); the list at full width starts where the row ends, its first row ``compactListInnerTop`` further down.
    static let compactBannerBelowHead = 96.0, compactHeadHeight = 88.0, compactListInnerTop = 20.0
    /// The app's name keeps at least this much of the compact header row; the tabs scroll in the rest.
    static let titleMin = 240.0

    /// The padding above the list's first row.
    static func innerTop(_ compact: Bool) -> Double { compact ? compactListInnerTop : listInnerTop }

    /// The header's top: the settings family's.
    static func headTop(_ stage: Stage) -> Double { SettingsLayout.top(stage) }

    /// The title block's height: the eyebrow's line, the gap and the name's line, both lines zoomed with the interface size
    /// (Android `GameSettingsLayout.titleHeight`; here at the sizes ``Stage/tpx(_:)`` really draws, Apple TV's smallest text included).
    static func titleHeight(_ stage: Stage) -> Double {
        stage.textStagePx(eyebrowSize) * eyebrowLine + stage.textStagePx(nameSize) * nameLine + titleGap
    }

    /// The header's height: ``headHeight`` (compact ``compactHeadHeight``) or the title block's where that is taller.
    static func headHeight(_ stage: Stage) -> Double { max(stage.compact ? compactHeadHeight : headHeight, titleHeight(stage)) }

    /// How far the header grew past its base height; the tabs, the list, the panel and the banner move down by as much.
    private static func growth(_ stage: Stage) -> Double { headHeight(stage) - (stage.compact ? compactHeadHeight : headHeight) }

    /// The tab row's top on the taller shapes (compact: the tabs are in the header row).
    static func tabsTop(_ stage: Stage) -> Double { headTop(stage) + headToTabs + growth(stage) }

    /// The 520 px panel's top on the taller shapes.
    static func panelTop(_ stage: Stage) -> Double { headTop(stage) + headToPanel + growth(stage) }

    /// The list's top edge: under the header row (compact) or under the header and the tabs.
    static func listTop(_ stage: Stage) -> Double { headTop(stage) + growth(stage) + (stage.compact ? compactHeadHeight : headToList) }

    /// The banner's height: it holds the header (and the tabs on the taller shapes).
    static func bannerHeight(_ stage: Stage) -> Double {
        headTop(stage) + growth(stage) + (stage.compact ? compactBannerBelowHead : bannerBelowHead)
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
