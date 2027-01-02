import DelosCore
import DelosData
import DelosHost
import DelosInput
#if DELOS_XBOX
import DelosXbox
#endif
import GameController
import SwiftUI
import Synchronization

/// Whether the covers on the start screen's card play (`rememberArtworkMotion`), read on their own.
private struct StartArtMotion: ViewModifier {
    let side: ShellSide
    @Environment(Layers.self) private var layers
    @Environment(\.shellArtCover) private var shellArtCover
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func body(content: Content) -> some View {
        content.environment(\.artMotion, AnimatedPlayback.shouldPlay(
            visible: side.preview == .pc && shellArtCover?.covers != true && !AnimatedPlayback.layerStopsLibraryArt(layers.layer),
            foreground: true, streaming: false, reducedMotion: reducedMotion, systemReduceMotion: systemReduceMotion))
    }
}

/// The start screen (`StartScreen` in DELOS for Android's DeviceScreens.kt): the greeting, the current profile's chip at
/// the top, every paired PC in a circle with its status (the default one marked), and the circle that pairs a new PC.
/// Showing it starts looking for PCs and asks the paired ones again. The chip opens the profiles menu; a PC's context
/// menu makes it the default, wakes it or renames it.
struct StartScreen: View {
    let focus: FocusModel
    let profile: Profile?
    /// The current profile's default PC.
    let defaultPC: String?
    let actions: ShellActions
    let onPC: @MainActor (HostRecord) -> Void
    let onPair: @MainActor () -> Void
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(StatusBarEdges.self) private var barEdges: StatusBarEdges?
    @State private var playStation: PlayStationWorld
    @State private var side: ShellSide
    @State private var pairing: PlayStationPairing?
    #if DELOS_XBOX
    @Environment(XboxWorld.self) private var xbox: XboxWorld?
    #endif
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(Layers.self) private var layers
    /// The touch drag on the start screen is a vertical one (not a swipe between the worlds) until the finger lifts.
    @State private var swipeRefused = false
    /// The swipe the finger has begun (``ShellSide/beginSwipe()``).
    @State private var swipeTurn: Int?
    @Environment(\.scenePhase) private var scenePhase
    /// Where a row of circles scrolls sideways itself: a drag that begins there is the row's.
    @State private var scrollingRows: [CGRect] = []
    /// A tablet's card follows the circle the focus is on (a PC's id or "pair"); the pill keeps the last one (Android `cardKey`).
    @State private var cardKey: String?

    init(focus: FocusModel, profile: Profile?, defaultPC: String?, actions: ShellActions,
         onPC: @escaping @MainActor (HostRecord) -> Void, onPair: @escaping @MainActor () -> Void,
         playStation: PlayStationWorld? = nil, side: ShellSide? = nil) {
        self.focus = focus; self.profile = profile; self.defaultPC = defaultPC; self.actions = actions
        self.onPC = onPC; self.onPair = onPair
        _playStation = State(initialValue: playStation ?? PlayStationWorld())
        _side = State(initialValue: side ?? ShellSide())
    }

    /// The sides (L1 / R1, a tab, a swipe): only a change of side moves the focus, to the first place of the new one, as Android's `switchSide`
    /// does. The current side's tab does nothing: the focus stays where the D-pad put it. The side picked shows, whatever a swipe was about to do.
    private func pick(_ to: PlatformSide) {
        side.endSwipe()
        guard side.active != to else { return }
        actions.startFocusMemory.keep(focus.focused)
        side.active = to
        actions.feedback?.play(.tab)
        focusSide()
    }

    /// The focus on the first place of the side shown, or back where the user was there (``StartFocus``).
    private func focusSide() {
        switch side.active {
        case .pc: focus.focus(initialPC)
        case .playStation: focus.focus(actions.startFocusMemory.console(playStation.store.consoles.map(\.id)))
        #if DELOS_XBOX
        case .xbox: if let xbox { focus.focus(XboxStart(xbox).focus.first(actions.startFocusMemory.lastXbox, xbox.console)) }
        #endif
        }
    }

    private func installSideInput() {
        actions.navigator.takeInput(focus) { command in
            switch command {
            case .previousTab: pick(side.beside(-1)); return true
            case .nextTab: pick(side.beside(1)); return true
            #if DELOS_XBOX_CLOUD
            case .previousSubTab, .nextSubTab: return pickHalf(command == .nextSubTab)
            #endif
            default: return false
            }
        }
    }

    #if DELOS_XBOX_CLOUD
    /// L2 / R2: the other half of the XBOX side.
    private func pickHalf(_ cloud: Bool) -> Bool {
        guard side.active == .xbox, let xbox, XboxStart(xbox).halves else { return false }
        if xbox.cloud != cloud {
            actions.feedback?.play(.tab)
            xbox.pick(cloud, focus)
        }
        return true
    }
    #endif

    private var initialPC: String { actions.startFocusMemory.pc(hosts.startOrder.map(\.id)) }

    /// The focus id of a PC's circle.
    nonisolated static func pcID(_ hostID: String) -> String { "pc-\(hostID)" }

    /// The line under a paired PC (`pcStatus`): online, asleep (it can be woken: its MAC address is known) or offline,
    /// and whether it is the default one.
    nonisolated static func status(_ host: HostRecord, isDefault: Bool) -> String {
        let status = host.reachability == .online ? L("devices_status_online")
            : host.macAddress != nil ? L("devices_status_asleep_wakes") : L("devices_status_offline")
        return isDefault ? L("devices_status_with_default", status, L("devices_status_default")) : status
    }

    var body: some View {
        // The side that is not shown may keep its items registered for a while (a page leaving, a drawing that never reports it): the controller
        // never lands on them
        let _ = focus.setUnreachable { [side] in StartFocus.hidden($0, side: side.preview) }
        ZStack(alignment: .top) {
            if let pairing {
                PlayStationPairingScreen(model: pairing, focus: focus, actions: actions) {
                    self.pairing = nil
                    installSideInput()
                    focus.focus("ps-pair")
                }
            } else {
                pages
                modeSwitch
                StartVersion()
            }
            if let profile, pairing == nil {
                FocusItem(
                    id: "profile", model: focus, menu: { actions.profilesMenu() },
                    action: { actions.layers.openContextMenu(of: focus) }
                ) { focused in
                    ProfileChip(profile: profile, focused: focused)
                }
                // Leading: the full-width focus section must not pull the chip to the middle, under the notice (#179)
                .tvFocusSection(alignment: .leading)
                .duoTravel("profile-chip")
                .modifier(ProfileChipPlace())
            }
        }
        .duoTravels(.shell)
        .environment(playStation)
        .onAppear {
            hosts.startDiscovery()
            installSideInput()
            if side.active != .pc { focusSide() }
            #if DEBUG
            pairing = PlayStationPreview.pairing()
            #endif
        }
        .onDisappear {
            focus.setUnreachable(nil)
            actions.startFocusMemory.keep(focus.focused)
            hosts.stopDiscovery()
            actions.navigator.releaseInput(focus)
            side.endSwipe()
        }
        // No animation is sure to come to its end while the app is away
        .onChange(of: scenePhase) { _, _ in side.landSwipe() }
        .onChange(of: initialPC) { _, next in if side.active == .pc { focus.focus(next) } }
        .onChange(of: focus.focused) { _, focused in if let key = Self.cardKey(focused) { cardKey = key } }
        .task { await hosts.refreshPaired() }
    }

    /// The switch of the sides (Android `SideSwitch`), always on the status bar's line, the header (zoomed by ``BarZoom``; owner 2026-12-18: on a
    /// compact stage too). Between the compact bar's clusters (``StatusBarEdges``) it keeps the navigation's air (``StatusBarLayout/minGap``,
    /// zoomed): centred while that leaves it, else in the middle of the room. Where the whole row is wider than that room, the header gives way
    /// step by step (``HeaderStep``), the labels of the tabs that are not selected first, never a scrolling switch.
    /// Like every tab row its tabs are never a controller focus stop (tvOS aside): L1 / R1, a tap or a click switch it.
    private var barModeSwitch: some View {
        let shown = barEdges.flatMap { $0.leftEnd >= 0 && $0.rightStart >= 0 ? $0 : nil }
        let gap = StatusBarLayout.minGap * BarZoom.factor
        let left = shown.map { $0.leftEnd + gap } ?? 0, right = shown.map { $0.rightStart - gap } ?? stage.width
        let need = headerTabs(gap)
        let step = shown?.step ?? .full
        return TabRow(tabs: Self.tabs, selected: side.preview, focus: focus, focusID: { "side-\($0)" },
               collapse: step >= .icons, left: left, right: right, between: shown != nil, badged: step < .noShoulders, onSelect: pick)
            .duoTravel("worlds", look: "bar")
            // A compact stage's tabs are lower than the row: in its middle they stand on the logo's and the clock's centre line (Android `TabRow(height)`)
            .frame(height: stage.px(SettingsLayout.tabsHeight))
            .padding(.top, stage.px(stage.safe.top + (Compact.statusBar * BarZoom.factor - SettingsLayout.tabsHeight) / 2))
            // On iPhone Duo the switch of the pose before leaves after this one came, and takes its own tabs away
            .onChange(of: barEdges?.tabs == need, initial: true) { _, told in if !told { barEdges?.tabs = need } }
            .onDisappear { barEdges?.tabs = nil }
    }

    /// What the switch asks of the header, from its labels and badges as they are named now (LB / RB, L1 / R1, [ / ]: ``ShoulderLabel``).
    private func headerTabs(_ gap: Double) -> HeaderTabs {
        let k = max(stage.scale, 0.0001)
        func width(_ text: String, _ font: CTFont) -> Double { Double(DelosFonts.width(text, font)) / k }
        let label = DelosFonts.figtreeFont(stage.tpx(SettingsLayout.tabLabel), weight: 600)
        let badge = DelosFonts.figtreeFont(stage.tpx(SettingsLayout.tabShoulder), weight: 700)
        let labels = Self.tabs.map { width($0.label, label) }
        let shoulder = max(width(ShoulderLabel.text(.leftShoulder), badge), width(ShoulderLabel.text(.rightShoulder), badge))
        return HeaderTabs(full: SideSwitchWidth.row(labels, shoulder: shoulder), icons: SideSwitchWidth.icons(labels, shoulder: shoulder),
                          bare: SideSwitchWidth.icons(labels, shoulder: nil), gap: gap, last: labels.count > 2 ? .noShoulders : .icons)
    }

    @ViewBuilder private var modeSwitch: some View {
        if stage.duo != nil { duoModeSwitch } else { barModeSwitch }
    }

    private static var tabs: [TabSpec<PlatformSide>] { PlatformSide.shown.map { TabSpec(id: $0, icon: $0.logo, label: $0.label) } }

    /// On iPhone Duo the switch is the first line of the content; its other end is the rail's clock.
    private var duoModeSwitch: some View {
        let room = stage.width - stage.railWidth - Duo.margin
        return TabRow(tabs: Self.tabs, selected: side.preview, focus: focus, focusID: { "side-\($0)" },
               collapse: PlatformSide.shown.count > 2 && headerTabs(0).full > room,
               left: Duo.margin, right: stage.width - stage.railWidth, between: true,
               badged: PlatformSide.shown.count <= 2 || headerTabs(0).icons <= room, onSelect: pick)
            .duoTravel("worlds", look: "content")
            .padding(.top, stage.px(DuoStartFit.switchTop(unfolded: duo?.unfolded == true)))
    }

    /// The sides beside each other while a touch swipe moves them (``ShellSide/swipe``), else only the active one. The content follows the finger the
    /// way the game info's gallery pages.
    private var pages: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let position = side.swipe, sides = PlatformSide.shown
            ZStack(alignment: .topLeading) {
                ForEach(Array(sides.enumerated()), id: \.element) { page, shown in
                    let way = position.map { WorldSwipe.offset(page, position: $0, count: sides.count) }
                    if way.map({ abs($0) < 1 || sides.count <= 2 }) ?? (shown == side.active) {
                        content(shown)
                            .frame(width: width, height: proxy.size.height)
                            .offset(x: (way ?? 0) * width)
                    }
                }
            }
            .contentShape(Rectangle())
            // On the open iPhone Duo a page leaves at the fold, not over the panel
            .clipShape(Rectangle().inset(by: stage.duo == nil || position == nil ? -2 * width : 0))
            #if !os(tvOS)
            .modifier(sideSwipe(width: width))
            .onPreferenceChange(ScrollingRows.self) { rows in Task { @MainActor in scrollingRows = rows } }
            #endif
        }
    }

    @ViewBuilder private func content(_ side: PlatformSide) -> some View {
        switch side {
        case .pc: circles
        case .playStation:
            PlayStationStartContent(focus: focus, profileName: profile?.name, defaultPC: defaultPC, actions: actions) {
                pairing = PlayStationPairing()
            }
        #if DELOS_XBOX
        case .xbox:
            if let xbox { XboxStartSide(xbox: xbox, focus: focus, title: Self.title(profile?.name), sides: sides, actions: actions) }
        #endif
        }
    }

    #if !os(tvOS)
    /// A sideways touch drag moves the pages 1:1; let go, it settles on the nearer page, or on the other one when flung
    /// toward it (``WorldSwipe``). A drag that starts vertical is no swipe, nor one on a row that scrolls (StartWorldSwipe.kt:109-110).
    private func sideSwipe(width: CGFloat) -> SideSwipe {
        SideSwipe(changed: { value in
            guard pairing == nil, !swipeRefused else { return }
            let t = value.translation
            if swipeTurn == nil {
                if abs(t.height) >= abs(t.width) || scrollingRows.contains(where: { $0.contains(value.startLocation) }) {
                    swipeRefused = true
                    return
                }
                swipeTurn = side.beginSwipe()
            }
            guard let swipeTurn else { return }
            side.moveSwipe(swipeTurn, to: WorldSwipe.position(from: side.page, dx: t.width, width: width, count: PlatformSide.shown.count))
        }, ended: { value in
            if let position = side.swipe {
                settleSwipe(on: WorldSwipe.target(from: side.page, position: position, predictedDx: value.predictedEndTranslation.width - value.translation.width,
                                                  width: width, count: PlatformSide.shown.count))
            }
            (swipeRefused, swipeTurn) = (false, nil)
        }, cancelled: { onScreen in
            // Taken away is not let go: back to the side it began on
            if onScreen { settleSwipe(on: side.page) } else { side.endSwipe() }
            (swipeRefused, swipeTurn) = (false, nil)
        })
    }

    private struct SideSwipe: ViewModifier {
        let changed: @MainActor (DragGesture.Value) -> Void
        let ended: @MainActor (DragGesture.Value) -> Void
        let cancelled: @MainActor (Bool) -> Void

        func body(content: Content) -> some View {
            content.sureDrag(minimumDistance: 12, coordinateSpace: .global, simultaneous: true, onChanged: changed, onEnded: ended, onCancelled: cancelled)
        }
    }

    /// Brings the finger's swipe to its page (the gallery's 0.34 s spring; reduced motion a short ease), then changes the side
    /// if it changed: the background is already there, the focus goes where a tab change puts it.
    private func settleSwipe(on page: Int) {
        guard let swipeTurn else { return }
        side.settleSwipe(swipeTurn, on: page, reducedMotion ? .easeOut(duration: 0.1) : .spring(response: 0.34, dampingFraction: 0.92)) { target in
            guard target != side.active else { return }
            // The swipe has brought the background in: nothing is left to cross-fade
            side.fades.turn(to: target, nil)
            pick(target)
        }
    }
    #endif

    /// The PC side's texts (Android `pcStartSide`): the paired PCs (online first, their dot [online]) and "Pair a new PC".
    static func pcSide(_ paired: [HostRecord], defaultPC: String?, online: RGBA) -> StartSide {
        StartSide(
            sub: paired.isEmpty ? L("devices_start_pair_note") : L("devices_start_choose_note"),
            items: paired.map { host in
                StartItem(label: host.name, meta: status(host, isDefault: host.id == defaultPC),
                          metaDot: host.reachability == .online ? online : nil)
            } + [StartItem(label: L("devices_pair_new"), meta: L("devices_pair_new_meta"))],
            pill: L("devices_pc_settings"), notice: PlatformSide.pc.notice)
    }

    /// The start screen's heading on both sides.
    static func title(_ name: String?) -> String { name.map { L("devices_start_greeting", $0) } ?? L("devices_start_welcome") }

    /// The tablet card's key for a focus id: a PC circle's PC id, "pair" on "Pair a new PC"; nil elsewhere (the card stays).
    nonisolated static func cardKey(_ focused: AnyHashable?) -> String? {
        guard let id = focused as? String else { return nil }
        if id == "pair" { return id }
        return id.hasPrefix("pc-") ? String(id.dropFirst(3)) : nil
    }

    /// The PC and the PlayStation side's texts alone decide the column: a side after them takes their heights and never moves them (owner, 2026-12-27).
    private var sides: [StartSide] {
        [Self.pcSide(hosts.startOrder, defaultPC: defaultPC, online: colors.status.online), PlayStationStartContent.side(playStation)]
    }

    private var circles: some View {
        let paired = hosts.startOrder
        let pcSide = Self.pcSide(paired, defaultPC: defaultPC, online: colors.status.online)
        return StartColumn(title: Self.title(profile?.name), sides: [pcSide, PlayStationStartContent.side(playStation)]) { plan in
            StartHeading(title: Self.title(profile?.name), sub: pcSide.sub, statusRoom: plan.fit.statusRoom)
        } circles: { plan in
            CircleRow(beside: plan.beside, duoGap: plan.duoGap, side: plan.fit.side, item: plan.item(in: pcSide.items.count)) {
                ForEach(Array(paired.enumerated()), id: \.element.id) { index, host in
                    let item = pcSide.items[index]
                    // Keyed by the PC (the ForEach's id): when the order changes (a PC comes online), a circle's state and
                    // callbacks stay its PC's (DeviceScreens.kt · StartScreen)
                    FocusItem(id: Self.pcID(host.id), model: focus, moves: StartFocus.moves(duo, to: StartFocus.pcSettings), menu: { actions.startMenu(host.id) }, action: { onPC(host) }) { focused in
                        CircleItem(
                            icon: Symbols.desktopWindows, label: item.label, element: host.id, meta: item.meta, metaDot: item.metaDot,
                            selected: host.id == defaultPC, width: plan.item(in: pcSide.items.count), labelGap: CircleRowLayout.labelGap(plan.fit.side),
                            beside: plan.fit.beside, scale: plan.scale, focused: focused
                        )
                    }
                    .staggerEntrance(index: min(index + 1, Motion.staggerCap))
                }
                FocusItem(id: "pair", model: focus, moves: StartFocus.moves(duo, to: StartFocus.pcSettings), action: onPair) { focused in
                    CircleItem(
                        icon: Symbols.addDevice, label: pcSide.items.last!.label, meta: pcSide.items.last!.meta, width: plan.item(in: pcSide.items.count),
                        labelGap: CircleRowLayout.labelGap(plan.fit.side), beside: plan.fit.beside, scale: plan.scale, focused: focused
                    )
                }
                .staggerEntrance(index: min(paired.count + 1, Motion.staggerCap))
            }
        } pill: { plan in
            // Under the circles, as the PlayStation side's settings (#179): the profile's settings for every PC, with a word
            // about DELOS and a thank-you under it (StartPill)
            StartPill(notice: pcSide.notice, place: min(paired.count + 2, Motion.staggerCap), plan: plan) {
                FocusItem(id: StartFocus.pcSettings, model: focus, action: {
                    actions.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
                }) { focused in
                    PillButton(label: pcSide.pill, icon: Symbols.settings, focused: focused)
                }
            }
        } card: { cover in
            if duo?.pose == .tall {
                StartDuoShelf(focus: focus, actions: actions)
            } else {
            StartPcCard(key: Self.cardKey(focus.focused) ?? cardKey ?? paired.first?.id ?? "pair", paired: paired, cover: cover,
                        actions: actions)
                // Its covers play their animated artwork as on Home (Android `rememberArtworkMotion`): only while the PC side shows
                // and nothing covers it, never with reduced motion
                .modifier(StartArtMotion(side: side))
            }
        }
    }
}

/// A tablet start screen's card about the focused PC ([key]: an id of [paired]; owner, 2026-12-18, #306; prototype
/// `build/tablet-proto/start.html`, B; `DeviceScreens.kt · StartPcCard`): its state, name and address; the games last played on it
/// (``ShellActions/recentApps(hostID:count:)``, their covers); the video the profile streams at (its resolution, frame rate, codec
/// and HDR: DELOS keeps stream settings per profile, not per PC). On "Pair a new PC" how pairing goes. ``StartFit/cardHeight(_:)``
/// high (covers [cover] high) for every PC; it crossfades as the focus moves.
struct StartPcCard: View {
    let key: String
    let paired: [HostRecord]
    let cover: Double
    let actions: ShellActions
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        ZStack {
            content(paired.first { $0.id == key }).id(key).transition(.opacity)
        }
        .animation(.easeInOut(duration: reduced ? Motion.fade / 1000 : 0.28), value: key)
        .task(id: LoadKey(id: key, online: paired.first { $0.id == key }?.reachability == .online)) {
            // The PC's game list as last loaded (kept on disk, as Android reads its cached list); a PC that never sent one is
            // asked once it is online (it comes back offline at launch, so the task runs again when it answers)
            guard let shown = paired.first(where: { $0.id == key }), shown.reachability == .online, hosts.apps[shown.id] == nil else { return }
            _ = try? await hosts.loadApps(shown.id)
        }
    }

    /// What the game list's load waits on: the shown PC and whether it is online.
    private struct LoadKey: Equatable {
        let id: String
        let online: Bool
    }

    @ViewBuilder private func content(_ shown: HostRecord?) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        HStack(alignment: .top, spacing: stage.px(48)) {
            if let shown {
                section(shown.reachability == .online ? L("devices_status_online")
                        : shown.macAddress != nil ? L("devices_status_asleep") : L("devices_status_offline")) {
                    title(shown.name)
                    if let address = shown.activeAddress ?? shown.localAddress ?? shown.manualAddress ?? shown.remoteAddress {
                        line(address.host)
                    }
                }
                .frame(maxWidth: stage.px(420), alignment: .leading)
                let recent = actions.recentApps(hostID: shown.id, count: 4)
                if !recent.isEmpty {
                    divider
                    section(L("home_badge_last_played")) {
                        HStack(spacing: stage.px(18)) {
                            ForEach(recent, id: \.id) { app in
                                CardArt(hostID: shown.id, app: app, onScreen: true)
                                    .frame(width: stage.px(cover * 2 / 3), height: stage.px(cover))
                                    .clipShape(RoundedRectangle(cornerRadius: stage.px(16), style: .continuous))
                            }
                        }
                    }
                }
                divider
                section(L("settings_section_video")) { ForEach(actions.videoLines(), id: \.self) { line($0) } }
            } else {
                section(L("devices_pair_new")) {
                    title(L("pairing_pc_with_pin"))
                    line(L("pairing_pin_note"), lines: 2)
                }
                .frame(width: stage.px(640), alignment: .leading)
            }
        }
        .padding(.horizontal, stage.px(44))
        .padding(.vertical, stage.px(StartFit.cardPad))
        .frame(height: stage.px(StartFit.cardHeight(cover)), alignment: .top)
        // The surface's panel glass with the line's edge (DeviceScreens.kt:444), not the overview's navy
        .background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
        .clipShape(shape)
    }

    /// One part of the card: its [eyebrow] over its content, ``StartFit/cardGap`` apart.
    private func section(_ eyebrow: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: stage.px(StartFit.cardGap)) {
            Eyebrow(text: eyebrow.uppercased(), color: colors.text3).frame(height: stage.px(StartFit.cardEyebrow), alignment: .leading)
            content()
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(DelosFonts.unbounded(stage.tpx(30), .semibold)).foregroundStyle(colors.text.color).lineLimit(1)
    }

    private func line(_ text: String, lines: Int = 1) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(colors.text2.color).lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var divider: some View { colors.line.color.frame(width: stage.px(1)).frame(maxHeight: .infinity) }
}

extension DelosRoot {
    /// The status bar's badge on the settings screens (Android Shell.kt `badge`): "PC settings", "PlayStation 4/5 settings".
    static func settingsBadge(_ screen: Screen) -> String? {
        switch screen {
        case .settings: L("devices_pc_settings")
        #if DELOS_XBOX
        case .xboxSettings: L("xbox_settings_title")
        #endif
        case .playStationSettings(let ps5): L("ps_settings_model", ps5 ? "PlayStation 5" : "PlayStation 4")
        default: nil
        }
    }
}

/// Where the focus was on each side of the start screen (Android `StartFocus`): a PC's or console's focus id, its pairing
/// circle's or its settings pill's, kept when the side goes; for as long as the app runs. Back on the start screen the focus
/// returns there while that element is still there, else it starts on the first circle from the left (owner, 2026-12-06).
/// One per shell (``ShellActions/startFocusMemory``).
@MainActor
final class StartFocus {
    nonisolated static let pcSettings = "pc-settings"
    nonisolated static let psSettings = "ps-settings"
    private var lastPC: String?
    private var lastConsole: String?
    #if DELOS_XBOX
    var lastXbox: String?
    #endif

    /// What A does on the start screen's focused element [focused] of either side, as the hint bar's label key
    /// (`DeviceScreens.kt · StartFocus.aHint`): connect to a PC or console, pair a new one, open the settings or the profiles
    /// (Steam Deck, 2026-12-19: "Connect" showed on PC settings).
    static func southLabel(_ focused: String?) -> String {
        switch focused {
        #if DELOS_XBOX
        case let id? where id.hasPrefix("xbox-"): XboxStartFocus.southLabel(id)
        #endif
        case "pair", "ps-pair": "shell_hint_pair"
        case pcSettings, psSettings, "profile": "shell_hint_open"
        default: "shell_hint_connect"
        }
    }

    /// Down from a circle in iPhone Duo's clamshell goes to the settings [pill]: the profile's chip, on the same line there, is not what is under it.
    nonisolated static func moves(_ duo: Duo?, to pill: String) -> [FocusDirection: AnyHashable] { duo?.pose == .clamshell ? [.down: AnyHashable(pill)] : [:] }

    /// The side whose item [id] is; nil: neither's (the profile chip, a tab).
    nonisolated static func owner(_ id: AnyHashable?) -> PlatformSide? {
        guard let id = id as? String else { return nil }
        if id == "pair" || id.hasPrefix("pc-") { return .pc }
        #if DELOS_XBOX
        if id.hasPrefix("xbox-") { return .xbox }
        #endif
        return id.hasPrefix("ps-") ? .playStation : nil
    }

    /// Whether [id] is an item of a side of the start screen that is not shown.
    nonisolated static func hidden(_ id: AnyHashable, side: PlatformSide) -> Bool { owner(id).map { $0 != side } ?? false }

    func keep(_ focused: AnyHashable?) {
        guard let id = focused as? String else { return }
        switch Self.owner(id) {
        case .pc: lastPC = id
        case .playStation: lastConsole = id
        #if DELOS_XBOX
        case .xbox: lastXbox = id
        #endif
        case nil: break
        }
    }

    /// The PC side's focus for the paired PCs [hostIDs] in their order.
    func pc(_ hostIDs: [String]) -> String {
        if let last = lastPC, last == "pair" || last == Self.pcSettings || hostIDs.contains(where: { StartScreen.pcID($0) == last }) { return last }
        return hostIDs.first.map(StartScreen.pcID) ?? "pair"
    }

    /// The PlayStation side's focus for the paired consoles [consoleIDs] in their order.
    func console(_ consoleIDs: [String]) -> String {
        if let last = lastConsole, last == "ps-pair" || last == Self.psSettings || consoleIDs.contains(where: { "ps-\($0)" == last }) { return last }
        return consoleIDs.first.map { "ps-\($0)" } ?? "ps-pair"
    }
}

/// The start screen's smaller heading with the room of a status line under it (Android `StartHeading`), on both sides, so they
/// keep the heading, circles and pill level (#179). The PlayStation side shows internet play's state there (owner, 2026-12-12); the
/// PC side, and a PlayStation side without a PS5, leave it empty. Today's layout keeps one line's room and a [status] that wraps
/// hangs into the gap below; the variants give it the measured [statusRoom] of the taller side (``StartFit``).
struct StartHeading<Status: View>: View {
    let title: String
    let sub: String
    var statusRoom = StartFit.statusLine
    @ViewBuilder var status: () -> Status
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(spacing: stage.px(StartFit.statusGap)) {
            Heading(title: title, sub: sub, small: true)
                // The places run top-down and left to right, as Android composes them: the headline, the circles, the pill
                .staggerEntrance(index: 0)
            Color.clear.frame(height: stage.px(statusRoom))
                .overlay(alignment: .top) { status().fixedSize(horizontal: false, vertical: true) }
        }
    }
}

extension StartHeading where Status == EmptyView {
    init(title: String, sub: String, statusRoom: Double = StartFit.statusLine) {
        self.init(title: title, sub: sub, statusRoom: statusRoom) { EmptyView() }
    }
}

/// The start screen's notice: quiet 18 px text, centred under the pill or start-aligned beside it (Android `startNoticeStyle`).
struct StartNotice: View {
    let text: String
    var leading = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(20)))
            .lineSpacing(stage.tpx(20) * (1.4 - 1.2))
            .foregroundStyle(colors.text3.color)
            .multilineTextAlignment(leading ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .duoTravel("notice", wraps: true, anchor: leading ? .topLeading : .top)
    }
}

/// A start screen side's settings pill with its quiet [notice] (Android `StartPill`): the pill pops in after the circles
/// (`popEntrance`: fade, growth from ``Motion/popFromScale``, a small spring past its size), the notice rises in on its own after
/// it. Today's layout: on a standard stage the notice hangs below the pill without taking part in the column's centring; a compact
/// stage's column holds it (``StartBlock/pillExtent(_:notice:gap:compact:)``). A variant keeps the taller side's notice room under
/// the pill, or stands the notice beside it (``StartFit/Fit/noticeBeside``), so both sides stay level (#179).
struct StartPill<Pill: View>: View {
    let notice: String
    let place: Int
    var plan: StartPlan?
    /// The notice of the side this one stands level with (the PC side's, for a side that follows the others); its height counts, never the own one's.
    var follows: String?
    @ViewBuilder let pill: () -> Pill
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.networkWarning) private var warning

    @ViewBuilder private var warningPill: some View {
        if let warning { NetworkWarningPill(problem: warning.problem, cellularName: warning.cellularName).duoTravel("warning").transition(.opacity) }
    }

    var body: some View {
        let fit = plan?.fit
        if stage.duo != nil, let plan {
            // The notice gives its place to a warning about the network
            VStack(spacing: stage.px(plan.fit.noticeGap)) {
                pill().duoTravel("pill").popEntrance(index: place)
                ZStack(alignment: .top) {
                    if warning != nil { warningPill } else {
                        // Unfolded it stands in narrower lines, its last one not a lone word
                        StartNotice(text: notice).frame(maxWidth: stage.px(plan.noticeWidth))
                            .staggerEntrance(index: min(place + 1, Motion.staggerCap))
                    }
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: Motion.fade / 1000), value: warning != nil)
            }
        } else if duo?.pose == .clamshell, fit?.layout == .today {
            // The notice has no room over the fold; a warning about the network stands at the end of the pill's line
            pill().duoTravel("pill").popEntrance(index: place)
                .frame(maxWidth: .infinity)
                .overlay {
                    HStack(spacing: 0) {
                        Color.clear.frame(maxWidth: .infinity)
                        Color.clear.frame(width: stage.px((plan?.pill ?? 0) + 2 * (FocusSpacing.pillReach() + FocusSpacing.air)))
                        Color.clear.frame(maxWidth: .infinity).overlay(alignment: .trailing) { warningPill }
                    }
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: Motion.fade / 1000), value: warning != nil)
                }
        } else if let plan, fit?.noticeBeside == true {
            // The pill and the notice's lines on one line, the pill on their middle
            HStack(alignment: .center, spacing: stage.px(StartFit.noticeBesideGap)) {
                pill().duoTravel("pill").popEntrance(index: place)
                if duo?.unfolded == true, warning != nil { warningPill } else {
                    StartNotice(text: notice, leading: true)
                        .frame(width: stage.px(plan.noticeWidth), alignment: .leading)
                        .staggerEntrance(index: min(place + 1, Motion.staggerCap))
                }
            }
            .frame(minHeight: stage.px(max(FocusSpacing.pillHeight, plan.noticeBeside)))
        } else if fit == nil || (fit?.layout == .today && !stage.compact) {
            pill()
                .popEntrance(index: place)
                .overlay(alignment: .bottom) {
                    StartNotice(text: notice)
                        .frame(width: stage.px(StartBlock.noticeWidth))
                        .alignmentGuide(.bottom) { [gap = stage.px(fit?.noticeGap ?? StartBlock.noticeGap)] in $0[.top] - gap }
                        .staggerEntrance(index: min(place + 1, Motion.staggerCap))
                        .allowsHitTesting(false)
                }
        } else {
            // In the column: a compact stage's today holds the notice, a variant keeps the taller side's room for it
            VStack(spacing: stage.px(fit?.noticeGap ?? StartBlock.noticeGap)) {
                pill().duoTravel("pill").popEntrance(index: place)
                ZStack(alignment: .top) {
                    // On iPhone Duo's inner display a warning about the network takes the notice's place
                    if duo?.unfolded == true, warning != nil { warningPill } else if let follows {
                        CappedWidth(max: stage.px(StartBlock.noticeWidth)) { StartNotice(text: follows) }.hidden()
                            .overlay(alignment: .top) {
                                StartNotice(text: notice).frame(width: stage.px(min(StartBlock.noticeWidth, stage.width - 2 * StatusBarLayout.side - stage.safe.leading - stage.safe.trailing)))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .staggerEntrance(index: min(place + 1, Motion.staggerCap))
                            }
                    } else {
                        CappedWidth(max: stage.px(StartBlock.noticeWidth)) { StartNotice(text: notice) }
                            .staggerEntrance(index: min(place + 1, Motion.staggerCap))
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(height: fit?.layout == .today ? nil
                       : stage.px(FocusSpacing.pillHeight + (fit?.noticeGap ?? StartBlock.noticeGap) + (plan?.notice ?? 0)),
                   alignment: .top)
        }
    }
}

extension View {
    /// Both sides of the start screen keep the room of their settings pill's notice free at the content area's bottom (Android
    /// `DeviceScreens.kt · StartLift`, owner 2026-12-06): the notice hangs under the pill without taking part in the centring, and
    /// the PC side stands exactly as high, so both stay level. The block is centred in the content area; a compact stage keeps its
    /// own lift. The PC | PlayStation switch stands in the header, so the column has the whole content area. The notice's room is
    /// [fit]'s (``StartFit/Fit/noticeRoom``: tightened with today's gap).
    func startLift(_ fit: StartFit.Fit) -> some View { modifier(StartLift(fit: fit)) }
}

private struct StartLift: ViewModifier {
    let fit: StartFit.Fit
    @Environment(\.stage) private var stage
    func body(content: Content) -> some View {
        content
            .padding(.bottom, stage.px(stage.compact ? StartBlock.compactLift : fit.noticeRoom))
            // Measured at its full height: a block taller than the area overflows visibly instead of clipping its children
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentAreaPadding()
    }
}

/// The version in the welcome's info pill (owner, 2026-12-27; `DeviceScreens.kt · StartVersion`), on both sides of the start screen: over the
/// button hints, flush with their right end, in the gap the content area keeps free above them (``ScreenInsets/cornerPillLift``). On iPhone Duo
/// it belongs to the whole window, not to the screen's column. Display only.
private struct StartVersion: View {
    var body: some View {
        Pill().duoFilmMain().duoFilm().allowsHitTesting(false)
    }

    private struct Pill: View {
        @Environment(\.stage) private var stage
        @Environment(\.duo) private var duo

        var body: some View {
            let rail = stage.duo != nil, touch = ControllerGlyphs.shared.kind == .touch
            // Beside the rail a finger has no hints: the pill takes their line. The closed display has no gap over them: with hints it stands at
            // the start of their line
            let start = rail && !touch && duo?.unfolded != true, onLine = rail && (touch || start)
            InfoChip(icon: Symbols.version, label: AboutSetting.version)
                .staggerEntrance(index: 0)
                .frame(height: onLine ? stage.px(DuoRailLayout.button) : nil)
                .padding(.leading, stage.px(Duo.margin))
                .padding(.trailing, stage.px(rail ? Duo.margin + (touch ? stage.railWidth : 0) : Compact.side * BarZoom.factor + stage.safe.trailing))
                .padding(.bottom, stage.px(onLine ? DuoRailLayout.bottom : rail
                    ? DuoRailLayout.bottom + (DuoRailLayout.button + 56) / 2 + ScreenInsets.cornerPillLift
                    : ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom) + ScreenInsets.cornerPillLift))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: start ? .bottomLeading : .bottomTrailing)
        }
    }
}

/// The profile's chip: at the bottom start; beside iPhone Duo's rail on DELOS's own line, at the content's end.
private struct ProfileChipPlace: ViewModifier {
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var pose

    func body(content: Content) -> some View {
        let duo = stage.duo != nil
        content
            .frame(height: duo ? stage.px(DuoRailLayout.header) : nil)
            .padding(.leading, stage.px(duo ? DuoStartFit.chipLeading : stage.duoSide ?? 72 + stage.safe.leading))
            .padding(.trailing, duo ? stage.px(stage.railWidth + Duo.margin) : 0)
            .padding(.top, duo ? stage.px(DuoRailLayout.headerTop) : 0)
            .padding(.bottom, duo ? 0 : stage.px((pose?.pose == .tall ? (Compact.hintBar * BarZoom.factor - 68) / 2 : pose?.pose == .clamshell ? DuoStartFit.lowBottom + (FocusSpacing.pillHeight - 68) / 2 : stage.compact ? 12 : 22) + stage.safe.bottom))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: duo ? .topTrailing : .bottomLeading)
    }
}

/// The start screen's block on a standard stage (docs/DESIGN_SYSTEM.md L10 of DELOS for Android: it never scrolls): the heading
/// with its status line, the circles and the settings pill, centred in the content area less the notice's room
/// (``StartFit/Fit/noticeRoom``), with the notice hanging in that room (`DeviceScreens.kt · StartBlock`).
enum StartBlock {
    /// The room kept under the pill for its hanging notice, set on the Odin at 16:9 (2026-12-14) so the heading's glyphs stand
    /// ``ScreenInsets/gapTop`` under the mode pill: the layout boxes of the heading and the notice reach past their ink, so this is
    /// more than the notice's 48 px gap and two lines of ink.
    static let noticeRoom = 116.0

    /// A compact stage's lift under today's column (the variants of ``StartFit`` keep the whole area).
    static let compactLift = 40.0

    /// The notice's distance under the pill, and the widest it is there.
    static let noticeGap = 48.0
    static let noticeWidth = 1200.0

    /// The height the pill [pill] high reports to its column: a standard stage's notice hangs in ``noticeRoom`` outside the
    /// centring; a compact stage's column must hold the notice [notice] high [gap] (``noticeGap``) under it.
    static func pillExtent(_ pill: Double, notice: Double, gap: Double, compact: Bool) -> Double { compact ? pill + gap + notice : pill }
}

/// One item of a start screen side, as it is measured: its [label] and status line ([meta] with its [metaDot]).
struct StartItem: Equatable {
    let label: String
    let meta: String?
    var metaDot: RGBA?
    var status: CircleStatus?
}

/// A start screen side's texts (the PC or the PlayStation side; Android `StartSide`): its heading's [sub], its [items] (the last is
/// "Pair a new PC" / "Add console"), its settings [pill], its [notice] and whether its heading has the internet play line
/// ([internetPlay]: its state). Both sides' are measured together (``StartColumn``).
struct StartSide: Equatable {
    let sub: String
    let items: [StartItem]
    let pill: String
    let notice: String
    var internetPlay: Bool?
}

/// The layout ``StartColumn`` chose ([fit]) and what its parts need: the notice's room under the pill ([notice]) and beside it
/// ([noticeBeside], [noticeWidth] wide), the taller side's each (Android `StartPlan`).
struct StartPlan: Equatable {
    let fit: StartFit.Fit
    let notice: Double
    let noticeBeside: Double
    let noticeWidth: Double
    /// The parts as measured, for a side that keeps the others' heights whatever stands in it; nil until they are known.
    var parts: StartFit.Parts?

    /// The circles' scale: today's 220 px circle on this stage or a variant's beside its label (Android `StartPlan.scale`).
    var scale: Double { fit.side / CircleRowLayout.bigCircle }

    /// A tablet's column (``StartFit/Layout/tablet``): the circles grown, the card of the focused PC under them.
    var tablet: Bool { fit.layout == .tablet }

    /// A tablet's item width around its grown circle (``StartFit/tabletItem(_:)``); nil: the item's own.
    var item: Double? { tablet ? StartFit.tabletItem(fit.side) : nil }

    /// The column beside iPhone Duo's rail.
    var duo = false
    /// iPhone Duo's gap between two items (``DuoStartFit/gap(_:side:item:unfolded:)``).
    var duoGap = CircleRowLayout.duoGap
    /// ``DuoStartFit/itemWidth(_:wide:)``.
    var wide = false
    /// Without the rail: the width of an item on iPhone Duo (``Duo/circles(_:)``), and the pill's.
    var duoItem: Double?
    var pill = 0.0
    /// ``item`` in a row of [count].
    func item(in count: Int) -> Double? { duo ? DuoStartFit.itemWidth(count, wide: wide) : duoItem ?? item }

    /// The circles' side when their labels stand beside them, else nil.
    var beside: Double? { fit.beside ? fit.side : nil }
}

/// A start screen side's column (Android `StartColumn`; docs/DESIGN_SYSTEM.md L10; owner, 2026-12-15, prototype
/// `build/audit-protos/start`, variant B): the [heading], the [circles] and the [pill], in the layout ``StartFit`` picks from both
/// [sides]' parts measured as drawn, so the PC and the PlayStation side always take the same one and stand level (#179). Today's
/// centred column where it fits; else the labels beside the circles in a column centred in the content area (a compact stage:
/// under the PC | PlayStation switch), which never scrolls; the last resort scrolls. A tablet's column (``StartFit/Layout/tablet``)
/// holds the [card] of the focused PC between the circles and the pill (its covers' height given); a side without one keeps its
/// room, so both sides stand level.
struct StartColumn<HeadingView: View, CirclesView: View, PillView: View, CardView: View>: View {
    let title: String
    let sides: [StartSide]
    @ViewBuilder let heading: (StartPlan) -> HeadingView
    @ViewBuilder let circles: (StartPlan) -> CirclesView
    @ViewBuilder let pill: (StartPlan) -> PillView
    @ViewBuilder let card: (Double) -> CardView
    @State private var measured: [Part: CGSize] = [:]
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var pose

    init(title: String, sides: [StartSide], @ViewBuilder heading: @escaping (StartPlan) -> HeadingView,
         @ViewBuilder circles: @escaping (StartPlan) -> CirclesView, @ViewBuilder pill: @escaping (StartPlan) -> PillView,
         @ViewBuilder card: @escaping (Double) -> CardView) {
        self.title = title; self.sides = sides; self.heading = heading; self.circles = circles; self.pill = pill; self.card = card
    }

    private enum Part: Hashable { case heading, status, below, beside, pill, notice, noticeBeside }

    var body: some View {
        ZStack {
            if stage.duo != nil { if let duo { shown(duo.fit, plan: duo.plan) } } else if let plan { shown(plan) }
        }
        // The column holds one row of circles: over it stands the heading, under it the pill and the notice
        .environment(\.circlesInOneRow, true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .topLeading) { probes.hidden().accessibilityHidden(true).allowsHitTesting(false).environment(\.duoScene, nil) }
    }

    /// The content's width: the stage less its 72 px sides (a compact stage's column keeps 48 px more inside them).
    private var width: Double {
        if stage.duo != nil { return DuoStartFit.width }
        return stage.width - 2 * Compact.side - stage.safe.leading - stage.safe.trailing - (stage.compact ? 2 * Compact.margin : 0)
    }

    private var noticeWidth: Double { StartFit.noticeWidth(width, pill: Double(measured[.pill]?.width ?? 0)) }

    /// iPhone Duo's clamshell: the circles stand in one row over their names, which scrolls where they are many.
    private var seated: Bool { pose?.pose == .clamshell }

    /// The most circles on one side.
    private var most: Int { sides.map(\.items.count).max() ?? 0 }

    /// The layout once the parts are measured.
    private var plan: StartPlan? {
        guard let heading = measured[.heading], let status = measured[.status], let below = measured[.below],
              let beside = measured[.beside], let notice = measured[.notice], let noticeBeside = measured[.noticeBeside],
              measured[.pill] != nil else { return nil }
        let parts = StartFit.Parts(heading: Double(heading.height), status: Double(status.height), below: Double(below.height), beside: Double(beside.height),
                                   notice: Double(notice.height), noticeBeside: Double(noticeBeside.height))
        if seated {
            // iPhone Duo above the fold: the circles over their names, the pill on the profile chip's line; the notice has no room
            let fit = StartFit.Fit(layout: .today, side: CircleRowLayout.duoLow, gapTop: 0, gapPill: 0, statusRoom: parts.status, height: 0)
            return StartPlan(fit: fit, notice: 0, noticeBeside: 0, noticeWidth: noticeWidth, parts: parts, duoItem: pose?.circles(most).item,
                             pill: Double(measured[.pill]?.width ?? 0))
        }
        var fit = StartFit.choose(parts, StartFit.Stage(compact: stage.compact, compactScale: stage.compactScale,
                                                        area: SettingsLayout.area(stage).height, width: stage.width))
        var item: Double?
        if let pose, pose.pose == .tall, fit.layout == .today {
            // Upright three circles are as large as on the other pages; of more four stand in a row over the shelf
            (fit.side, item) = most <= 3 ? (CircleRowLayout.duoTall, CircleRowLayout.duoTallItem) : (CircleRowLayout.bigCircle, CircleRowLayout.duoLowFour)
            fit.gapTop = max(fit.gapTop, pose.overCircles(fit.side))
            // What the column, the notice and the shelf need more than there is, the circles give (L12)
            let texts = parts.heading + StartFit.statusGap + max(parts.status, StartFit.statusLine) + parts.below + FocusSpacing.pillHeight + parts.notice
            func over(_ side: Double) -> Double {
                texts + side + CircleRowLayout.labelGap(side) + 2 * max(fit.gapPill, pose.overCircles(side)) + StartBlock.noticeGap + StartDuoShelf.height(stage) - stage.contentArea().height
            }
            while fit.side > CircleRowLayout.duoBig, over(fit.side) > 0 { fit.side -= 4 }
        }
        return StartPlan(fit: fit, notice: parts.notice, noticeBeside: parts.noticeBeside, noticeWidth: noticeWidth, parts: parts, duoItem: item)
    }

    /// The unfolded column has room for a name the closed one cuts; the others keep their lines as the picture unfolds.
    private var wideItems: Bool {
        pose?.unfolded == true && CircleItemText.cuts(sides.flatMap(\.items).map(\.label), width: DuoStartFit.itemWidth(3), stage)
    }

    /// The notice's lines beside iPhone Duo's rail.
    private var duoNotice: Double { pose?.unfolded == true ? DuoStartFit.noticeWidth : width }

    /// Beside iPhone Duo's rail.
    private var duo: (fit: DuoStartFit, plan: StartPlan)? {
        guard let heading = measured[.heading], let status = measured[.status], let below = measured[.below], let notice = measured[.notice] else { return nil }
        let fit = DuoStartFit(stage: stage, heading: Double(heading.height), status: Double(status.height), label: Double(below.height), notice: Double(notice.height),
                              unfolded: pose?.unfolded == true)
        let plan = StartFit.Fit(layout: .today, side: fit.side, gapTop: fit.gap, gapPill: fit.gap, statusRoom: fit.status, height: fit.height,
                                noticeGap: fit.gap)
        return (fit, StartPlan(fit: plan, notice: Double(notice.height), noticeBeside: 0, noticeWidth: duoNotice,
                               parts: StartFit.Parts(heading: Double(heading.height), status: Double(status.height), below: Double(below.height), beside: 0,
                                                     notice: Double(notice.height), noticeBeside: 0), duo: true,
                               duoGap: DuoStartFit.gap(most, side: fit.side, item: DuoStartFit.itemWidth(most, wide: wideItems), unfolded: pose?.unfolded == true),
                               wide: wideItems))
    }

    /// The circles and the pill as wide as the stage for the remote's focus engine: Up from the profile's chip in the corner finds what stands in the middle.
    private func row(_ plan: StartPlan) -> some View { circles(plan).tvFocusSection() }
    private func foot(_ plan: StartPlan) -> some View { pill(plan).tvFocusSection() }

    /// One column from the switch down to the footer: both sides measured together, so the heading, the circles and the pill stand level.
    private func shown(_ fit: DuoStartFit, plan: StartPlan) -> some View {
        VStack(spacing: 0) {
            heading(plan).frame(height: stage.px(fit.headingHeight), alignment: .top)
            row(plan).frame(height: stage.px(fit.item), alignment: .top).padding(.vertical, stage.px(fit.gap))
            foot(plan)
        }
        .environment(\.rowReach, RowReach((stage.width - width) / 2, stage))
        .frame(width: stage.px(width))
        .padding(.leading, stage.px((stage.width - width) / 2))
        .padding(.top, stage.px(fit.top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .entranceScope()
    }

    @ViewBuilder private func shown(_ plan: StartPlan) -> some View {
        let fit = plan.fit
        let blocks = VStack(spacing: 0) {
            heading(plan)
            row(plan).padding(.top, stage.px(fit.gapTop)).padding(.bottom, stage.px(fit.gapPill))
            foot(plan)
        }
        switch fit.layout {
        case .today:
            let column = VStack(spacing: stage.px(fit.gapTop)) {
                heading(plan)
                row(plan)
                foot(plan)
            }
            if seated {
                VStack(spacing: 0) {
                    heading(plan)
                    Spacer(minLength: 0)
                    row(plan)
                    Spacer(minLength: 0)
                    foot(plan)
                }
                .environment(\.rowReach, RowReach(stage.duoSide ?? Compact.margin, stage))
                .padding(.horizontal, stage.px(stage.duoSide ?? Compact.margin))
                .padding(.top, stage.px(stage.contentArea().top))
                .padding(.bottom, stage.px(DuoStartFit.lowBottom))
                .entranceScope()
            } else if pose?.pose == .tall {
                // Upright, iPhone Duo's inner display has room for the focused PC's games under the column
                VStack(spacing: 0) {
                    column.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    card(0)
                }
                .environment(\.rowReach, RowReach(stage.duoSide ?? Compact.margin, stage))
                .padding(.horizontal, stage.px(stage.duoSide ?? Compact.margin))
                .contentAreaPadding()
                .entranceScope()
            } else {
                column.startLift(fit).entranceScope()
            }
        case .scroll:
            // The start screen's whole column, as the centred column: the plain fade (Controls.kt:152; whole-screen scroll no)
            FocusScroll(axis: .vertical, fades: FadeEdges(CenterColumnLayout.fade), dissolve: false, room: pose == nil ? nil : CenterColumnLayout.room) {
                blocks.padding(.vertical, stage.px(StartFit.ringRoom)).frame(maxWidth: .infinity)
                    .environment(\.rowReach, RowReach(stage.compact ? Compact.margin : 0, stage))
            }
            .leavesFocusToItems()
            .scrollClipDisabled(pose != nil)
            .padding(.horizontal, stage.px(stage.compact ? Compact.margin : 0))
            .contentAreaPadding()
            .entranceScope()
        case .tablet:
            // The column's gap (a tablet's notice keeps it too), the card of the focused PC, the pill; it never scrolls
            VStack(spacing: 0) {
                heading(plan)
                row(plan).padding(.top, stage.px(fit.gapTop)).padding(.bottom, stage.px(fit.noticeGap))
                card(fit.cardCover).frame(height: stage.px(StartFit.cardHeight(fit.cardCover)))
                foot(plan).padding(.top, stage.px(fit.gapPill))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentAreaPadding()
            .entranceScope()
        case .beside, .besideSmall, .besideNotice:
            // Its headline and circles enter one after the other; measured at its full height, it never scrolls
            blocks
                .environment(\.rowReach, RowReach(stage.compact ? Compact.margin : 0, stage))
                .fixedSize(horizontal: false, vertical: true)
                // A compact stage keeps its 48 px margins
                .padding(.horizontal, stage.px(stage.compact ? Compact.margin : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentAreaPadding()
                .entranceScope()
        }
    }

    /// The parts as drawn, the taller (wider) of both sides' each: never shown, so never seen or focused.
    private var probes: some View {
        let items = sides.flatMap(\.items)
        return ZStack(alignment: .topLeading) {
            measure(.heading) {
                ZStack(alignment: .top) { ForEach(sides.indices, id: \.self) { Heading(title: title, sub: sides[$0].sub, small: true) } }
                    .frame(width: stage.px(stage.duo == nil ? stage.width : width))
            }
            measure(.status) {
                ZStack(alignment: .top) {
                    ForEach(sides.indices, id: \.self) { i in
                        if let on = sides[i].internetPlay { PlayStationInternetLine(on: on) }
                    }
                }
                .frame(width: stage.px(stage.duo == nil ? stage.width - 2 * Compact.side : width))
            }
            measure(.below) {
                ZStack(alignment: .top) {
                    ForEach(items.indices, id: \.self) { i in
                        CircleItemText(label: items[i].label, meta: items[i].meta, metaDot: items[i].metaDot, big: true,
                                       width: stage.duo == nil ? CircleRowLayout.itemWidth : DuoStartFit.itemWidth(3, wide: wideItems))
                    }
                }
                .frame(width: stage.px(stage.duo == nil ? CircleRowLayout.itemWidth : DuoStartFit.itemWidth(3, wide: wideItems)))
            }
            measure(.beside) {
                ZStack(alignment: .topLeading) {
                    ForEach(items.indices, id: \.self) { i in
                        CircleItemText(label: items[i].label, meta: items[i].meta, metaDot: items[i].metaDot, big: true, beside: true)
                    }
                }
            }
            measure(.pill, wide: true) {
                ZStack { ForEach(sides.indices, id: \.self) { PillButton(label: sides[$0].pill, icon: Symbols.settings, focused: false) } }
            }
            measure(.notice) {
                ZStack(alignment: .top) {
                    ForEach(sides.indices, id: \.self) { i in
                        CappedWidth(max: stage.px(StartBlock.noticeWidth)) { StartNotice(text: sides[i].notice) }
                    }
                }
                .frame(width: stage.px(stage.duo == nil ? width : duoNotice))
            }
            measure(.noticeBeside) {
                ZStack(alignment: .top) {
                    ForEach(sides.indices, id: \.self) { StartNotice(text: sides[$0].notice, leading: true) }
                }
                .frame(width: stage.px(noticeWidth))
            }
        }
    }

    private func measure(_ part: Part, wide: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        let k = stage.scale
        return content()
            .fixedSize(horizontal: wide, vertical: true)
            .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width / k, height: $0.size.height / k) } action: { size in
                measured[part] = size
            }
    }
}

extension StartColumn where CardView == EmptyView {
    /// A side without a card (the PlayStation side): a tablet's column keeps its room, so both sides stand level.
    init(title: String, sides: [StartSide], @ViewBuilder heading: @escaping (StartPlan) -> HeadingView,
         @ViewBuilder circles: @escaping (StartPlan) -> CirclesView, @ViewBuilder pill: @escaping (StartPlan) -> PillView) {
        self.init(title: title, sides: sides, heading: heading, circles: circles, pill: pill) { _ in EmptyView() }
    }
}

/// The root of the interface: background, status bar and the current screen of the ``Navigator``, on the 1920 × 1080
/// stage. Without a profile it shows the first run; the appearance is the current profile's. It owns the one
/// `HostStore` and puts it, and the navigator, in the environment.
public struct DelosRoot: View {
    @State private var profiles: ProfileStore
    @State private var navigator: Navigator
    @State private var hosts: HostStore
    @State private var toasts: Toasts
    @State private var layers: Layers
    /// What the context menus and dialogs do.
    @State private var actions: ShellActions
    /// The library's artwork and the focused game's background.
    @State private var homeArt: HomeArt
    /// What the library knows about its games from the metadata service (off without one).
    @State private var metadata: GameMetadataModel
    @State private var appearance: Appearance
    /// iPhone Duo's layout, animated from one pose to the next; nil on every other device.
    @State private var duo: Duo?
    /// The closed picture stands on the open display until it unfolds.
    @State private var duoHold: Task<Void, Never>?
    /// The change of the pose with reduced motion.
    @State private var duoFade: Task<Void, Never>?
    @State private var duoFaded = false
    /// The shown screen's buttons in iPhone Duo's rail.
    @State private var railActions: [DuoRailAction] = []
    @State private var input: MenuInput?
    @State private var feedback: Feedback?
    @State private var introPlayback = IntroPlayback()
    /// What a stream screen starts with, made once per stream: the root draws its screen again with every change it observes.
    @State private var streamRoute = StreamRouteCache()
    /// The notice that the controller's Home button stays with the system (iOS, iPadOS and macOS 27).
    @State private var homeNotice: HomeButtonNotice?
    #if os(iOS)
    /// The notice that a Razer Kishi vibrates only with DELOS's driver turned on (iPad).
    @State private var kishiNotice: KishiDriverNotice?
    #endif
    @State private var videoCoversBackdrop = false
    /// Who the controller's and keyboard's commands belong to, and the side menu they may open.
    @State private var router: ShellRouter
    @State private var artCover = ShellArtCover()
    @State private var textEntry = TextEntry()
    /// The battery and the network for the status bar.
    @State private var device = DeviceStatus()
    @State private var playStation = PlayStationWorld()
    /// The side of the start screen, whose look the whole shell has.
    @State private var side: ShellSide
    #if DELOS_XBOX
    @State private var xbox = XboxWorld.current
    #endif
    /// The compact status bar's cluster edges, for the start screen's switch between them.
    @State private var statusBarEdges = StatusBarEdges()
    private let appearances = AppearanceStore()
    private let streamSettings = StreamSettingsStore()
    /// The tab Settings opens with (debug builds: `-DelosSettings <tab>`).
    private let settingsTab: SettingsTab?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// Low Power Mode is on: the edges fade without their blur (``EdgeDissolve``; Android's Battery Saver).
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// The moving focus borders (``FocusBorder``).
    @State private var waves = FocusWaves()
    #if os(tvOS)
    @Namespace private var focusScope
    @Environment(\.resetFocus) private var resetFocus
    #endif
    @Environment(\.scenePhase) private var scenePhase

    /// Links opened with DELOS (`art://`), from the app's `onOpenURL`.
    private let links: ShellLinkInbox

    public init(links: ShellLinkInbox = ShellLinkInbox()) {
        self.links = links
        // Before anything reads the settings: a size stored for DELOS Geranos on this screen (``GeranosMigration``)
        if let short = PanelSize.shortSide { GeranosMigration.base.store(Double(GeranosLayout.base(Float(short))), ordering: .relaxed) }
        #if DEBUG
        // -DelosDemo: a separate suite, so the app's own profiles and PCs are never read or written
        let profiles = DemoHarness.on ? ProfileStore(suiteName: DemoHarness.suite) : ProfileStore()
        let hosts = DemoHarness.on ? HostStore(defaults: UserDefaults(suiteName: DemoHarness.suite) ?? .standard) : HostStore()
        if DemoHarness.on { DemoHarness.seed(hosts: hosts, profiles: profiles) }
        #else
        let profiles = ProfileStore()
        let hosts = HostStore()
        #endif
        let toasts = Toasts()
        let layers = Layers()
        #if DEBUG
        _side = State(initialValue: PlayStationPreview.side())
        #else
        _side = State(initialValue: ShellSide())
        #endif
        _profiles = State(initialValue: profiles)
        _hosts = State(initialValue: hosts)
        _toasts = State(initialValue: toasts)
        _layers = State(initialValue: layers)
        let navigator = Navigator(root: .boot, focus: "begin")
        #if DEBUG
        let homeArt = HomeArt(artwork: DemoHarness.on ? DemoHarness.artwork() : ArtworkStore())
        #else
        let homeArt = HomeArt(artwork: ArtworkStore())
        #endif
        _homeArt = State(initialValue: homeArt)
        #if DEBUG
        let metadata = DemoHarness.on ? GameMetadataModel(store: DemoHarness.metadataStore(), images: DemoHarness.imageStore()) : GameMetadataModel()
        #else
        let metadata = GameMetadataModel()
        #endif
        _metadata = State(initialValue: metadata)
        let actions = ShellActions(navigator: navigator, hosts: hosts, profiles: profiles, toasts: toasts, layers: layers, artwork: homeArt.artwork,
                                   metadata: metadata)
        _actions = State(initialValue: actions)
        _router = State(initialValue: ShellRouter(navigator: navigator, layers: layers, toasts: toasts, actions: actions))
        if !profiles.isFirstRun && TutorialStore.shouldShow(seen: TutorialStore.seen(), hasProfiles: true, deferForStream: links.pending != nil) {
            // A returning player's tutorial (with its intro) is the first screen, profile creation skipped: opening on the start screen
            // and moving on showed the animated background before the intro's film (owner, 2026-12-15; ShellActivity.android.kt:178)
            navigator.reset(to: .tutorial(run: .returning), focus: nil)
        } else if !profiles.isFirstRun && !WelcomeIntroStore.needsIntro() {
            navigator.reset(to: .start, focus: actions.startFocus())
            // A start that has not run this benchmark revision opens on the device benchmark, over the start screen (owner,
            // 2026-12-14; ShellActivity.android.kt:165-171)
            if ShellActions.deviceBenchmarkDue { navigator.push(.deviceBenchmark) }
        }
        #if DEBUG
        if DemoHarness.on { DemoHarness.navigate(navigator, actions: actions) }
        // -DelosDemoInput also works with the real data, for screenshots of the real library with the controller's hints
        DemoHarness.forceInput()
        #endif
        var appearance = profiles.current.map { AppearanceStore().load(profile: $0.id) } ?? Appearance()
        var settingsTab: SettingsTab?
        #if DEBUG
        // Screenshots (docs/BUILDING.md): -DelosBackground <kind>, -DelosTheme <auto|light|dark>, -DelosPalette <name>,
        // -DelosScale <percent>, -DelosClock <system|h12|h24>, -DelosEdgeBlur <off|soft|strong> (frame-time comparisons),
        // and -DelosSettings <tab> opens Settings on that tab,
        // focused on its first row or on -DelosFocus <row id>
        let defaults = UserDefaults.standard
        if let kind = defaults.string(forKey: "DelosBackground").flatMap(BackgroundKind.init(rawValue:)) {
            appearance.background = kind
        }
        if let theme = defaults.string(forKey: "DelosTheme").flatMap(ThemeChoice.init(rawValue:)) { appearance.theme = theme }
        if let blur = defaults.string(forKey: "DelosEdgeBlur").flatMap(EdgeBlur.init(rawValue:)) { appearance.edgeBlur = blur }
        if let palette = defaults.string(forKey: "DelosPalette").flatMap(PaletteName.init(rawValue:)) {
            appearance.palette = palette
        }
        if defaults.object(forKey: "DelosScale") != nil { appearance.interfaceSize = defaults.integer(forKey: "DelosScale") }
        if let clock = defaults.string(forKey: "DelosClock").flatMap(ClockFormat.init(rawValue:)) { appearance.clock = clock }
        if let name = defaults.string(forKey: "DelosSettings"), let tab = SettingsTab.allCases.first(where: { "\($0)" == name }),
           !profiles.isFirstRun {
            settingsTab = tab
            navigator.openFromNavigation(.settings, focus: defaults.string(forKey: "DelosFocus") ?? SettingsScreen.firstRow(tab))
        }
        // -DelosScreen create | profile opens the screen of a profile (Profile needs a profile): screenshots of its layout
        switch defaults.string(forKey: "DelosScreen") {
        case "intro": navigator.reset(to: .boot, focus: "begin")
        case "create": navigator.push(.createProfile(editing: false), focus: CreateProfileScreen.avatarID(0))
        case "tutorial" where !profiles.isFirstRun: navigator.push(.tutorial(run: .first))
        case "tutorial-returning" where !profiles.isFirstRun: navigator.reset(to: .tutorial(run: .returning), focus: nil)
        case "benchmark" where !profiles.isFirstRun: navigator.push(.deviceBenchmark)
        case "profile" where !profiles.isFirstRun: navigator.openFromNavigation(.profile, focus: "change-avatar")
        default: break
        }
        #endif
        _navigator = State(initialValue: navigator)
        _appearance = State(initialValue: appearance)
        self.settingsTab = settingsTab
    }

    /// The side menu's focus while it is open.
    private var sideMenu: FocusModel? { router.sideMenu }
    /// The side menu's opening progress while a touch drag owns it (nil: the panel and the scrim run their transitions).
    private var sideProgress: Double? { router.sideDrag.engaged ? router.sideDrag.progress : nil }

    /// The palette's colors, or the system's with Material You colors (Mac).
    private var colors: DelosColors { side.preview.colors(appearance, dark: dark(side.preview)) }
    /// Whether [side] is dark now. Its theme is the player's; the scenes that lead into a console's stream and out of it (the loader, the exit) are
    /// dark in either: the tunnel of light opens into the video (owner, 2026-12-27; `PlatformSide.kt · passageColors`). The side itself is dark under
    /// them for as long, so its background and colors cross-fade there and back; a stream that could not start says so in the theme.
    private func dark(_ side: PlatformSide) -> Bool {
        appearance.showsDark || side.darkPassage && streamSide == side && !navigator.chrome.streamResult
    }
    /// The side whose stream is on screen; nil: none.
    private var streamSide: PlatformSide? {
        switch navigator.current {
        case .stream: .pc
        case .playStationStream: .playStation
        #if DELOS_XBOX
        case .xboxStream: .xbox
        #endif
        default: nil
        }
    }
    /// The side the volume dial and what lies over a stream's video take their palette from (`PlatformSide.kt · videoColors`): the stream's own, else
    /// the one shown.
    private var videoSide: PlatformSide { .overVideo(stream: streamSide, shown: side.preview) }
    /// Its dark colors in either theme.
    private var videoColors: DelosColors { videoSide.colors(appearance, dark: true) }
    /// The next start's tunnel is made ready while the player looks around, never when he starts something (Shell.kt:563-570).
    private var tunnelAhead: Bool {
        scenePhase == .active && !streamOnScreen && LaunchDirector.tunnels(reducedMotion: systemReduceMotion || appearance.reducedMotion)
    }

    #if os(macOS)
    /// What Discord's status shows (`presenceState`, LinuxShell.kt): the stream on screen with its game's name (DELOS when it has
    /// none: a console stream) and the first Steam app id of its metadata, the library otherwise, nothing with the row off.
    private var discordPresence: DiscordPresenceInput {
        let stream: DiscordPresenceInput.Stream? = switch navigator.current {
        case let .stream(hostID, appID):
            hosts.apps[hostID]?.first { $0.id == appID }.map { app in
                let title = app.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return DiscordPresenceInput.Stream(id: "\(hostID)/\(appID)", game: title.isEmpty ? "DELOS" : app.title,
                                                   steamAppID: metadata.data(for: app)?.candidate?.steamAppIDs.first)
            } ?? DiscordPresenceInput.Stream(id: "\(hostID)/\(appID)", game: "DELOS", steamAppID: nil)
        case let .playStationStream(consoleID):
            DiscordPresenceInput.Stream(id: "ps-\(consoleID)", game: "DELOS", steamAppID: nil)
        #if DELOS_XBOX
        case let .xboxStream(target, _):
            DiscordPresenceInput.Stream(id: "xbox-\(target)", game: "DELOS", steamAppID: nil)
        #endif
        default:
            nil
        }
        return DiscordPresenceInput(enabled: appearance.discordPresence, stream: stream,
                                    place: DiscordPresenceFollower.place(navigator.current))
    }
    #endif

    /// A stream (or the interface test's menu over its picture) is on screen: a toast lies over the video.
    private var streamOnScreen: Bool {
        navigator.current.isStream || navigator.current == .streamMenuPreview
    }

    /// Cut into parts with ``erased()``: as one type it does not fit the main thread's stack of a device.
    public var body: some View {
        StageReader(size: appearance.stageSize) {
            let _ = BodyCount.note("root")
            ZStack {
                ZStack {
                    ZStack {
                        // The game background shows only behind the library (`ShellBackdrop`'s heroShown)
                        // The library's filter sheet is a layer of Android's shell: its scrim covers the bar too (the screen is raised
                        // while the sheet is open) and the backdrop and the bar blur under it like the screen does
                        if !videoCoversBackdrop && navigator.current != .boot {
                            // An animated game background pauses while the portal into a PC is up (`animate`)
                            // A touch swipe between the start screen's sides sets their backgrounds' opacity itself
                            let swipe = side.swipe
                            ZStack {
                                if swipe != nil || side.fades.shows(.pc) {
                                    ShellBackdrop(appearance: appearance, showsLibrary: showsLibrary, animate: actions.connection.portal == nil,
                                                  off: actions.interfaceTest.off)
                                }
                                ForEach(Array(PlatformSide.shown.enumerated()).dropFirst(), id: \.element) { page, shown in
                                    let alpha = swipe.map { SideFades.swiped(page, position: $0, count: PlatformSide.shown.count) }
                                    if alpha.map({ $0 > 0 }) ?? side.fades.shows(shown) {
                                        shown.background(dark: dark(shown)).duoBackdrop().opacity(alpha ?? side.fades.alpha(shown))
                                    }
                                }
                            }
                            .modifier(LayerBackdropBlur(active: librarySheetOpen))
                        }
                        let entry = navigator.stack[navigator.stack.count - 1]
                        #if os(iOS)
                        // The unfolded device's other half: under the scrims of the screen it belongs to, and blurred with it
                        if duo?.side != nil, shellInFront { DuoSide(entry: entry, actions: actions).duoBleed().opacity(duoFaded ? 0 : 1) }
                        #endif
                        // The screen shown and those that stay unseen (``KeptScreen``)
                        ForEach(navigator.mounted, id: \.id) { entry in
                            let covered = entry.id != ObjectIdentifier(navigator.focus), reduced = systemReduceMotion || appearance.reducedMotion
                            screen(entry)
                                .erased()
                                .duoColumn(shellInFront ? duo : nil,
                                           whole: entry.screen.showsGameBackground || entry.screen.isXboxCloud || entry.screen.showsStreamPart)
                                .opacity(duoFaded ? 0 : 1)
                                // Its content area follows what its own bar can show (L1), the same for as long as it is open
                                .modifier(ScreenBarReach(reach: entry.screen.barReach(canGoBack: navigator.canGoBack)))
                                .modifier(KeptScreenMotion(covered: entry.screen.isKept ? covered : nil, reduced: reduced))
                                .transition(ScreenMotion.transition(reduced: reduced))
                                .zIndex(librarySheetOpen ? 1 : 0)
                        }
                        if !navigator.current.hidesChrome {
                            // On its own: only the bar follows the search
                            OwnReads {
                                // Settings' search is a screen of its own on Android (`Screen.SettingsSearch`): no navigation, no PC, and
                                // the back arrow closes the search the way B does
                                let search = navigator.chrome.settingsSearch
                                let bar = TopBar(
                                    brand: true, navigation: search || navigator.current.isXboxCloud && navigator.chrome.overview ? nil : navigation(entry),
                                    // Settings are the profile's, global for every PC (#179): no PC there, a badge names the settings instead
                                    pc: navigator.current.showsNavigation && !search && navigator.current != .settings && !navigator.current.isXboxCloud ? connectedPC : nil,
                                    badge: Self.settingsBadge(navigator.current), section: navigator.current.isXboxCloud ? "XBOX Game Pass" : nil, wifi: device.wifi, battery: device.battery,
                                    clock: appearance.clock,
                                    // The network warning sits under the bar on the start screen only (its PC and PlayStation tabs), as on
                                    // Android (Shell.kt:936, owner 2026-11-27)
                                    cellularName: device.cellularName, networkProblem: navigator.current == .start && duo?.unfolded != true ? device.networkProblem : nil,
                                    onBack: navigator.current.showsTopBarBack(canGoBack: navigator.canGoBack, capturingBack: navigator.chrome.capturesBack) ? { router.arrowBack() } : nil,
                                    backMotion: navigator.current.animatesTopBarBack)
                                Group {
                                    if duo?.rail != nil {
                                        rail(bar)
                                    } else {
                                        // BarZoom zooms the whole bar
                                        bar.modifier(ZoomedBar())
                                            .environment(\.standsOnHero, showsLibrary)
                                    }
                                }
                            }
                                .modifier(LayerBackdropBlur(active: librarySheetOpen))
                                // The game overview's viewer covers the whole screen, the bar too (as on Android): its count sits
                                // where the brand is
                                .opacity(navigator.chrome.viewer ? 0 : 1)
                                .allowsHitTesting(!navigator.chrome.viewer)
                                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: navigator.chrome.viewer)
                        }
                    }
                    .erased()
                    .modifier(PortalBackdropBlur(active: actions.connection.portal.map { !$0.arriving } ?? false))
                    // The scrim of the side menu or a dialog blurs the screen under it; while a touch drag moves the side menu, by
                    // its progress
                    .modifier(ShellLevelBlur(router: router, layers: layers))
                    // The focus border moves only on the level on top: under a layer, the launch or a card it stands still as it is
                    .modifier(LevelWaves {
                        sideMenu != nil || layers.isOpen || actions.connection.portal != nil || offerShown || router.updateCard() != nil || actions.hints.hint != nil
                    })
                    #if os(iOS)
                    // Touch: a drag in from the left edge opens the side menu (the controller's left menu button) and the panel
                    // follows the finger
                    OwnReads { if router.sideSwipeOpens { SideMenuEdgeStrip(router: router) } }
                    #endif
                    // On its own: the root is not drawn as it opens and closes, nor for each step of a drag
                    OwnReads {
                        if let sideMenu {
                            // A group, not a stack: the scrim and the panel keep their own transitions
                            Group {
                                LayerScrim(progress: sideProgress, onTap: { router.closeSideMenu(sound: .back) })
                                SideMenu(
                                    header: sideHeader, focus: sideMenu, appearance: appearance, onStep: { id, direction in _ = quickStep(id, by: direction) },
                                    hidden: actions.hiddenRow(pcName: connectedPC?.name), own: ownSideMenu, progress: sideProgress)
                                    .duoLayer(\.menu)
                                    .modifier(LevelWaves { layers.isOpen })
                            }
                            #if os(iOS)
                            // Touch: a drag to the left on the open menu closes it, the panel following the finger
                            .modifier(SideMenuSwipeGesture(opening: false, router: router))
                            #endif
                        }
                    }
                    LayersAhead(router: router) { focus in
                        SideMenu(header: sideHeader, focus: focus, appearance: appearance, onStep: { _, _ in }, hidden: actions.hiddenRow(pcName: connectedPC?.name), own: nil)
                    }
                    LayerHost(layers: layers, navigator: navigator)
                    TextKeyboardLayer(entry: textEntry)
                        .zIndex(2)
                    // A problem of the last run or a failed stream: the offer to report it, on the start and home screens
                    OwnReads {
                        ProblemOfferCard(
                            offers: ProblemOffers.shared, shown: offerShown,
                            onReport: { mode in
                                ProblemOffers.shared.report(
                                    mode, export: DiagnosticsExport(hosts: hosts, profiles: profiles, artwork: homeArt.artwork), toasts: toasts,
                                    feedback: feedback,
                                    onCode: { code in
                                        // A stream that started during the upload keeps the screen; the code follows it
                                        while navigator.current.isStream { try? await Task.sleep(for: .seconds(1)) }
                                        layers.close()
                                        router.closeSideMenu(sound: nil)
                                        go { navigator.push(.reportCode(code)) }
                                    })
                            },
                            onDismiss: { ProblemOffers.shared.dismiss() })
                    }
                    #if os(macOS)
                    // A newer DELOS for Mac: the update card after the problem card, its checks and its commands (MacUpdates.swift)
                    MacUpdateHost(router: router)
                    #endif
                    // Downloading artwork or looking up metadata: above the button hints on every screen (`ArtworkProgressBar`)
                    LibraryProgress(artwork: actions.artwork, metadata: metadata) { ShellProgressPill(shown: navigator.current.isXboxCloud ? nil : $0) }
                        // iPhone Duo: over the hints, in the clamshell too; what is open there has its place
                        .duoLayer { $0.lower ?? $0.layer }
                        .modifier(HiddenUnderLevel { duo != nil && (librarySheetOpen || sideMenu != nil || layers.isOpen) })
                    // The hint bar is above the scrim and the layers, crisp (Android's `HintBar` follows `Scrim` in `Shell`)
                    // Over a stream only the result of a failed one has hints (`hints` while `shell.result` is up); the controls' preview has none
                    if navigator.current == .boot || navigator.current.isTutorial {} else if case .stream = navigator.current, !navigator.chrome.streamResult {} else if navigator.current == .oscPreview || navigator.current == .streamMenuPreview {} else {
                        // The hints follow the focus: read here, every step of it drew the whole interface again (DELOS-apple#93)
                        OwnReads {
                            ShellHintBar(
                                hints: hints, note: libraryNote, mark: noteMark, noteLabel: libraryNote == nil ? nil : L("shell_hint_library_label"),
                                // The only tappable hint is the library's Filter: the screen's own Y
                                onTap: { _ in _ = navigator.commandCapture?(.toastAction) })
                                // The viewer's black ground on iPhone Duo is dark in the light theme too
                                .overVideoColors(navigator.chrome.viewer && duo != nil)
                        }
                        // The overview's viewer is edge to edge: its hints hide with its overlay after ~3 s without input
                        .opacity(textEntry.session != nil || (navigator.chrome.viewer && !navigator.chrome.viewerControls) ? 0 : 1)
                        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: navigator.chrome.viewerControls)
                    }
                }
                .erased()
                // The first-use hint (owner, 2026-12-16): over the screen, under the toast, the element it points at lifted above its scrim
                // (the screens' HintLift); B closes it first (ShellRouter)
                .overlayPreferenceValue(HintLiftKey.self) { lifts in
                    FirstUseHintLayer(kind: actions.hints.hint?.kind, content: actions.hints.hint?.content, place: actions.hints.hint?.place,
                                      lifts: lifts, inRoom: true) { actions.hints.hint?.close() }
                }
                ZStack {
                    if let portal = actions.connection.portal {
                        PortalOverlay(portal: portal, burst: actions.connection.burst, focus: router.portalFocus, onCancel: { actions.connection.cancel() })
                            // Whole on one side of an active fold, as over a stream
                            .environment(\.streamDuo, duo.flatMap { $0.fold == nil ? nil : StreamDuo($0, aspect: 16.0 / 9, touch: false) })
                            .transition(.asymmetric(
                                insertion: .opacity.animation(.easeOut(duration: portal.arriving ? PortalLook.fadeInArriving : PortalLook.fadeIn)),
                                removal: .opacity.animation(.easeOut(duration: PortalLook.fadeOut))))
                    }
                }
                ToastHost(toasts: toasts).duoLayer().overVideoColors(streamOnScreen)
                #if os(tvOS)
                ArrowPresses().frame(width: 0, height: 0)
                if actions.interfaceTest.running { InterfaceTestPresses(layers: layers).frame(width: 0, height: 0) }
                #else
                // The interface test runs: a touch or a click anywhere ends it and reaches nothing under it
                if actions.interfaceTest.running {
                    Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in _ = layers.userPress?() })
                        .accessibilityHidden(true)
                }
                #endif
                // The hardware volume keys' dial, over the shell and the stream (iPhone and iPad); in the PlayStation palette on
                // the PlayStation tab and in a PlayStation stream
                if VolumeDialModel.isSupported { VolumeDialHost(look: .of(videoSide, videoColors)) }
            }
            // A stream has the whole window and divides it itself; DELOS's own screens stand where the closed display's picture stays
            .duoArea(duo, duo.map { shellInFront ? $0.main : $0.window })
            .erased()
        }
        .onPreferenceChange(VideoCoversBackdrop.self) { videoCoversBackdrop = $0 }
        .onPreferenceChange(DuoRailActions.self) { railActions = $0 }
        #if os(iOS)
        #if DEBUG
        .modifier(DemoDuoFrame())
        #endif
        .background { DuoProbe().ignoresSafeArea() }
        // The one place where a pose becomes a layout: what stays does not move, the rest follows in this animation
        .onChange(of: DuoDevice.shared.window, initial: true) { old, now in
            switch DuoChange.plan(shown: duo, reported: now, started: old != nil, shellInFront: shellInFront, holding: duoHold != nil) {
            case .set(let next):
                endDuoHold()
                endDuoFade()
                DuoMotion.current = nil
                DuoTravel.shared.end()
                return duo = next
            case .glide(let next):
                endDuoHold()
                return duo.map { glide(to: next, from: $0) } ?? ()
            case .hold(let first):
                if let first {
                    endDuoFade()
                    duo = first
                }
            }
            // What is reported meanwhile does not start the time again
            guard duoHold == nil else { return }
            duoHold = Task {
                try? await Task.sleep(for: DuoMotion.hold)
                guard !Task.isCancelled else { return }
                duoHold = nil
                guard let shown = duo, let last = DuoDevice.shared.window.map({ Duo($0) }) else { return }
                glide(to: last, from: shown)
            }
        }
        #endif
        // Another side: the palette changes at once, the backgrounds cross-fade (Android ShellActivity.kt:408-414, Backdrop.kt:133-144). With
        // reduced motion the background is simply the one of the side shown; a swipe has brought it in already.
        .onChange(of: side.active) { _, active in
            side.fades.turn(to: active, systemReduceMotion || appearance.reducedMotion ? nil : Motion.fastOutSlowIn(700))
        }
        .erased()
        .environment(hosts)
        .environment(homeArt)
        .environment(metadata)
        .environment(navigator)
        .environment(layers)
        .environment(toasts)
        #if os(tvOS)
        .modifier(ModalFocus(router: router, scope: focusScope))
        #else
        .modifier(ModalFocus(router: router))
        #endif
        .environment(\.textEntry, textEntry)
        #if os(tvOS)
        .focusScope(focusScope)
        .environment(\.focusNamespace, focusScope)
        #endif
        .themeColors(PlatformSide.allCases.map { $0.colors(appearance, dark: dark($0)) }, side: side.preview)
        .environment(\.delosOverVideoColors, videoColors.overVideo)
        .environment(\.delosPassageColors, videoColors)
        .environment(playStation)
        .environment(side)
        #if DELOS_XBOX
        .environment(xbox)
        #endif
        .environment(statusBarEdges)
        .environment(\.networkWarning, device.networkProblem.map { NetworkWarning(problem: $0, cellularName: device.cellularName) })
        // The PlayStation tab's settings button and its console circles' Connect
        // "Which console?" first (#180): the card goes, then the chosen model's settings open
        .environment(\.openPlayStationSettings) { [navigator, layers] in
            layers.openPsModel { ps5 in go { navigator.push(.playStationSettings(ps5: ps5), focus: ConsoleSettings.firstRow) } }
        }
        .environment(\.playStationLauncher, NavigatorPlayStationLauncher(navigator: navigator))
        #if DELOS_XBOX
        .environment(\.xboxLauncher, NavigatorXboxLauncher(navigator: navigator))
        #endif
        .environment(\.reducedMotion, systemReduceMotion || appearance.reducedMotion)
        // Settings → Appearance → Edge blur, off in Low Power Mode and with reduced motion (`LocalEdgeBlur`, ShellHost.kt:100)
        .environment(\.edgeBlur, actions.interfaceTest.off == .glass ? 0
            : EdgeDissolve.sigma(appearance.edgeBlur, lowPower: lowPower, reducedMotion: systemReduceMotion || appearance.reducedMotion))
        .environment(\.glassFlat, actions.interfaceTest.off == .glass)
        // Nothing moves over a stream's video but what the stream itself needs
        .environment(\.focusWaves, !streamOnScreen && FocusWaves.move(reduced: systemReduceMotion || appearance.reducedMotion, light: LightLook.on, lowPower: lowPower) ? waves : nil)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .environment(\.shellArtCover, artCover)
        .background {
            OwnReads {
                Color.clear.onChange(of: sideMenu != nil || actions.connection.portal != nil || actions.interfaceTest.off == .artwork, initial: true) { _, now in
                    artCover.covers = now
                }
            }
            .accessibilityHidden(true)
        }
        // Material You colors leave the game's colors out, as on Android
        .environment(\.matchGameColors, appearance.matchGameColors && !colors.materialYou)
        .environment(\.heroLook, HeroLook(appearance))
        .onChange(of: systemReduceMotion || appearance.reducedMotion, initial: true) { _, now in
            actions.connection.reducedMotion = now
            actions.interfaceTest.reducedMotion = now
            router.reducedMotion = now
        }
        .erased()
        .windowTheme(colors, streaming: streamOnScreen)
        .onChange(of: profiles.current?.id) { _, id in
            appearance = id.map { appearances.load(profile: $0) } ?? Appearance()
            navigator.forgetResting()
        }
        .onChange(of: appearance, initial: true) { _, now in
            feedback?.soundsEnabled = now.sounds
            feedback?.hapticsEnabled = now.haptics
            actions.interfaceTest.appearance = now
        }
        #if os(macOS)
        // Discord's status follows the library, the stream on screen and the profile's row (DELOS-private#9)
        .onChange(of: discordPresence, initial: true) { _, now in DiscordPresenceFollower.shared.follow(now) }
        #endif
        .onAppear {
            device.start()
            // A crash, hang or unclean exit of the last run: one card offers the report, once per problem
            ProblemOffers.shared.detect()
        }
        .erased()
        // "Skip the start screen": straight into the default PC, once, when DELOS opens
        .task { await actions.skipStartIfChosen() }
        // Links from outside the app (`art://`), once there is a profile: the first launch keeps them until then
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { note in
            guard scenePhase == .active, shellInFront, (note.object as? GCController)?.extendedGamepad != nil else { return }
            feedback?.play(.padConnect)
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { note in
            guard scenePhase == .active, shellInFront, (note.object as? GCController)?.extendedGamepad != nil else { return }
            feedback?.play(.padDisconnect)
        }
        .onChange(of: navigator.current) { old, next in
            if old.isStream, !next.isStream { feedback?.play(.streamEnd) }
        }
        .onChange(of: links.pending, initial: true) { openLink() }
        .onChange(of: profiles.isFirstRun) { openLink() }
        .onChange(of: navigator.current.isTutorial) { openLink() }
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(StreamEdgeGestures.hidesHomeIndicator(streaming: !shellInFront, kind: ControllerGlyphs.shared.kind) ? .hidden : .automatic)
        #endif
        #if os(tvOS)
        // Menu is back (at the start screen the system's Home), Play/Pause the focused item's context menu; the
        // directions and select are the system focus engine's, a swipe or a direction also reaches `route`. A controller's
        // X is also reported as Play/Pause: that copy is dropped, X is already `.options` (MenuInput.playPause)
        .onExitCommand(perform: router.handlesExit || actions.interfaceTest.running ? { router.press(.back, repeatCount: 0, fromRemote: true) } : nil)
        .onPlayPauseCommand {
            let route: @MainActor () -> Void = { router.press(.options, repeatCount: 0, fromRemote: true) }
            if let input { input.playPause(route) } else { route() }
        }
        .onMoveCommand { router.routeMove($0) }
        #endif
        .erased()
        .onAppear(perform: startInput)
        // A start that has not run this benchmark revision yet (an update that changed DELOS Pearl or DELOS Tide, or the first
        // start with the device benchmark) opens on it at once (owner, 2026-12-14). Otherwise DELOS Pearl's and DELOS Tide's GPU
        // benchmark measures the profiles' sizes in the background once the start has settled (owner, 2026-12-13; Shell.kt:356-370),
        // so Settings shows their result at once. Apple TV offers DELOS Pearl and DELOS Tide, so it gets the device benchmark too;
        // the background benchmark stays off there
        .task { await startSettled() }
        .task(id: tunnelAhead) {
            guard tunnelAhead, (try? await Task.sleep(for: .seconds(LaunchLook.tunnelAheadSeconds))) != nil else { return }
            TunnelRenderer.shared.prepare(LaunchTunnels().next())
        }
        .onChange(of: scenePhase) { _, now in if now == .background { TunnelRenderer.shared.restSoon() } }
        .background { SettingsAhead(router: router) }
        #if DEBUG
        .task {
            var due = ContinuousClock.now
            for step in DemoHarness.script {
                // The film's moves keep their beat: each wait counts from when the one before was due
                due = (DemoFilm.on ? due : .now) + .seconds(step.wait)
                try? await Task.sleep(until: due)
                if step.command == "toast-undo" {
                    toasts.show(L("profile_deleted", "Player"), icon: Symbols.delete, action: ToastAction(label: L("profile_undo")) {})
                    continue
                }
                #if DELOS_XBOX_CLOUD
                if step.command == "gamepass" { navigator.push(.xboxCloud, focus: XboxCloudOpening.first); continue }
                #endif
                if step.command == "interface-test" {
                    actions.interfaceTest.start()
                    continue
                }
                if DemoHarness.input(step.command) || DemoHarness.frames(step.command) || DemoHarness.bodies(step.command) { continue }
                await DemoHarness.waitForTarget(navigator: navigator, actions: actions)
                if DemoHarness.streamMenu(step.command, navigator: navigator, router: router) { continue }
                if await DemoHarness.sideDrag(step.command, router: router) { continue }
                if await DemoHarness.fling(step.command) { continue }
                if await DemoHarness.duo(step.command) { continue }
                if await DemoHarness.secondaryClick(step.command, router: router) { continue }
                if DemoHarness.tap(step.command, navigator: navigator, router: router) { continue }
                if DemoHarness.hover(step.command) { continue }
                if await DemoHarness.hold(step.command, router: router) { continue }
                if let command = DemoHarness.command(step.command) {
                    #if canImport(UIKit)
                    // The frame log's trace says when each command went (the long frames of a tab switch after its R1)
                    OverviewFrameLog.shared.mark(step.command)
                    #endif
                    router.route(command, repeatCount: 0, fromX: step.command == "x")
                }
            }
        }
        #endif
        // The keys that scroll or move the system focus (arrows, Space, Page, Home, End, Tab) are the interface's alone; the
        // letters, Tab and the brackets are a text field's while it is typed in
        .ownsMenuKeys(typing: navigator.isEditingText)
        .onChange(of: navigator.isEditingText) { _, now in input?.typing = now }
        // A touch or the pointer changes the kind of input the hints and the back arrow are drawn for; the pointer's right
        // click and its look over the items go to the router
        .tracksInputKind(router: router)
        // The Mac's wheel scrolls every scroll view smoothly (``WheelSpring``)
        .smoothWheelScrolling(reduced: systemReduceMotion || appearance.reducedMotion)
        // An "up" of a key may never come after the app lost the keyboard
        .onChange(of: scenePhase, initial: true) { _, now in
            if now != .active {
                input?.forgetDown()
                actions.interfaceTest.stop("the app left the screen")
            }
            if now == .active { introPlayback.resume() } else { introPlayback.pause() }
            // A process the system ends while the app is in front is an unclean exit (Apple TV's only signal of one)
            CrashReporter.setForeground(now == .active)
            DiagLog.i("Scene", "The app is \(now == .active ? "in front" : now == .inactive ? "inactive" : "in the background")")
        }
    }

    /// At start (Shell.kt:356-370): the device benchmark at once when it is due, else the background benchmark once the start
    /// has settled (``GpuFitRunner/prewarmDelay``); nothing while the device benchmark is shown.
    private func startSettled() async {
        if navigator.current.offersDeviceBenchmark, !profiles.isFirstRun, ShellActions.deviceBenchmarkDue {
            go { navigator.push(.deviceBenchmark) }
            return
        }
        if navigator.current == .deviceBenchmark { return }
        #if DEBUG
        // Nothing else may use the GPU beside it
        if TunnelBenchmark.asked { return }
        #endif
        try? await Task.sleep(for: GpuFitRunner.prewarmDelay)
        guard !Task.isCancelled else { return }
        #if !os(tvOS)
        await GpuFitRunner.shared.prewarm()
        #endif
    }

    /// Brings the layout of [next] in, by the movement between the two.
    private func glide(to next: Duo, from shown: Duo) {
        // The stream's picture fills the new display at once
        let path = shellInFront || shown.window == next.window ? DuoMotion.path(from: shown, to: next) : nil
        // A fade still on its way would bring its own layout after this one
        endDuoFade()
        guard let path else {
            DuoMotion.current = nil
            DuoTravel.shared.end()
            return duo = next
        }
        guard systemReduceMotion || appearance.reducedMotion else {
            DuoMotion.current = path.animation
            DuoTravel.shared.begin(path)
            return withAnimation(path.animation) { duo = next }
        }
        // Reduced motion: nothing travels. The picture fades out, changes and fades in
        DuoMotion.current = nil
        duoFade = Task {
            withAnimation(.easeOut(duration: Motion.exit / 2000)) { duoFaded = true }
            try? await Task.sleep(for: .milliseconds(Motion.exit / 2))
            guard !Task.isCancelled else { return }
            duo = next
            withAnimation(.easeOut(duration: Motion.fade / 1000)) { duoFaded = false }
        }
    }

    private func endDuoHold() {
        duoHold?.cancel()
        duoHold = nil
    }

    private func endDuoFade() {
        duoFade?.cancel()
        duoFade = nil
        duoFaded = false
    }

    private var shellInFront: Bool { !navigator.current.isStream }

    /// The sounds, and the controllers' and keyboards' commands (on tvOS only the ones the system has no event for).
    private func startInput() {
        guard input == nil else { return }
        ControllerGlyphs.shared.start()
        let feedback = Feedback()
        feedback.soundsEnabled = appearance.sounds
        feedback.hapticsEnabled = appearance.haptics
        self.feedback = feedback
        layers.feedback = feedback
        router.feedback = feedback
        router.textEntry = textEntry
        textEntry.available = true
        textEntry.systemKeyboard = { [streamSettings, profiles] in
            streamSettings.load(profile: profiles.current?.id ?? "").bool(.systemTextKeyboard)
        }
        #if os(macOS)
        textEntry.onlyKeyboard = true
        textEntry.clipboard = { NSPasteboard.general.string(forType: .string) }
        #elseif os(iOS)
        textEntry.clipboard = { UIPasteboard.general.string }
        #endif
        actions.interfaceTest.router = router
        toasts.feedback = feedback
        toasts.soundsAllowed = { [navigator] in
            switch navigator.current {
            case let screen where screen.isStream: false
            default: true
            }
        }
        router.stepQuickSetting = { id, direction in quickStep(id, by: direction) }
        router.sideStats = { sideHeader.stats }
        router.problemCard = { [navigator, layers, actions, weak router] in
            !actions.interfaceTest.running && ProblemOffers.shared.shown(
                screen: navigator.current, layerOpen: layers.isOpen, sideMenu: router?.sideMenu != nil, portal: actions.connection.portal != nil)
                ? ProblemOffers.shared.focus : nil
        }
        router.dismissProblem = { ProblemOffers.shared.dismiss() }
        #if os(tvOS)
        let input = MenuInput(only: MenuInput.tvCommands) { command, repeatCount in router.press(command, repeatCount: repeatCount) }
        #else
        let input = MenuInput { command, repeatCount in router.press(command, repeatCount: repeatCount) }
        #endif
        input.typing = navigator.isEditingText
        input.capturePadKey = { [weak textEntry] key, down in
            guard let state = textEntry?.state, state.isOpen else { return false }
            let now = TextKeyboardLayer.now
            switch key {
            case .up, .down, .left, .right:
                state.padDirection(key, down: down, now: now)
                return true
            default:
                let button: TextInputState.Button = switch key {
                case .accept: .accept
                case .back: .back
                case .space: .space
                case .shift: .shift
                case .previous: .cursorLeft
                case .next: .cursorRight
                case .accent: .accent
                case .done: .done
                default: preconditionFailure("Direction handled above")
                }
                return state.onButton(button, down: down, now: now)
            }
        }
        input.capturePadStick = { [weak textEntry] x, y in
            guard let state = textEntry?.state, state.isOpen else { return false }
            state.padStick(x: x, y: y, now: TextKeyboardLayer.now)
            return true
        }
        router.input = input
        input.start()
        self.input = input
        // A controller whose Home button the system keeps: the notice, once per launch, on the interface or over a stream
        let homeNotice = HomeButtonNotice(toasts: toasts)
        homeNotice.start()
        self.homeNotice = homeNotice
        #if os(iOS)
        // A Razer Kishi on an iPad whose driver is off: the notice, once per launch, on the interface or over a stream
        let kishiNotice = KishiDriverNotice(toasts: toasts)
        kishiNotice.start()
        self.kishiNotice = kishiNotice
        #endif
        navigator.cancelRepeats = { [weak input] in input?.cancelRepeats() }
        navigator.screenChanged = { DuoDevice.shared.screenChanged() }
    }

    #if DELOS_XBOX
    private func xboxStream(_ target: XboxTarget, _ name: String) -> ConsoleStreamTarget {
        #if DEBUG
        if XboxStreamDemo.on { return XboxStreamDemo.target(target, name: name) }
        #endif
        return .xbox(target, name: name)
    }
    #endif

    /// iPhone Duo's rail with the values of [bar].
    private func rail(_ bar: TopBar) -> some View {
        DuoRail(bar: bar, actions: railActions, menu: navigator.current.hasSideMenu) { router.openSideMenu() }
    }

    #if DELOS_XBOX
    @ViewBuilder private func xboxScreen(_ entry: Navigator.Entry) -> some View {
        switch entry.screen {
        case .xbox(let step): XboxPages(step: step, focus: entry.focus, actions: actions)
        case .xboxSettings:
            if let xbox { XboxSettingsScreen(focus: entry.focus, xbox: xbox, actions: actions, profileID: profiles.current?.id ?? "", appearance: $appearance) }
        case .xboxStream(let id, let name):
            let (target, settings) = streamRoute.console(for: entry.focus, hostID: "xbox-\(id)", actions: actions) { xboxStream(.read(id), name) }
            StreamScreen(hostID: "xbox-\(id)", appID: 0, profileID: nil, settings: settings, console: target)
                .modifier(PlayStationPassage(result: navigator.chrome.streamResult, side: .xbox))
        #if DELOS_XBOX_CLOUD
        case .xboxCloud:
            if let xbox { XboxCloudScreen(world: xbox, focus: entry.focus, actions: actions, appearance: appearance) }
        #endif
        default: EmptyView()
        }
    }
    #endif

    /// The screen of [entry]. In groups, each a function of its own whose type ends there: one function with all of them has room for the views of every
    /// case at once, whichever shows, which took 200 KB of the main thread's stack (``SwiftUI/View/erased()``, `tools/stack-sweep.sh`).
    @ViewBuilder private func screen(_ entry: Navigator.Entry) -> some View {
        switch entry.screen {
        case .boot, .createProfile, .start, .profile, .devices, .pair, .pin, .pairCode, .home, .artwork, .appSettings: mainScreen(entry).erased()
        case .stream, .playStationStream: streamScreen(entry).erased()
        case .playStationSettings, .playStationInternetSignIn, .playStationPair, .settings, .oscPreview, .streamMenuPreview, .debugInfo, .hapticsTrial, .phoneKey, .reportCode, .tutorial,
             .deviceBenchmark, .deviceDetails: pageScreen(entry).erased()
        #if DELOS_XBOX
        case .xbox, .xboxSettings, .xboxStream: xboxScreen(entry).erased()
        #endif
        #if DELOS_XBOX_CLOUD
        case .xboxCloud: xboxScreen(entry).erased()
        #endif
        }
    }

    @ViewBuilder private func mainScreen(_ entry: Navigator.Entry) -> some View {
        switch entry.screen {
        case .boot:
            WelcomeIntro(
                focus: entry.focus, appearance: appearance, playback: introPlayback,
                onBegin: {
                    go {
                        if profiles.isFirstRun { navigator.push(.createProfile(editing: false), focus: CreateProfileScreen.avatarID(0)) }
                        else if navigator.canGoBack { navigator.back() }
                        else { navigator.reset(to: .start, focus: actions.startFocus()) }
                    }
                    openLink()
                    Task { await actions.skipStartIfChosen() }
                },
                onSkip: profiles.isFirstRun ? bootSkip : nil)
        case .createProfile(let editing):
            CreateProfileScreen(
                editing: editing, initial: editing ? profiles.current : nil, focus: entry.focus, actions: actions
            ) { name, avatar in
                actions.profileDone(editing: editing, name: name, avatar: avatar)
            }
        case .start:
            StartScreen(
                focus: entry.focus, profile: profiles.current, defaultPC: profiles.startup.defaultPC, actions: actions,
                onPC: { host in actions.connect(host.id) },
                onPair: { go { navigator.push(.pair, focus: PairPCScreen.firstFocus(hosts.hosts)) } },
                playStation: playStation, side: side
            )
        case .profile:
            if let profile = profiles.current {
                ProfileScreen(
                    profile: profile, count: profiles.profiles.all.count, focus: entry.focus, actions: actions,
                    onChangeAvatar: {
                        go { navigator.push(.createProfile(editing: true), focus: CreateProfileScreen.avatarID(Avatar.of(profile.avatar).index)) }
                    },
                    onAdd: { go { navigator.push(.createProfile(editing: false), focus: CreateProfileScreen.avatarID(0)) } }
                )
            }
        case .devices:
            DevicesScreen(
                focus: entry.focus, activeID: actions.libraryHostID, actions: actions,
                onPair: { go { navigator.push(.pair, focus: PairPCScreen.firstFocus(hosts.hosts)) } })
        case .pair:
            PairPCScreen(
                focus: entry.focus,
                onHost: { host in host.pin != nil ? actions.connect(host.id) : go { navigator.push(.pin(hostID: host.id), focus: "cancel") } },
                onCode: { host in actions.pairWithCode(hostID: host.id) },
                onAddress: { addByAddress() }
            )
        case .pin(let hostID):
            pinScreen(hostID: hostID, code: nil, entry: entry)
        case .pairCode(let hostID, let code):
            pinScreen(hostID: hostID, code: code, entry: entry)
        case .home(let hostID):
            LibraryProgress(artwork: actions.artwork, metadata: metadata) { progress in
                KeptScreen(covered: entry.id != ObjectIdentifier(navigator.focus), filling: progress != nil) {
                    HomeScreen(hostID: hostID, focus: entry.focus, actions: actions).steady()
                }
                .steady()
            }
        case .artwork(let hostID, let appID):
            if let app = hosts.apps[hostID]?.first(where: { $0.id == appID }) {
                ArtworkScreen(hostID: hostID, app: app, focus: entry.focus, navigator: navigator, actions: actions)
            }
        case .appSettings(let hostID, let appID):
            if let app = hosts.apps[hostID]?.first(where: { $0.id == appID }) {
                GameSettingsScreen(
                    hostID: hostID, app: app, focus: entry.focus, navigator: navigator, actions: actions, profileID: profiles.current?.id ?? "")
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func streamScreen(_ entry: Navigator.Entry) -> some View {
        switch entry.screen {
        case .stream(let hostID, let appID):
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "DelosDemo"), UserDefaults.standard.string(forKey: "DelosScreen") == "stats" {
                StatisticsHealthPreview()
            } else if DemoHarness.on, UserDefaults.standard.string(forKey: "DelosScreen") == "tunnel" {
                TunnelPreview()
            } else if TunnelBenchmark.asked {
                TunnelBenchmark { navigator.reset(to: .start, focus: actions.startFocus()) }
            } else if DemoHarness.on, UserDefaults.standard.string(forKey: "DelosScreen") == "tidedock" {
                PlayStationMenuDemo(focus: entry.focus, variant: .pc).overVideoColors()
            } else if UserDefaults.standard.bool(forKey: "DelosPlayStationDemo"), UserDefaults.standard.bool(forKey: "DelosPlayStationDock") {
                let colors = UserDefaults.standard.bool(forKey: "DelosCameraDemo") ? DelosColors(palette: .delos, dark: true) : .playStation(dark: true)
                PlayStationMenuDemo(focus: entry.focus).environment(\.delosColors, colors).environment(\.delosOverVideoColors, colors.overVideo)
            } else {
            StreamScreen(
                hostID: hostID, appID: appID, profileID: profiles.current?.id, settings: actions.streamSettings(hostID: hostID, appID: appID),
                keepSettings: { actions.keepStreamSettings(hostID: hostID, appID: appID, $0) })
            }
            #else
            StreamScreen(
                hostID: hostID, appID: appID, profileID: profiles.current?.id, settings: actions.streamSettings(hostID: hostID, appID: appID),
                keepSettings: { actions.keepStreamSettings(hostID: hostID, appID: appID, $0) })
            #endif
        case .playStationStream(let consoleID):
            // The console's settings store and the stream's target once per stream (a store made with every drawing of the
            // root took most of the main thread during a stream)
            if case let (target, settings)? = streamRoute.playStation(for: entry.focus, make: {
                playStation.store.consoles.first(where: { $0.id == consoleID }).flatMap { record in
                    PlayStationStreamTarget.make(record: record, store: playStation.store,
                                                 settings: PlayStationSettings(ps5: PlayStationConsoleIcon.isPS5(record)))
                }.map { ($0, actions.streamSettings(hostID: "ps-\(consoleID)", appID: 0)) }
            }) {
                StreamScreen(
                    hostID: "ps-\(consoleID)", appID: 0, profileID: nil,
                    settings: settings,
                    playStation: target)
                .modifier(PlayStationPassage(result: navigator.chrome.streamResult))
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func pageScreen(_ entry: Navigator.Entry) -> some View {
        switch entry.screen {
        case .playStationSettings(let ps5):
            PlayStationSettingsScreen(ps5: ps5, focus: entry.focus, actions: actions, profileID: profiles.current?.id ?? "", appearance: $appearance)
                .playStationColors()
        case .playStationInternetSignIn:
            PlayStationInternetSignInScreen(focus: entry.focus, actions: actions) { go { _ = navigator.back() } }
                .environment(playStation)
                .playStationColors()
        case .playStationPair:
            PlayStationAddScreen(focus: entry.focus, actions: actions) { go { _ = navigator.back() } }
                .environment(playStation)
                .playStationColors()
        case .settings:
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "DelosPlayStationDemo") {
                    PlayStationSettingsScreen(ps5: true, focus: entry.focus, actions: actions, profileID: profiles.current?.id ?? "", appearance: $appearance)
                        .playStationColors().background(DelosColors.playStation(dark: appearance.showsDark).bg.color)
            } else {
                settings(entry)
            }
            #else
            settings(entry)
            #endif
        case .oscPreview:
            OnScreenControlsPreview(
                profileID: profiles.current?.id ?? "",
                onBack: { feedback?.play(.back); go { navigator.back() } })
        case .streamMenuPreview:
            if let model = actions.interfaceTest.streamMenu { StreamMenuPreview(focus: entry.focus, model: model, navigator: navigator) }
        case .debugInfo, .hapticsTrial:
            DebugInfoScreen(
                profileID: profiles.current?.id ?? "", focus: entry.focus, navigator: navigator, feedback: feedback, actions: actions,
                trial: entry.screen == .hapticsTrial ? feedback.map { HapticsTrial(feedback: $0) } : nil)
        case .phoneKey:
            PhoneKeyScreen(focus: entry.focus, artwork: actions.artwork, toasts: toasts, onBack: { go { navigator.back() } })
        case .reportCode(let code):
            ReportCodeScreen(code: code, focus: entry.focus, onBack: { go { navigator.back() } })
        case .tutorial(let run):
            TutorialScreen(run: run, focus: entry.focus, actions: actions, appearance: appearance, playback: introPlayback)
        case .deviceBenchmark:
            DeviceBenchmarkScreen(focus: entry.focus, navigator: navigator, actions: actions)
        case .deviceDetails:
            DeviceDetailsScreen(focus: entry.focus, onOk: { feedback?.play(.back); go { navigator.back() } })
        default: EmptyView()
        }
    }

    private func settings(_ entry: Navigator.Entry) -> some View {
        KeptScreen(covered: entry.id != ObjectIdentifier(navigator.focus), ahead: navigator.resting?.focus === entry.focus) {
            SettingsScreen(
                profileID: profiles.current?.id ?? "", appearance: $appearance, focus: entry.focus, navigator: navigator,
                feedback: feedback, actions: actions, tab: settingsTab)
        }
        .steady()
    }

    private func pinScreen(hostID: String, code: OneTimeCode?, entry: Navigator.Entry) -> some View {
        PinScreen(
            hostID: hostID, code: code, focus: entry.focus, feedback: feedback,
            onPaired: { actions.connect(hostID) },
            onFailed: { message in
                feedback?.play(.error)
                toasts.show(message, icon: Symbols.error)
                go { _ = navigator.back() }
            },
            onCancel: {
                feedback?.play(.back)
                go { _ = navigator.back() }
            }
            )
    }

    /// The problem card shows (`offerShown`): on the start and home screens with nothing over them.
    private var offerShown: Bool {
        !actions.interfaceTest.running && ProblemOffers.shared.shown(screen: navigator.current, layerOpen: layers.isOpen, sideMenu: sideMenu != nil, portal: actions.connection.portal != nil)
    }

    /// The library's game background shows behind the library only (``Screen/showsGameBackground``).
    private var showsLibrary: Bool { navigator.current.showsGameBackground }

    /// The library's row of covers is on the screen (the hint bar centres itself below it).
    private var showsLibraryRow: Bool {
        if case .home = navigator.current { true } else { false }
    }

    /// The library's filter sheet is open. The Artwork screen's sheet is part of that screen, under the bar, as on Android.
    private var librarySheetOpen: Bool { (showsLibraryRow || navigator.current.isXboxCloud) && navigator.chrome.sheetOpen }

    /// The button hints of the screen, layer and side menu in front (``ShellHints``).
    private var hints: [Hint] {
        var layer: ShellHints.Layer?
        switch layers.layer {
        case .context?: layer = .context(root: layers.menuPath.isEmpty)
        case .dialog?, .psModel?: layer = .dialog
        // The recording of the stream menu's buttons keeps the screen's hints, as Android's capture layer does
        case .buttonCapture?, nil: break
        }
        let focus = layers.isOpen ? layers.focus : navigator.focus
        return ShellHints.hints(ShellHints.Context(
            screen: navigator.current, layer: layer, sideMenu: sideMenu != nil,
            sideMenuAdjustable: ShellHints.adjustable(sideMenu.flatMap { side in QuickSettings.rows(appearance).first { $0.id == side.focused as? String } }),
            sideMenuSelects: ownSideMenu?.rows.contains { $0.id == sideMenu?.focused as? String } == true,
            portalCancellable: actions.connection.portal.map(\.cancellable), canGoBack: navigator.canGoBack,
            hasContextMenu: focus.focusedHasMenu, focused: focus.focused as? String, screenHints: navigator.screenHints))
    }

    /// The library's note on the hint bar: how many apps the PC has, of how many while a filter is on (the home screen with
    /// nothing open; not under the game overview).
    private var libraryNote: String? {
        guard case .home(let hostID) = navigator.current, !layers.isOpen, sideMenu == nil, !navigator.screenHints.overview, !navigator.chrome.viewer,
              let apps = hosts.apps[hostID], let host = hosts.hosts.first(where: { $0.id == hostID }) else { return nil }
        let filters = metadata.enabled ? actions.libraryFilters.filters(hostID: hostID) : MetadataFilters()
        guard filters.active else { return ShellHints.libraryNote(apps: apps.count, pc: host.name) }
        let listed = actions.libraryOrder(hostID: hostID, apps: apps)
        let shown = LibraryFilter.apply(filters, to: listed) { metadata.data(for: $0) }.count
        return LibraryFilter.filteredNote(shown: shown, total: listed.count, pc: host.name)
    }

    /// The cloud's page has a line with a mark.
    private var noteMark: CloudNote? {
        #if DELOS_XBOX_CLOUD
        navigator.current.isXboxCloud && !layers.isOpen ? navigator.screenHints.cloud?.note : nil
        #else
        nil
        #endif
    }

    /// The top navigation of the screen [entry] shows, if it has one.
    private func navigation(_ entry: Navigator.Entry) -> TopBar.Navigation? {
        guard entry.screen.showsNavigation else { return nil }
        let buttons = TopNav.buttons(
            current: entry.screen,
            onSettings: { go { openSettings(from: entry.screen) } },
            onProfile: { go { navigator.openFromNavigation(.profile, focus: "change-avatar") } },
            onDevices: {
                go {
                    // The cloud's page belongs to no PC: the devices are the start screen's
                    if entry.screen.isXboxCloud { navigator.toStart() } else { navigator.openFromNavigation(.devices, focus: actions.devicesFocus()) }
                }
            })
        return TopBar.Navigation(buttons: buttons, focus: entry.focus)
    }

    private func openSettings(from screen: Screen) {
        #if DELOS_XBOX
        if screen.isXboxCloud { return navigator.push(.xboxSettings, focus: XboxSettings.firstRow) }
        #endif
        navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
    }

    /// "Skip to home" on the boot screen: only when PCs are paired already.
    private var bootSkip: (@MainActor () -> Void)? {
        guard !hosts.paired.isEmpty else { return nil }
        return { actions.skipBoot() }
    }

    /// The PC whose library is open below the current screen, for the status bar's pill and the side menu.
    private var connectedHost: HostRecord? {
        for entry in navigator.stack.reversed() {
            if case .home(let hostID) = entry.screen, let host = hosts.host(hostID) { return host }
        }
        return nil
    }

    private var connectedPC: (name: String, online: Bool)? {
        connectedHost.map { ($0.name, $0.reachability == .online) }
    }

    /// What the side menu's header says: the profile and the open PC, on the XBOX side its player.
    private var sideHeader: SideHeader {
        #if DELOS_XBOX
        if navigator.current == .start, side.preview == .xbox, let xbox { return XboxSideMenu.header(xbox) }
        #endif
        let host = connectedHost
        return .profile(profiles.current, pc: .pc(host?.name, host.map { .of($0, connecting: actions.connection.isActive) } ?? .offline), playtime: router.sidePlaytime)
    }

    /// The side menu's own rows of a side of the start screen that has some.
    private var ownSideMenu: SideMenu.Own? {
        #if DELOS_XBOX
        if navigator.current == .start, side.preview == .xbox, let xbox { return XboxSideMenu.content(xbox, actions) }
        #endif
        return nil
    }

    /// A quick setting of the side menu stepped (the side menu's rows): applied at once and kept with the current
    /// profile's appearance. False when nothing changed.
    private func quickStep(_ id: String, by direction: Int) -> Bool {
        if let own = ownSideMenu, own.rows.contains(where: { $0.id == id }) {
            // Its rows run something: left and right have no value to step
            guard direction > 0 else { return false }
            router.closeSideMenu(sound: nil)
            own.run(id)
            return true
        }
        if id == SideMenu.hiddenID {
            actions.hiding.showHidden.toggle()
            return true
        }
        guard let profile = profiles.current?.id, let next = QuickSettings.step(id, by: direction, from: appearance) else { return false }
        appearance = next
        appearances.save(next, profile: profile)
        return true
    }

    /// The link waiting in the inbox, handled once a profile exists (`Shell.kt`'s link effect).
    private func openLink() {
        guard !profiles.isFirstRun, navigator.current != .boot, !navigator.current.isTutorial, links.pending != nil, let link = links.take() else { return }
        actions.interfaceTest.stop("a link was opened")
        actions.openLink(link)
    }

    /// "Enter address" on the pairing screen (`addByAddress` of DELOS for Android): a dialog for the address.
    private func addByAddress() {
        layers.openDialog(DialogSpec(
            title: L("devices_address_title"), note: L("devices_address_note"),
            fields: [DialogField(icon: Symbols.mapPin, placeholder: "192.168.1.20", maxLength: 64, address: true)],
            confirm: L("devices_address_action")
        ) { [actions] in actions.addAndPair($0[0]) })
    }
}

/// The screen under the side menu or a dialog blurs (``LayerBackdropBlur``). This, ``LevelWaves`` and the next read what is open in the root's place: read in its
/// body, every menu drew the whole interface again as it opened and closed.
private struct ShellLevelBlur: ViewModifier {
    let router: ShellRouter
    let layers: Layers

    func body(content: Content) -> some View {
        content.modifier(LayerBackdropBlur(active: router.sideMenu != nil || layers.blursScreen, progress: router.sideDrag.engaged ? router.sideDrag.progress : nil))
    }
}

private struct HiddenUnderLevel: ViewModifier {
    let hidden: () -> Bool

    func body(content: Content) -> some View {
        content.opacity(hidden() ? 0 : 1).animation(.easeOut(duration: Motion.fade / 1000), value: hidden())
    }
}

/// A view of its own for a part that reads what changes often: the change draws [content] again, not the view it stands in.
struct OwnReads<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Changes the screen with the shared screen transition (`.screen` of the prototype: a fade with a slight zoom).
@MainActor func go(_ change: () -> Void) {
    // MotionKit.kt:618–625: only the screen transition supplies animation.
    withTransaction(Transaction(animation: nil), change)
}
