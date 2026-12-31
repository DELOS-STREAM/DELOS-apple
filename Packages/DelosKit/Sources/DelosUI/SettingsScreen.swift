import DelosCore
import DelosData
import DelosHost
import DelosInput
import DelosMedia
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Settings (`SettingsScreen` of DELOS for Android), the one screen for a PC, a PlayStation and an XBOX with the same tabs, sections and pages; each side
/// shows the rows it has (``SettingScopes``). On a stage that is not compact: the title, the tabs between their
/// L1 and R1 badges, the rows of the selected tab and, on the right, the description panel with the focused row's help.
/// On a compact stage the title goes, the tabs keep only the selected label and the help is a dock under the list.
/// Y or the Search button opens the search, and the stream rows that cost something carry the three impact chips.
/// About contains only the system app-language action on iPhone and iPad. The appearance rows change the current
/// profile's ``Appearance``, which the whole interface shows at once, and store it.
///
/// Controller: up and down move between the rows (a held Up stops at the first row; a new press there goes on to the
/// top navigation), left and right change the focused row's value (a held direction speeds a slider up), A changes it
/// (the next choice, a toggle flips), L1 and R1 switch the tab, B goes back.
/// Touch (Android issue #92): a tap focuses a row, so the panel shows its help; a tap on a toggle also flips it, a tap
/// on a choice opens the list of its values to pick from, and a slider is tapped or dragged on its track. The tabs are
/// touch only, as on Android.
struct SettingsScreen: View {
    let profileID: String
    let focus: FocusModel
    let navigator: Navigator
    let feedback: Feedback?
    /// What the Covers rows do (the API key dialog, the downloads).
    let actions: ShellActions
    /// Where the tab shown last is remembered for the next visit (the app's one ``SettingsSession/shared``).
    let session: SettingsSession
    /// The console whose settings these are; nil: a PC's.
    let console: ConsoleSettings?
    private let side: PlatformSide
    /// The current profile's appearance, owned by ``DelosRoot``.
    @Binding var appearance: Appearance
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    /// The rows' height, stage pixels, for iPhone Duo's upright dock.
    @State private var listHeight = 0.0
    @Environment(\.openURL) private var openURL
    @Environment(Layers.self) private var layers: Layers?
    @State private var form: StreamSettingsForm
    @State private var tab: SettingsTab
    /// The content's turn to the selected [tab] (L16, ``TabTurn``): the header follows [tab] at once, the list and its help ``TabTurn/shown``.
    @State private var turn: TabTurn<SettingsSpot<SettingsTab>>
    /// Where the player stands inside the tab: a tab with subpages lists their entries, or the rows of the open one (``SettingsPages``).
    @State private var place: SettingsPlace
    /// The drawn tab's list is built over a few frames (``PacedRows``).
    @State private var paced = PacedRows()
    /// What the rows do, behind one reference (``SettingsRowActions``).
    @State private var rowActions = SettingsRowActions()
    /// The popover that is open on a row (its options, or its slider), and the focus inside the options.
    @State private var popup: RowPopupState?
    /// Where the popover's row went since it opened (the list may still glide); nil: where it was (``SettingsRowActions/frames``).
    @State private var popupFrame: CGRect?
    /// A row of the search to bring into view once its tab is laid out.
    @State private var reveal: String?
    /// The focus of the search while it is open, and the search (its index is made ahead while the settings rest).
    @State private var searchFocus: FocusModel?
    @State private var search = SettingsSearchModel()
    /// The row that was focused when the search opened: B returns to it (`shell.settingsFocus`).
    @State private var focusBeforeSearch: AnyHashable?
    /// The tabs' rows, made once per change (``SettingsRowSource``).
    @State private var rowCache = SettingsRowCache()
    /// The file picker of Import Custom Keys is open.
    @State private var importingSpecialKeys = false
    @State private var hintsReset = false
    /// The log to share is being put together (``DiagnosticsActions``).
    @State private var readingLog = false
    /// The other platforms' settings, for what holding a row offers.
    @State private var copies = Copies()
    /// "Keep diagnostic logs" (device-wide, ``DiagLog``).
    @State private var diagnosticLogs = DiagLog.isEnabled
    #if os(macOS)
    @State private var macLanguageSelection = MacAppLanguageSetting().selected
    /// "Check for updates" (device-wide, ``UpdateStore``) and the answer of the last Check now (NativeSettings.kt:527-528).
    @State private var updatesOn = MacUpdates.shared.store.enabled
    @State private var updateStatus: String?
    #endif
    private let store = StreamSettingsStore()
    private let appearances = AppearanceStore()

    /// ``ScopeCopy`` made when it is first asked for, and again for another screen size.
    @MainActor private final class Copies {
        private var made: (device: StreamDevice, copy: ScopeCopy)?

        func of(_ device: StreamDevice, store: StreamSettingsStore, profileID: String, ps5: Bool?) -> ScopeCopy {
            if let made, made.device == device { return made.copy }
            let copy = ScopeCopy.of(PlatformSide.shown, device: device, store: store, profileID: profileID, open: ps5,
                                    paired: Set(PSConsoleStore().consoles.map(PlayStationConsoleIcon.isPS5)))
            made = (device, copy)
            return copy
        }
    }

    /// The row the screen opens with.
    static let initialFocus = StreamSettingsForm.aspectRatio

    init(profileID: String, appearance: Binding<Appearance>, focus: FocusModel, navigator: Navigator, feedback: Feedback?, actions: ShellActions,
         tab: SettingsTab? = nil, session: SettingsSession? = nil, console: ConsoleSettings? = nil) {
        self.profileID = profileID
        self.console = console
        let side = console?.side ?? .pc, session = session ?? .of(side)
        self.side = side
        self.session = session
        _appearance = appearance
        self.focus = focus
        self.navigator = navigator
        self.feedback = feedback
        self.actions = actions
        let opening = session.opening(tab, on: side)
        _tab = State(initialValue: opening)
        // Back from a screen a row opened, its subpage is open again; anything else starts at the entries
        var place = session.place
        if opening != session.tab || place.page.map({ page in (focus.focused as? String).map { page.keys.contains($0) } ?? false }) == false { place.leave() }
        #if DEBUG
        if DemoHarness.on, let page = DemoHarness.settingsPage { place.reveal(page, ControlsPages.of(opening, side)) }
        #endif
        _place = State(initialValue: place)
        _turn = State(initialValue: TabTurn(SettingsSpot(opening, place.page)))
        _form = State(initialValue: StreamSettingsForm(settings: StreamSettingsStore().load(profile: profileID), device: .current))
    }

    /// The first row of [tab], which the screen opens with on that tab (the shell's own rows come first, as on Android).
    static func firstRow(_ tab: SettingsTab) -> String {
        switch tab {
        case .stream: StreamSettingsForm.aspectRatio
        case .display: "list_video_scale_mode"
        case .audio: "list_audio_config"
        case .controls: ControlsPages.on(.pc)[0].entry
        case .appearance: AppearanceForm.theme
        case .covers: CoversForm.key
        case .devices: DevicesSetting.manageID
        #if DELOS_XBOX
        case .account: XboxSettings.who
        #endif
        case .about: AboutSetting.firstID
        }
    }

    private var appearanceForm: AppearanceForm {
        AppearanceForm(appearance: appearance, offersMaterialYou: SystemAccent.supported, systemHue: SystemAccent.hue,
                       canVibrate: DeviceHardware.interfaceHaptics, offersDiscordPresence: AppearanceForm.discordPresenceAvailable,
                       offersInterfaceSize: DuoDevice.shared.window == nil)
    }

    private var coversForm: CoversForm {
        CoversForm(enabled: actions.artwork.enabled, automatic: actions.artwork.automatic,
                   pcName: actions.libraryHostID.flatMap { actions.hosts.host($0)?.name })
    }

    private var startupSetting: StartupSetting {
        StartupSetting(startup: actions.profiles.startup, pcs: actions.hosts.paired.map { ($0.id, $0.name) })
    }

    /// The rows the focus walks now.
    private var rows: [SettingRow] { paged(spot).shown }
    private var spot: SettingsSpot<SettingsTab> { SettingsSpot(tab, place.page) }
    private func paged(_ spot: SettingsSpot<SettingsTab>, of source: SettingsRowSource? = nil) -> PagedRows {
        PagedRows(rowCache.rows(spot.tab, of: source ?? self.source), pages: ControlsPages.of(spot.tab, side), page: spot.page, open: place.advanced)
    }

    /// The stream settings the rows show: the console's, else the profile's.
    private var shownForm: StreamSettingsForm {
        var form = console?.form(device: form.device) ?? form
        form.gpuTesting = GpuFitRunner.shared.testing(form.gpuSize)
        return form
    }

    /// What the rows are made from now. The route is observed (Surround's Auto choice follows the output while Settings is open), and
    /// so are the stored GPU measurements (``GpuFitRunner``).
    private var source: SettingsRowSource {
        var form = form
        if console == nil { form.gpuTesting = GpuFitRunner.shared.testing(form.gpuSize) }
        form.audioRoute = AudioOutputRouteMonitor.shared.route
        let host = linkHost, minute = Int64(Date().timeIntervalSince1970 / 60), revision = GpuFitRunner.shared.revision
        #if os(macOS)
        var source = SettingsRowSource(
            appearance: appearanceForm, form: form, covers: coversForm, startup: startupSetting, diagnosticLogs: diagnosticLogs, hintsReset: hintsReset,
            linkHost: host, guidance: linkGuidance, transport: .current, minute: minute, gpuRevision: revision, language: macLanguageSelection,
            updatesOn: updatesOn, updateStatus: updateStatus)
        #else
        var source = SettingsRowSource(
            appearance: appearanceForm, form: form, covers: coversForm, startup: startupSetting, diagnosticLogs: diagnosticLogs, hintsReset: hintsReset,
            linkHost: host, guidance: linkGuidance, transport: .current, minute: minute, gpuRevision: revision)
        #endif
        source.shown = PlatformSide.shown
        source.readingLog = readingLog
        source.streamTest = StreamTest.shared.armed
        source.console = console?.rows(shownForm, status: colors.status)
        return source
    }

    /// The verdict the rows show: this device's GPU for these settings, testing while their benchmark runs.
    private var gpuVerdict: GpuVerdict? { shownForm.gpuVerdict }

    #if os(macOS)
    @discardableResult
    private func chooseMacLanguage(_ index: Int) -> Bool {
        guard MacAppLanguageSetting().choose(index) else { return false }
        macLanguageSelection = index
        actions.toasts.show(L("settings_mac_language_restart"), icon: Symbols.info)
        return true
    }
    #endif

    /// The PC the link guidance talks about, and the guidance for it and the profile's stream.
    private var linkHost: HostRecord? { LinkGuidanceRows.settingsHost(libraryHostID: actions.libraryHostID, hosts: actions.hosts) }
    private var linkGuidance: LinkGuidance? { LinkGuidance.forSettings(host: linkHost, form: form) }

    /// Test link: the portal of the test, or a toast when the PC is offline or cannot test.
    private func testLink() {
        guard let host = linkHost, let guidance = linkGuidance else { return }
        switch LinkGuidanceRows.testPress(host: host, guidance: guidance) {
        case .offline(let text): actions.toasts.show(text, icon: Symbols.wifiOff)
        case .unavailable(let text): actions.toasts.show(text, icon: Symbols.info)
        case .run: actions.connection.testLink(host.id, startKbps: form.effectiveBitrate)
        }
    }

    /// Use recommended bitrate: the user's own press is the only thing that sets the recommendation.
    private func useRecommendedBitrate() {
        guard let kbps = linkGuidance?.recommendation.kbps else { return }
        form.setBitrate(kbps)
        actions.toasts.show(L("link_use_done_toast", linkMbps(kbps)), icon: Symbols.checkCircle)
    }

    /// The focused row, for a press; a view that follows the focus is a ``FocusedRow``.
    private var focusedRow: SettingRow? { focusedRow(in: rows) }
    /// The focused row among [rows] (the selected tab's, built once by the caller).
    private func focusedRow(in rows: [SettingRow]) -> SettingRow? { rows.first { focus.focused == AnyHashable($0.id) } }

    static let searchID = "settings-search"

    /// What the search's index is made for; [open]: it is asked for now, not ahead.
    private struct SearchPreparation: Equatable {
        let key: SettingsSearchModel.Key
        let open: Bool
    }

    /// The screen does not read where the focus is: a step of it redraws the row that loses it, the row that gains it and the help
    /// (``FocusedRow``), not the screen, its header and every row (DELOS for Android, docs/gui/PERFORMANCE.md).
    var body: some View {
        let _ = BodyCount.note("screen", of: focus)
        let source = source
        // The header and the help stay under the search, unseen: closing it makes the list alone, a few rows a frame (``PacedRows``). The
        // whole screen made at once held an Apple TV for 150 ms (DELOS-apple#93). Not the list: every row there costs each frame of the
        // search's own motion
        ZStack(alignment: .topLeading) {
            content(paged(spot, of: source), listed: searchFocus == nil)
                .environment(\.covered, searchFocus != nil)
                .opacity(searchFocus == nil ? 1 : 0)
                .allowsHitTesting(searchFocus == nil)
                .accessibilityHidden(searchFocus != nil)
            if let searchFocus {
                SettingsSearchView(model: search, focus: searchFocus, navigator: navigator, onOpen: openResult)
            }
        }
        .erased()
        // The search has the focus from its first frame, not from when the root has heard of it (``ScreenModal``): each item is drawn once
        // and not twice. A dialog over it goes before
        .transformEnvironment(\.modalFocus) { [searchFocus] modal in if modal == nil { modal = searchFocus } }
        // Every tab's rows and texts for the search, made off the main thread: ahead once the settings rest, at once when it is open
        .task(id: SearchPreparation(key: .init(source: .settings(source), sizes: SettingsSearchView.sizes(stage)), open: searchFocus != nil)) {
            await search.prepare(.init(source: .settings(source), sizes: SettingsSearchView.sizes(stage)), urgent: searchFocus != nil)
        }
        .coordinateSpace(.named(Self.space))
        // The rows cannot take the system focus (tvOS) while the list of values or the search is open
        .wavesStill(under: popup != nil)
        .screenModal(searchFocus ?? popup?.focus)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: form.settings) { _, now in store.save(now, profile: profileID) }
        // The Undo of a value that was copied to the others may come from another platform's settings
        .onChange(of: actions.toasts.actionPresses) { followConsole() }
        // DELOS Pearl and DELOS Tide that this GPU cannot fit grey out: the sizes of these settings are measured in the background
        .task(id: shownForm.gpuSize) { if !actions.interfaceTest.running { await GpuFitRunner.shared.measure(shownForm.gpuSize) } }
        // A Pearl or Tide that is on but too slow for these settings is turned off (owner, 2026-12-14; SettingsScreen.kt:216-217); the
        // interface test, which only looks, changes nothing
        .onChange(of: gpuVerdict, initial: true) { _, verdict in if let verdict, !actions.interfaceTest.running { turnOffWhatDoesNotFit(verdict) } }
        .onChange(of: appearance) { _, now in appearances.save(now, profile: profileID) }
        // iPhone Duo folded or unfolded: Automatic resolution and Device native describe the display the app is on now
        .onChange(of: WindowPixels.of(CGSize(width: stage.width, height: stage.height), scale: stage.scale)) { form.device = .current }
        .onAppear {
            navigator.takeInput(focus) { command in capture(command) }
            navigator.holdsAccept = { searchFocus == nil && popup == nil && focusedRow?.holds == true }
            if focusedRow == nil { focus.focus(place.page == nil && console == nil ? Self.firstRow(tab) : rows.first?.id ?? Self.firstRow(tab)) }
            focusMoved()
            session.tab = tab
            #if DEBUG
            // -DelosDemoTextRow <id>: that text row's dialog opens (layout screenshots with the keyboard: -DelosDemoCommands "w2 tap")
            if DemoHarness.on, let id = UserDefaults.standard.string(forKey: "DelosDemoTextRow"), let row = form.catalogRow(id) {
                openTextDialog(row)
            }
            #endif
        }
        .onDisappear { navigator.releaseInput(focus) }
        .erased()
        // iPhone Duo: the search is a button of the rail, and Back in the rail closes it
        .duoRailActions(searchFocus == nil ? [DuoRailAction(id: Self.searchID, icon: Symbols.search, label: L("settings_screen_search"), run: openSearch)] : [])
        #if !os(tvOS)
        .fileImporter(isPresented: $importingSpecialKeys, allowedContentTypes: [.json, .plainText]) { result in
            importSpecialKeys(result)
        }
        #endif
        .onChange(of: tab) { _, next in session.tab = next }
        .onChange(of: place, initial: true) { _, now in
            session.place = now
            sendHints()
        }
        .onFocusChange(focus) { _ in focusMoved() }
        .onChange(of: searchFocus == nil) { sendHints() }
        .onChange(of: popup?.kind) { sendHints() }
        // Its row follows the picture as iPhone Duo unfolds or closes; turned or bent, the list is another one
        .onChange(of: duo?.rail == nil) { if popup != nil { closePopup() } }
    }

    /// The focus moved: the header's circle leads down to the row it is on, the hint bar shows that row's buttons.
    private func focusMoved() {
        let rows = self.rows
        if let row = focusedRow(in: rows) { rowActions.lastRow = row.id }
        focus.link(Self.searchID, .down, to: downFromHeader(rows))
        sendHints()
    }

    /// The hint bar: the search's own set while it is open (`Screen.SettingsSearch`), a row popover's while one is open, else
    /// the focused row's.
    private func sendHints() {
        let searching = searchFocus != nil, focusedRow = focusedRow
        navigator.setHints(
            ScreenHints(
                adjustable: !searching && ShellHints.adjustable(focusedRow), rowOptions: !searching && (RowOptions.of(focusedRow).opens || focusedRow?.holds == true),
                opensPage: !searching && focusedRow.map { SettingsPage.isEntry($0.id) } == true,
                settingsSearch: searching, settingsPage: place.page != nil, rowPopup: popup?.kind),
            from: focus)
    }

    /// The screen with the selected tab's [rows] (``rows``); not [listed]: the list's place without the list.
    private func content(_ now: PagedRows, listed: Bool) -> some View {
        let rows = now.shown
        let compact = stage.compact
        // The rows of the content that is drawn (``TabTurn/shown``); its focused row's help leaves with the old tab's content
        let drawn = turn.shown == spot ? now : paged(turn.shown), shownRows = drawn.whole
        let helped = turn.shown == spot ? rows : []
        // Down from the header's circle, kept with the rows (``focusMoved()`` with the focus)
        let _ = focus.link(Self.searchID, .down, to: downFromHeader(rows))
        let (left, right) = SettingsHeaderLayout.edges(stage)
        let bottom = SettingsLayout.bottom(stage)
        let listTop = SettingsLayout.listTop(stage), tall = duo?.pose == .tall
        // On its own: the list grows by a row in each frame after it appears (``PacedRows``), the header and the help do not follow
        let list = OwnReads { if listed { list(drawn, reachable: rows) } else { Color.clear } }
        return ZStack(alignment: .topLeading) {
            // The header row (``SettingsHeader``): the title, the tabs and the search circle; the tabs give way while the circle has the focus
            SettingsHeader(
                tabs: SettingsTabs.specs(side), selected: tab, focus: focus, focusID: SettingsTabs.tabID,
                buttonID: Self.searchID,
                onSelect: { next in
                    // Choosing a tab moves the focus silently to its first row (Android `selectTab`), the same tab's too;
                    // on tvOS the tab's own click already sounded
                    #if os(tvOS)
                    select(next, sound: nil, intoRows: true)
                    #else
                    select(next, sound: .tab, intoRows: true)
                    #endif
                },
                title: { SettingsTitle(page: place.page, over: tab.label) },
                button: { SearchCircle(focus: focus, id: Self.searchID, action: openSearch) })
                .offset(y: stage.px(SettingsLayout.top(stage)))
            if duo?.listAlone == true {
                // iPhone Duo (and its tent, too low for a panel or a dock): the list alone, its focused row carries its controls and, closed, its help
                // (``SettingRowView``); the row's room for its plate lies in the margins. Unfolded, the help stands in the panel (``SettingsDuoSide``)
                list
                    .environment(\.rowCarriesHelp, true)
                    .padding(.leading, stage.px(left - DuoSettings.listReach(stage)))
                    .padding(.trailing, stage.px(right - DuoSettings.listReach(stage)))
                    .tabSwipe(turn: turn, selected: spot, place: tabPlace, count: SettingsTab.on(side).count, depth: SettingsSpot.depth, onStep: swipeTab)
                    .padding(.top, stage.px(listTop))
                    .padding(.bottom, stage.px(bottom))
                    .background { helpSource(helped) }
                    .duoSwap()
            } else if compact {
                // The list takes the full width; the help is a dock under it, so the focused row and its help are on screen together;
                // where the dock leaves fewer than three whole rows the help stands beside the list, the value rows stacked while any of
                // them does not fit its name and its value on one line (SettingsFit, RowValueFit, RowStack)
                if SettingsFit.variant(stage, rowsTop: listTop + 14 + SettingsLayout.sectionHeading) == .beside {
                    HStack(alignment: .top, spacing: stage.px(SettingsFit.panelGap)) {
                        list.environment(\.rowValueUnder, true)
                        FocusedRow(rows: helped, focus: focus) { [tab = turn.shown.tab, appearance, ambient = shownForm.settings.ambientSettings, note = console?.kind.note] row in
                            DescriptionPanel(tab: tab, row: row, appearance: appearance, ambient: ambient, note: note, scope: row.flatMap(scopeLine))
                        }
                        .frame(width: stage.px(SettingsFit.panelWidth(stage)))
                    }
                    .padding(.leading, stage.px(left))
                    .padding(.trailing, stage.px(right))
                    .tvFocusSection()
                    .tabSwipe(turn: turn, selected: spot, place: tabPlace, count: SettingsTab.on(side).count, depth: SettingsSpot.depth, onStep: swipeTab)
                    .padding(.top, stage.px(listTop))
                    .padding(.bottom, stage.px(bottom))
                } else {
                VStack(spacing: stage.px(tall ? DuoSettings.dockGap : HelpDockLayout.listGap)) {
                    list.padding(.horizontal, tall ? -stage.px(DuoSettings.listReach(stage)) : 0)
                    FocusedRow(rows: helped, focus: focus) { [tab = turn.shown.tab, appearance, ambient = shownForm.settings.ambientSettings, note = console?.kind.note] row in
                        CompactHelpDock(tab: tab, row: tall ? row.map(DuoHelp.unnamed) : row, appearance: appearance, ambient: ambient, note: note, scope: row.flatMap(scopeLine), scopes: longestScopeLine,
                                        rows: shownRows.map { tall ? DuoHelp.unnamed($0) : $0 } + [nil],
                                        cap: tall ? DuoSettings.tallDock(area: stage.height - listTop - bottom, list: listHeight) : nil)
                            .transition(duo == nil ? .opacity : .opacity.animation(.easeOut(duration: 0.2)))
                    }
                    .frame(maxHeight: tall ? nil : stage.px(HelpDockLayout.height(
                        stageHeight: stage.height, rowsTop: listTop + 14 + SettingsLayout.sectionHeading,
                        bottom: bottom, rowHeight: SettingsLayout.tallRow(stage))))
                }
                .padding(.leading, stage.px(left))
                .padding(.trailing, stage.px(right))
                .tvFocusSection()
                .tabSwipe(turn: turn, selected: spot, place: tabPlace, count: SettingsTab.on(side).count, depth: SettingsSpot.depth, onStep: swipeTab)
                .padding(.top, stage.px(listTop))
                .padding(.bottom, stage.px(bottom))
                .background { if tall { helpSource(helped) } }
                .duoSwap()
                }
            } else {
                HStack(alignment: .top, spacing: stage.px(56)) {
                    list
                    FocusedRow(rows: helped, focus: focus) { [tab = turn.shown.tab, appearance, ambient = shownForm.settings.ambientSettings, note = console?.kind.note] row in
                        DescriptionPanel(tab: tab, row: row, appearance: appearance, ambient: ambient, note: note, scope: row.flatMap(scopeLine))
                    }
                    .frame(width: stage.px(SettingsFit.widePanel(stage)))
                }
                .padding(.leading, stage.px(left))
                .padding(.trailing, stage.px(right))
                // tvOS: the list and its help span the stage as one focus section, so Down from any tab, also one above the
                // help, lands on the list's nearest row, as on an Android TV
                .tvFocusSection()
                // The content under the header turns with the tab and switches it with a horizontal swipe (L16, ``TabSwipe``)
                .tabSwipe(turn: turn, selected: spot, place: tabPlace, count: SettingsTab.on(side).count, depth: SettingsSpot.depth, onStep: swipeTab)
                .padding(.top, stage.px(listTop))
                .padding(.bottom, stage.px(bottom))
            }
            if let popup, let row = rows.first(where: { $0.id == popup.id }) {
                RowPopover(
                    row: row, kind: popup.kind, focus: popup.focus, anchor: popupFrame ?? rowActions.frames[row.id] ?? .zero, slider: popup.slider, list: popup.list,
                    onPick: { index in pick(row.id, index) }, more: popup.more, onAdjust: { openPopup(row) }, onClose: closePopup)
            }
        }
        .duoTravels(.shell)
    }

    /// What the help of [row] says of whose value it holds.
    private func scopeLine(_ row: SettingRow) -> ScopeLine? {
        SettingsScopes.line(row, side, shown: PlatformSide.shown, touch: ControllerGlyphs.shared.kind == .touch) { row.holds && copyLines(row).contains { $0.answer == .takes } }
    }

    /// ``scopeLine(_:)`` for a dock as high as the longest help: without asking the other platforms' settings.
    private func longestScopeLine(_ row: SettingRow) -> ScopeLine? { SettingsScopes.line(row, side, shown: PlatformSide.shown) { row.holds } }

    /// What the row's setting holds here.
    private func stored(_ row: SettingRow) -> StoredSetting? {
        let id = GeranosPrefs.setting(row.id)
        return console.map { $0.settings.stored(id) } ?? form.stored(id)
    }

    private func copyLines(_ row: SettingRow) -> [ScopeCopy.Line] {
        guard let value = stored(row) else { return [] }
        return copies.of(form.device, store: store, profileID: profileID, ps5: console?.ps5).lines(GeranosPrefs.setting(row.id), side: side, ps5: console?.ps5, value)
    }

    /// What holding [row] offers; the toast of a copy takes it back.
    private func more(_ row: SettingRow) -> RowMore? {
        guard row.holds, let value = stored(row) else { return nil }
        return copies.of(form.device, store: store, profileID: profileID, ps5: console?.ps5).more(row, side: side, ps5: console?.ps5, value) { message, undo in
            followConsole()
            actions.toasts.show(message, icon: Symbols.checkCircle, action: ToastAction(label: L("settings_game_undo")) { undo() })
        }
    }

    /// The row held, or its Options: its values with what it offers besides.
    private func openOptions(_ row: SettingRow) {
        guard row.enabled else { feedback?.play(.error); return }
        let more = more(row)
        guard RowPopupKind.of(row, more: more != nil) != nil else { return }
        feedback?.play(.menuOpen)
        openPopup(row, more: more)
    }

    /// Tells iPhone Duo's panel the focused row's help among [rows]; also while there is only the dock, so the panel has it in its first frame.
    private func helpSource(_ rows: [SettingRow]) -> some View {
        FocusedRow(rows: rows, focus: focus) { [tab = turn.shown.tab, form, appearanceForm, link = linkGuidance, console, ambient = shownForm.settings.ambientSettings] row in
            // A console's own rows by what they show: the catalog's texts speak of a PC
            let own = console != nil && (row.map { !AppearanceForm.ids.contains($0.id) } ?? true)
            var help: DuoHelp = own ? .console(row, tab: tab, note: console?.kind.note, ambient: ambient) : .settings(row, tab: tab, form: form, appearance: appearanceForm, link: link)
            let _ = help.source = row.flatMap(scopeLine).map { .init(icon: $0.scope.icon, title: $0.scope.label, text: $0.text) }
            DuoHelpSource(
                help: help,
                pick: { index in if let row { pick(row.id, index) } },
                reset: { if !own, let row, let fresh = DuoHelp.standard(row, form: form, appearance: appearanceForm) { restore(row, to: fresh.value) } })
        }
    }

    /// Where Down from the header's circle goes: the row focused last on this tab, else its first row ([rows]: the tab's).
    private func downFromHeader(_ rows: [SettingRow]) -> AnyHashable? {
        (rowActions.lastRow.flatMap { id in rows.contains { $0.id == id } ? id : nil } ?? rows.first?.id).map { AnyHashable($0) }
    }

    /// A tab's place in the row (``TabTurn``).
    private func tabPlace(_ spot: SettingsSpot<SettingsTab>) -> Int { SettingsTab.on(side).firstIndex(of: spot.tab) ?? 0 }

    /// A tab swipe's step (``TabSwipe``): the same as L1 / R1.
    private func swipeTab(_ dir: Int) { select(tab.step(dir, on: side), sound: .tab) }

    nonisolated static let space = "settings"


    /// The list as it is built (``PacedRows``): each arrangement of iPhone Duo's is another one.
    private var listKey: AnyHashable { AnyHashable([AnyHashable(turn.shown), AnyHashable(duo?.listAlone)]) }

    /// The list of [rows] (the drawn tab's, ``TabTurn/shown``); the controller reaches only [reachable], the selected tab's rows:
    /// the leaving tab's are drawn, never reached (``TabTurn``).
    private func list(_ paged: PagedRows, reachable: [SettingRow]) -> some View {
        // The first rows now, the rest over the next frames (``PacedRows``)
        let rows = paged.shown
        let built = paced.built(listKey, total: rows.count) { rows.firstIndex { focus.focused == AnyHashable($0.id) } }
        // The rows call this drawing's handlers
        rowActions.activate = activate
        rowActions.tap = tapped
        rowActions.slide = slide
        rowActions.hold = openOptions
        rowActions.step = steppedByTouch
        rowActions.moved = { id, frame in if id == popup?.id { DuoMotion.glide { popupFrame = frame } } }
        return ScrollView(.vertical, showsIndicators: false) {
            SettingsRows(rows: rows, focus: focus) {
                SettingsPagedRows(rows: paged, focus: focus, built: built) { index, row in
                    SettingsListRow(row: row, index: index, focus: focus, actions: rowActions)
                        .equatable()
                        .id(row.id)
                        .rowPlace(row, stage)
                }
            }
            // Room for the focused row's scale and glow, which the scroll view would cut
            .padding(.horizontal, stage.px(18))
            .padding(.top, stage.px(SettingsRowsRoom.top))
            .onGeometryChange(for: Double.self) { [k = stage.scale] in $0.size.height / k } action: { if duo?.pose == .tall { listHeight = $0 } }
            .padding(.bottom, stage.px(SettingsRowsRoom.bottom))
            .focusDrivenScroll()
            .coordinateSpace(.named(SettingsListScroll.contentSpace))
            // A tab that is switched starts a new entrance (`rememberEntranceStagger(tab)`), its rows at their places' times
            // however many frames they are built after the list (``PacedRows``)
            .entranceScope(anchored: true)
            .id(turn.shown)
        }
        .settingsListScroll(
            focus: focus, contains: { id in reachable.contains { $0.id == id } }, headed: paged.headed, resetKey: AnyHashable(turn.shown),
            fade: SettingsLayout.listFade(stage.compact),
            compact: stage.compact, reveal: $reveal)
        .task(id: listKey) {
            InterfaceTestSignals.note(.list, value: Double(rows.count), extra: Double(tabPlace(turn.shown)))
            await paced.grow(listKey, total: rows.count)
        }
        .onAppear { paced.enter() }
        .onDisappear { paced.leave() }
        .frame(maxWidth: .infinity)
    }

    // MARK: Input

    /// The controller's and the keyboard's commands, before the focus gets them (`Navigator.commandCapture`).
    private func capture(_ command: MenuCommand) -> Bool {
        if let searchFocus { return captureSearch(command, searchFocus) }
        if let popup { popup.capture(command, navigator: navigator, feedback: feedback, close: closePopup); return true }
        // The tab before is still leaving: the moves wait for the new tab's rows (``TabTurn/holds(_:selected:)``)
        if turn.holds(command, selected: spot) { return true }
        switch command {
        case .previousTab, .nextTab:
            select(tab.step(command == .nextTab ? 1 : -1, on: side), sound: .tab)
            return true
        case .left, .right:
            // Left and right change the focused row's value and never leave the row
            guard let row = focusedRow else { return false }
            // A row that is unavailable keeps its value
            guard row.enabled else { return true }
            var direction = command == .right ? 1 : -1
            if case let .slider(_, range, step, _, _) = row.value {
                direction *= StreamSettingsForm.sliderAcceleration(steps: (range.upperBound - range.lowerBound) / step, repeatCount: navigator.commandRepeat)
            }
            if case .toggle = row.value { return true }
            if step(row.id, by: direction) { feedback?.play(.step) }
            return true
        case .up:
            // A held Up stops at the first row; only a new press there goes on to the top navigation
            return navigator.commandRepeat > 0 && focusedRow?.id == rows.first?.id
        case .toastAction:
            // Y opens the search, unless the toast that is shown has its own action
            guard actions.toasts.current?.action == nil else { return false }
            openSearch()
            return true
        case .options:
            // Options opens the focused row's list of values or its slider, the popover a second tap opens
            guard let row = focusedRow else { return false }
            if row.holds { openOptions(row); return true }
            switch RowOptions.of(row) {
            case .popup:
                feedback?.play(.menuOpen)
                openPopup(row)
            case .refuse:
                feedback?.play(.error)
            case .menu, .none:
                return false
            }
            return true
        case .back:
            // A subpage closes on its entry; a second B leaves
            guard let entry = place.close() else { return false }
            feedback?.play(.back)
            feedback?.silenceNextFocus()
            focus.focus(AnyHashable(entry))
            return true
        case .down, .accept, .menu, .mute, .previousSubTab, .nextSubTab:
            return false
        }
    }

    /// A subpage opens on its first row.
    private func open(_ page: SettingsPage) {
        place.open(page)
        guard let first = rows.first else { return }
        feedback?.silenceNextFocus()
        focus.focus(AnyHashable(first.id))
    }

    /// A on a row: a toggle flips, a choice or a slider steps forward, an action runs (`SettingRow.activate` of DELOS for
    /// Android); an unavailable row only plays the error sound.
    private func activate(_ row: SettingRow) {
        guard row.enabled else {
            feedback?.play(.error)
            return
        }
        if let page = ControlsPages.of(tab, side).first(where: { $0.entry == row.id }) { return open(page) }
        if case .list = row.value {
            feedback?.play(.menuOpen)
            return openPopup(row)
        }
        switch row.id {
        case CoversForm.key: actions.openSteamGridDBKeyDialog()
        case CoversForm.phone: go { navigator.push(.phoneKey) }
        case CoversForm.missing: Task { await actions.downloadArtwork(hostID: actions.libraryHostID, refresh: false) }
        case CoversForm.refresh: Task { await actions.downloadArtwork(hostID: actions.libraryHostID, refresh: true) }
        case DevicesSetting.manageID: go { navigator.openFromNavigation(.devices, focus: actions.devicesFocus()) }
        case DevicesSetting.pairID: go { navigator.push(.pair, focus: PairPCScreen.firstFocus(actions.hosts.hosts)) }
        case AboutSetting.welcomeID: actions.replayWelcome()
        case AboutSetting.hintsResetID:
            FirstUseHintStore.resetAll()
            hintsReset = true
        case AboutSetting.deviceID: go { navigator.push(.deviceDetails, focus: DeviceDetailsPage.okID) }
        #if os(macOS)
        case UpdateSetting.nowID:
            updateStatus = L("settings_native_update_checking")
            Task { updateStatus = UpdateSetting.resultText(await MacUpdates.shared.checkNow()) }
        #endif
        case DeviceBenchmarkSetting.id: actions.openDeviceBenchmark()
        case DebugInfoSetting.id: go { navigator.push(.debugInfo) }
        case AboutSetting.versionID, CoversForm.choose: return
        case StreamSettingsForm.oscPreview: go { navigator.push(.oscPreview) }
        case LinkGuidanceRows.testID: testLink()
        case LinkGuidanceRows.useID: useRecommendedBitrate()
        case _ where GameDataSetting.website(row.id) != nil:
            if let url = GameDataSetting.website(row.id) { openURL(url) }
        case "import_special_button_file":
            #if os(tvOS)
            // Apple TV has no file picker (`settings_actions_no_file_picker`)
            actions.toasts.show(L("settings_actions_no_file_picker"), icon: Symbols.error)
            #else
            importingSpecialKeys = true
            #endif
        case _ where DiagnosticsActions(actions: actions).run(row.id, reading: { readingLog = $0 }): return
        default:
            if case .appSettings = row.value {
                #if os(iOS)
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                #endif
                return
            }
            if case .text = row.value {
                openTextDialog(row)
                return
            }
            if let spec = SettingsCatalog.spec(row.id), case .action(let url?) = spec.kind {
                // A web page (`WebLauncherPreference`); no app for it says so
                openURL(url) { accepted in
                    if !accepted { actions.toasts.show(L("settings_actions_no_app_for_link"), icon: Symbols.error) }
                }
                return
            }
            if step(row.id, by: 1) { feedback?.play(row.value.changeCue) }
        }
    }

    /// The keyboard of a settings text row (Android `SettingsActions.kt · textRowKeyboard`).
    static func textRowKeyboard(_ id: String) -> TextKeyboard {
        switch id {
        case "custom_refresh_rate", "edit_diy_bitrate": .decimal
        case "edit_diy_w_h": .ascii
        default: .text
        }
    }

    /// A TEXT row's dialog (`settingsActions`' text dialog of DELOS for Android): the row's name, its help, one field with
    /// the value, Save. A value that does not fit says why in a toast and keeps the dialog open.
    private func openTextDialog(_ row: SettingRow) {
        guard case .text(let value) = row.value else { return }
        let spec = SettingsCatalog.spec(row.id)
        actions.layers.openDialog(DialogSpec(
            title: row.label, note: spec?.help ?? "",
            fields: [DialogField(icon: row.icon, initial: value, maxLength: 32, keyboard: Self.textRowKeyboard(row.id))],
            confirm: L("settings_actions_save")
        ) { [self] values in
            if let error = form.setText(row.id, values.first ?? "") {
                feedback?.play(.error)
                actions.toasts.show(error, icon: Symbols.error)
                return false
            }
            return true
        })
    }

    #if !os(tvOS)
    /// The custom keys file picked for Import Custom Keys, with Android's toasts.
    private func importSpecialKeys(_ result: Result<URL, any Error>) {
        let message: String
        var failed = true
        switch result {
        case .failure:
            message = L("settings_actions_file_open_failed")
        case .success(let url):
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                do {
                    try CustomSpecialKeys().importFile(data, profile: profileID)
                    message = L("settings_actions_imported")
                    failed = false
                } catch .tooLarge {
                    message = L("settings_actions_file_too_large")
                } catch .noShortcutData {
                    message = L("settings_actions_no_shortcut_data")
                } catch {
                    message = L("settings_actions_import_failed")
                }
            } else {
                message = L("settings_actions_file_open_failed")
            }
        }
        if failed { feedback?.play(.error) }
        actions.toasts.show(message, icon: failed ? Symbols.error : Symbols.checkCircle)
    }
    #endif

    /// Steps row [id] of the stream settings, of the appearance (which changes live), of Covers or of the startup.
    @discardableResult
    private func step(_ id: String, by direction: Int) -> Bool {
        switch id {
        #if os(macOS)
        case AppLanguageSetting.id:
            return chooseMacLanguage(macLanguageSelection + direction)
        case UpdateSetting.checkID:
            updatesOn.toggle()
            MacUpdates.shared.store.enabled = updatesOn
            updateStatus = nil
            return true
        #endif
        case CoversForm.automaticID:
            actions.artwork.automatic.toggle()
            return true
        case StartupSetting.defaultPCID:
            let next = startupSetting.steppedDefault(by: direction)
            guard next != actions.profiles.startup.defaultPC else { return false }
            setDefaultPC(next)
            return true
        case StartupSetting.skipStartID:
            actions.profiles.setSkipStart(!actions.profiles.startup.skipStart)
            return true
        case AboutSetting.diagLogsID:
            diagnosticLogs.toggle()
            DiagLog.setEnabled(diagnosticLogs)
            return true
        default:
            break
        }
        if id == SettingsPage.advancedID {
            place.advanced.toggle()
            return true
        }
        if id == StreamSettingsForm.menuButtons {
            recordMenuButtons()
            return false
        }
        if let console, console.holds(id) {
            guard let row = rows.first(where: { $0.id == id }) else { return false }
            defer { followConsole() }
            return console.step(row, by: direction, shownForm)
        }
        guard AppearanceForm.ids.contains(id) else { return form.step(id, by: direction) }
        var next = appearanceForm
        guard next.step(id, by: direction) else { return false }
        appearance = next.appearance
        return true
    }

    /// The profile's settings as the console's rows left them: a row every platform shares was written there.
    private func followConsole() { form.settings = store.load(profile: profileID) }

    private func turnOffWhatDoesNotFit(_ verdict: GpuVerdict) {
        if let console { console.change(shownForm) { $0.turnOffWhatDoesNotFit(verdict) } } else { form.turnOffWhatDoesNotFit(verdict) }
    }

    /// A new default PC keeps "Skip the start screen" only while it is a PC.
    private func setDefaultPC(_ hostID: String?) {
        let skip = actions.profiles.startup.skipStart
        actions.profiles.setDefaultPC(hostID)
        if hostID != nil, skip { actions.profiles.setSkipStart(true) }
    }

    /// A slider's value set on its track by touch.
    private func slide(_ id: String, to value: Int) {
        if AppearanceForm.ids.contains(id) {
            var next = appearanceForm
            next.slide(id, to: value)
            appearance = next.appearance
        } else if let console, console.holds(id) {
            console.slide(id, to: value, shownForm)
            followConsole()
        } else {
            form.slide(id, to: value)
        }
    }

    /// A tap on a row (rules in ``RowTouch/of(_:wasFocused:enabled:canPopup:)``): the first tap focuses it and shows its help, a
    /// tap on the focused row flips it, or opens its options / its slider popover; a row that opens something does so at once.
    private func tapped(_ row: SettingRow, wasFocused: Bool) {
        switch RowTouch.of(row.value, wasFocused: wasFocused, enabled: row.enabled, canPopup: RowPopupKind.of(row) != nil) {
        case .focusOnly:
            feedback?.play(.move)
        case .activate:
            if let feedback { feedback.activate(row.value.pressCue) { activate(row); return true } } else { activate(row) }
        case .pick: openOptions(row)
        case .adjust:
            feedback?.play(.menuOpen)
            openPopup(row)
        case .error:
            feedback?.play(.error)
        case .none:
            break
        }
    }

    /// A touch on a choice's arrow or on a switch: the row is focused for its help and changes at once.
    private func steppedByTouch(_ row: SettingRow, _ direction: Int) {
        focus.focus(AnyHashable(row.id))
        guard row.enabled else {
            feedback?.play(.error)
            return
        }
        if step(row.id, by: direction) { feedback?.play(row.value.changeCue) }
    }

    private func pick(_ id: String, _ index: Int) {
        feedback?.play(.select)
        // A switch's own list: On and Off
        if case .toggle(let on)? = rows.first(where: { $0.id == id })?.value {
            closePopup()
            if on != (index == 0) { step(id, by: 1) }
            return
        }
        #if os(macOS)
        if id == AppLanguageSetting.id {
            chooseMacLanguage(index)
            closePopup()
            return
        }
        #endif
        if AppearanceForm.ids.contains(id) {
            var next = appearanceForm
            next.pick(id, option: index)
            appearance = next.appearance
        } else if id == StreamSettingsForm.menuButtons, index == 1 {
            closePopup()
            recordMenuButtons()
            return
        } else if id == StartupSetting.defaultPCID {
            let choices = startupSetting.choices
            if choices.indices.contains(index) { setDefaultPC(choices[index].id) }
        } else if let console, console.holds(id) {
            if let row = rows.first(where: { $0.id == id }) { console.pick(row, index, shownForm) }
            followConsole()
        } else {
            form.pick(id, option: index)
        }
        closePopup()
    }

    /// "Record buttons": the recording layer takes every controller button until the buttons held together are let go.
    private func recordMenuButtons() {
        layers?.openButtonCapture { buttons in form.setMenuButtons(buttons) }
    }

    /// "Reset" in iPhone Duo's panel: the row's value becomes [value], through the same changes as the player's own.
    private func restore(_ row: SettingRow, to value: SettingValue) {
        switch value {
        case .choice(_, _, let selected): if let selected { pick(row.id, selected) }
        case .slider(let number, _, _, _, _):
            slide(row.id, to: number)
            feedback?.play(.select)
        case .toggle: if row.value != value, step(row.id, by: 1) { feedback?.play(.toggle) }
        default: break
        }
    }

    private func openPopup(_ row: SettingRow, more: RowMore? = nil) {
        popupFrame = nil
        popup = RowPopupState.open(row, list: console?.kind.list(row), more: more) { value in slide(row.id, to: value) }
    }

    private func closePopup() {
        if popup != nil { feedback?.play(.menuClose) }
        withAnimation(.easeOut(duration: 0.2)) { popup = nil }
    }

    /// Another tab: the focus goes to its first row. [intoRows]: the tab was chosen on the tab itself, so the focus moves
    /// silently into its first row, the already selected tab's too (Android `selectTab`). [sound]: nil when the tab's own
    /// click has sounded already.
    private func select(_ next: SettingsTab, sound: Cue?, intoRows: Bool = false) {
        if next != tab {
            if let sound { feedback?.play(sound) }
            tab = next
            place.leave()
        } else if !intoRows {
            return
        }
        guard let first = rows.first else { return }
        if intoRows { feedback?.silenceNextFocus() }
        focus.focus(AnyHashable(first.id))
    }

    // MARK: Search

    /// Y, or the search button: the field, the letter picker and the results of every tab (`Screen.SettingsSearch`); the
    /// focus starts where Android's does (``SettingsSearchView/initialFocus``), and the row focused now is kept for the way back.
    private func openSearch() {
        feedback?.play(.open)
        search.clear()
        focusBeforeSearch = focus.focused
        // The row leaves with its list: the focus stays on it and does not fall to the header, which is still there
        focus.parked = true
        searchFocus = FocusModel(initial: AnyHashable(SettingsSearchView.initialFocus))
    }

    private func closeSearch() {
        searchFocus = nil
        focus.parked = false
    }

    /// The commands while the search is open: B goes back to the settings, the focus has the rest; typing in the field takes the keys.
    private func captureSearch(_ command: MenuCommand, _ searchFocus: FocusModel) -> Bool {
        if navigator.isEditingText {
            if command == .back { navigator.isEditingText = false }
            return true
        }
        switch command {
        case .back:
            feedback?.play(.back)
            closeSearch()
            if let row = focusBeforeSearch { focus.focus(row) }
        case .accept:
            guard !navigator.swallowsAccept() else { break }
            if let feedback { feedback.activate(searchFocus.acceptCue) { searchFocus.handle(.accept) } } else { searchFocus.handle(.accept) }
        case .up, .down, .left, .right:
            if searchFocus.handle(command) { feedback?.play(.move) }
        case .previousTab, .nextTab, .previousSubTab, .nextSubTab, .menu, .options, .toastAction, .mute:
            break
        }
        return true
    }

    /// A result: its tab opens with the focus on that row (`shell.settingsTab` and `settingsFocus` of DELOS for Android).
    private func openResult(_ row: SettingRow) {
        tab = row.tab
        place.reveal(row.id, ControlsPages.of(row.tab, side))
        // Without a turn: the list is made with the tab
        turn.show(spot)
        closeSearch()
        focus.focus(AnyHashable(row.id))
        // The rows of the tab are laid out a moment later: the list scrolls to the row then
        reveal = row.id
    }
}

extension StreamDevice {
    /// What ``current`` read last: a settings screen that reads it once it appears starts with it instead of laying itself out twice,
    /// once without and once with the answer (`SettingsCapabilities.kt:111 · last`).
    @MainActor private(set) static var last: StreamDevice?

    @MainActor static var current: StreamDevice {
        let device = read()
        last = device
        return device
    }

    /// This device's display, decoders and hardware. The display is the app's window in pixels (``AppScene``): on iPhone Duo
    /// the outer or the inner display, whichever the app is on now; on a full-screen iPhone, iPad or Apple TV the screen.
    @MainActor private static func read() -> StreamDevice {
        #if canImport(UIKit)
        let window = AppScene.window
        let screen = window?.windowScene?.screen
        let scale = screen?.nativeScale ?? window?.traitCollection.displayScale ?? 1
        let size = window.map { WindowPixels.of($0.bounds.size, scale: scale) } ?? CGSize(width: 1920, height: 1080)
        let fps = screen?.maximumFramesPerSecond ?? 60
        // The panel without the camera cutout (Camera cutout, #166). Only an iPhone has one: the notch or the Dynamic Island,
        // which landscape reports as the safe area at both sides (portrait at the top). The home indicator's bottom inset is
        // not a cutout (the picture may lie under it), nor are an iPad's and a TV's insets (status bar, home indicator,
        // overscan): Android counts a display cutout only
        let cutout = window?.traitCollection.userInterfaceIdiom != .phone ? nil : window.flatMap { window -> StreamResolution? in
            let px = { (points: CGFloat) in Int((points * scale).rounded()) }
            let insets = AppScene.safeArea, landscape = window.bounds.width > window.bounds.height
            return CameraCutout.freeSize(
                width: px(window.bounds.width), height: px(window.bounds.height), left: px(insets.left),
                top: landscape ? 0 : px(insets.top), right: px(insets.right), bottom: 0)
        }
        #elseif canImport(AppKit)
        let screen = NSScreen.main
        // The panel's own pixels, as the stream draws them (``PanelScale``)
        let size = screen.map(PanelScale.pixels) ?? CGSize(width: 1920, height: 1080)
        let fps = screen?.maximumFramesPerSecond ?? 60
        let cutout: StreamResolution? = nil
        #endif
        var device = StreamDevice(
            pixelWidth: Int(size.width), pixelHeight: Int(size.height), maxFramesPerSecond: fps, decodable: DecoderSupport.device,
            hdrDisplay: HDRDisplay.isSupported)
        device.cutoutFree = cutout
        // iPhone Duo is also held upright, but a PC's picture never is: the stream is asked for in landscape, under the camera, not beside it
        if DuoDevice.shared.window != nil, device.pixelWidth < device.pixelHeight {
            (device.pixelWidth, device.pixelHeight) = (device.pixelHeight, device.pixelWidth)
            device.cutoutFree = nil
        }
        device.touchscreen = DeviceHardware.touchscreen
        device.trackpad = DeviceHardware.trackpad
        device.deviceMotion = DeviceHardware.motion
        device.haptics = DeviceHardware.haptics
        device.pictureInPicture = DeviceHardware.pictureInPicture
        device.dualSenseAudio = DeviceHardware.dualSenseAudio
        device.largeScreen = DeviceHardware.largeScreen
        device.pyroWave = DecoderSupport.pyroWave
        return device
    }
}

/// The tabs of Settings: the stream, audio, controls, appearance, covers, devices and about tabs that exist here (in the header
/// row, ``SettingsHeader``).
enum SettingsTabs {
    static func specs(_ side: PlatformSide) -> [TabSpec<SettingsTab>] { SettingsTab.on(side).map { TabSpec(id: $0, icon: $0.icon, label: $0.label) } }

    static func tabID(_ tab: SettingsTab) -> String { "tab-\(tab)" }
}

/// The search circle of a settings header (``SettingsHeader``): ``SettingsLayout/searchSize(_:)`` across, a focus item [id] of
/// [focus] (Android `SearchCircle`).
struct SearchCircle: View {
    let focus: FocusModel
    let id: String
    /// Where Down goes: the list's row the focus came from (Android: the row focused last).
    var down: AnyHashable?
    let action: () -> Void
    @Environment(\.stage) private var stage

    var body: some View {
        FocusItem(id: id, model: focus, moves: down.map { [.down: $0] } ?? [:], clickCue: nil, action: action) { focused in
            CircleIconButton(icon: Symbols.search, focused: focused, size: SettingsLayout.searchSize(stage))
        }
        .accessibilityLabel(L("settings_screen_search"))
    }
}

/// What the rows of the settings list do: the screen's handlers of its latest drawing, behind one reference that stays the same,
/// so a row (``SettingsListRow``) is drawn again only when it changes, not at every drawing of the screen (a tab's press, a
/// move of the focus, a frame of ``PacedRows``).
@MainActor
final class SettingsRowActions {
    /// The row focused last: Down from the search circle returns to it (Android `SearchCircle`'s down). Not observed: it changes with
    /// every move of the focus, which redraws the two rows alone.
    var lastRow: String?
    var activate: (SettingRow) -> Void = { _ in }
    var tap: (SettingRow, _ wasFocused: Bool) -> Void = { _, _ in }
    var slide: (_ id: String, _ value: Int) -> Void = { _, _ in }
    /// The row held with a finger or the remote's select.
    var hold: (SettingRow) -> Void = { _ in }
    var step: (SettingRow, _ direction: Int) -> Void = { _, _ in }
    /// The rows' frames in the screen (``SettingsScreen/space``), where a row's popover opens. Not observed: every row reports at every
    /// frame of a scroll, and as the screen's state each report was a transaction of the whole interface.
    private(set) var frames: [String: CGRect] = [:]
    /// A row moved to another frame.
    var moved: (_ id: String, CGRect) -> Void = { _, _ in }

    func place(_ id: String, _ frame: CGRect) {
        frames[id] = frame
        moved(id, frame)
    }
}

/// The focused row of [rows] for what shows it (the help): the one part of the screen a step of the focus draws again besides the two
/// rows it concerns (Android SettingsScreen.kt `FocusedRow`).
struct FocusedRow<Content: View>: View {
    let rows: [SettingRow]
    let focus: FocusModel
    @ViewBuilder let content: (SettingRow?) -> Content

    var body: some View {
        let _ = BodyCount.note("help", of: focus)
        content(rows.first { focus.focused == AnyHashable($0.id) })
    }
}

/// One row of the settings list: the focus item and its ``SettingRowView``. Equal while its row and place are: the screen's
/// drawings leave it alone (``SettingsRowActions``); its focus redraws it by itself (``FocusItem``).
struct SettingsListRow: View, Equatable {
    let row: SettingRow
    let index: Int
    let focus: FocusModel
    let actions: SettingsRowActions

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.row == b.row && a.index == b.index && a.focus === b.focus && a.actions === b.actions
    }

    var body: some View {
        FocusItem(
            id: row.id, model: focus, moves: SettingsHeaderLayout.rowMoves(index: index, button: SettingsScreen.searchID),
            clickCue: row.value.pressCue, action: { [actions, row] in actions.activate(row) },
            tap: { [actions, row] wasFocused in actions.tap(row, wasFocused) }
        ) { [row, index, focus, actions] focused in
            SettingsRowContent(row: row, focused: focused, index: index, focus: focus, actions: actions).equatable()
        }
        .onHold(row.holds ? { [actions, row] in actions.hold(row) } : nil)
        .accessibilityStepper(row.adjustable) { [actions, row] direction in actions.step(row, direction) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SettingsScreen.space)) } action: { [actions, row] in actions.place(row.id, $0) }
        .reportsRowFrame(row.id)
    }
}

/// The row as drawn. Equal while its row and its look are: on tvOS its ``FocusItem`` is drawn twice in a step, once as the model names
/// it and once as the system's focus gets there, and only the second changes the look.
private struct SettingsRowContent: View, Equatable {
    let row: SettingRow
    let focused: Bool
    let index: Int
    let focus: FocusModel
    let actions: SettingsRowActions

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.row == b.row && a.focused == b.focused && a.index == b.index && a.focus === b.focus && a.actions === b.actions
    }

    var body: some View {
        let _ = BodyCount.note("row \(row.id)", of: focus)
        SettingRowView(
            row: row, focused: focused, hostedPlate: true, entrance: min(index, Motion.staggerCap),
            onSlide: { [focus, actions, row] value in
                focus.focus(AnyHashable(row.id))
                actions.slide(row.id, value)
            }, onStep: { [actions, row] direction in actions.step(row, direction) })
    }
}

/// A settings row (`SettingRow` of DELOS for Android): the icon, the name and the value. The focused row lies on a
/// glass plate with a 3 px ring in the main color and a glow, slightly larger. Sizes that are not text scale with the
/// compact stage (`cpx`). [entrance]: the row's place in the tab's staggered entrance, nil for none.
struct SettingRowView: View {
    let row: SettingRow
    let focused: Bool
    var compact = false
    var hostedPlate = false
    var entrance: Int?
    /// A value set on the slider's track by touch (on release).
    var onSlide: (Int) -> Void = { _ in }
    /// A touch on a switch or on a choice's arrow (-1, +1) changes the row by itself, without the focus-first tap.
    var onStep: ((Int) -> Void)? = nil
    /// Resets the row to the profile's value (a row that is custom only).
    var onReset: (() -> Void)? = nil
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.rowValueUnder) private var rowValueUnder
    @Environment(\.rowStack) private var rowStack
    @Environment(\.rowCarriesHelp) private var rowCarriesHelp
    /// A narrow row's width and its name's and value's natural widths, for ``RowValueFit/under(room:name:value:gap:)``.
    @State private var rowWidth: CGFloat = 0
    @State private var nameWidth: CGFloat = 0
    @State private var valueWidth: CGFloat = 0

    /// In a narrow list the row may stack with the rest of its list (``EnvironmentValues/rowValueUnder``, ``RowStack``): the name, the
    /// value in a ``SelectorPill`` under it, the chips under the pill; a switch and an action's chevron stay at the right (Rows.kt `narrow`).
    private var narrow: Bool {
        switch row.value {
        case .toggle, .action: false
        default: rowValueUnder
        }
    }

    /// How the row's parts move with the focus where the focused row opens: all of it in the list's one movement (``SettingsPlateGeometry/opening``).
    private var opening: Animation? { reduceMotion ? nil : SettingsPlateGeometry.opening }

    var body: some View {
        if row.attached {
            // AttachedRow (SettingsScreen.kt:399-422): indented past the parent's icon, joined to it by a thin rounded connector
            HStack(spacing: 0) {
                DuoSurface {
                    AttachedConnector(rowGap: SettingsLayout.rowGap(stage), line: rowCarriesHelp ? DuoSettings.row / 2 : nil)
                        .stroke(colors.text3.opacity(0.55).color, style: StrokeStyle(lineWidth: stage.px(2.5), lineCap: .round))
                }
                .duoTravel(row.element("join"))
                .frame(width: stage.px(AttachedConnector.indent))
                plate(compact: true)
            }
        } else {
            plate(compact: compact)
        }
    }

    private func plate(compact: Bool) -> some View {
        rowContent(compact: compact)
        .erased()
        // The icon and the arrows change color as the plate glides (Motion.ROW_FOCUS, CSS ease)
        .animation(rowCarriesHelp ? opening : .timingCurve(0.25, 0.1, 0.25, 1, duration: (reduceMotion ? Motion.fade : Motion.rowFocus) / 1000), value: focused)
        .padding(.horizontal, stage.cpx(RowValueFit.padding))
        .padding(.vertical, rowCarriesHelp ? 0 : stage.cpx(RowValueFit.verticalPadding) + stage.px(row.isBeta && stage.duoSide != nil ? 10 : 0))
        .frame(minHeight: rowCarriesHelp ? stage.px(DuoSettings.row) : rowMinHeight(compact: compact))
        // The impact chips come and go with another setting (PyroWave's chroma, Sharpen only's supersampling; M1, Rows.kt `chipsRoom`):
        // their line and the row's least height open and close on the geometry spring; reduced motion snaps them
        .animation(rowCarriesHelp ? opening : reduceMotion ? nil : geometrySpring, value: row.impact != nil)
        .background {
            if !hostedPlate { SettingsRowPlate(focused: focused, tint: danger ? StatusColors.danger : nil) }
            // A risky setting: the custom row's tint and ring in red-orange, stronger (Rows.kt:308-325 `danger`), under the content and
            // over the glide plate
            if danger { DuoSurface { DangerRowTint() }.duoTravel(row.element("tint")) }
        }
        .erased()
        .focusLift(focused, scale: SettingsPlateGeometry.focusScale)
        .zIndex(focused ? 1 : 0)
        // The scale of a focused row: the prototype's spring over Motion.ROW_FOCUS
        .animation(rowCarriesHelp ? opening : reduceMotion ? nil : Motion.spring(Motion.rowFocus), value: focused)
        .modifier(SettingsRowEnters())
        .staggerEntrance(index: entrance)
        .modifier(SettingsRowTarget(id: row.id, tint: danger ? StatusColors.danger : nil))
        // VoiceOver reads the row as its name and its value, a switch as a switch; the reset button is an action
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityValue(row.accessibilityValue)
        .accessibilityHint(row.enabled ? row.impact.map(ImpactAxes.description) ?? "" : L("settings_screen_unavailable"))
        .accessibilityAddTraits(row.value.isToggle ? .isToggle : [])
        .modifier(RowResetAction(onReset: row.customLine == nil ? nil : onReset))
        .sliderHold(focused && row.enabled && row.value.isSlider)
    }

    /// The row's icon, name and value; on iPhone Duo the focused row's help and controls too (``DuoSettingRow``).
    @ViewBuilder private func rowContent(compact: Bool) -> some View {
        if rowCarriesHelp {
            DuoSettingRow(row: row, focused: focused, danger: danger, onSlide: onSlide, onStep: onStep, onReset: onReset)
        } else {
            lineContent(compact: compact).erased()
        }
    }

    private func lineContent(compact: Bool) -> some View {
        HStack(spacing: stage.cpx(RowValueFit.gap)) {
            SymbolView(symbol: row.icon, size: 34, color: focused ? colors.accent2Text : colors.accent2Text.opacity(0.62), filled: focused)
                .duoTravel(row.element("icon"))
                .frame(width: stage.cpx(compact ? RowValueFit.iconCompact : RowValueFit.icon), alignment: .leading)
                // Stacked, the icon's ink keeps the row's inset from the left edge as the pill does from the right (Rows.kt `iconShift`)
                .offset(x: narrow && (rowStack?.stacked ?? needsStack) ? -stage.px(RowValueFit.iconInk) : 0)
                .modifier(Greyed(on: !row.enabled))
            if narrow {
                // One line while every value row of the list fits its name and its value on one line, else stacked (RowValueFit.under per
                // row, RowStack per list; Android Rows.kt:463-508)
                Group { if rowStack?.stacked ?? needsStack { stacked.erased() } else { beside.erased() } }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                    .background(alignment: .leading) {
                        // The natural widths, measured as drawn (Android: the text measurer and the value's intrinsic width)
                        HStack(spacing: 0) {
                            name.fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { nameWidth = $0 }
                            valueLine(value).fixedSize().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { valueWidth = $0 }
                        }
                        .hidden()
                        .environment(\.duoScene, nil)
                    }
                    .onChange(of: needsStack, initial: true) { _, now in rowStack?.report(row.id, need: now) }
                    .onDisappear { rowStack?.leave(row.id) }
                    .erased()
            } else {
                beside.erased()
            }
        }
    }

    /// Whether this row has to stack at its width (``RowValueFit/under(room:name:value:gap:)``); before it is measured, no.
    private var needsStack: Bool {
        rowWidth > 0 && RowValueFit.under(room: rowWidth, name: nameWidth, value: valueWidth, gap: stage.cpx(RowValueFit.gap))
    }

    /// The chips, the name, the value at the right and the notes on one line (``RowBodyLayout``).
    private var beside: some View {
        RowBodyLayout(gap: stage.cpx(RowValueFit.gap), chipsGap: stage.px(4), noteGap: stage.px(4),
                      minHeight: rowMinHeight(compact: compact || row.attached) - 2 * stage.cpx(RowValueFit.verticalPadding), resetGap: stage.px(RowValueFit.resetGap)) {
            chips
            nameLine
            valueLine(value)
            // A product name's subtitle and the notes under the name's line, so the value centres on the name itself
            VStack(alignment: .leading, spacing: stage.px(4)) {
                subtitleLine
                notes
            }
            if !RowResetButton.touch, row.customLine != nil, let onReset {
                RowResetButton(focused: focused && row.enabled, onReset: onReset)
                RowResetButton(focused: focused && row.enabled, word: false, onReset: onReset)
            }
        }
    }

    /// A row that does not fit one line (owner, 2026-12-19; Android Rows.kt:463-508): the name, ``RowValueFit/stackGap`` under it the
    /// value's line across the whole width (a choice or a slider in its ``SelectorPill``), ``RowValueFit/stackGap`` under it the chips,
    /// then the notes; everything on the name's left edge.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            name
            valueLine(pillValue).padding(.top, stage.px(RowValueFit.stackGap))
            chips.padding(.top, row.impact == nil ? 0 : stage.px(RowValueFit.stackGap))
            if hasNotes { notes.padding(.top, stage.px(4)) }
        }
        // The same inset on all four sides (RowValueFit): the name's tallest letters and the last line that far from the edges
        .padding(.top, stage.cpx(RowValueFit.stackBottom) - stage.px(RowValueFit.nameInk))
        .padding(.bottom, stage.cpx(RowValueFit.stackBottom) - (row.impact != nil && !hasNotes ? stage.px(RowValueFit.chipsInk) : 0))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The value with what stands before it: the benchmark's verdict on DELOS Pearl's switch and DELOS Tide's row (Rows.kt `status`,
    /// it keeps its colour) and a custom row's reset.
    private func valueLine(_ content: some View) -> some View {
        HStack(spacing: stage.cpx(RowValueFit.gap)) {
            if let note = row.gpuFit, StreamSettingsForm.showsGpuFitDot(row.id) { ToneDot(tone: note.state.tone).duoTravel(row.element("tone")) }
            if RowResetButton.touch || narrow && (rowStack?.stacked ?? needsStack), row.customLine != nil, let onReset {
                RowResetButton(focused: focused && row.enabled, onReset: onReset).duoTravel(row.element("reset"))
            }
            content.modifier(Greyed(on: !row.enabled))
        }
    }

    /// The stacked row's value: a choice or a slider in its ``SelectorPill``, anything else at its natural width on the name's edge.
    @ViewBuilder private var pillValue: some View {
        switch row.value {
        case .choice(let label, let options, let selected):
            SelectorPill(focused: focused, element: stage.duo == nil ? nil : row.element("pill")) {
                ChoiceValue(index: selected ?? 0, count: options.count, arrows: focused ? colors.accent2Text : colors.text3, onStep: onStep, spread: true, element: row.element("value")) {
                    HStack(spacing: stage.px(12)) {
                        if let swatch = row.swatch {
                            Circle().fill(swatch.color).frame(width: stage.px(26), height: stage.px(26))
                        }
                        MarqueeLabel(text: label, active: focused)
                            .font(DelosFonts.figtree(stage.tpx(25)))
                            .foregroundStyle(colors.text.color)
                    }
                }
            }
        case let .slider(value, range, step, divisor, unit):
            SelectorPill(focused: focused, element: stage.duo == nil ? nil : row.element("pill")) {
                SettingSlider(value: value, range: range, step: step, divisor: divisor, unit: unit, minText: row.sliderMinText, zones: row.sliderZones,
                              focused: focused, fill: true, element: row.element("value"), onChange: onSlide)
            }
        default:
            value.fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Whether the notes show anything (``notes``).
    private var hasNotes: Bool {
        row.customLine != nil || row.inside != nil || row.note != nil
    }

    /// The impact chips of a cost-bearing row: over the name on one line, under the pill stacked.
    private var chips: some View {
        VStack(spacing: 0) {
            if let impact = row.impact {
                ImpactChips(impact: impact, focused: focused).duoTravel(row.element("chips")).padding(.bottom, stage.px(2))
                    .transition(.asymmetric(
                        insertion: .opacity.animation(Motion.out(Motion.insetRowIn).delay((reduceMotion ? 0 : Motion.insetRowDelay) / 1000)),
                        removal: .opacity.animation(LayerHost.easeIn(Motion.insetRowOut))))
            }
        }
        .modifier(Greyed(on: !row.enabled))
    }

    /// The line under the name: a custom row's profile value or the row's note.
    private var notes: some View {
        VStack(alignment: .leading, spacing: stage.px(4)) {
            if let line = row.customLine ?? row.inside {
                HStack(spacing: stage.px(10)) {
                    CustomBadge().duoTravel(row.element("custom"))
                    Text(line)
                        .font(DelosFonts.figtree(stage.tpx(21)))
                        .lineSpacing(stage.tpx(21) * 0.35)
                        .foregroundStyle(colors.text3.color)
                        .lineLimit(1)
                        .duoTravel(row.element("note"), wraps: true)
                }
            } else if let note = row.note {
                Text(note)
                    .font(DelosFonts.figtree(stage.tpx(21)))
                    .lineSpacing(stage.tpx(21) * 0.35)
                    .foregroundStyle(colors.text3.color)
                    .duoTravel(row.element("note"), wraps: true)
            }
        }
        .modifier(Greyed(on: !row.enabled))
    }

    /// The row's name on its own line (a one-line row centres its value on it).
    /// The row's least height: a compact (attached) row's, one with impact chips, or the usual one.
    /// A compact row's least height, stage pixels.
    static let compactHeight = 80.0
    private func rowMinHeight(compact: Bool) -> CGFloat { stage.targetPx(compact ? Self.compactHeight : row.impact != nil ? 120 : 92) }

    /// The name: a switch's or a chevron's row never stacks, so its long name wraps beside it on up to two lines (RowValueFit.nameLines;
    /// Rows.kt `nameLine`); the rest keep one line that scrolls while focused.
    private var nameLine: some View {
        Group {
            if row.value.wrapsName || stage.duoSide != nil {
                Text(row.label).lineLimit(RowValueFit.nameLines).truncationMode(.tail)
            } else {
                MarqueeLabel(text: row.label, active: focused)
            }
        }
            .font(DelosFonts.figtree(stage.tpx(28), .semibold))
            .foregroundStyle(colors.text.color)
            .duoTravel(row.element("name"), size: 28, wraps: true)
            .modifier(Badged(row: row))
            .modifier(Greyed(on: !row.enabled))
    }

    /// A product name's subtitle ("Frame Generation" under DELOS Tide), or nothing.
    @ViewBuilder private var subtitleLine: some View {
        if let subtitle = row.productSubtitle {
            Text(subtitle)
                .font(DelosFonts.figtree(stage.tpx(21)))
                .foregroundStyle(colors.text3.color)
                .duoTravel(row.element("subtitle"), wraps: true)
                .modifier(Greyed(on: !row.enabled))
        }
    }

    /// The row's name: the label, a product name's subtitle.
    private var name: some View {
        VStack(alignment: .leading, spacing: stage.px(4)) {
            MarqueeLabel(text: row.label, active: focused)
                .font(DelosFonts.figtree(stage.tpx(28), .semibold))
                .foregroundStyle(colors.text.color)
                .duoTravel(row.element("name"), size: 28, wraps: true)
                .modifier(Badged(row: row))
            if let subtitle = row.productSubtitle {
                Text(subtitle)
                    .font(DelosFonts.figtree(stage.tpx(21)))
                    .foregroundStyle(colors.text3.color)
                    .duoTravel(row.element("subtitle"), wraps: true)
            }
        }
        .modifier(Greyed(on: !row.enabled))
    }

    /// Ignore benchmark limits is risky to turn on: its row and its focus ring are red-orange (owner, 2026-12-14;
    /// SettingsScreen.kt:403 `danger`).
    private var danger: Bool { row.id == SettingKey.ignoreGpuFit.rawValue }

    @ViewBuilder private var value: some View {
        let arrows = focused ? colors.accent2Text : colors.text3
        switch row.value {
        case .toggle(let on):
            SettingSwitch(on: on)
                .touchStep(onStep)
                .duoTravel(row.element("value"))
        case .choice(let label, let options, let selected):
            ChoiceValue(index: selected ?? 0, count: options.count, arrows: arrows, onStep: onStep, element: row.element("value")) {
                // The dot stays beside the value, as on Android
                HStack(spacing: stage.px(12)) {
                    if let swatch = row.swatch {
                        Circle().fill(swatch.color).frame(width: stage.px(26), height: stage.px(26))
                    }
                    MarqueeLabel(text: label, active: focused)
                        .font(DelosFonts.figtree(stage.tpx(25)))
                        .foregroundStyle(colors.text2.color)
                }
                // In a wide list the label is at most 260 / 360 px; in a narrow one it keeps its natural width, which the row gives it
                // beside the name or, failing that, under it (RowValueFit), so it is never cut where the row has the room
                .frame(maxWidth: narrow || stage.duoSide != nil ? nil : stage.px((stage.compact ? RowValueFit.choiceLabelTight : RowValueFit.choiceLabel) + (row.swatch == nil ? 0 : 38)),
                       alignment: .trailing)
            }
            .erased()
        case let .slider(value, range, step, divisor, unit):
            SettingSlider(value: value, range: range, step: step, divisor: divisor, unit: unit, minText: row.sliderMinText, zones: row.sliderZones, focused: focused, element: row.element("value"), onChange: onSlide)
                .erased()
        case .action(let label):
            labelled(label, arrows: arrows)
        case .text(let value):
            labelled(StreamSettingsForm.textValueLabel(row.id, value), arrows: arrows)
        case .appSettings(let language):
            labelled(language, arrows: arrows)
        case let .list(label, reading):
            labelled(label, arrows: arrows, reading: reading)
        case .info(let text):
            if let progress = row.progress { SettingProgress(share: progress) }
            Text(text)
                .font(DelosFonts.figtree(stage.tpx(25)))
                .foregroundStyle(colors.text2.color)
                .duoTravel(row.element("value"), size: 25, wraps: true, anchor: .topTrailing)
        }
    }

    /// A value before the chevron of a row that opens something (`RowValue.Text`: 220 px at most, 180 on a compact stage).
    private func labelled(_ label: String?, arrows: RGBA, reading: Reading? = nil) -> some View {
        HStack(spacing: stage.px(12)) {
            if let label {
                MarqueeLabel(text: label, active: focused)
                    .font(DelosFonts.figtree(stage.tpx(25)))
                    .foregroundStyle(colors.text2.color)
                    .duoTravel(row.element("value"), size: 25, wraps: true, anchor: .topTrailing)
                    .frame(maxWidth: stage.px(stage.compact ? 180 : 220), alignment: .trailing)
            }
            if let reading { ReadingView(reading: reading, size: 25, weight: .regular) }
            SymbolView(symbol: Symbols.chevronRight, size: 30, color: arrows).duoTravel(row.element("open"))
        }
    }
}

extension SettingValue {
    var isToggle: Bool {
        if case .toggle = self { true } else { false }
    }

    var isSlider: Bool {
        if case .slider = self { true } else { false }
    }

    /// A switch or an action's chevron: its row's name wraps beside it on up to ``RowValueFit/nameLines`` lines.
    var wrapsName: Bool {
        switch self {
        case .toggle, .action: true
        default: false
        }
    }
}

extension SettingRow {
    /// The name of this row's [part] among what travels between iPhone Duo's layouts: every part goes to its own new place.
    func element(_ part: String) -> String { "\(part)-\(id)" }

    /// Rows with the Beta badge behind their name (`isBetaSetting`): DELOS Tide, the upscaler and DELOS Geranos.
    var isBeta: Bool { ["list_frame_generation", "checkbox_sgsr", "checkbox_geranos"].contains(id) }

    /// What VoiceOver reads as the row's name: the label, then the line under it (a custom row's badge and the profile's
    /// value).
    var accessibilityLabel: String {
        [label, productSubtitle,
         isBeta ? L("setting_badge_beta") : nil, scopes.isEmpty ? nil : scopes.map(\.label).joined(separator: ", "),
         (customLine ?? inside).map { _ in L("row_badge_custom") }, customLine ?? inside ?? note].compactMap { $0 }.joined(separator: ", ")
    }

    /// The second line under the name of a row titled by a product name (`settingSubtitle` of DELOS for Android): DELOS Tide
    /// is the frame generation, DELOS Pearl the upscaler, DELOS Geranos the touch controls.
    var productSubtitle: String? {
        if let line { return line }
        return switch id {
        case "list_frame_generation": L("subtitle_frame_generation")
        case "checkbox_sgsr": L("subtitle_sgsr")
        case "checkbox_geranos": L("subtitle_geranos")
        default: nil
        }
    }

    /// What VoiceOver reads as the row's value: what the row shows beside its name, a switch as On or Off.
    var accessibilityValue: String {
        switch value {
        case .toggle(let on): L(on ? "common_on" : "common_off")
        case .choice(let label, _, _): label
        case let .slider(number, range, step, divisor, unit):
            SliderSpec(value: number, min: range.lowerBound, max: range.upperBound, step: step, divisor: divisor, unit: unit, minText: sliderMinText)
                .label(number)
        case .action(let label): label ?? ""
        case .text(let text): StreamSettingsForm.textValueLabel(id, text)
        case .appSettings(let language): language
        case .info(let text): text
        case let .list(label, reading): [label, reading?.text].compactMap(\.self).joined(separator: ", ")
        }
    }

    /// VoiceOver's swipe up and down steps the row as the arrows and a controller's left and right do
    /// (``View/accessibilityStepper(_:step:)``): a choice or a slider. Also while the row is switched off, whose step is then
    /// refused as the arrows' is: the stepper coming and going with the row's state replaced the row's ``FocusItem``, which
    /// dropped out of the D-pad (Ambient mode's rows after the switch).
    var adjustable: Bool {
        switch value {
        case .choice, .slider: true
        default: false
        }
    }
}

/// A row's name with its badges behind it: BETA and whose value it holds; they go a line lower only where the name leaves no room.
private struct Badged: ViewModifier {
    let row: SettingRow
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        if row.isBeta || !row.scopes.isEmpty {
            BadgedName(gap: stage.px(14), under: stage.px(4)) {
                content
                if row.isBeta { BetaBadge().duoTravel(row.element("beta")) }
                ForEach(row.scopes.indices, id: \.self) { ScopeBadge(scope: row.scopes[$0]).duoTravel(row.element("scope-\($0)")) }
            }
        } else {
            content
        }
    }
}

/// A custom row's reset button, which the row's single accessibility element hides, as a named action.
private struct RowResetAction: ViewModifier {
    let onReset: (() -> Void)?

    func body(content: Content) -> some View {
        if let onReset {
            content.accessibilityAction(named: L("row_reset_to_profile")) { onReset() }
        } else {
            content
        }
    }
}

extension View {
    /// VoiceOver's swipe up and down on an [adjustable] row (a choice or a slider) steps it by +1 or -1 through [step].
    @ViewBuilder func accessibilityStepper(_ adjustable: Bool, step: @escaping (Int) -> Void) -> some View {
        if adjustable {
            accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
        } else {
            self
        }
    }
}


/// How much of something is left, before a row's text.
private struct SettingProgress: View {
    let share: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        GeometryReader { box in
            Capsule().fill(LinearGradient(colors: [colors.fill.color, colors.progress.color], startPoint: .leading, endPoint: .trailing))
                .frame(width: box.size.width * share)
        }
        .frame(width: stage.px(stage.compact ? 120 : 160), height: stage.px(10))
        .background(Capsule().fill(colors.track.color))
        .padding(.trailing, stage.px(8))
    }
}

/// The on/off switch (`MotionSwitch` of the settings): 74 × 42, a veil when off, the main color into the secondary when
/// on, the knob springing across (420 ms, the prototype's spring) while the track and the knob's color fade (280 ms).
struct SettingSwitch: View {
    let on: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion

    var body: some View {
        let width = 74.0, height = 42.0, knob = height - 12
        let fade = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)
        ZStack(alignment: .leading) {
            Capsule().fill(colors.surface3.color).opacity(on ? 0 : 1).animation(fade, value: on)
            Capsule().fill(LinearGradient(colors: [colors.fill.color, colors.gradientEnd.color], startPoint: .leading, endPoint: .trailing))
                .opacity(on ? 1 : 0)
                .animation(fade, value: on)
            // Where the off track is as light as the row under it, its edge shows it
            if colors.offEdge.alpha > 0 {
                Capsule().strokeBorder(colors.offEdge.color, lineWidth: stage.px(2)).opacity(on ? 0 : 1).animation(fade, value: on)
            }
            Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1))
            Circle()
                .fill((on ? colors.onAccent2 : colors.text2).color)
                .animation(fade, value: on)
                .frame(width: stage.px(knob), height: stage.px(knob))
                .offset(x: stage.px(6 + (on ? width - height : 0)))
                .animation(reduceMotion ? nil : Motion.spring(Motion.focus), value: on)
        }
        .frame(width: stage.px(width), height: stage.px(height))
    }
}

/// A slider's track and value (`RowValue.Slider` of DELOS for Android): a 220 px track (scaled on a compact stage) filled with
/// the main into the secondary color over 160 ms, the knob that grows by 18 % on the focused row inside a soft halo, the number
/// with its unit. Touch: a tap or a drag on the track sets the value, which is kept when the finger lifts. [fill]: in a stacked row's
/// ``SelectorPill`` the track takes the pill's width, inset ``RowValueFit/pillTrackInset`` (Android Rows.kt `RowValueView`, `pill`).
struct SettingSlider: View {
    let value: Int
    let range: ClosedRange<Int>
    let step: Int
    let divisor: Int
    let unit: String
    /// The text at the minimum instead of the number ("0 % (off)").
    var minText: String? = nil
    var zones: [SliderZone] = []
    let focused: Bool
    var fill = false
    /// The number's name among what travels between iPhone Duo's layouts; the track travels beside it.
    var element: String?
    let onChange: (Int) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var dragging: Int?

    /// `Motion.KNOB_FOCUS_SCALE`.
    private static let knobFocusScale = 1.18

    var body: some View {
        let number = dragging ?? value
        HStack(spacing: stage.px(RowValueFit.valueGap)) {
            if fill {
                GeometryReader { geometry in
                    travellingTrack(number, geometry.size)
                }
                .frame(height: stage.px(48))
                .padding(.leading, stage.px(RowValueFit.pillTrackInset))
            } else {
                travellingTrack(number, CGSize(width: stage.px(RowValueFit.sliderTrack * stage.compactScale), height: stage.px(48)))
            }
            Text(label(number))
                .font(DelosFonts.figtree(stage.tpx(25)))
                .foregroundStyle((zones.first(where: { number <= $0.limit })?.color ?? (fill ? colors.text : colors.text2)).color)
                .lineLimit(1)
                .duoTravel(element, size: DuoSettings.valueSize, wraps: true, anchor: .topTrailing)
                .frame(width: stage.px(stage.compact ? RowValueFit.sliderNumberTight : RowValueFit.sliderNumber), alignment: .trailing)
        }
    }

    /// The track's scale: linear, or logarithmic for a wide range (``SliderSpec/fraction(_:)``).
    private var spec: SliderSpec { SliderSpec(value: value, min: range.lowerBound, max: range.upperBound, step: step, unit: unit) }

    private func travellingTrack(_ number: Int, _ size: CGSize) -> some View {
        DuoSized(rest: size) { trackView(number, track: $0.width / stage.scale) }.duoTravel(element.map { "\($0)-track" })
    }

    /// The track [track] stage px wide: its fill or zones, the milestones and the knob, with its touch.
    private func trackView(_ number: Int, track: Double) -> some View {
        let curve = spec
        let fraction = curve.fraction(number)
        return touchable(ZStack(alignment: .leading) {
            Capsule().fill(colors.track.color).frame(height: stage.px(10))
            if zones.isEmpty {
                Capsule()
                    .fill(LinearGradient(colors: [colors.fill.color, colors.progress.color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: stage.px(track * fraction), height: stage.px(10))
            } else {
                Canvas { context, size in
                    var start = range.lowerBound
                    for zone in zones {
                        let end = min(max(zone.limit, start), range.upperBound)
                        let x = curve.fraction(start) * size.width
                        let width = (curve.fraction(end) - curve.fraction(start)) * size.width
                        context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(zone.color.color))
                        start = end
                    }
                }
                .frame(width: stage.px(track), height: stage.px(10))
                .clipShape(Capsule())
                ForEach(zones.indices, id: \.self) { index in
                    let zone = zones[index]
                    if zone.limit > range.lowerBound && zone.limit < range.upperBound {
                        let x = curve.fraction(zone.limit) * track
                        Rectangle().fill(colors.text.color.opacity(0.7))
                            .frame(width: stage.px(2), height: stage.px(16)).offset(x: stage.px(x - 1))
                    }
                }
            }
            // The knob (radius 14) inside a halo of 6 more, which exists only while the row is focused; both grow together
            let scale = focused ? Self.knobFocusScale : 1
            ZStack {
                if focused { Circle().fill(colors.accent3.opacity(0.4).color).frame(width: stage.px(40), height: stage.px(40)) }
                Circle().fill(.black.opacity(0.3)).frame(width: stage.px(28), height: stage.px(28)).offset(y: stage.px(3 / scale))
                Circle().fill(colors.text.color).frame(width: stage.px(28), height: stage.px(28))
            }
            .frame(width: stage.px(40), height: stage.px(40))
            .scaleEffect(scale)
            .animation(reduceMotion ? nil : Motion.spring(Motion.focus), value: focused)
            .offset(x: stage.px(track * fraction - 20))
        }
        .frame(width: stage.px(track), height: stage.px(48))
        .contentShape(Rectangle()), width: stage.px(track))
        .animation(dragging == nil && !reduceMotion ? Motion.out(160) : nil, value: number)
    }

    /// A tap or a drag on the track (there is no touch on tvOS).
    @ViewBuilder private func touchable(_ track: some View, width: CGFloat) -> some View {
        #if os(tvOS)
        track
        #else
        // The track holds its drag: the tab swipe around the list leaves it alone (``TabSwipe/controlHolds``)
        track.sureDrag(minimumDistance: 0, onChanged: { drag in
            TabSwipe.controlHolds = true
            dragging = snapped(drag.location.x / width)
        }, onEnded: { drag in
            TabSwipe.controlHolds = false
            onChange(snapped(drag.location.x / width))
            dragging = nil
        }, onCancelled: { _ in
            TabSwipe.controlHolds = false
            dragging = nil
        })
        #endif
    }

    private func snapped(_ fraction: Double) -> Int { spec.value(at: fraction) }

    private func label(_ number: Int) -> String {
        if number == range.lowerBound, let minText { return minText }
        return SliderSpec(value: number, min: range.lowerBound, max: range.upperBound, step: step, divisor: divisor, unit: unit).label(number)
    }
}

/// Where the settings screens put their header row (``SettingsHeader``: the title, the tabs and the search circle) and list; the
/// per-game screen reuses it 1:1. The vertical limits are the content area's (docs/DESIGN_SYSTEM.md L1–L2 of DELOS for Android;
/// `SettingsScreen.kt · SettingsLayout`): the header row starts at its top, the list and the panel end at its bottom.
enum SettingsLayout {
    static let titleX = 150.0
    /// From the header row's top to the list's (the list's own top padding of 14 px is part of the room to the row); a compact
    /// stage's side margin floor and its list closer under the row.
    static let tabsToList = tabsHeight + 30, compactMargin = Compact.margin, compactTabsToList = tabsHeight + 8
    /// What the first section's heading takes above its first row: its line and the rows' gap (`SECTION_HEADING`).
    static let sectionHeading = HeadingLayout.line + 18
    /// What a section's first row keeps free over it besides ``listRoom(_:)``: its heading stays in view with it, clear of the fade (`headingRoom`).
    static func headingRoom(_ compact: Bool) -> Double { listFade(compact) + sectionHeading + 6 - listRoom(compact) }
    /// A compact row's height.
    static let compactRow = 80.0
    /// A tab row (``TabRow``'s pills, ``ShoulderLabel``): its height, icon, label and L1 / R1 text, 15 % over the prototype's
    /// 66 / 30 / 22 / 18 like the bars (``BarZoom``; owner, 2026-12-18: the tabs read too small on the reference handheld;
    /// Android `SettingsLayout.TABS_HEIGHT`, `TAB_ICON`, `TAB_LABEL`, `TAB_SHOULDER`).
    static let tabsHeight = 76.0, tabIcon = 34.0, tabLabel = 25.0, tabShoulder = 21.0
    /// What the compact search keeps at the right of its field for the count of the results.
    static let searchCountRoom = 300.0
    /// Between the R1 badge and the compact search circle (and per game Reset all) at rest (Android `SettingsLayout.SEARCH_GAP`):
    /// the focus air and what a centred row may overhang its room (half ``TabRowLayout/overhang`` and its rounding). While the
    /// circle has the focus the row gives way toward the start (``circleGive(_:gap:)``).
    static let searchGap = FocusSpacing.air + TabRowLayout.overhang / 2 + TabRowLayout.rounding
    /// How far a tab row whose visible end rests [gap] stage px before a compact circle [size] across slides toward the start
    /// while the circle has the focus: a breathing gap along the row, so the circle's focus edge keeps the focus air from the R1
    /// badge in every frame (Android `SettingsLayout.circleGive`).
    static func circleGive(_ size: Double, gap: Double) -> BreathingPair {
        BreathingPair(before: nil, beforeSize: 0, after: FocusSpacing.pill, afterSize: size, gap: gap)
    }
    /// The settings family's content area: the status bar above, the hint bar below.
    static func area(_ stage: Stage) -> ContentArea { stage.contentArea(.statusBar, .hintBar) }

    /// The top of the header row (``SettingsHeader``). The row holds focusable circles (Search, Reset all, the tabs on a TV), so
    /// their focus reach is counted too (L3).
    static func top(_ stage: Stage) -> Double { area(stage).top + (stage.duo == nil ? FocusSpacing.pillReach() : 0) }

    /// The list's top edge, under the header row.
    static func listTop(_ stage: Stage) -> Double {
        top(stage) + (stage.duo != nil ? DuoSettings.headerHeight + DuoSettings.listGap : stage.compact ? compactTabsToList : tabsToList)
    }
    /// The gap between two rows of a settings list (Settings, the per-app settings, the debug info, the search's results, the
    /// side menu), ``FocusSpacing``: the focused row's plate is the row grown by 1 % on every side
    /// (``SettingsPlateGeometry``) and its content lifts by 2 %, for rows up to ``rowMaxHeight`` (impact chips, or a note on
    /// two lines, at the 120 % interface scale).
    static let rowMaxHeight = 190.0, rowGap = 12.0
    static func rowGap(_ stage: Stage) -> Double { stage.duo == nil ? rowGap : DuoSettings.rowGap }

    /// The header's search circle (and per game Reset all): the tab row's height, scaled on a compact stage, a 64 px target at least.
    static func searchSize(_ stage: Stage) -> Double { max(tabsHeight * stage.compactScale, 64) }
    /// The list's edge fades; the compact list's are shorter, so the focused plate's glow ends above them.
    /// The fade at both ends of a settings list (Settings and its search results, per-app settings, the PlayStation settings, debug
    /// info) while rows are scrolled away behind it, the top as the bottom (owner, 2026-12-15: the 90 px bottom looked better than
    /// the 14 px top; Android `SettingsLayout.listFade`): 90 px on the tall lists, 40 on a compact one.
    static let listFade = 90.0, compactListFade = 40.0
    /// The room the focused row keeps to both ends of a settings list: 20 px more than ``listFade`` on the tall lists, 50 more than
    /// ``compactListFade`` on a compact one, so the row and its plate stay clear of the fade (Android `SettingsLayout.listRoom`).
    static let listRoom = 110.0, compactListRoom = 90.0

    static func listFade(_ compact: Bool) -> Double { compact ? compactListFade : listFade }
    static func listRoom(_ compact: Bool) -> Double { compact ? compactListRoom : listRoom }

    /// The side margin of the screen: ``titleX`` on every shape but the compact one, where it is the 48 px floor plus the display
    /// cutout, the same at both sides (`SettingsLayout.margin`).
    static func margin(_ stage: Stage) -> Double {
        stage.duoSide ?? (stage.compact ? compactMargin + max(stage.safe.leading, stage.safe.trailing) : titleX)
    }

    /// The height of a list's tallest row on this stage: its least height (120 for a row with impact chips), or its two lines plus
    /// its scaled padding when that is more. The dock under the list leaves room for three of them (`SettingsLayout.tallRow`).
    static func tallRow(_ stage: Stage) -> Double { max(120 * stage.compactScale, 64.2 + 28 * stage.compactScale) }

    /// The room kept free at the bottom: the content area's bottom limit (the hint bar, the cutout and the gap).
    /// Over iPhone Duo's fold the list scrolls down to it.
    static func bottom(_ stage: Stage) -> Double { stage.footerless ? 24 : area(stage).bottom }
}

/// The help dock under a compact settings list (`HelpDockLayout` of DELOS for Android).
enum HelpDockLayout {
    static let minHeight = 210.0, maxHeight = 270.0
    /// A stage shorter than this trades dock height for list rows, down to ``shortMinHeight``.
    static let shortStage = 800.0, shortMinHeight = 168.0, rowPeek = 30.0
    static let listGap = 16.0, bodyGap = 14.0, rowGap = 10.0
    static let padX = 24.0, padY = 14.0, disc = 48.0, titleGap = 14.0, legendGap = 24.0, fade = 36.0

    /// The dock's one height for a list whose tallest help area is [tallest] points (``TallestHelp``): the header, the body gap and the
    /// padding added; nil until it is measured. Its caller's ``height(stageHeight:rowsTop:bottom:rowHeight:)`` caps it (Android `HelpDock`).
    static func fitHeight(_ tallest: Double, stage: Stage, padY: Double = padY) -> CGFloat? {
        tallest > 0 ? stage.px(2 * padY + disc + bodyGap) + tallest : nil
    }

    /// About a quarter of the stage's height.
    static func height(stageHeight: Double) -> Double { min(max(stageHeight * 0.25, minHeight), maxHeight) }

    /// The dock under a list whose first row may start at [rowsTop], over the hint bar's [bottom]: the quarter of the
    /// stage less what three whole rows [rowHeight] high need above it, never under ``minHeight`` (a short stage: two
    /// rows and a peek of the third, down to ``shortMinHeight``).
    static func height(stageHeight: Double, rowsTop: Double, bottom: Double, rowHeight: Double) -> Double {
        if stageHeight < shortStage {
            let twoRowsAndPeek = 2 * rowHeight + 2 * SettingsLayout.rowGap + rowPeek
            return max(min(height(stageHeight: stageHeight), stageHeight - rowsTop - bottom - listGap - twoRowsAndPeek), shortMinHeight)
        }
        let threeRows = 3 * rowHeight + 2 * SettingsLayout.rowGap
        return max(min(height(stageHeight: stageHeight), stageHeight - rowsTop - bottom - listGap - threeRows), minHeight)
    }

    /// How many whole rows [rowHeight] high the list above that dock shows from [rowsTop] down (FamilyLayout.kt `wholeRows`).
    static func wholeRows(stageHeight: Double, rowsTop: Double, bottom: Double, rowHeight: Double) -> Int {
        let list = stageHeight - rowsTop - bottom - listGap - height(stageHeight: stageHeight, rowsTop: rowsTop, bottom: bottom, rowHeight: rowHeight)
        return Int(((list + SettingsLayout.rowGap + 0.01) / (rowHeight + SettingsLayout.rowGap)).rounded(.down))
    }
}

/// The help under a compact list: the focused row's icon on an accent disc and its name, over the help, which scrolls
/// by itself when it is long.
internal struct CompactHelpDock: View {
    let tab: SettingsTab
    let row: SettingRow?
    let appearance: Appearance
    var ambient = AmbientSettings()
    /// What stands in place of the tab's own help (a console's settings).
    var note: String?
    /// What a row's help says of whose value it holds.
    var scope: ScopeLine?
    /// The same of any of [rows], for their height.
    var scopes: (SettingRow) -> ScopeLine? = { _ in nil }
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    /// Every row whose help the dock may show (nil: the tab's own help): the dock takes the height of the longest.
    var rows: [SettingRow?] = [nil]
    /// The most the dock may take where its caller does not say so (stage px).
    var cap: Double? = nil
    @State private var titleWidth = 0.0
    @State private var legendWidth = 0.0
    @State private var innerWidth = 0.0
    @State private var tallest = 0.0

    /// With a [cap] (iPhone Duo upright) the same room on all sides.
    private var padY: Double { cap == nil ? HelpDockLayout.padY : HelpDockLayout.padX }

    /// Whether the legend sits at the right of the name (`legendInHeader`); otherwise it goes into the body.
    private var legendInHeader: Bool {
        row?.impact != nil && stage.px(HelpDockLayout.disc + HelpDockLayout.titleGap + HelpDockLayout.legendGap) + titleWidth + legendWidth <= innerWidth
    }

    private func area(_ row: SettingRow?, scope: ScopeLine?, legendInHeader: Bool) -> some View {
        HelpDockArea(tab: tab, row: row, appearance: appearance, ambient: ambient, note: note, scope: scope, legendInHeader: legendInHeader).equatable()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(HelpDockLayout.bodyGap)) {
            HStack(spacing: 0) {
                ZStack {
                    Circle().fill(colors.fill.color)
                    SymbolView(symbol: row?.icon ?? tab.icon, size: 28, color: colors.onFill, filled: true)
                }
                .frame(width: stage.px(HelpDockLayout.disc), height: stage.px(HelpDockLayout.disc))
                Text(row?.label ?? tab.label)
                    .font(DelosFonts.unbounded(stage.tpx(22)))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, stage.px(HelpDockLayout.titleGap))
                    .background {
                        Text(row?.label ?? tab.label).font(DelosFonts.unbounded(stage.tpx(22))).fixedSize().hidden()
                            .onGeometryChange(for: Double.self) { $0.size.width } action: { titleWidth = $0 }
                    }
                if legendInHeader { ImpactLegend(sentence: false).padding(.leading, stage.px(HelpDockLayout.legendGap)) }
            }
            .frame(height: stage.px(HelpDockLayout.disc))
            .background {
                ImpactLegend(sentence: false).fixedSize().hidden()
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { legendWidth = $0 }
                    .frame(width: 0, height: 0)
            }
            AutoScrollingHelp(identity: "\(row?.id ?? String(describing: tab)):\(row?.help ?? note ?? tab.help)", edgeFade: HelpDockLayout.fade) {
                area(row, scope: scope, legendInHeader: legendInHeader)
            }
            // The tallest help of the list, measured hidden at the area's width: the dock's one height (Android `HelpDock`)
            .background(alignment: .top) {
                TallestHelp(count: rows.count, height: $tallest) { area(rows[$0], scope: rows[$0].flatMap(scopes), legendInHeader: false) }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { innerWidth = $0 }
        .padding(.horizontal, stage.px(HelpDockLayout.padX))
        .padding(.vertical, stage.px(padY))
        // ONE height per list (Android `HelpDock`): the longest help of [rows], up to what its caller allows (HelpDockLayout.height as a
        // maximum); the top edge never moves while the focus walks the rows
        .frame(maxHeight: cap.map { min(HelpDockLayout.fitHeight(tallest, stage: stage, padY: padY) ?? .infinity, stage.px($0)) } ?? HelpDockLayout.fitHeight(tallest, stage: stage))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .duoHelpDock()
    }
}

/// The scrolling area of a ``CompactHelpDock`` for [row]: the benchmark's result, the help, a held value, the extras and the chips'
/// legend. Equal while they are: the dock measures the area of every row of the list, and a move of the focus lays out none again.
private struct HelpDockArea: View, Equatable {
    let tab: SettingsTab
    let row: SettingRow?
    let appearance: Appearance
    let ambient: AmbientSettings
    var note: String?
    var scope: ScopeLine?
    let legendInHeader: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.tab == b.tab && a.row == b.row && a.appearance == b.appearance && a.ambient == b.ambient && a.note == b.note && a.scope == b.scope
            && a.legendInHeader == b.legendInHeader
    }

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(HelpDockLayout.rowGap)) {
            if let note = row?.gpuFit { GpuFitHelp(note: note) }
            if let scope { ScopeSentence(line: scope, size: 23) }
            Text(row?.help ?? note ?? tab.help)
                .font(DelosFonts.figtree(stage.tpx(23)))
                .lineSpacing(stage.tpx(23) * 0.45)
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row?.enabled == false {
                Text(L("settings_screen_unavailable"))
                    .font(DelosFonts.figtree(stage.tpx(18)))
                    .foregroundStyle(colors.text3.color)
            }
            if let text = row?.value.heldText {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(24)))
                    .lineSpacing(stage.tpx(24) * 0.3)
                    .foregroundStyle(colors.accentText.color)
            }
            HelpExtras(row: row, appearance: appearance, ambient: ambient, dock: true)
            // The legend goes into the body when the header has no room for it
            if row?.impact != nil {
                if !legendInHeader { ImpactLegend(sentence: false) }
                ImpactLegendSentence()
            }
        }
    }
}

/// The description panel beside a list (Android FamilyLayout.kt `SettingsPanelLayout`; 16:9's 520 px panel, a compact stage's
/// beside column): ``pad`` inside it (scaled with the stage on a compact one, ``compactPadX`` at its sides), the ``disc`` at the
/// top, ``gap`` under it and then the ONE area that scrolls: the benchmark's result, the name, the per-game source box, the help,
/// the chips' legend and the autosave note, in that order.
enum SettingsPanelLayout {
    static let pad = 44.0
    static let compactPadX = 36.0
    static let disc = 120.0
    /// The smallest the icon disc gets (stage px, L12 smaller before scrolling; Android `SettingsPanelLayout.DISC_MIN`): where
    /// the scrolling area's content does not fit, the disc gives it room first, down to this; only what still does not fit scrolls.
    static let discMin = 56.0
    /// A panel's name beside its smallest disc (``PanelBeside``): this far from it; over the name in the head, this much padding
    /// (Android `SettingsPanelLayout.TITLE_GAP`, `TITLE_TOP`).
    static let titleGap = 14.0
    static let titleTop = 8.0
    /// The disc's size (stage px) at [full] when the scrolling area's content is [overflow] px taller than the area leaves it with
    /// the full disc (negative: it fits): [full] while it fits, smaller by the overflow, never under ``discMin`` (nor over [full]).
    static func disc(full: Double, overflow: Double) -> Double {
        min(max(full - max(overflow, 0), min(discMin, full)), full)
    }
    /// Between the panel's blocks.
    static let gap = 18.0
    /// How far the scrolling area fades at an edge it continues behind.
    static let fade = 24.0
    /// The panel's help rests 3 s before it starts to travel, as before.
    static let firstPause = SettingsReadingMotion.helpFirstPause
    /// Above the help, beyond ``gap``: it starts as far under the name (or the source box) as it did.
    static let helpTop = 24.0
    /// The least room above the legend and the note; while everything fits they rest at the bottom.
    static let footGap = 42.0

    /// The scrolling area's height in a panel [panelHeight] high: all of it but the padding and the disc.
    static func scrollHeight(_ stage: Stage, panelHeight: Double) -> Double {
        panelHeight - 2 * pad * stage.compactScale - disc * stage.compactScale - gap
    }
}

/// The description panel beside a list of Settings, the PlayStation settings and the per-game settings (Android
/// SettingsScreen.kt `SettingsHelpPanel`). Only the icon disc stays put; the head (the benchmark's result [gpuFit], the [title] and
/// the per-game [source] box), [help] (the help) and [foot] (the chips' legend, the autosave note) are ONE area under it that
/// scrolls as a whole, as the compact dock's body does, so a long name, verdict or source box never leaves the help without room.
/// While everything fits it looks as it always did: [foot] at the panel's bottom, nothing faded.
///
/// Smaller before scrolling (L12): where the area overflows, the disc gives it the overflow down to
/// ``SettingsPanelLayout/discMin``, gliding there; where even that does not fit (owner, 2026-12-19), the name moves beside that
/// smallest disc (``SettingsPanelLayout/titleGap`` apart, centred on each other); only what still does not fit scrolls, from the
/// top. Decided from what the area needs with the name above the smallest disc, measured in either arrangement (the name beside
/// the disc is never shorter than above it), so it never flips back and forth.
struct SettingsHelpPanel<Help: View, Foot: View>: View {
    let icon: String
    let identity: String
    let title: String
    let gpuFit: GpuFitNote?
    var source: AnyView? = nil
    @ViewBuilder let help: () -> Help
    @ViewBuilder let foot: () -> Foot
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    /// The natural heights (points) of the head with the help, of the foot, and the scrolling area's height.
    @State private var content = 0.0
    @State private var footHeight = 0.0
    @State private var viewport = 0.0
    /// The disc's size (stage px) where the help needs its room (``SettingsPanelLayout/disc(full:overflow:)``); nil: full.
    @State private var shrunk: Double?
    /// The name beside the disc, and the heights (points) of that name and of the row it shares with the disc.
    @State private var beside = false
    @State private var titleHeight = 0.0
    @State private var headerHeight = 0.0

    private var full: Double { SettingsPanelLayout.disc * stage.compactScale }

    var body: some View {
        let disc = shrunk ?? full
        let discView = ZStack {
            Circle().fill(colors.fill.color)
            SymbolView(symbol: icon, size: stage.compact ? 52 : 64, color: colors.onFill, filled: true)
                .scaleEffect(disc / full)
        }
        // On a compact stage (the panel beside the list, SettingsFit.beside) the disc scales with the stage, its glyph is 52;
        // smaller where the help needs the room (L12)
        .frame(width: stage.px(disc), height: stage.px(disc))
        let name = Text(title)
            .font(DelosFonts.unbounded(stage.tpx(30)))
            .foregroundStyle(colors.text.color)
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: stage.px(SettingsPanelLayout.gap)) {
            if beside {
                HStack(spacing: stage.px(SettingsPanelLayout.titleGap)) {
                    discView
                    name
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { titleHeight = $0 }
                }
                .onGeometryChange(for: Double.self) { $0.size.height } action: { headerHeight = $0 }
            } else {
                discView
            }
            GeometryReader { proxy in
                AutoScrollingHelp(identity: identity, edgeFade: SettingsPanelLayout.fade, firstPause: SettingsPanelLayout.firstPause) {
                    // At least the area's height, so the foot rests at the bottom while everything fits and follows the help when it
                    // does not
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: stage.px(SettingsPanelLayout.gap)) {
                                // The benchmark's result between the disc and the title (owner, 2026-12-14; GPU_FIT_HELP_GAP)
                                if let gpuFit { GpuFitHelp(note: gpuFit).padding(.top, beside ? 0 : stage.px(GpuFitHelp.gap)) }
                                if !beside { name.padding(.top, stage.px(SettingsPanelLayout.titleTop)) }
                                if let source { source }
                            }
                            VStack(alignment: .leading, spacing: stage.px(SettingsPanelLayout.gap)) { help() }
                                .padding(.top, stage.px(SettingsPanelLayout.helpTop))
                        }
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { content = $0 }
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: stage.px(SettingsPanelLayout.gap)) { foot() }
                            .padding(.top, Foot.self == EmptyView.self ? 0 : stage.px(SettingsPanelLayout.footGap))
                            .onGeometryChange(for: Double.self) { $0.size.height } action: { footHeight = $0 }
                    }
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
                }
            }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { viewport = $0 }
        }
        // Smaller before scrolling (L12; Android `SettingsHelpPanel`): the disc gives the area what its content overflows, down to
        // ``SettingsPanelLayout/discMin``, gliding there (at once with reduced motion); only the rest scrolls. The area was laid out
        // under the disc as it is now, which the overflow with the full disc adds back
        .onChange(of: [content, footHeight, viewport, full, titleHeight, headerHeight], initial: true) {
            guard viewport > 0, stage.scale > 0 else { return }
            let least = min(SettingsPanelLayout.discMin, full)
            // Above the name in the head: its padding, the gap after the benchmark's result or before the source box, the result's
            // own padding
            let nameAbove = SettingsPanelLayout.titleTop + (gpuFit != nil || source != nil ? SettingsPanelLayout.gap : 0)
                + (gpuFit != nil ? GpuFitHelp.gap : 0)
            // What the area overflows with the name above the smallest disc (stage px): above, measured as drawn; beside, the
            // header's room back in the area (the gap under it is the same either way), the name and what stands above it back
            let overflow = beside
                ? (content + titleHeight + footHeight - viewport - headerHeight) / stage.scale + nameAbove + least
                : (content + footHeight - viewport) / stage.scale + least - disc
            if (overflow > 0) != beside { beside = overflow > 0 }
            if beside {
                if abs(least - disc) > 0.5 { withAnimation(reduced ? nil : .easeInOut(duration: Motion.fade / 1000)) { shrunk = least } }
                return
            }
            let target = SettingsPanelLayout.disc(full: full, overflow: (content + footHeight - viewport) / stage.scale + (full - disc))
            guard abs(target - disc) > 0.5 else { return }
            withAnimation(reduced ? nil : .easeInOut(duration: Motion.fade / 1000)) { shrunk = target >= full ? nil : target }
        }
        // 44 px on every side; the narrow panel beside a compact list scales it with the stage and keeps 36 at the sides
        // (SettingsScreen.kt `settingsPanelPadding`)
        .padding(.horizontal, stage.compact ? stage.cpx(SettingsPanelLayout.compactPadX) : stage.px(SettingsPanelLayout.pad))
        .padding(.vertical, stage.cpx(SettingsPanelLayout.pad))
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            // The same gentle frosted glass as Android's `backdropBlur(haze, 8, surface)`: a panel
            GlidingGlass(shape: RoundedRectangle(cornerRadius: stage.px(34)), tint: colors.surface)
                .overlay(RoundedRectangle(cornerRadius: stage.px(34)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
}

/// The glass panel on the right (``SettingsHelpPanel``): the focused row's icon on an accent disc, its name and its help (the
/// tab's own when no row is focused).
internal struct DescriptionPanel: View {
    let tab: SettingsTab
    let row: SettingRow?
    let appearance: Appearance
    var ambient = AmbientSettings()
    /// What stands in place of the tab's own help (a console's settings).
    var note: String?
    var scope: ScopeLine?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        SettingsHelpPanel(icon: row?.icon ?? tab.icon, identity: "\(row?.id ?? String(describing: tab)):\(row?.help ?? note ?? tab.help)",
                          title: row?.label ?? tab.label, gpuFit: row?.gpuFit, source: scope.map { AnyView(ScopeSentence(line: $0, size: 24)) }) {
            Text(row?.help ?? note ?? tab.help)
                .font(DelosFonts.figtree(stage.tpx(24)))
                .lineSpacing(stage.tpx(24) * 0.45)
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if row?.enabled == false {
                Text(L("settings_screen_unavailable"))
                    .font(DelosFonts.figtree(stage.tpx(18)))
                    .foregroundStyle(colors.text3.color)
            }
            // A row that opens a dialog shows what it holds (`RowValue.Text`) in the accent color
            if let text = row?.value.heldText {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(24)))
                    .lineSpacing(stage.tpx(24) * 0.3)
                    .foregroundStyle(colors.accentText.color)
            }
            HelpExtras(row: row, appearance: appearance, ambient: ambient)
            // What the three chips mean: right under the help on a compact stage's narrow panel
            if stage.compact, row?.impact != nil { ImpactLegend() }
        } foot: {
            // What the three chips of the focused row mean: at the panel's bottom
            if !stage.compact, row?.impact != nil { ImpactLegend() }
        }
    }
}

/// The autosave note at the foot of the per-game settings' panel ("Changes are saved").
struct SettingsSavedNote: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(8)) {
            SymbolView(symbol: Symbols.checkCircle, size: 20, color: colors.text3)
            Text(L("settings_game_saved_note"))
                .font(DelosFonts.figtree(stage.tpx(17)))
                .foregroundStyle(colors.text3.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What the help of a few rows shows besides its text: the palette's three colors (main, secondary, accent), and for the rows
/// that change the app background a preview of it, as it looks with the current blur and opacity (`GAME_BACKGROUND_ROWS`), and
/// for the Ambient mode rows the game on this screen's shape with the ambient look (``AmbientPreview``).
struct HelpExtras: View {
    let row: SettingRow?
    let appearance: Appearance
    let ambient: AmbientSettings
    /// In the compact help dock (``CompactHelpDock``), not the panel beside the list.
    var dock = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if row?.id == AppearanceForm.palette { Self.swatches(colors: colors, stage: stage) }
        if let id = row?.id, [AppearanceForm.heroBackground, AppearanceForm.heroBlur, AppearanceForm.heroOpacity].contains(id) {
            // A tablet's panel (SettingsFit.tablet) shows it large, 16:9 at the panel's width (SettingsScreen.kt · DescriptionPanel)
            BackgroundPreview(appearance: appearance, large: !dock && SettingsFit.tablet(stage))
        }
        if let id = row?.id, AmbientPreview.rows.contains(id) {
            AmbientPreview(settings: ambient, reducedMotion: appearance.reducedMotion)
        }
    }

    static func swatches(colors: DelosColors, stage: Stage) -> some View {
        HStack(spacing: stage.px(16)) {
            ForEach([(colors.accent, L("settings_screen_palette_main")), (colors.accent2, L("settings_screen_palette_secondary")),
                     (colors.accent3, L("settings_screen_palette_accent"))], id: \.1) { color, name in
                VStack(spacing: stage.px(8)) {
                    RoundedRectangle(cornerRadius: stage.px(18)).fill(color.color)
                        .overlay(RoundedRectangle(cornerRadius: stage.px(18)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                        .frame(width: stage.cpx(120), height: stage.cpx(72))
                    Text(name)
                        .font(DelosFonts.figtree(stage.tpx(18)))
                        .foregroundStyle(colors.text2.color)
                }
            }
        }
    }
}

/// The app background as the rows that change it show it (the lens of the hero, rendered off the main thread): 150 px high (16:9
/// at the panel's width where [large]: a tablet's panel), the game background at its opacity over the panel color, with the row's
/// title across it.
struct BackgroundPreview: View {
    let appearance: Appearance
    var large = false
    @Environment(HomeArt.self) private var homeArt
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @State private var rendered: CGImage?

    var body: some View {
        let area = HeroArea.of(stageWidth: stage.width, stageHeight: stage.height)
        let hero = homeArt.hero
        ZStack {
            colors.bg2.color
            if appearance.heroBackground, let hero {
                Group {
                    if hero.image != nil {
                        if let rendered { SmallPicture(rendered).scaledToFill() }
                    } else {
                        PlaceholderArt(hue: hero.hue, hue2: hero.hue2, icon: hero.icon, glyphSize: 100)
                    }
                }
                .opacity(Double(appearance.heroOpacity) / 100)
            }
            Text(L("settings_native_hero_background_title"))
                .font(DelosFonts.figtree(stage.tpx(20), .semibold))
                .foregroundStyle(colors.text.color)
        }
        .frame(maxWidth: .infinity)
        .modifier(PreviewHeight(large: large, height: stage.cpx(150)))
        .clipShape(RoundedRectangle(cornerRadius: stage.px(20)))
        .task(id: "\(hero?.id ?? "")/\(appearance.heroBlur)/\(area.width)x\(area.height)") {
            guard let hero else { rendered = nil; return }
            let image = await homeArt.background(hero, blur: appearance.heroBlur, area: area)
            guard !Task.isCancelled else { return }
            rendered = image
        }
    }
}

/// The background preview's height: [height], or 16:9 at its width where [large].
private struct PreviewHeight: ViewModifier {
    let large: Bool
    let height: Double

    func body(content: Content) -> some View {
        if large {
            content.aspectRatio(16 / 9, contentMode: .fit)
        } else {
            content.frame(height: height)
        }
    }
}

extension View {
    /// A tap on this part of a row's value changes the row by itself (+1: a switch flips); the hit area is about 44 points. No
    /// effect when [onStep] is nil, and on tvOS, which has no touch.
    @ViewBuilder func touchStep(_ onStep: ((Int) -> Void)?) -> some View {
        #if os(tvOS)
        self
        #else
        if let onStep {
            modifier(TouchStepArea(onStep: onStep))
        } else {
            self
        }
        #endif
    }
}

private struct TouchStepArea: ViewModifier {
    let onStep: (Int) -> Void
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .padding(stage.px(24))
            .contentShape(Rectangle())
            .pressTap { onStep(1) }
            .padding(-stage.px(24))
    }
}

/// The connector of an attached row (`AttachedRow`, SettingsScreen.kt:402-419): a stem under the centre of the parent row's
/// icon, from the gap above down to the row's middle, turning with a rounded corner towards the row. Stroked by the caller;
/// it reaches [rowGap] above its own box.
struct AttachedConnector: Shape {
    /// How far an attached row is indented, and where the stem runs (ATTACHED_INDENT, ATTACHED_STEM_X), stage pixels.
    static let indent = 76.0
    static let stemX = 44.0

    let rowGap: Double
    /// How far down the row's first line stands (stage px), where the row grows under it (iPhone Duo's focused row); nil: its middle.
    var line: Double? = nil

    func path(in rect: CGRect) -> Path {
        let u = rect.width / Self.indent
        let x = Self.stemX * u, mid = line.map { $0 * u } ?? rect.height / 2, r = 18 * u
        var path = Path()
        path.move(to: CGPoint(x: x, y: -rowGap * u))
        path.addLine(to: CGPoint(x: x, y: mid - r))
        path.addQuadCurve(to: CGPoint(x: x + r, y: mid), control: CGPoint(x: x, y: mid))
        path.addLine(to: CGPoint(x: rect.width - 10 * u, y: mid))
        return path
    }
}

/// A row that cannot be changed: faded AND without colour (owner, 2026-12-13; Rows.kt:321-322), its status dot excepted.
struct Greyed: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.saturation(on ? 0 : 1).opacity(on ? 0.45 : 1)
    }
}

/// A risky setting's row (Rows.kt:308-325): ``StatusColors/danger`` from .16 at the left fading to .06 at 70 %, and a 1.5 px ring
/// at .45, in the row's 24 px corners.
private struct DangerRowTint: View {
    @Environment(\.stage) private var stage

    var body: some View {
        let tint = StatusColors.danger
        let shape = RoundedRectangle(cornerRadius: stage.px(24))
        shape.fill(LinearGradient(stops: [
            .init(color: tint.opacity(0.16).color, location: 0), .init(color: tint.opacity(0.06).color, location: 0.7),
            .init(color: tint.opacity(0.06).color, location: 1),
        ], startPoint: .leading, endPoint: .trailing))
        .overlay(shape.strokeBorder(tint.opacity(0.45).color, lineWidth: stage.px(1.5)))
    }
}

extension EnvironmentValues {
    /// A narrow list: its ``SettingRowView``s stack (the name, the value in a ``SelectorPill`` under it, the impact chips under the pill)
    /// while any value row does not fit its name and its value on one line (``RowValueFit``, ``RowStack``); otherwise every value stays
    /// beside its name, as in a wide list. A switch and an action's
    /// chevron always stay at the right. The settings family sets it while its help panel stands beside a compact list (Android
    /// `ui/Rows.kt · LocalRowValueUnder`, ``SettingsFit/Variant/beside``).
    @Entry var rowValueUnder = false
    /// The stacking of the settings list the row is in (``RowStack``; Android `ui/Rows.kt · LocalRowStack`); none outside a list.
    @Entry var rowStack: RowStack? = nil
}
