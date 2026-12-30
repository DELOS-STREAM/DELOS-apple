import DelosData
import DelosInput
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// What a lesson page shows and has been done on it (`TutorialScreen.kt · LessonState`): its step, success, wrong presses, Continue,
/// and the scene's layers.
@MainActor
@Observable
final class LessonState {
    var step = 0
    var success = false
    var wrong = 0
    var continueShown = false
    /// The game's menu is open (the Back lesson starts with it open).
    var menu: Bool
    var info = false
    var launching = false
    var stream = false
    var picked: BarItem?
    /// The small iPhone Duo's movement: a page that is laid out anew for another pose goes on with it.
    @ObservationIgnored let phone = DuoMarkClock()
    /// A row of the Back lesson's menu was chosen: the menu closes, and that is a wrong press, not the lesson.
    @ObservationIgnored var pickedRow = false

    init(menu: Bool) { self.menu = menu }
}

/// The lesson's element on its stage, wired to the real input (`TutorialScreen.kt · LessonScene`).
struct TutorialLessonScene: View {
    let lesson: LessonId
    let goal: StepGoal
    let input: TutorialInput
    let state: LessonState
    let focus: FocusModel
    let complete: @MainActor () -> Void
    let openStream: @MainActor () -> Void
    let wrong: @MainActor () -> Void
    let openMenu: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        switch lesson {
        case .open, .book, .clamshell:
            if let pose = lesson.pose { TutorialDuoPhone(pose: pose, done: state.success, clock: state.phone) }
        case .move, .back, .info:
            TutorialCovers(lesson: lesson, goal: goal, input: input, state: state, focus: focus, complete: complete, openMenu: openMenu)
        case .stream:
            DuoSurface { TutorialGameScreen(label: state.stream || state.success ? "" : L("tutorial_game")) {
                ZStack {
                    if state.stream || state.success {
                        TutorialDock(focus: nil) { _ in }
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } }
            .duoTravel("game", pair: "stage")
            // A swipe up from the bottom band of the frame, as the stream's own (`bottomSwipe`: up more than sideways, from the bottom
            // 28 %, past 12 % of the frame)
            .modifier(TutorialDrag(enabled: input == .touch, minimumDistance: 10, ended: { drag in
                let up = -drag.translation.height
                if drag.start.y > drag.size.height * 0.72, up > drag.size.height * 0.12, up > abs(drag.translation.width), !state.success {
                    openStream()
                }
            }))
            .animation(Motion.out(560), value: state.stream || state.success)
        case .leave:
            DuoSurface { TutorialGameScreen(label: "") {
                ZStack {
                    TutorialDock(focus: focus) { item in
                        state.picked = item
                        switch item {
                        case .disconnect: complete()
                        case .quit: break
                        default: wrong()
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    if let picked = state.picked, picked == .disconnect || picked == .quit {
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
            } }
            .duoTravel("game", pair: "stage")
            .animation(Motion.out(Motion.fade), value: state.picked)
        }
    }
}

/// The small iPhone Duo in the middle of its lit stage, showing the movement the player is asked for (``DuoPoseMarkLoop``): as large as the whole
/// movement has room for.
private struct TutorialDuoPhone: View {
    let pose: DuoPose
    let done: Bool
    let clock: DuoMarkClock
    @Environment(\.stage) private var stage

    var body: some View {
        GeometryReader { proxy in
            let extent = DuoMark(pose).extent, margin = 2 * stage.px(Self.margin)
            let scale = max(min((proxy.size.width - margin) / extent.width, (proxy.size.height - margin) / extent.height), 0)
            DuoPoseMarkLoop(pose, done: done, clock: clock)
                .frame(width: DuoMark.box.width * scale, height: DuoMark.box.height * scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    /// Around it to the stage's edges, stage px.
    static let margin = 48.0
}

/// Covers at Home's look (placeholder art, the real focus ring, glow and scale), wired to the lesson's step (`CoverRow`): another
/// cover focused (Move; a swipe or a tap on another cover for a finger), the focused one started (Pick: A, Return, a click, a second
/// tap), the menu closed (Back, in ``TutorialScreen``), Game info (Down, a pull, the wheel) and the options (the menu buttons, a long
/// press, a right click).
struct TutorialCovers: View {
    let lesson: LessonId
    let goal: StepGoal
    let input: TutorialInput
    let state: LessonState
    let focus: FocusModel
    let complete: @MainActor () -> Void
    let openMenu: @MainActor () -> Void
    @State private var pull = 0.0
    @State private var drag = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.lessonFit) private var fit

    static let hues = [205.0, 265, 320, 20, 150]
    /// The demo covers' size: a fraction of Home's full-size cover (Android `TutorialCovers.ROW`).
    nonisolated static let row = 0.78
    /// The covers scale to the lit stage with their focus reach around them (LessonFit, L7).
    private var scale: Double { Self.row * fit.elementScale }
    private var tile: Double { HomeCompact.tile * scale }
    private var height: Double { HomeCompact.coverHeight * scale }
    private var gap: Double { HomeCompact.coverGap * scale }
    /// The Move lesson scrolls through all of them; a lesson about one game shows three, centred.
    private var scrolling: Bool { lesson == .move }

    static func id(_ i: Int) -> String { "cover-\(i)" }
    static func start(_ lesson: LessonId) -> Int { lesson == .move ? 0 : 1 }

    var body: some View {
        let count = scrolling ? Self.hues.count : 3
        let selected = (0..<count).first { focus.isFocused(Self.id($0)) } ?? Self.start(lesson)
        ZStack {
            // The covers lie over the stage without widening it: the row scrolls inside, cut at the stage's edges
            Color.clear
                // 90 above and below with the try pill at the element's own size, else the focus reach (TutorialScreen.kt:690)
                .frame(height: stage.px(height + 2 * (fit.pill && fit.layout != .c && fit.elementScale >= 1 ? 90 : LessonSize.reach)))
                .overlay(alignment: scrolling ? .leading : .center) {
                    HStack(spacing: stage.px(gap)) {
                        ForEach(0..<count, id: \.self) { i in cover(i, selected: selected) }
                    }
                    .fixedSize()
                    .offset(x: scrolling ? stage.px(rowShift(selected)) + drag : 0)
                    .padding(.leading, scrolling ? stage.px(70) : 0)
                }
                .frame(maxWidth: .infinity)
                .duoBand("covers", trailing: .none)
                .clipShape(RowEdge(open: DuoTravel.shared.travelling))
            .contentShape(Rectangle())
            // A finger scrolling the row moves on as a step to another cover does
            .modifier(TutorialDrag(enabled: scrolling && input == .touch, minimumDistance: 10, simultaneous: true, changed: { d in
                drag = min(d.translation.width, 0)
            }, ended: { _ in
                if drag < -stage.px(90), goal == .focusMove { complete() }
                withAnimation(Motion.out(Motion.focus)) { drag = 0 }
            }, cancelled: { withAnimation(Motion.out(Motion.focus)) { drag = 0 } }))
            .animation(Motion.out(Motion.focus), value: selected)
            // Game info: the overview's opening lines rise over the row, then go again for the next step
            if state.info {
                TutorialInfoCard().duoTravel("info-card", pair: "stage", anchor: .center).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if state.launching {
                TutorialChip(icon: Symbols.playArrow, text: L("tutorial_starting"), tint: colors.accentText)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, stage.px(20))
            }
        }
        .animation(Motion.out(520), value: state.info)
        .task(id: state.info) {
            guard state.info else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { state.info = false }
        }
        .onChange(of: selected) { old, now in
            if old != now, goal == .focusMove { complete() }
        }
    }

    /// The row moves so the focused game stays in view, one cover from the left edge.
    private func rowShift(_ selected: Int) -> Double { -Double(max(selected - 1, 0)) * (tile + gap) }

    /// Game info opens where Down, a pull or the wheel asks for it in its step.
    private func openInfo() {
        guard goal == .info, !state.success else { return }
        state.info = true
        complete()
    }

    private func border(_ part: FocusBorder.Part, _ focused: Bool) -> FocusBorder {
        FocusBorder(corner: stage.px(26 * scale + 8), band: 4, shown: focused, scale: HomeCompact.focusScale, part: part)
    }

    private func cover(_ i: Int, selected: Int) -> some View {
        // A long press opens the options only in their step (`LocalContextMenuOpener`)
        let infoChip = goal == .info && !state.success
        var longPress: (@MainActor () -> ContextMenu?)?
        if goal == .options && !state.success {
            let open = openMenu
            longPress = { @MainActor () -> ContextMenu? in
                open()
                return nil
            }
        }
        return FocusItem(
            id: Self.id(i), model: focus,
            menu: longPress,
            action: {
                if goal == .select && i == selected && !state.success {
                    state.launching = true
                    complete()
                }
            }
        ) { focused in
            ZStack(alignment: .bottom) {
                PlaceholderArt(tutorialCover: Self.hues[i], scale: scale, title: !(focused && infoChip))
                // The "Game info" chip sits on the focused cover's lower edge, as on Home: the title is not drawn under it
                if focused && infoChip {
                    GameInfoHint(kind: ControllerGlyphs.shared.kind, onOpen: { openInfo() })
                        .duoKeepsSize()
                        .padding(.bottom, stage.px(22 * scale / Self.row))
                }
            }
            .frame(width: stage.px(tile), height: stage.px(height))
            .clipShape(RoundedRectangle(cornerRadius: stage.px(26 * scale), style: .continuous))
            .overlay { border(.under, focused).padding(-stage.px(8)) }
            .softShadow(color: focused ? colors.glow.color : .clear, radius: stage.px(30))
            .overlay { border(.metal, focused).padding(-stage.px(8)) }
            .scaleEffect((focused ? HomeCompact.focusScale : 1) * (state.launching && i == selected ? 1.08 : 1))
            .offset(y: i == selected && goal == .info ? pull : 0)
            .animation(Motion.spring(Motion.focus), value: focused)
            .duoTravel(Self.id(i), size: scale, pair: "stage")
        }
        .focusingOnFirstTap()
        #if os(tvOS)
        // The Siri Remote's Down (a click or a swipe, the simulator's virtual remote too) goes to the focus engine, which has nothing
        // below the cover; the router forwards only Left and Right, so Down never reached the lesson (owner, 2026-12-16). Down on the
        // cover is Game info in its step, as a controller's Down is (TutorialScreen.handle)
        .onMoveCommand { direction in
            if direction == .down { openInfo() }
        }
        #endif
        // A finger pulls Game info up from the cover, as on Home
        .modifier(TutorialDrag(enabled: goal == .info && input == .touch, minimumDistance: 10, simultaneous: true, changed: { d in
            pull = min(d.translation.height, 0) * 0.5
        }, ended: { d in
            if d.translation.height < -stage.px(120) { openInfo() }
            withAnimation(Motion.out(Motion.focus)) { pull = 0 }
        }, cancelled: { withAnimation(Motion.out(Motion.focus)) { pull = 0 } }))
        #if os(iOS)
        // The mouse wheel or a trackpad's scroll down opens Game info, as on Home
        .onScrollWheelDown { openInfo() }
        #endif
    }
}

/// The cover row's own edges; [open]: its covers travel between two of iPhone Duo's layouts, and the lit stage alone cuts them.
private struct RowEdge: Shape {
    let open: Bool
    nonisolated func path(in rect: CGRect) -> Path { Path(open ? rect.insetBy(dx: -4000, dy: -4000) : rect) }
}

/// The game's menu of the tutorial, as the library has it (`ContextMenu` of the tutorial): Start, Artwork, Settings, Hide.
@MainActor func tutorialGameMenu(_ pick: @escaping @MainActor () -> Void) -> ContextMenu {
    ContextMenu(title: L("tutorial_game"), items: [
        MenuItem(icon: Symbols.playArrow, label: L("shell_hint_start"), action: pick),
        MenuItem(icon: Symbols.image, label: L("tutorial_menu_artwork"), action: pick),
        MenuItem(icon: Symbols.tune, label: L("tutorial_menu_settings"), action: pick),
        MenuItem(icon: Symbols.visibilityOff, label: L("tutorial_menu_hide"), action: pick),
    ], header: MenuHeader(status: L("tutorial_menu_status")))
}

/// The overview's head in small (`InfoCard`): eyebrow, the title, playtime and two tags.
private struct TutorialInfoCard: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(30), style: .continuous)
        VStack(alignment: .leading, spacing: stage.px(18)) {
            Text(L("overview_game_info").uppercased())
                .font(DelosFonts.figtree(stage.tpx(15), .bold)).tracking(stage.tpx(15) * 0.16)
                .foregroundStyle(colors.accentText.color)
            Text(L("tutorial_game")).font(DelosFonts.unbounded(stage.tpx(44), .bold)).foregroundStyle(colors.text.color)
            Text(L("tutorial_info_played")).font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
            HStack(spacing: stage.px(12)) {
                tag(Symbols.sportsEsports, L("tutorial_info_tag_adventure"))
                tag(Symbols.image, L("tutorial_info_tag_media"))
            }
        }
        .padding(stage.px(36))
        .frame(width: stage.px(640), alignment: .leading)
        .background(GlassShape(shape, tint: colors.surface2, role: .panel))
        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
    }

    private func tag(_ icon: String, _ text: String) -> some View {
        HStack(spacing: stage.px(8)) {
            SymbolView(symbol: icon, size: 24, color: colors.text2)
            Text(text).font(DelosFonts.figtree(stage.tpx(22), .medium)).foregroundStyle(colors.text2.color)
        }
        .padding(.horizontal, stage.px(16))
        .padding(.vertical, stage.px(8))
        // A tag on the card's glass is a plain tint, never glass in glass (G1)
        .background(Capsule().fill(colors.surface3.color))
    }
}

/// The stream menu's dock (its real tiles, `DockTile`), scaled to the game frame's width and standing on its bottom edge
/// (`ScaledDock`). With [focus] its tiles are choices and the focus starts on Disconnect.
private struct TutorialDock: View {
    let focus: FocusModel?
    let onPick: @MainActor (BarItem) -> Void
    @Environment(\.stage) private var stage

    private static let items = BarItem.allCases.filter { $0 != .brightness && $0 != .touch }
    private typealias D = StreamDockLayout

    static func id(_ item: BarItem) -> String { "dock-\(item.rawValue)" }

    var body: some View {
        let natural = Double(Self.items.count) * D.tile + Double(Self.items.count - 1) * D.gap + 2 * 56
        GeometryReader { proxy in
            let scale = min(proxy.size.width / stage.px(natural), 1)
            HStack(spacing: stage.px(D.gap)) {
                // The labels on one line where the neighbours leave room, else two (DockLabels, Android TutorialScreen.kt `ScaledDock`)
                let fits = DockLabels.fits(Self.items.map { Self.spec($0).label }, stage: stage)
                ForEach(Array(Self.items.enumerated()), id: \.offset) { i, item in tile(item, index: i, labelFit: fits[i]) }
            }
            .padding(.bottom, stage.px(D.labelGap + stage.textStagePx(D.labelSize) + 30))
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
            FocusItem(id: Self.id(item), model: focus, action: { onPick(item) }) { focused in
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
        case .touch: DockTile.Spec(icon: Symbols.delosGeranos, label: L("stream_menu_tile_touch"))
        case .more: DockTile.Spec(icon: Symbols.moreHoriz, label: L("stream_menu_tile_more"))
        case .disconnect: DockTile.Spec(icon: Symbols.logout, label: L("stream_menu_tile_disconnect"))
        case .quit: DockTile.Spec(icon: Symbols.powerSettingsNew, label: L("stream_menu_tile_quit"))
        }
    }
}

/// The focus id of the Leave lesson's first tile (Disconnect).
let tutorialDisconnectID = "dock-\(BarItem.disconnect.rawValue)"

/// A finger's drag for the touch lessons; Apple TV has no touch screen (and no `DragGesture`), so there it does nothing.
struct TutorialDrag: ViewModifier {
    struct Drag {
        let start: CGPoint
        let location: CGPoint
        let translation: CGSize
        /// The size of the view the drag is on.
        var size: CGSize = .zero
    }

    let enabled: Bool
    let minimumDistance: CGFloat
    var simultaneous = false
    var changed: @MainActor (Drag) -> Void = { _ in }
    let ended: @MainActor (Drag) -> Void
    var cancelled: @MainActor () -> Void = {}
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .sureDrag(minimumDistance: minimumDistance, simultaneous: simultaneous, including: enabled ? .all : .subviews, onChanged: {
                changed(Drag(start: $0.startLocation, location: $0.location, translation: $0.translation, size: size))
            }, onEnded: {
                ended(Drag(start: $0.startLocation, location: $0.location, translation: $0.translation, size: size))
            }, onCancelled: { _ in cancelled() })
        #endif
    }
}

#if os(iOS)
extension View {
    /// The mouse wheel or a trackpad's two-finger scroll down over the view (``CoverScrollRecognizer``): [action], the tutorial's Game
    /// info, as Home's wheel opens it.
    func onScrollWheelDown(_ action: @escaping @MainActor () -> Void) -> some View {
        gesture(TutorialScrollDown(action: action))
    }
}

/// A scroll of the wheel or the trackpad down past 40 points (never fingers on the screen).
private struct TutorialScrollDown: UIGestureRecognizerRepresentable {
    let action: @MainActor () -> Void

    func makeUIGestureRecognizer(context: Context) -> CoverScrollRecognizer { CoverScrollRecognizer() }

    func handleUIGestureRecognizerAction(_ recognizer: CoverScrollRecognizer, context: Context) {
        guard recognizer.state == .changed, recognizer.translation(in: recognizer.view).y < -40 else { return }
        recognizer.state = .ended
        action()
    }
}
#endif

extension PlaceholderArt {
    /// A demo cover's placeholder art, its title set as Home's covers set theirs at [scale] (``CoverTitle``): it breaks only
    /// between words (Android `TutorialScreen.kt · TutorialCover`); [title] false leaves it out (the Game info chip is there).
    init(tutorialCover hue: Double, scale: Double, title: Bool = true) {
        let fit = CoverTitle.of(scale)
        self.init(whole: CoverTitle.whole(scale, wide: false), wholeGlyph: scale, hue: hue, hue2: hue + 40, icon: Symbols.sportsEsports, title: title ? L("tutorial_game") : nil,
                  titleSize: fit.size, titleInset: fit.inset, titleBottom: fit.bottom, titleFit: fit.fit)
    }
}
