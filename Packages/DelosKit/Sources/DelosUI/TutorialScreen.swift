import CoreText
import DelosData
import DelosInput
import GameController
import Observation
import SwiftUI

/// How long a Guide press must last to be Guide (`HOLD_MS`, ``GuideTapHold/holdMilliseconds``).
private let tutorialHold = 0.5

/// What one page's scene shows and what the layers above it share with the commands (`SceneState`, `TutorialScreen.kt:309`).
@MainActor
@Observable
final class TutorialFlow {
    var touch: Bool
    var index = 0
    var forward = true
    var success = false
    var side = false
    var sideDrag = 0.0
    var stream = false
    var guideSent = false
    var holdStart: Date?
    var launching = false
    var picked: BarItem?
    var mode = 0
    var osc = false
    var drag = 0.0
    var trail: [CGPoint] = []
    /// The PlayStation buttons lesson's presses (Android `SceneState.ps`).
    var ps = PsButtonsPresses()
    var pages: [Tutorial.Page]
    /// Each page gets its own token: a delayed step of a page left meanwhile does nothing.
    var token = 0

    init(touch: Bool, pages: @escaping (Bool) -> [Tutorial.Page]) {
        self.touch = touch
        self.pages = pages(touch)
        makePages = pages
    }

    @ObservationIgnored private let makePages: (Bool) -> [Tutorial.Page]

    var page: Tutorial.Page { pages[min(max(index, 0), pages.count - 1)] }
    var lesson: Tutorial.Lesson? { if case .learn(let lesson) = page { lesson } else { nil } }

    func pick(touch: Bool) {
        self.touch = touch
        pages = makePages(touch)
        go(pages.firstIndex { if case .opening = $0 { true } else { false } } ?? 0)
    }

    func go(_ to: Int) {
        forward = to > index
        index = min(max(to, 0), pages.count - 1)
        token += 1
        success = false
        side = false
        sideDrag = 0
        stream = false
        guideSent = false
        holdStart = nil
        ps = PsButtonsPresses()
        launching = false
        picked = nil
        mode = 0
        osc = false
        drag = 0
        trail = []
    }
}

/// The tutorial (`TutorialScreen` of DELOS for Android, issue #35): after the intro and the profile, "How do you play?", then
/// one lesson per page with the app's real elements, each waiting for the real input, chapter cards between, and "Pair
/// your first device" at the end. Everything it changes is local except the labeled Windows Back preference.
struct TutorialScreen: View {
    let replay: Bool
    /// The first launch goes on to the device benchmark (``ShellActions/deviceBenchmarkDue``); the end page says so.
    private let benchmarkNext: Bool
    let focus: FocusModel
    let actions: ShellActions
    let appearance: Appearance
    let playback: IntroPlayback
    @State private var flow: TutorialFlow
    @State private var buttons: TutorialButtons
    @State private var introFocus = FocusModel(initial: "begin")
    @State private var owner = InputOwner()
    private let menuButtons: Set<ShortcutButton>
    private let backGameBar: Bool
    @Environment(Navigator.self) private var navigator
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    private final class InputOwner {}

    #if os(tvOS)
    static let tv = true
    #else
    static let tv = false
    #endif

    init(replay: Bool, focus: FocusModel, actions: ShellActions, appearance: Appearance, playback: IntroPlayback) {
        self.replay = replay
        benchmarkNext = !replay && ShellActions.deviceBenchmarkDue
        self.focus = focus
        self.actions = actions
        self.appearance = appearance
        self.playback = playback
        let settings = actions.streams.load(profile: actions.profiles.current?.id ?? "")
        let menuButtons = ShortcutButton.parse(settings.streamMenuButtons)
        self.menuButtons = menuButtons
        backGameBar = settings.bool(.backGameBar)
        let kind = ControllerGlyphs.shared.kind
        let remote = Self.tv && kind == .controller ? ControllerGlyphs.shared.remote : nil
        let flow = TutorialFlow(touch: kind == .touch || kind == .pointer) { touch in
            Tutorial.pages(touch: touch, replay: replay, tv: Self.tv, shortcut: !menuButtons.isEmpty, remote: remote,
                           playStationPad: ControllerGlyphs.shared.family == .dualSense || ControllerGlyphs.shared.family == .dualShock)
        }
        _flow = State(initialValue: flow)
        _buttons = State(initialValue: TutorialButtons(menuButtons: menuButtons))
        #if DEBUG
        // -DelosTutorialPage <n> opens page n (screenshots of a lesson)
        let start = UserDefaults.standard.integer(forKey: "DelosTutorialPage")
        if start > 0 { flow.go(start) }
        #endif
    }

    private var feedback: Feedback? { actions.feedback }

    var body: some View {
        ZStack {
            page(flow.index)
                .id(flow.index)
                .transition(.pageSlide(forward: { [flow] in flow.forward }, reduced: reduced))
            if flow.side || flow.sideDrag > 0 { sidePanel }
            hints
        }
        .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.72), value: flow.index)
        .onAppear {
            takeInput()
            buttons.onGuide = { down in guide(down) }
            buttons.onSelect = { down in
                // A tap is the touchpad, a hold Create, as on the stream (PsButtonRows ticks the hold and completes the lesson)
                guard flow.lesson == .psButtons else { return }
                if down { flow.ps.down(select: true, at: tutorialNow()) } else { flow.ps.up(select: true, at: tutorialNow()) }
            }
            buttons.onShortcut = {
                if flow.lesson == .stream && !flow.success { flow.stream = true; complete() }
            }
            buttons.start()
            arrive()
        }
        .onDisappear {
            buttons.stop()
            navigator.releaseInput(owner)
        }
        .onChange(of: flow.index) { _, _ in
            takeInput()
            if actions.layers.isOpen { actions.layers.close() }
            arrive()
        }
        .onChange(of: actions.layers.isOpen) { was, open in
            guard !flow.success else { return }
            switch flow.lesson {
            case .options, .hold: if open { complete() }
            case .back: if was && !open { complete() }
            default: break
            }
        }
        .onChange(of: focus.focused) { _, now in
            if flow.lesson == .move, let now, now != AnyHashable("cover-0"), now.description.hasPrefix("cover") { complete() }
        }
    }

    // MARK: Flow

    private func takeInput() {
        navigator.takeInput(owner) { command in handle(command) }
    }

    private func next() { withAnimation { flow.go(flow.index + 1) } }

    private func complete() {
        guard !flow.success else { return }
        feedback?.play(.complete)
        flow.success = true
        let token = flow.token
        Task {
            try? await Task.sleep(for: .milliseconds(1600))
            if flow.token == token { next() }
        }
    }

    private func skip() {
        feedback?.play(.back)
        if flow.page == .input {
            TutorialStore.markSeen()
            withAnimation { flow.go(flow.pages.count - 1) }
        } else {
            next()
        }
    }

    private func leave() { actions.tutorialDone(replay: true) }

    /// A page arrived: its first focus, a chapter card's timer, the menu the Back lesson starts with.
    private func arrive() {
        let token = flow.token
        switch flow.page {
        case .opening:
            Task {
                try? await Task.sleep(for: .milliseconds(2600))
                if flow.token == token { next() }
            }
        case .input: place(flow.touch && !Self.tv ? "input-touch" : "input-pad")
        case .learn(let lesson):
            switch lesson.scene {
            case .row: place("cover-0")
            case .cover: place("cover-1")
            case .nav: place("nav-settings")
            case .leave: place("dock-\(BarItem.disconnect.rawValue)")
            case .trackpad: place("trackpad")
            case .osc: place("osc")
            case .windowsBack: place("windows-back")
            default: break
            }
            if lesson == .back {
                Task {
                    for _ in 0..<40 where focus.focused != AnyHashable("cover-1") { try? await Task.sleep(for: .milliseconds(50)) }
                    await focus.settled("cover-1")
                    if flow.token == token { actions.layers.openContextMenu(of: focus) }
                }
            }
        case .intro, .end: break
        }
    }

    /// Focuses [id] once its item has appeared: a page or a menu that is coming in registers its items a moment later.
    private func place(_ id: String) {
        let token = flow.token
        Task {
            for _ in 0..<40 where flow.token == token && focus.focused != AnyHashable(id) {
                focus.focus(id)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// The tutorial's own command handling (`handleKey`): true consumes the command.
    private func handle(_ command: MenuCommand) -> Bool {
        let lesson = flow.lesson
        switch command {
        case .toastAction:
            if flow.page != .intro && flow.page != .end { skip() }
            return true
        case .menu:
            // The PlayStation buttons lesson times Select itself (TutorialButtons.onSelect)
            if lesson == .psButtons { return true }
            if lesson == .side && !flow.success { flow.side = true; place("side-0"); complete() }
            return true
        case .options:
            if (lesson == .options) && !flow.success { actions.layers.openContextMenu(of: focus) }
            return true
        case .previousTab, .nextTab:
            if lesson == .switchTabs && command == .nextTab && !flow.success { complete() }
            return true
        case .previousSubTab, .nextSubTab, .mute:
            return true
        case .back:
            back()
            return true
        case .accept:
            if case .opening = flow.page { next(); return true }
            return false
        case .down:
            if lesson == .info, !flow.success, focus.focused?.description.hasPrefix("cover") == true { complete(); return true }
            return false
        case .left, .right:
            if lesson == .trackpad { step(command == .right ? 1 : -1); return true }
            return false
        case .up:
            return false
        }
    }

    /// B (`BackHandler`): closes the side menu, else one page back; at the first page a replay leaves.
    private func back() {
        if flow.side {
            flow.side = false
            feedback?.play(.back)
        } else if flow.page == .intro {
            leave()
        } else if let to = tutorialBackTarget(flow.pages, index: flow.index, replay: replay) {
            // A chapter card is skipped going back (Android `backTarget`)
            feedback?.play(.back)
            withAnimation { flow.go(to) }
        } else if replay {
            feedback?.play(.back)
            leave()
        }
    }

    /// Guide went down or up: a tap opens the stream menu, a hold of half a second is Guide.
    private func guide(_ down: Bool) {
        if flow.lesson == .psButtons {
            // A hold is the PS button (a tap of Guide does nothing here; Apple's controllers report no Back)
            if down { flow.ps.down(select: false, at: tutorialNow()) } else { flow.ps.up(select: false, at: tutorialNow()) }
            return
        }
        guard let lesson = flow.lesson, lesson == .stream || lesson == .holdGuide, !flow.success else { return }
        if down {
            let start = Date()
            flow.holdStart = start
            guard lesson == .holdGuide else { return }
            Task {
                try? await Task.sleep(for: .seconds(tutorialHold))
                if flow.holdStart == start { flow.guideSent = true; complete() }
            }
        } else {
            let held = flow.holdStart.map { Date().timeIntervalSince($0) } ?? 0
            flow.holdStart = nil
            if held < tutorialHold && lesson == .stream { flow.stream = true; complete() }
        }
    }

    private func step(_ by: Int) {
        let count = Self.mouseModes.count
        flow.mode = (flow.mode + by + count) % count
        feedback?.play(.step)
        if flow.mode == 2 || flow.mode == 3 { complete() }
    }

    static let mouseModes = ["mouse_mode_multi_touch", "mouse_mode_absolute_touch", "mouse_mode_track_pad_natural",
                             "mouse_mode_track_pad_gaming", "mouse_mode_disabled", "mouse_mode_absolute_touch_swapped"]

    // MARK: Pages

    @ViewBuilder private func page(_ at: Int) -> some View {
        switch flow.pages[min(max(at, 0), flow.pages.count - 1)] {
        case .intro:
            WelcomeIntro(focus: introFocus, appearance: appearance, playback: playback, onBegin: { next() })
        case .input: inputPage
        case .opening(let chapter):
            TutorialChapterCard(chapter: chapter, lessons: flow.pages.filter {
                if case .learn(let lesson) = $0 { lesson.chapter == chapter } else { false }
            }.count)
            .contentShape(Rectangle())
            .onTapGesture { next() }
        case .learn(let lesson): lessonPage(lesson)
        case .end:
            TutorialEndPage(replay: replay, benchmarkNext: benchmarkNext, focus: focus) {
                TutorialStore.markSeen()
                actions.tutorialDone(replay: replay)
            }
            .onAppear { TutorialStore.markSeen() }
        }
    }

    private var inputPage: some View {
        InputPage(focus: focus, showsTouch: !Self.tv) { touch in
            flow.pick(touch: touch)
        }
    }

    private func lessonPage(_ lesson: Tutorial.Lesson) -> some View {
        let siblings = flow.pages.compactMap { page -> Tutorial.Lesson? in
            if case .learn(let other) = page, other.chapter == lesson.chapter { other } else { nil }
        }
        let words = texts(lesson)
        return TutorialLessonPage(
            kicker: L("tutorial_step", L(lesson.chapter.titleKey), (siblings.firstIndex(of: lesson) ?? 0) + 1, siblings.count),
            title: L(lesson.titleKey), text: words.body, action: words.action, glyphs: words.glyphs, success: flow.success,
            position: siblings.firstIndex(of: lesson) ?? 0, count: siblings.count,
            scene: lesson.scene == .psButtons ? PsButtonRows.need(stage) : LessonSize.need(lesson.scene)
        ) {
            ZStack {
                TutorialScene(lesson: lesson, flow: flow, focus: focus, actions: actions, backGameBar: backGameBar,
                              complete: { complete() }, step: { step($0) })
                if let ghost = lesson.ghost, !flow.success { TutorialGhostFinger(path: ghost) }
            }
        }
    }

    /// The lesson's words where Apple's buttons differ (`guideOnly` and `tvStream` of `TutorialScreen.kt:257`): the stream
    /// menu opens with Guide, or with the stream menu's own buttons when they are set; Back is the Windows shortcuts' when
    /// that setting is on.
    private func texts(_ lesson: Tutorial.Lesson) -> (body: String, action: String, glyphs: [Tutorial.Glyph]) {
        switch lesson {
        case .stream where !menuButtons.isEmpty:
            let label = StreamMenuButtonsText.label(menuButtons)
            return (L("tutorial_stream_buttons_body", label), L("tutorial_stream_tv_try", label), [])
        case .stream:
            return (L(backGameBar ? "tutorial_stream_guide_only_body" : "tutorial_stream_apple_body"), L("tutorial_stream_guide_only_try"), [.guide])
        case .holdGuide:
            return (L(backGameBar ? "tutorial_hold_guide_only_body" : "tutorial_hold_apple_body"), L("tutorial_hold_guide_only_try"), [.guide])
        case .streamTouch:
            return (L("tutorial_stream_touch_apple_body"), L(lesson.actionKey), lesson.glyphs)
        case .psButtons:
            // Guide (Home) held is the PS button here, where Android's handheld holds Back
            return (L("tutorial_ps_buttons_apple_body"), L(lesson.actionKey), lesson.glyphs)
        default:
            return (L(lesson.bodyKey), L(lesson.actionKey), lesson.glyphs)
        }
    }

    // MARK: Layers and hints

    /// The side menu the Side menu lessons open (`SideMenuLayer` with the tutorial's three rows).
    private var sidePanel: some View {
        let open = flow.side ? 1 : flow.sideDrag
        return ZStack(alignment: .leading) {
            Color.black.opacity(0.4 * open)
                .ignoresSafeArea()
                .onTapGesture { flow.side = false }
            VStack(alignment: .leading, spacing: stage.px(8)) {
                Heading(title: L("tutorial_side_title"))
                    .padding(.bottom, stage.px(20))
                sideRow(0, Symbols.palette, L("tutorial_side_theme"))
                sideRow(1, Symbols.speaker, L("tutorial_side_sounds"))
                Spacer(minLength: 0)
            }
            .padding(.top, stage.px(80))
            .padding(.horizontal, stage.px(36))
            .padding(.leading, stage.px(stage.safe.leading))
            .frame(width: stage.px(SideMenu.width + stage.safe.leading))
            .frame(maxHeight: .infinity)
            .background(GlassShape(Rectangle(), tint: colors.surface2, role: .panel).ignoresSafeArea())
            .offset(x: -stage.px(SideMenu.width + stage.safe.leading) * (1 - open))
        }
        .transition(.opacity)
        .animation(Motion.out(Motion.scrim), value: flow.side)
    }

    private func sideRow(_ i: Int, _ icon: String, _ label: String) -> some View {
        FocusItem(id: "side-\(i)", model: focus, action: { flow.side = false }) { focused in
            SettingRowView(row: SettingRow(id: "side-\(i)", tab: .appearance, section: "", icon: icon, label: label,
                                           value: .action(label: nil), help: ""), focused: focused, compact: true)
        }
    }

    /// The hint bar of a page (`TutorialHints`): the lesson's own button and Skip (Y; a tap for a finger), both essential: a narrow
    /// bar keeps them (TutorialScreen.kt, 1e86998b5).
    @ViewBuilder private var hints: some View {
        let skipAll = Hint(button: .pad(.north), label: L("tutorial_skip_all"), tappable: true, keep: .essential)
        let skipOne = Hint(button: .pad(.north), label: L("tutorial_skip"), tappable: true, keep: .essential)
        let list: [Hint]? = switch flow.page {
        case .intro, .end: nil
        case .input: [Hint(button: .pad(.south), label: L("shell_hint_select")), skipAll]
        case .opening: [Hint(button: .pad(.south), label: L("tutorial_continue")), skipOne]
        case .learn(let lesson):
            (flow.touch ? [] : texts(lesson).glyphs.prefix(1).compactMap { glyph in
                glyph.role.map { Hint(button: .pad($0), label: texts(lesson).action, keep: .essential) }
            }) + [skipOne]
        }
        if let list {
            // Zoomed by the interface scale like the shell's hint bar, so ScreenFooter.pageHintBar holds its height (TutorialScreen.kt
            // · TutorialHints)
            PageHintBar(hints: ShellHints.adapt(list, to: ControllerGlyphs.shared.kind, remote: ControllerGlyphs.shared.remote)) { _ in skip() }
        }
    }
}

/// "How do you play?" (`InputPage`): a controller or a finger; the controller's card says when one is connected.
extension RemoteKeys {
    /// The remote as a device, rather than one of its individual keys (Android `shell/ui/RemoteGlyphs.kt:35 · deviceIcon`);
    /// the tutorial's input choice shows it instead of the gamepad (Android `shell/screens/TutorialScreen.kt:389`).
    var deviceIcon: String { Symbols.remoteTv }
}

/// "How do you play?": the kicker, heading and note over the two choice cards, centred in the content area and fitted to it by
/// ``TutorialInputFit``: side by side, the cards and their icons scale (text and gaps stay); on a compact stage the cards stack, each
/// icon beside its text (``TutorialInputFit/stackFit(areaTop:areaHeight:text:width:icon:measure:)``; Android `TutorialScreen.kt · InputPage`).
private struct InputPage: View {
    let focus: FocusModel
    let showsTouch: Bool
    let onPick: @MainActor (Bool) -> Void
    @State private var entrance = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The note's width: 1100 at most, inside the page's side padding of 48.
    private var noteWidth: Double { min(1100, stage.width - 2 * 48) }

    var body: some View {
        let stack = stage.compact ? stacked() : nil
        let fit = stack?.fit ?? fitted()
        VStack(spacing: 0) {
            TutorialKicker(text: L("tutorial_input_kicker")).tutorialStagger(entrance, 0)
            Text(L("tutorial_input"))
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 60 : 82), .bold))
                .foregroundStyle(colors.text.color)
                .padding(.top, stage.px(TutorialInputFit.gapTitle))
                .tutorialStagger(entrance, 80, rise: 40)
            Text(L("tutorial_input_note"))
                .font(DelosFonts.figtree(stage.tpx(30)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: stage.px(1100))
                .padding(.top, stage.px(TutorialInputFit.gapNote))
                .tutorialStagger(entrance, 160)
            let layout = stack.map { AnyLayout(VStackLayout(spacing: stage.px($0.gap))) } ?? AnyLayout(HStackLayout(spacing: stage.px(64)))
            layout {
                FocusItem(id: "input-pad", model: focus, action: { onPick(false) }) { focused in
                    TutorialChoiceCard(title: L("tutorial_controller"), note: L("tutorial_controller_note"), icon: ControllerGlyphs.shared.remote?.deviceIcon ?? Symbols.sportsEsports,
                                       badge: badge, focused: focused, scale: fit.card, stack: stack?.cards[0], iconShare: fit.icon)
                }
                .tutorialStagger(entrance, 260, rise: 60)
                if showsTouch {
                    FocusItem(id: "input-touch", model: focus, action: { onPick(true) }) { focused in
                        TutorialChoiceCard(title: L("tutorial_touch"), note: L("tutorial_touch_note"), icon: Symbols.touchApp, badge: nil,
                                           focused: focused, scale: fit.card, stack: stack?.cards[1], iconShare: fit.icon)
                    }
                    .tutorialStagger(entrance, 360, rise: 60)
                }
            }
            .padding(.top, stage.px(stage.compact ? TutorialInputFit.stackGapCards : TutorialInputFit.gapCards))
        }
        .modifier(InputPagePlacement(fit: fit, stage: stage))
        .modifier(TutorialEntrance(value: $entrance))
    }

    /// The fit of the content area (Android `InputPage`'s SubcomposeLayout, `TutorialScreen.kt · InputPage`): no status bar here,
    /// the page's own hint bar below (``Stage/contentArea(_:_:reach:)``, L1–L2). Text is measured with Core Text at its drawn size.
    private func height(_ text: String, _ font: CTFont, width: Double) -> Double {
        Double(DelosFonts.height(text, font, width: CGFloat(width * stage.scale))) / stage.scale
    }

    /// The kicker, heading and note together, without their gaps.
    private var textHeight: Double {
        let open = Double(Int32.max)
        return height(L("tutorial_input_kicker").uppercased(), DelosFonts.figtreeFont(stage.tpx(22), weight: 600), width: open)
            + height(L("tutorial_input"), DelosFonts.unboundedFont(stage.tpx(stage.compact ? 60 : 82), weight: 700), width: open)
            + height(L("tutorial_input_note"), DelosFonts.figtreeFont(stage.tpx(30)), width: noteWidth)
    }

    private var badge: String? { ControllerGlyphs.shared.kind == .controller ? L("tutorial_controller_connected") : nil }

    /// A compact stage's stacked cards fitted to the content area (Android `InputPage`, `stage.compact`): the icon is a glyph, so it
    /// grows with the interface size like text.
    private func stacked() -> TutorialInputFit.Stack {
        let titleFont = TutorialChoiceCard.titleFont(stage), noteFont = TutorialChoiceCard.noteFont(stage)
        let badgeSize = badge.map { TutorialChoiceCard.badgeSize($0, stage) }
        func text(_ title: String, _ note: String, badged: Bool, width: Double) -> TutorialInputFit.StackText {
            let b = badged ? badgeSize : nil
            return TutorialInputFit.StackText(titleWidth: min(Double(DelosFonts.width(title, titleFont)) / stage.scale, width),
                                              titleHeight: height(title, titleFont, width: width), noteHeight: height(note, noteFont, width: width),
                                              badgeWidth: b?.width ?? 0, badgeHeight: b?.height ?? 0)
        }
        let area = stage.contentArea(.edge, .pageHintBar)
        let width = TutorialInputFit.stackWidth(stageWidth: stage.width, sides: stage.safe.leading + stage.safe.trailing)
        return TutorialInputFit.stackFit(areaTop: area.top, areaHeight: stage.height - area.top - area.bottom, text: textHeight, width: width,
                                         icon: TutorialInputFit.stackIcon * stage.textScale) { w in
            [text(L("tutorial_controller"), L("tutorial_controller_note"), badged: true, width: w)]
                + (showsTouch ? [text(L("tutorial_touch"), L("tutorial_touch_note"), badged: false, width: w)] : [])
        }
    }

    private func fitted() -> TutorialInputFit.Fit {
        let text = textHeight
        let cards = [(L("tutorial_controller"), L("tutorial_controller_note"))] + (showsTouch ? [(L("tutorial_touch"), L("tutorial_touch_note"))] : [])
        let titleFont = TutorialChoiceCard.titleFont(stage), noteFont = TutorialChoiceCard.noteFont(stage)
        let area = stage.contentArea(.edge, .pageHintBar)
        // The icon is a glyph: it grows with the interface size like text
        return TutorialInputFit.fit(areaTop: area.top, areaHeight: stage.height - area.top - area.bottom, text: text,
                                    icon: TutorialInputFit.cardIcon * stage.textScale) { width in
            cards.map { height($0.0, titleFont, width: width) + TutorialInputFit.textGap + height($0.1, noteFont, width: width) }.max() ?? 0
        }
    }
}

/// Where "How do you play?" sits: the block starts at the fit's top (side by side or stacked) and the whole block scales from its
/// top edge when even the smallest cards do not fit.
private struct InputPagePlacement: ViewModifier {
    let fit: TutorialInputFit.Fit
    let stage: Stage

    func body(content: Content) -> some View {
        content
            .scaleEffect(fit.block, anchor: .top)
            .padding(.horizontal, stage.px(48))
            .frame(maxWidth: .infinity)
            .padding(.top, stage.px(fit.top))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
