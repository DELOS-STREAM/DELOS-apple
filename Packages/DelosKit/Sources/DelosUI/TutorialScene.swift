import DelosData
import DelosInput
import SwiftUI

/// The lesson's element on its stage, wired to the real input (`LessonScene`, `TutorialScreen.kt:411`).
struct TutorialScene: View {
    let lesson: Tutorial.Lesson
    let flow: TutorialFlow
    let focus: FocusModel
    let actions: ShellActions
    let backGameBar: Bool
    let complete: @MainActor () -> Void
    let step: @MainActor (Int) -> Void
    @State private var windowsBack: Bool?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.lessonFit) private var lessonFit

    var body: some View {
        switch lesson.scene {
        case .windowsBack: windowsBackScene
        case .row, .cover: TutorialCovers(lesson: lesson, flow: flow, focus: focus, complete: complete)
        case .side: sideScene
        case .switchTabs: switchScene
        case .nav:
            TopNav(buttons: [
                NavButton(id: "nav-settings", icon: Symbols.settings, label: L("shell_nav_settings"), current: flow.success) { complete() },
                NavButton(id: "nav-profile", icon: Symbols.accountCircle, label: L("shell_nav_profile"), current: false) { complete() },
                NavButton(id: "nav-devices", icon: Symbols.devices, label: L("shell_nav_devices"), current: false) { complete() },
            ], focus: focus)
            .scaleEffect(1.7)
        case .stream: streamScene
        case .hold: holdScene
        case .leave: leaveScene
        case .trackpad:
            TutorialPanel {
                FocusItem(id: "trackpad", model: focus, clickCue: nil, action: { step(1) }) { focused in
                    let modes = TutorialScreen.mouseModes.map { L($0) }
                    SettingRowView(row: SettingRow(id: "trackpad", tab: .controls, section: "", icon: Symbols.touchApp,
                                                   label: L("stream_menu_row_touchscreen_mode"),
                                                   value: .choice(label: modes[flow.mode], options: modes, selected: flow.mode), help: ""),
                                   focused: focused, onStep: { step($0) })
                }
            }
        case .osc:
            TutorialPanel {
                FocusItem(id: "osc", model: focus, clickCue: .toggle, action: toggleOSC) { focused in
                    SettingRowView(row: SettingRow(id: "osc", tab: .controls, section: "", icon: Symbols.sportsEsports,
                                                   label: L("stream_menu_row_onscreen_controls"), value: .toggle(flow.osc), help: ""),
                                   focused: focused, onStep: { _ in toggleOSC() })
                }
            }
        case .psButtons: PsButtonRows(press: flow.ps, complete: complete)
        case .psTouch: psTouchScene
        }
    }

    private func toggleOSC() {
        flow.osc.toggle()
        if flow.osc { complete() }
    }

    // MARK: Windows Back

    /// The real Back for Game Bar and Task View setting of the current profile, and Continue (`rememberBackGameBarValue`).
    private var windowsBackScene: some View {
        let on = windowsBack ?? backGameBar
        return VStack(spacing: stage.px(24)) {
            FocusItem(id: "windows-back", model: focus, clickCue: .toggle, action: toggleWindowsBack) { focused in
                SettingRowView(row: SettingRow(id: "windows-back", tab: .controls, section: "", icon: Symbols.desktopWindows,
                                               label: L("settings_back_game_bar_title"), value: .toggle(on), help: "",
                                               note: L("settings_back_game_bar_description")),
                               focused: focused, onStep: { _ in toggleWindowsBack() })
            }
            FocusItem(id: "windows-back-continue", model: focus, action: { complete() }) { focused in
                SettingRowView(row: SettingRow(id: "windows-back-continue", tab: .controls, section: "", icon: Symbols.checkCircle,
                                               label: L("tutorial_windows_back_continue"), value: .action(label: nil), help: ""),
                               focused: focused)
            }
        }
        .padding(.horizontal, stage.px(40))
        .frame(maxWidth: stage.px(1100))
    }

    private func toggleWindowsBack() {
        let profile = actions.profiles.current?.id ?? ""
        var settings = actions.streams.load(profile: profile)
        let on = !settings.bool(.backGameBar)
        settings.set(.backGameBar, .bool(on))
        actions.streams.save(settings, profile: profile)
        windowsBack = on
        complete()
    }

    // MARK: Side menu

    private var sideScene: some View {
        Color.clear
            .overlay {
                HStack(spacing: stage.px(30)) {
                    ForEach(Array(TutorialCovers.hues.prefix(4).enumerated()), id: \.offset) { _, hue in
                        PlaceholderArt(tutorialCover: hue, scale: TutorialCovers.strip)
                            .frame(width: stage.px(HomeCompact.tile * TutorialCovers.strip), height: stage.px(HomeCompact.coverHeight * TutorialCovers.strip))
                            .clipShape(RoundedRectangle(cornerRadius: stage.px(18), style: .continuous))
                    }
                }
                .fixedSize()
            }
            .clipped()
            .opacity(flow.side ? 0.5 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // The left-edge swipe of the start screen and the library (`edgeSwipe`): from the stage's left band, past 40 % of the
        // menu's width it opens
        .modifier(TutorialDrag(enabled: lesson == .edge, minimumDistance: 8, changed: { drag in
            guard drag.start.x < stage.px(160), !flow.side else { return }
            flow.sideDrag = min(max(drag.translation.width / stage.px(SideMenu.width), 0), 1)
        }, ended: { _ in
            if flow.sideDrag > 0.4 { flow.side = true; complete() }
            flow.sideDrag = 0
        }))
    }

    // MARK: PC and PlayStation

    private var switchScene: some View {
        HStack(spacing: stage.px(12)) {
            worldTab(Symbols.desktopWindows, L("ps_mode_pc"), selected: !flow.success)
            worldTab(Symbols.playstationMark, L("ps_mode_playstation"), selected: flow.success)
        }
        .padding(stage.px(10))
        .background(GlassShape(Capsule(), tint: colors.surface2))
        .scaleEffect(1.4)
        .animation(Motion.spring(Motion.focus), value: flow.success)
    }

    private func worldTab(_ icon: String, _ label: String, selected: Bool) -> some View {
        HStack(spacing: stage.px(12)) {
            SymbolView(symbol: icon, size: 30, color: selected ? colors.onAccent : colors.text2, filled: selected)
            Text(label).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle((selected ? colors.onAccent : colors.text2).color)
        }
        .padding(.horizontal, stage.px(26))
        .frame(height: stage.px(64))
        .background(Capsule().fill(selected ? colors.accent.color : .clear))
    }

    // MARK: The stream

    private var gameLabel: String { flow.stream || flow.success ? "" : L("tutorial_game") }

    private var streamScene: some View {
        TutorialGameScreen(label: gameLabel) {
            if flow.stream || flow.success {
                TutorialDock(focus: nil) { _ in }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // A swipe up from the bottom band of the frame, as the stream's own (`bottomSwipe`: up more than sideways)
        .modifier(TutorialDrag(enabled: lesson == .streamTouch, minimumDistance: 10, ended: { drag in
            let up = -drag.translation.height
            if drag.start.y > stage.px(400), up > stage.px(80), up > abs(drag.translation.width), !flow.success {
                flow.stream = true
                complete()
            }
        }))
        .animation(Motion.out(560), value: flow.stream || flow.success)
    }

    private var holdScene: some View {
        GeometryReader { proxy in
            // Where the game frame would be lower than its least on a compact stage, the ring stands alone (the frame is only scenery;
            // Android `TutorialScreen.kt:582`)
            let frame = min(proxy.size.width - 2 * stage.px(24), proxy.size.height * 16 / 9) * 9 / 16 / stage.scale
            let ringAlone = lessonFit.layout != .today && frame < LessonSize.gameMinHeight
            if ringAlone {
                holdContent(ringAlone: true)
            } else {
                TutorialGameScreen(label: L("tutorial_game")) { holdContent(ringAlone: false) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(Motion.out(Motion.fade), value: flow.guideSent || flow.success)
    }

    private func holdContent(ringAlone: Bool) -> some View {
            ZStack {
                TimelineView(.animation(paused: flow.holdStart == nil)) { timeline in
                    let held = flow.holdStart.map { timeline.date.timeIntervalSince($0) } ?? 0
                    TutorialHoldRing(hold: flow.success ? 1 : min(held / 0.5, 1))
                }
                if flow.guideSent || flow.success {
                    TutorialChip(icon: Symbols.checkCircle, text: L("tutorial_guide_sent"), tint: tutorialGreen)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, stage.px(ringAlone ? 0 : 40))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var leaveScene: some View {
        TutorialGameScreen(label: "") {
            ZStack {
                TutorialDock(focus: focus) { item in
                    flow.picked = item
                    if item == .disconnect { complete() }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                if let picked = flow.picked {
                    Group {
                        if picked == .quit {
                            TutorialChip(icon: Symbols.powerSettingsNew, text: L("tutorial_leave_quit"), tint: colors.text)
                        } else {
                            TutorialChip(icon: Symbols.checkCircle, text: L("tutorial_leave_disconnect"), tint: tutorialGreen)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, stage.px(34))
                }
            }
        }
        .animation(Motion.out(Motion.fade), value: flow.picked)
    }

    // MARK: PlayStation touchpad

    /// The DualSense touchpad (`PsTouchpad`): fingers leave glowing trails; a touch let go completes the lesson.
    private var psTouchScene: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(40), style: .continuous)
        return ZStack {
            GlassShape(shape, tint: colors.surface2)
            Canvas { context, _ in
                for (i, point) in flow.trail.enumerated() {
                    let a = Double(i + 1) / Double(flow.trail.count)
                    let r = stage.px(10 + 18 * a)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                                 with: .color(colors.accent.opacity(0.5 * a).color))
                }
            }
            SymbolView(symbol: Symbols.padDualsenseTouchpad, size: 120, color: colors.text.opacity(0.25))
        }
        // On a compact stage the pad scales to the lit stage (LessonFit, L7; Android `TutorialScreen.kt:939`)
        .frame(maxWidth: stage.px(LessonSize.touchpad.width * lessonFit.elementScale))
        .frame(height: stage.px(LessonSize.touchpad.height * lessonFit.elementScale))
        .clipShape(shape)
        .overlay(shape.strokeBorder(colors.accent.opacity(0.4).color, lineWidth: stage.px(2)))
        .contentShape(shape)
        .padding(.horizontal, stage.px(40))
        .modifier(TutorialDrag(enabled: true, minimumDistance: 0, changed: { drag in
            if flow.trail.isEmpty || drag.translation == .zero && flow.trail.count > 1 { flow.trail = [drag.start] }
            flow.trail.append(drag.location)
            if flow.trail.count > 40 { flow.trail.removeFirst() }
        }, ended: { _ in complete() }))
    }
}

/// A handheld's buttons on a PlayStation stream (`PsButtons`, `TutorialScreen.kt:904`): Select (tap: touchpad, hold: Create) and
/// Guide (hold: PS; Android's handheld holds Back, which Apple's controllers do not report). Each row lights when its press is
/// tried (``PsButtonsPresses``, timed as the stream times it); all three complete the lesson. A finger on a row presses its button.
/// On a compact stage the rows narrow to the stage less its reach, or stand in two columns (``LessonFit/psColumns``).
struct PsButtonRows: View {
    let press: PsButtonsPresses
    let complete: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.lessonFit) private var fit

    /// The rows' sizes (stage px): one column of [rowWidth], or two columns with tighter rows (compact, LessonFit;
    /// `TutorialScreen.kt:891`).
    static let rowWidth = 780.0, rowGap = 26.0, glyph = 46.0, gridPadX = 22.0, gridPadY = 14.0, gridRowGap = 14.0
    private static let labels = ["tutorial_ps_select_tap", "tutorial_ps_select_hold", "tutorial_hold_guide_only_try"]

    /// The rows' heights with their labels measured as drawn: one column 780 wide, or two columns at their least width
    /// (`psButtonsNeed`, `TutorialScreen.kt:537`).
    static func need(_ stage: Stage) -> SceneNeed {
        let font = DelosFonts.figtreeFont(stage.tpx(27), weight: 500)
        let icons = (30.0 + 54.0) * stage.textScale
        let labels = Self.labels.map { L($0) }
        func row(_ width: Double, padX: Double, padY: Double, gap: Double) -> [Double] {
            labels.map { label in
                let text = max(width - 2 * padX - glyph - 3 * gap - icons, 1 / stage.scale)
                let h = Double(DelosFonts.height(label, font, width: CGFloat(text * stage.scale))) / stage.scale
                return max(glyph, 54 * stage.textScale, h) + 2 * padY
            }
        }
        let one = row(rowWidth, padX: 30, padY: 22, gap: 22)
        let grid = row(LessonSize.psColumnMin, padX: gridPadX, padY: gridPadY, gap: gridRowGap)
        return LessonSize.psRows(rowsHeight: one.reduce(0, +) + 2 * rowGap, gridHeight: max(grid[0], grid[1]) + LessonSize.psGridGap + grid[2])
    }

    var body: some View {
        GeometryReader { proxy in
            let room = proxy.size.width / stage.scale - 2 * LessonSize.reach
            Group {
                if fit.psColumns == 2 {
                    let column = (min(LessonSize.psGridMax, room) - LessonSize.psGridGap) / 2
                    VStack(spacing: stage.px(LessonSize.psGridGap)) {
                        HStack(spacing: stage.px(LessonSize.psGridGap)) {
                            row(0, .touchpad, column, grid: true)
                            row(1, .create, column, grid: true)
                        }
                        row(2, .ps, column, grid: true)
                    }
                } else {
                    let width = fit.layout == .today ? Self.rowWidth : min(Self.rowWidth, room)
                    VStack(spacing: stage.px(Self.rowGap)) {
                        row(0, .touchpad, width, grid: false)
                        row(1, .create, width, grid: false)
                        row(2, .ps, width, grid: false)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // A held button is Create or PS once the hold time passes, while it is still down
        .task(id: press.selectSince) { await tick(press.selectSince) }
        .task(id: press.guideSince) { await tick(press.guideSince) }
        .onChange(of: press.done) { _, done in if done { complete() } }
    }

    private func tick(_ since: Double?) async {
        guard let since else { return }
        try? await Task.sleep(for: .milliseconds(max(since + tutorialHoldMs - tutorialNow(), 0)))
        if !Task.isCancelled { press.tick(tutorialNow()) }
    }

    private func row(_ index: Int, _ standIn: PsStandIn, _ width: Double, grid: Bool) -> some View {
        let lit = press.tried.contains(standIn)
        let select = standIn != .ps
        let shape = RoundedRectangle(cornerRadius: stage.px(26), style: .continuous)
        let result = switch standIn {
        case .touchpad: Symbols.padDualsenseTouchpad
        case .create: Symbols.padDualsenseCreate
        case .ps: Symbols.padDualsensePs
        }
        return HStack(spacing: stage.px(grid ? Self.gridRowGap : 22)) {
            TutorialGlyph(glyph: select ? .menuLeft : .guide, size: Self.glyph)
            Text(L(Self.labels[index]))
                .font(DelosFonts.figtree(stage.tpx(27), .medium))
                .foregroundStyle(colors.text.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            SymbolView(symbol: Symbols.arrowForward, size: 30, color: colors.text3)
            SymbolView(symbol: result, size: 54, color: lit ? tutorialGreen : colors.accent)
        }
        .padding(.horizontal, stage.px(grid ? Self.gridPadX : 30))
        .padding(.vertical, stage.px(grid ? Self.gridPadY : 22))
        .frame(width: stage.px(width))
        .background { GlassShape(shape, tint: colors.surface2) }
        .clipShape(shape)
        .overlay(shape.strokeBorder((lit ? tutorialGreen : colors.line).color, lineWidth: stage.px(1.5)))
        .contentShape(shape)
        // A finger on a row presses its button, down while the finger is (a tap of Guide goes nowhere; `fingerPress`)
        .modifier(TutorialDrag(enabled: true, minimumDistance: 0, changed: { _ in press.down(select: select, at: tutorialNow()) },
                               ended: { _ in press.up(select: select, at: tutorialNow()) }))
    }
}

/// Covers at the library's look (placeholder art and the real focus), wired per lesson (`CoverRow`).
struct TutorialCovers: View {
    let lesson: Tutorial.Lesson
    let flow: TutorialFlow
    let focus: FocusModel
    let complete: @MainActor () -> Void
    @State private var pull = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.lessonFit) private var fit

    static let hues = [205.0, 265, 320, 20, 150]
    /// The demo covers' sizes: [row] the lessons' cover row, [strip] the small strip behind the menus; fractions of Home's
    /// full-size cover (Android `TutorialScreen.kt · TutorialCovers`).
    nonisolated static let row = 0.78, strip = 0.62
    /// On a compact stage the covers scale to the lit stage with their focus reach around them (LessonFit, L7; Android
    /// `TutorialScreen.kt:649`).
    private var scale: Double { Self.row * fit.elementScale }
    private var tile: Double { HomeCompact.tile * scale }
    private var height: Double { HomeCompact.coverHeight * scale }
    private var gap: Double { HomeCompact.coverGap * scale }
    private var row: Bool { lesson.scene == .row }
    private var opens: Bool { lesson == .info || lesson == .pull }

    var body: some View {
        let count = row ? Self.hues.count : 3
        let selected = (0..<count).first { focus.isFocused("cover-\($0)") } ?? (row ? 0 : 1)
        ZStack {
            // The covers lie over the stage without widening it: the row scrolls inside, cut at the stage's edges
            Color.clear
                                // Today 90 above and below; the reach on a compact layout (Android `TutorialScreen.kt:671`)
                .frame(height: stage.px(height + 2 * (fit.layout == .today ? 90 : LessonSize.reach)))
                .overlay(alignment: row ? .leading : .center) {
                    HStack(spacing: stage.px(gap)) {
                        ForEach(0..<count, id: \.self) { i in cover(i, selected: selected) }
                    }
                    .fixedSize()
                    .offset(x: row ? stage.px(rowShift(selected)) + flow.drag : 0)
                    .padding(.leading, row ? stage.px(70) : 0)
                }
                .frame(maxWidth: .infinity)
                .clipped()
            .contentShape(Rectangle())
            .modifier(TutorialDrag(enabled: lesson == .swipe, minimumDistance: 10, simultaneous: true, changed: { drag in
                flow.drag = min(drag.translation.width, 0)
            }, ended: { _ in
                if flow.drag < -stage.px(90) { complete() }
                withAnimation(Motion.out(Motion.focus)) { flow.drag = 0 }
            }))
            .animation(Motion.out(Motion.focus), value: selected)
            if opens && flow.success {
                TutorialInfoCard().transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if flow.launching {
                TutorialChip(icon: Symbols.playArrow, text: L("tutorial_starting"), tint: colors.accent)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, stage.px(20))
            }
        }
        .animation(Motion.out(520), value: flow.success)
    }

    /// The row moves so the focused game stays in view, one cover from the left edge.
    private func rowShift(_ selected: Int) -> Double { -Double(max(selected - 1, 0)) * (tile + gap) }

    private func cover(_ i: Int, selected: Int) -> some View {
        let hasMenu = lesson == .back || lesson == .options || lesson == .hold
        return FocusItem(
            id: "cover-\(i)", model: focus,
            menu: hasMenu ? { menu } : nil,
            action: {
                if (lesson == .choose || lesson == .tap) && i == selected && !flow.success {
                    flow.launching = true
                    complete()
                }
            }
        ) { focused in
            ZStack(alignment: .bottom) {
                PlaceholderArt(tutorialCover: Self.hues[i], scale: scale)
                if focused && opens && !flow.success {
                    GameInfoHint(kind: ControllerGlyphs.shared.kind, onOpen: { complete() })
                }
            }
            .frame(width: stage.px(tile), height: stage.px(height))
            .clipShape(RoundedRectangle(cornerRadius: stage.px(26 * scale), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: stage.px(26 * scale + 6), style: .continuous)
                .inset(by: -stage.px(6)).stroke(colors.accent.color, lineWidth: stage.px(4)).opacity(focused ? 1 : 0))
            .shadow(color: focused ? colors.glow.color : .clear, radius: stage.px(30))
            .scaleEffect((focused ? HomeCompact.focusScale : 1) * (flow.launching && i == selected ? 1.08 : 1))
            .offset(y: i == selected && lesson == .pull ? pull : 0)
            .animation(Motion.spring(Motion.focus), value: focused)
        }
        .modifier(TutorialDrag(enabled: lesson == .pull, minimumDistance: 10, simultaneous: true, changed: { drag in
            pull = min(drag.translation.height, 0) * 0.5
        }, ended: { drag in
            if drag.translation.height < -stage.px(120) && !flow.success { complete() }
            withAnimation(Motion.out(Motion.focus)) { pull = 0 }
        }))
    }

    /// The game's menu as the library has it (`ContextMenu` of the tutorial).
    private var menu: ContextMenu {
        ContextMenu(title: L("tutorial_game"), items: [
            MenuItem(icon: Symbols.playArrow, label: L("shell_hint_start")),
            MenuItem(icon: Symbols.image, label: L("tutorial_menu_artwork")),
            MenuItem(icon: Symbols.tune, label: L("tutorial_menu_settings")),
            MenuItem(icon: Symbols.visibilityOff, label: L("tutorial_menu_hide")),
        ], header: MenuHeader(status: L("tutorial_menu_status")))
    }
}

/// The overview's head in small (`InfoCard`): eyebrow, the title, playtime and two tags.
private struct TutorialInfoCard: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(30), style: .continuous)
        VStack(alignment: .leading, spacing: stage.px(18)) {
            TutorialKicker(text: L("tutorial_info_title"))
            Text(L("tutorial_game")).font(DelosFonts.unbounded(stage.tpx(44), .bold)).foregroundStyle(colors.text.color)
            Text(L("tutorial_info_played")).font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
            HStack(spacing: stage.px(12)) {
                tag(Symbols.sportsEsports, L("tutorial_info_tag_adventure"))
                tag(Symbols.image, L("tutorial_info_tag_media"))
            }
        }
        .padding(stage.px(36))
        .frame(width: stage.px(640), alignment: .leading)
        .background(GlassShape(shape, tint: colors.surface2))
        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
    }

    private func tag(_ icon: String, _ text: String) -> some View {
        HStack(spacing: stage.px(8)) {
            SymbolView(symbol: icon, size: 24, color: colors.text2)
            Text(text).font(DelosFonts.figtree(stage.tpx(22), .medium)).foregroundStyle(colors.text2.color)
        }
        .padding(.horizontal, stage.px(16))
        .padding(.vertical, stage.px(8))
        .background(GlassShape(Capsule(), tint: colors.surface3))
    }
}

/// The stream menu's dock (its real tiles, `DockTile`), scaled to the game frame's width and standing on its bottom edge
/// (`ScaledDock`). With [focus] its tiles are choices and the focus starts on Disconnect.
private struct TutorialDock: View {
    let focus: FocusModel?
    let onPick: @MainActor (BarItem) -> Void
    @Environment(\.stage) private var stage

    private static let items = BarItem.allCases.filter { $0 != .brightness }
    private typealias D = StreamDockLayout

    var body: some View {
        let natural = Double(Self.items.count) * D.tile + Double(Self.items.count - 1) * D.gap + 2 * 56
        GeometryReader { proxy in
            let scale = min(proxy.size.width / stage.px(natural), 1)
            HStack(spacing: stage.px(D.gap)) {
                // The labels on one line where the neighbours leave room, else two (DockLabels, Android TutorialScreen.kt `ScaledDock`)
                let fits = DockLabels.fits(Self.items.map { Self.spec($0).label }, stage: stage)
                ForEach(Array(Self.items.enumerated()), id: \.offset) { i, item in tile(item, index: i, labelFit: fits[i]) }
            }
            .padding(.bottom, stage.px(D.labelGap + D.labelSize + 30))
            .fixedSize()
            .scaleEffect(scale, anchor: .bottom)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .frame(height: stage.px(300))
        .padding(.bottom, stage.px(18))
    }

    @ViewBuilder private func tile(_ item: BarItem, index: Int, labelFit: DockLabelFit) -> some View {
        let spec = Self.spec(item)
        if let focus {
            FocusItem(id: "dock-\(item.rawValue)", model: focus, action: { onPick(item) }) { focused in
                DockTile(spec: spec, labelFit: labelFit, focused: focused, index: index, count: Self.items.count, t: 10_000, exitT: 0, dimmed: false,
                         labelsHidden: false)
            }
        } else {
            DockTile(spec: spec, labelFit: labelFit, focused: false, index: index, count: Self.items.count, t: 10_000, exitT: 0, dimmed: false,
                     labelsHidden: false)
        }
    }

    private static func spec(_ item: BarItem) -> DockTile.Spec {
        switch item {
        case .resume: DockTile.Spec(icon: Symbols.resume, label: L("stream_menu_tile_resume"))
        case .keyboard: DockTile.Spec(icon: Symbols.keyboard, label: L("stream_menu_tile_keyboard"))
        case .overlay: DockTile.Spec(icon: Symbols.overlay, label: L("stream_menu_tile_overlay"))
        case .brightness: DockTile.Spec(icon: Symbols.brightnessMedium, label: L("stream_menu_tile_brightness"))
        case .bitrate: DockTile.Spec(icon: Symbols.networkCheck, label: L("stream_menu_tile_bitrate"))
        case .upscaler: DockTile.Spec(icon: Symbols.delosPearl, label: L("stream_menu_tile_upscaler"))
        case .frameGeneration: DockTile.Spec(icon: Symbols.delosTide, label: L("stream_menu_tile_frame_gen"))
        case .more: DockTile.Spec(icon: Symbols.moreHoriz, label: L("stream_menu_tile_more"))
        case .disconnect: DockTile.Spec(icon: Symbols.logout, label: L("stream_menu_tile_disconnect"))
        case .quit: DockTile.Spec(icon: Symbols.powerSettingsNew, label: L("stream_menu_tile_quit"))
        }
    }
}

/// A finger's drag for the touch lessons; Apple TV has no touch screen (and no `DragGesture`), so there it does nothing.
private struct TutorialDrag: ViewModifier {
    struct Drag {
        let start: CGPoint
        let location: CGPoint
        let translation: CGSize
    }

    let enabled: Bool
    let minimumDistance: CGFloat
    var simultaneous = false
    var changed: @MainActor (Drag) -> Void = { _ in }
    let ended: @MainActor (Drag) -> Void

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        let gesture = DragGesture(minimumDistance: minimumDistance)
            .onChanged { changed(Drag(start: $0.startLocation, location: $0.location, translation: $0.translation)) }
            .onEnded { ended(Drag(start: $0.startLocation, location: $0.location, translation: $0.translation)) }
        if simultaneous {
            content.simultaneousGesture(enabled ? gesture : nil)
        } else {
            content.gesture(enabled ? gesture : nil)
        }
        #endif
    }
}

extension PlaceholderArt {
    /// A demo cover's placeholder art, its title set as Home's covers set theirs at [scale] (``CoverTitle``): it breaks only
    /// between words (Android `TutorialScreen.kt · TutorialCover`).
    init(tutorialCover hue: Double, scale: Double) {
        let title = CoverTitle.of(scale)
        self.init(hue: hue, hue2: hue + 40, icon: Symbols.sportsEsports, title: L("tutorial_game"),
                  titleSize: title.size, titleInset: title.inset, titleBottom: title.bottom, titleFit: title.fit)
    }
}
