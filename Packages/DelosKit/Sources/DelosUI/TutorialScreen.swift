import CoreText
import DelosData
import DelosInput
import GameController
import Observation
import SwiftUI

/// Where the tutorial is (`TutorialScreen.kt`'s remembered state): the input the lessons are for, the page, the lesson's state, the
/// way out's focus and hold.
@MainActor
@Observable
final class TutorialFlow {
    let run: TutorialRun
    var device: TutorialDevice
    var input: TutorialInput
    var index = 0
    var forward = true
    private(set) var lesson: LessonState
    /// The remote's Skip the tutorial pill has the focus (Up from the page).
    var skipFocus = false
    /// Y (F) held since (uptime ms), and the hold's share of ``TutorialPlan/skipHoldMs`` for its ring.
    var ySince: Double?
    var skipHold = 0.0
    /// The page shows its try pill (else the hint bar names the action).
    var tryPill = true
    /// Each page gets its own token: a delayed step of a page left meanwhile does nothing.
    private(set) var token = 0
    /// iPhone Duo's pose lesson: whether taking the pose counts now. Not while the device still has it from before on a page the player came back to;
    /// nil: the page is new.
    @ObservationIgnored private var poseCounts: Bool?

    init(run: TutorialRun, device: TutorialDevice, input: TutorialInput) {
        self.run = run
        self.device = device
        self.input = input
        lesson = LessonState(menu: false)
    }

    var pages: [TutorialPage] { TutorialPlan.pages(input, device, run: run) }
    var page: TutorialPage { let list = pages; return list[min(max(index, 0), list.count - 1)] }
    var lessonId: LessonId? { page.lesson }
    var text: LessonText? { lessonId.map { TutorialPlan.lesson($0, input, device) } }
    var step: LessonStep? { text.flatMap { $0.steps.indices.contains(lesson.step) ? $0.steps[lesson.step] : nil } }
    var control: StreamControl? { TutorialPlan.streamControl(input, device) }
    var wayOut: WayOut { TutorialPlan.wayOut(input) }
    var learning: Bool { lessonId != nil || page == .input }

    /// Goes to page [to] with a fresh lesson state (the Back lesson starts with its menu open).
    func go(_ to: Int) {
        forward = to > index
        index = min(max(to, 0), pages.count - 1)
        renew()
    }

    /// [picked] on "How do you play?": its first lesson.
    func pick(_ picked: TutorialInput) {
        forward = true
        input = picked
        index = TutorialPlan.firstLesson(pages)
        renew()
    }

    /// iPhone Duo's display in use, which decides its lessons: as they begin, for they do not change while they run.
    func meet(_ display: DuoDisplay?) {
        if page == .intro || page == .input { device.duo = display }
    }

    /// The device has the pose of this page's lesson or not ([held]): after how many ms the lesson is done if it stays so; nil: not by this. A pose
    /// taken now counts once the page has come to rest in it, one from before after the time to read the page. On a page the player came back to it
    /// must be taken anew.
    func pose(held: Bool, taken: Int) -> Int? {
        let new = poseCounts == nil
        if new { poseCounts = !held || forward } else if !held { poseCounts = true }
        guard held, poseCounts == true else { return nil }
        return new ? TutorialPlan.poseReadMs : taken
    }

    private func renew() {
        token += 1
        poseCounts = nil
        lesson = LessonState(menu: lessonId == .back)
        tryPill = true
    }
}

/// The tutorial (owner, 2026-12-16; prototype `build/tutorial-remaster-proto`, variant A; Android `TutorialScreen.kt`): "How do you
/// play?" with only the inputs the device has, iPhone Duo's lessons about its poses, five short lessons for the input chosen
/// (move and pick, go back, Game info and options, the stream menu, disconnect or quit), each waiting for the real input with Continue after 6 s or two wrong presses, and the end page;
/// the rest is taught by one-time hints where it is first met. Every page has a way out (``TutorialPlan/wayOut(_:)``); Back only goes
/// back, except on the page that teaches it.
struct TutorialScreen: View {
    let run: TutorialRun
    let focus: FocusModel
    let actions: ShellActions
    let appearance: Appearance
    let playback: IntroPlayback
    /// The first launch goes on to the device benchmark (``ShellActions/deviceBenchmarkDue``); the end page says so.
    private let benchmarkNext: Bool
    @State private var flow: TutorialFlow
    @State private var buttons: TutorialButtons
    @State private var introFocus = FocusModel(initial: "begin")
    @State private var owner = InputOwner()
    @Environment(\.duo) private var duo
    @Environment(Navigator.self) private var navigator
    @Environment(\.delosColors) private var colors
    /// The stage's width when the lesson's menu opened.
    @State private var menuWidth = 0.0
    @Environment(\.stage) private var shell
    private var stage: Stage { shell.withoutRail }
    @Environment(\.reducedMotion) private var reduced

    private final class InputOwner {}

    init(run: TutorialRun, focus: FocusModel, actions: ShellActions, appearance: Appearance, playback: IntroPlayback) {
        self.run = run
        self.focus = focus
        self.actions = actions
        self.appearance = appearance
        self.playback = playback
        benchmarkNext = run != .replay && ShellActions.deviceBenchmarkDue
        let settings = actions.streams.load(profile: actions.profiles.current?.id ?? "")
        let device = tutorialDevice(settings)
        var input = TutorialPlan.startInput(device, used: currentTutorialInput())
        #if DEBUG
        // -DelosTutorialInput controller|touch|keyboard|remote and -DelosTutorialPage intro|input|lesson_<id>|end (screenshots)
        let defaults = UserDefaults.standard
        if let name = defaults.string(forKey: "DelosTutorialInput"), let forced = TutorialInput.allCases.first(where: { "\($0)" == name }) {
            input = forced
        }
        #endif
        let flow = TutorialFlow(run: run, device: device, input: input)
        flow.meet(DuoDevice.shared.window.map { Duo($0).display })
        #if DEBUG
        // iPhone Duo's own pages on any device and in any pose
        if let lesson = LessonId.allCases.first(where: { $0.pose != nil && "lesson_" + $0.name == defaults.string(forKey: "DelosTutorialPage") }),
           !TutorialPlan.lessons(input, flow.device).contains(lesson) { flow.meet(.outer) }
        if let key = defaults.string(forKey: "DelosTutorialPage"), let at = flow.pages.firstIndex(where: { $0.previewKey == key }) { flow.go(at) }
        #endif
        _flow = State(initialValue: flow)
        _buttons = State(initialValue: TutorialButtons(menuButtons: device.menuButtons))
    }

    private var feedback: Feedback? { actions.feedback }

    var body: some View {
        whole.environment(\.stage, stage)
    }

    private var whole: some View {
        ZStack {
            page
                .id("\(flow.index)-\(flow.input)")
                .transition(.pageSlide(forward: { [flow] in flow.forward }, reduced: reduced))
            hints
        }
        // On iPhone Duo what is on the page travels to its place in the next pose; the film glides by itself
        .duoTravels(.shell, on: flow.page != .intro)
        .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.72), value: flow.index)
        .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.72), value: flow.input)
        .onAppear {
            if flow.page != .intro { takeInput() }
            buttons.onGuide = { down in if !down { wrong() } }
            buttons.onDeckR4Released = { [flow] in
                if flow.lessonId == .stream, flow.control?.key == .deckR4, !flow.lesson.success { openStream() }
            }
            buttons.onY = { down in y(down) }
            buttons.onKeyboardMenu = {
                if flow.lessonId == .stream && flow.input == .keyboard && !flow.lesson.success { openStream() } else { wrong() }
            }
            buttons.onShortcut = { [flow] in
                if TutorialChord.opensStream(lesson: flow.lessonId, control: flow.control, success: flow.lesson.success) { openStream() }
            }
            buttons.start()
            arrive()
        }
        .onDisappear {
            buttons.stop()
            navigator.releaseInput(owner)
        }
        // The intro's film takes the commands while it shows; every other page gives them back to the tutorial
        .onChange(of: flow.index) { _, _ in
            takeInput()
            arrive()
        }
        .onChange(of: flow.input) { _, _ in arrive() }
        .onChange(of: duo?.display, initial: true) { _, display in flow.meet(display) }
        .onChange(of: course, initial: true) { _, now in
            let model = DuoTutorialModel.shared
            withAnimation(model.course.lessons.isEmpty == now.lessons.isEmpty ? nil : Motion.fastOutSlowIn(520)) { model.course = now }
        }
        .onChange(of: flow.page) { _, page in
            guard page == .end else { return }
            TutorialStore.markSeen()
            // Watching it again shows the first-use hints again too
            if run == .replay { FirstUseHintStore.resetAll() }
        }
        .onChange(of: actions.layers.isOpen) { was, open in layerChanged(was: was, open: open) }
        // The next step of the lesson, or the next page, 1.6 s after a success
        .task(id: TaskKey(token: flow.token, step: flow.lesson.step, flag: flow.lesson.success)) {
            guard flow.lesson.success else { return }
            try? await Task.sleep(for: .milliseconds(1600))
            if !Task.isCancelled { advance() }
        }
        // iPhone Duo's lessons are done by the device's pose
        .task(id: TaskKey(token: flow.token, step: flow.lesson.step, flag: poseHeld)) {
            guard let pose = flow.lessonId?.pose else { return }
            let movement = pose == .open ? DuoMotion.unfold : DuoMotion.turn
            guard let ms = flow.pose(held: poseHeld, taken: Int(movement.seconds * 1000)) else { return }
            try? await Task.sleep(for: .milliseconds(ms))
            if !Task.isCancelled { complete() }
        }
        // Rule 1, no dead end: Continue after 6 s without the right input (a step that A itself does never needs it)
        .task(id: TaskKey(token: flow.token, step: flow.lesson.step, flag: false)) {
            guard let step = flow.step, !step.selfConfirming else { return }
            try? await Task.sleep(for: .milliseconds(TutorialPlan.continueAfterMs))
            if !Task.isCancelled { flow.lesson.continueShown = true }
        }
        // A held Y (F) fills its ring; at the hold time the whole tutorial is skipped
        .task(id: flow.ySince) {
            guard let since = flow.ySince else { return }
            while !Task.isCancelled, flow.ySince == since {
                let held = tutorialNow() - since
                flow.skipHold = min(max(held / TutorialPlan.skipHoldMs, 0), 1)
                if held >= TutorialPlan.skipHoldMs {
                    flow.ySince = nil
                    flow.skipHold = 0
                    skipAll()
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private struct TaskKey: Hashable {
        let token: Int
        let step: Int
        let flag: Bool
    }

    /// iPhone Duo is held as this page's lesson asks for.
    private var poseHeld: Bool { flow.lessonId?.pose.map { duo?.holds($0) == true } ?? false }

    /// The lessons and the present one, for iPhone Duo's panel: at the end all of them are behind the player, so no half of the display is empty
    /// (D14); none during the film, which has the whole display, and on the pages of iPhone Duo's own lessons, which have both halves. Those are not
    /// in the list: it has the numbers of the kickers.
    private var course: DuoTutorialModel.Course {
        guard flow.learning || flow.page == .end, flow.lessonId?.pose == nil else { return .init() }
        let lessons = TutorialPlan.lessons(flow.input, flow.device).filter { $0.pose == nil }
        return .init(lessons: lessons.map { .init(group: L($0.group), title: L(TutorialPlan.lesson($0, flow.input, flow.device).title)) },
                     current: flow.page == .end ? lessons.count : flow.lessonId.flatMap { lessons.firstIndex(of: $0) })
    }

    // MARK: Flow

    private func takeInput() {
        guard flow.page != .intro else { return }
        navigator.takeInput(owner) { command in handle(command) }
    }

    private func next() { withAnimation { flow.go(flow.index + 1) } }

    private func complete() {
        guard !flow.lesson.success else { return }
        feedback?.play(.complete)
        flow.lesson.success = true
    }

    /// The next step of the lesson, or the next page.
    private func advance() {
        // The game's menu the options step opened belongs to the lesson and goes with it (Android: the lesson state's menu)
        if flow.lesson.menu { actions.layers.close() }
        let steps = flow.text?.steps ?? []
        if flow.lesson.step < steps.count - 1 {
            let state = flow.lesson
            state.step += 1
            state.success = false
            state.wrong = 0
            state.continueShown = false
            state.info = false
            state.launching = false
        } else {
            next()
        }
    }

    private func wrong() {
        let state = flow.lesson
        state.wrong += 1
        if let step = flow.step, !step.selfConfirming, state.wrong >= TutorialPlan.continueAfterWrong { state.continueShown = true }
    }

    private func skipAll() {
        feedback?.play(.back)
        TutorialStore.markSeen()
        flow.skipFocus = false
        withAnimation { flow.go(TutorialPlan.end(flow.pages)) }
    }

    private func skipPage() {
        feedback?.play(.back)
        if flow.page == .input { skipAll() } else { next() }
    }

    private func openStream() {
        flow.lesson.stream = true
        complete()
    }

    /// Back on the first page of a replay, or on the intro: the tutorial is left (seen).
    private func leave() {
        TutorialStore.markSeen()
        actions.tutorialLeft(run: run)
    }

    /// Back on the first page points at the way out (a first run cannot be left by Back).
    private func nudge() {
        switch flow.wayOut {
        case .skipPill: flow.skipFocus = true
        case .tapPills: feedback?.play(.error)
        case .holdY: actions.toasts.show(L("tutorial_hold_skip_all"), icon: Symbols.info)
        }
    }

    /// Back (B, Escape): the remote's Skip pill first, then one page back (the Back lesson's menu is a layer, which takes B itself).
    private func back() {
        if flow.skipFocus {
            flow.skipFocus = false
            return
        }
        switch flow.page {
        case .intro: leave()
        case .end: break
        default:
            if let to = TutorialPlan.backTarget(flow.index), flow.pages[to] != .intro {
                feedback?.play(.back)
                withAnimation { flow.go(to) }
            } else if run == .replay {
                leave()
            } else {
                nudge()
            }
        }
    }

    /// A page arrived: its first focus, the menu the Back lesson starts with.
    private func arrive() {
        switch flow.page {
        // The first card (left or top) always starts with the focus (owner, 2026-12-15)
        case .input: place(Self.cardID(TutorialPlan.inputCards(flow.device)[0]))
        case .learn(let lesson, _, _):
            switch lesson {
            case .move, .info: place(TutorialCovers.id(TutorialCovers.start(lesson)))
            case .back:
                place(TutorialCovers.id(1))
                let token = flow.token
                Task {
                    await focus.settled(AnyHashable(TutorialCovers.id(1)))
                    if flow.token == token { openMenu() }
                }
            case .leave: place(tutorialDisconnectID)
            case .stream, .open, .book, .clamshell: break
            }
        case .end: place(TutorialEndPage.doneID)
        case .intro: break
        }
    }

    /// Focuses [id] once its item has appeared: a page that is coming in registers its items a moment later, so it keeps asking (up
    /// to two seconds) until the item has it (`InitialFocus`, owner 2026-12-15: no page without its focus after a cold start).
    private func place(_ id: String) {
        let token = flow.token
        focus.focus(AnyHashable(id))
        Task {
            for _ in 0..<40 where flow.token == token && focus.focused != AnyHashable(id) {
                focus.focus(AnyHashable(id))
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// The game's menu over the focused cover (the Back lesson's, the options step's): a row in the Back lesson is a wrong press,
    /// elsewhere it closes the menu.
    private func openMenu() {
        let state = flow.lesson
        let lesson = flow.lessonId
        state.menu = true
        menuWidth = stage.width
        let frame = focus.focused.flatMap { focus.registeredFrames[$0] } ?? focus.registeredFrames[AnyHashable(TutorialCovers.id(1))]
        actions.layers.openContextMenu(tutorialGameMenu { if lesson == .back { state.pickedRow = true } }, anchor: frame)
    }

    /// The menu layer opened or closed: closing it is the Back lesson (B, a tap beside it); a row chosen there is a wrong press and the
    /// menu comes back.
    private func layerChanged(was: Bool, open: Bool) {
        // iPhone Duo was turned or folded, which closes a menu whose place is gone: that is no step of the lesson, its menu opens again
        if was, !open, flow.lesson.menu, menuWidth != stage.width {
            let token = flow.token, cover = AnyHashable(TutorialCovers.id(1))
            Task {
                await focus.settled(cover)
                if flow.token == token { openMenu() }
            }
            return
        }
        let state = flow.lesson
        guard was, !open, state.menu else { return }
        state.menu = false
        guard flow.lessonId == .back, !state.success else { return }
        if state.pickedRow {
            state.pickedRow = false
            wrong()
            let token = flow.token
            Task {
                try? await Task.sleep(for: .milliseconds(Int(Motion.exit)))
                if flow.token == token, !flow.lesson.success { openMenu() }
            }
        } else {
            complete()
        }
    }

    // MARK: Input

    /// The tutorial's own command handling (`handleKey`): true consumes the command. The remote's Skip pill first, the stream lesson's
    /// remote Back, the options buttons; the other buttons count as wrong presses. D-pad and A go to the focused element; Back to
    /// [back] unless it is the stream lesson's control. Y and F are timed through ``TutorialButtons`` (a tap skips, a hold skips all).
    private func handle(_ command: MenuCommand) -> Bool {
        let state = flow.lesson
        // The remote's Skip the tutorial pill, reached with Up: OK skips, Down or Back returns to the page
        if flow.skipFocus {
            switch command {
            case .accept: skipAll()
            case .down, .back: flow.skipFocus = false
            default: break
            }
            return true
        }
        if flow.wayOut == .skipPill, flow.learning, command == .up {
            flow.skipFocus = true
            return true
        }
        switch command {
        case .toastAction, .mute:
            // Y and F are timed by TutorialButtons; M alone does nothing here
            return true
        case .back:
            // The remote's Back: the stream lesson's control where it opens the menu
            if navigator.commandFromRemote, flow.lessonId == .stream, flow.control?.backIsAction == true {
                if !state.success { openStream() }
                return true
            }
            back()
            return true
        case .options:
            if flow.lessonId == .info, flow.step?.goal == .options, !state.success {
                openMenu()
                complete()
            } else {
                wrong()
            }
            return true
        case .menu, .previousTab, .nextTab, .previousSubTab, .nextSubTab:
            wrong()
            return true
        case .accept:
            // A confirms Continue where the step offers it (a step A itself does goes on to its element)
            if state.continueShown, flow.step?.selfConfirming == false, !state.success, !state.menu {
                advance()
                return true
            }
            return false
        case .down:
            // Down on a cover is Game info (in its step), never a move
            if let focused = focus.focused as? String, focused.hasPrefix("cover-") {
                if flow.step?.goal == .info, !state.success {
                    state.info = true
                    complete()
                }
                return true
            }
            return false
        case .up, .left, .right:
            return false
        }
    }

    /// Y (F) went down or up: a tap skips the page, a hold of ``TutorialPlan/skipHoldMs`` the tutorial (the task in ``body`` times it).
    private func y(_ down: Bool) {
        guard flow.learning, flow.wayOut != .skipPill else { return }
        if down {
            if flow.ySince == nil { flow.ySince = tutorialNow() }
        } else {
            guard let since = flow.ySince else { return }
            let held = tutorialNow() - since >= TutorialPlan.skipHoldMs
            flow.ySince = nil
            flow.skipHold = 0
            if !held { skipPage() }
        }
    }

    // MARK: Pages

    static func cardID(_ input: TutorialInput) -> String { "input-\(input)" }

    @ViewBuilder private var page: some View {
        switch flow.page {
        case .intro:
            WelcomeIntro(focus: introFocus, appearance: appearance, playback: playback, onBegin: { next() })
        case .input:
            TutorialInputPage(cards: TutorialPlan.inputCards(flow.device), device: flow.device, focus: focus) { picked in
                withAnimation { flow.pick(picked) }
            }
        case .learn(let lesson, let index, let count):
            lessonPage(lesson, index: index, count: count)
        case .end:
            TutorialEndPage(kind: .of(run, benchmarkNext: benchmarkNext, paired: !actions.hosts.paired.isEmpty), focus: focus) {
                TutorialStore.markSeen()
                actions.tutorialDone(run: run)
            }
        }
    }

    private func lessonPage(_ lesson: LessonId, index: Int, count: Int) -> some View {
        let text = TutorialPlan.lesson(lesson, flow.input, flow.device)
        let state = flow.lesson
        let shown = text.steps[min(max(state.step, 0), text.steps.count - 1)]
        // A TV's stream menu buttons by name; the keyboard's shortcut
        let chordLabel = flow.control.flatMap { $0.chord.isEmpty ? nil : StreamMenuButtonsText.label($0.chord) }
        let arg = chordLabel ?? text.bodyArg
        let body = (arg.map { L(text.body, $0) } ?? L(text.body)) + (text.extra.map { " " + L($0) } ?? "")
        func action(_ step: LessonStep) -> String { (chordLabel ?? step.arg).map { L(step.action, $0) } ?? L(step.action) }
        func stepLabel(_ i: Int) -> String? { text.steps.count > 1 ? "\(i + 1) / \(text.steps.count)" : nil }
        let ghost: GhostPath? = flow.input == .touch ? Self.ghost(shown.goal) : nil
        let number = TutorialPlan.number(lesson, in: TutorialPlan.lessons(flow.input, flow.device))
        return TutorialLessonPage(
            kicker: L("tutorial_step", L(lesson.group), number.n, number.of), title: L(text.title), text: body, action: action(shown),
            glyphs: shown.glyphs, step: stepLabel(state.step), success: state.success, position: index, count: count,
            scene: LessonSize.need(lesson, narrow: duo != nil), sceneHasGlass: lesson == .info, continueShown: state.continueShown,
            fitActions: text.steps.enumerated().map { (glyphs: $1.glyphs, action: action($1), step: stepLabel($0)) },
            pose: lesson.pose != nil, onTryPill: { flow.tryPill = $0 }
        ) {
            ZStack {
                TutorialLessonScene(lesson: lesson, goal: shown.goal, input: flow.input, state: state, focus: focus, complete: { complete() },
                                    openStream: { openStream() }, wrong: { wrong() }, openMenu: { openMenu(); complete() })
                if let ghost, !state.success { DuoSurface { TutorialGhostFinger(path: ghost) }.duoTravel("ghost", pair: "stage") }
            }
        }
    }

    /// The ghost finger's gesture for a touch step.
    private static func ghost(_ goal: StepGoal) -> GhostPath? {
        switch goal {
        case .focusMove: .swipeLeft
        case .select: .doubleTap
        case .info: .pullUp
        case .options: .hold
        case .streamMenu: .swipeUpBottom
        case .closeMenu, .disconnect, .pose: nil
        }
    }

    // MARK: Hints

    /// [title]: the lesson's, which is short enough for a pose.
    private static func shortHint(_ goal: StepGoal, title: String) -> String {
        switch goal {
        case .focusMove: "tutorial_short_move"
        case .select: "tutorial_short_start"
        case .closeMenu: "shell_hint_close"
        case .info: "tutorial_short_info"
        case .options: "tutorial_short_options"
        case .streamMenu: "tutorial_short_stream"
        case .disconnect: "tutorial_short_select"
        case .pose: title
        }
    }

    /// The hint bar of a page (`TutorialHints`): the step's controls and action, Continue once offered, and the way out: Y Skip and Y
    /// held to skip the tutorial (its ring fills with the hold); a remote's Skip the tutorial pill (focused with Up); a finger's Skip and
    /// Skip the tutorial pills. The way out stays essential; actions already shown on the page are redundant.
    @ViewBuilder private var hints: some View {
        let kind = ControllerGlyphs.shared.kind
        let skip = L("tutorial_skip"), skipAllLabel = L("tutorial_skip_all"), continueLabel = L("tutorial_continue")
        // A keyboard player using the pointer gets the pills to click (Y's hints have no click)
        let way = flow.wayOut == .holdY && (kind == .touch || kind == .pointer) ? .tapPills : flow.wayOut
        let learn = flow.lessonId != nil
        let wayHints: [Hint] = switch way {
        case .skipPill: [Hint(button: .tap, label: skipAllLabel, keep: .essential, pill: true, focused: flow.skipFocus)]
        case .tapPills:
            (learn ? [Hint(button: .pad(.north), label: skip, tappable: true, keep: .essential)] : [])
                + [Hint(button: .pad(.north), label: skipAllLabel, tappable: true, keep: .essential)]
        case .holdY:
            stage.compact && learn
                ? [Hint(button: .pad(.north), label: L("tutorial_skip_hold_compact"), shortLabel: L("tutorial_skip_all_short"), keep: .essential,
                        hold: flow.skipHold)]
                : (learn ? [Hint(button: .pad(.north), label: skip, keep: .essential)] : [])
                    + [Hint(button: .pad(.north), label: L("tutorial_hold_skip_all"), shortLabel: duo == nil ? nil : L("tutorial_skip_all_short"), keep: .essential,
                            hold: flow.skipHold)]
        }
        let list: [Hint]? = switch flow.page {
        case .intro, .end: nil
        case .input: [Hint(button: .pad(.south), label: L("shell_hint_select"))] + wayHints
        case .learn:
            [stepHint(kind: kind), continueHint(continueLabel)].compactMap { $0 } + wayHints
        }
        if let list {
            // Zoomed like the shell's hint bar (BarZoom), so ScreenFooter.pageHintBar holds its height
            PageHintBar(hints: ShellHints.adapt(list, to: kind, remote: ControllerGlyphs.shared.remote)) { hint in
                switch hint.label {
                case skipAllLabel: skipAll()
                case continueLabel: advance()
                default: skipPage()
                }
            }
        }
    }

    /// The step's control and action (a chord, the keyboard's shortcut, as one key cap with its legend); redundant while the try pill
    /// names it.
    private func stepHint(kind: InputKind) -> Hint? {
        guard kind != .touch, let step = flow.step, let chord = step.glyphs.first, let first = chord.first else { return nil }
        let chordLabel = flow.control.flatMap { $0.chord.isEmpty ? nil : StreamMenuButtonsText.label($0.chord) }
        let label = (chordLabel ?? step.arg).map { L(step.action, $0) } ?? L(step.action)
        return Hint(button: chord.count > 1 ? .key(.streamMenu) : first, label: label, shortLabel: L(Self.shortHint(step.goal, title: flow.text?.title ?? "")),
                    keep: flow.tryPill ? .redundant : .essential)
    }

    private func continueHint(_ label: String) -> Hint? {
        let state = flow.lesson
        guard state.continueShown, flow.step?.selfConfirming == false, !state.success else { return nil }
        return Hint(button: .pad(.south), label: label, tappable: true, keep: .redundant)
    }
}

/// "How do you play?" (`TutorialScreen.kt · InputPage`): the kicker, heading and note over the choice cards (only the inputs the device
/// has), centred in the content area and fitted to it by ``TutorialInputFit``: side by side, the cards and their icons scale (text and
/// gaps stay); where they do not fit side by side (a compact stage, three cards on a narrow one, a title wider than its card) the cards
/// stack, each icon beside its text; where even that does not fit, the brief cards (titles alone). Every input the device has now wears
/// its badge at once (``TutorialPlan/presence(_:_:padConnected:current:)``).
private struct TutorialInputPage: View {
    let cards: [TutorialInput]
    let device: TutorialDevice
    let focus: FocusModel
    let onPick: @MainActor (TutorialInput) -> Void
    @State private var entrance = 0.0
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private struct Card {
        let input: TutorialInput
        let title: String
        let note: String
        let icon: String
        let badge: String?
    }

    private var choices: [Card] {
        let current = currentTutorialInput()
        let padConnected = ControllerGlyphs.shared.hasGamepad
        return cards.map { input in
            let badge: String? = switch TutorialPlan.presence(input, device, padConnected: padConnected, current: current) {
            case .connected?: L(input == .keyboard ? "tutorial_keyboard_connected" : "tutorial_controller_connected")
            case .available?: L("tutorial_touch_available")
            case nil: nil
            }
            switch input {
            case .controller:
                return Card(input: input, title: L("tutorial_controller"),
                            note: L(device.tv ? "tutorial_controller_tv_note" : device.pad == .deck ? "tutorial_controller_deck_note" : "tutorial_controller_note"),
                            icon: Symbols.sportsEsports, badge: badge)
            case .touch: return Card(input: input, title: L("tutorial_touch"), note: L("tutorial_touch_note"), icon: Symbols.touchApp, badge: badge)
            case .keyboard: return Card(input: input, title: L("tutorial_keyboard"), note: L("tutorial_keyboard_note"), icon: Symbols.keyboard, badge: badge)
            case .remote: return Card(input: input, title: L("tutorial_remote"), note: L("tutorial_remote_note"), icon: Symbols.remoteTv, badge: badge)
            }
        }
    }

    /// The page's layout: the row, the stacked cards, or the brief stacked cards.
    private enum Layout {
        case row(TutorialInputFit.Fit)
        /// Short cards side by side, each icon beside its text (TutorialScreen.kt · InputPage `short`): the cards at [scale].
        case short([TutorialInputFit.StackCard], scale: Double, top: Double)
        case stack(TutorialInputFit.Stack, brief: Bool)
    }

    private var headingSize: Double { stage.compact ? TutorialInputFit.compactHeading : 82 }

    var body: some View {
        let choices = choices
        let layout = layout(choices)
        let fit: TutorialInputFit.Fit = switch layout {
        case .row(let f): f
        case .short(_, let scale, let top): TutorialInputFit.Fit(card: scale, block: 1, top: top)
        case .stack(let s, _): s.fit
        }
        let anchor: UnitPoint = stage.compact ? .topLeading : .top
        VStack(alignment: stage.compact ? .leading : .center, spacing: 0) {
            TutorialKicker(text: L("tutorial_input_kicker")).duoTravel("kicker", wraps: true, anchor: anchor).tutorialStagger(entrance, 0)
            Text(L("tutorial_input"))
                .font(DelosFonts.unbounded(stage.tpx(headingSize), .bold))
                .foregroundStyle(colors.text.color)
                .duoTravel("title", size: headingSize, wraps: true, anchor: anchor)
                .padding(.top, stage.px(TutorialInputFit.gapTitle))
                .tutorialStagger(entrance, 80, rise: 40)
            Text(L("tutorial_input_note"))
                .font(DelosFonts.figtree(stage.tpx(30)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(stage.compact ? .leading : .center)
                .duoTravel("note", wraps: true, anchor: anchor)
                .frame(maxWidth: stage.px(1100), alignment: stage.compact ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, stage.px(TutorialInputFit.gapNote))
                .tutorialStagger(entrance, 160)
            Group {
                switch layout {
                case .row(let f):
                    HStack(spacing: stage.px(TutorialInputFit.gapRow)) { cardViews(choices, scale: f.card, stack: nil, iconShare: f.icon, brief: false) }
                        .padding(.top, stage.px(TutorialInputFit.gapCards))
                case .short(let cards, let scale, _):
                    HStack(spacing: stage.px(TutorialInputFit.stackGap)) { cardViews(choices, scale: scale, stack: cards, iconShare: 1, brief: false) }
                        .padding(.top, stage.px(TutorialInputFit.stackGapCards))
                case .stack(let s, let brief):
                    VStack(spacing: stage.px(s.gap)) { cardViews(choices, scale: s.fit.card, stack: s.cards, iconShare: 1, brief: brief) }
                        .padding(.top, stage.px(TutorialInputFit.stackGapCards))
                }
            }
            .frame(maxWidth: .infinity)
            .overlayPreferenceValue(TutorialCardGlows.Key.self) { TutorialCardGlows(cards: $0) }
        }
        .modifier(InputPagePlacement(fit: fit, stage: stage))
        .modifier(TutorialEntrance(value: $entrance))
    }

    @ViewBuilder private func cardViews(_ choices: [Card], scale: Double, stack: [TutorialInputFit.StackCard]?, iconShare: Double, brief: Bool) -> some View {
        ForEach(Array(choices.enumerated()), id: \.offset) { i, card in
            FocusItem(id: TutorialScreen.cardID(card.input), model: focus, action: { onPick(card.input) }) { focused in
                TutorialChoiceCard(element: TutorialScreen.cardID(card.input), title: card.title, note: card.note, icon: card.icon, badge: card.badge, focused: focused, scale: scale,
                                   stack: stack?[i], iconShare: iconShare, brief: brief)
            }
            .tutorialStagger(entrance, 260 + 100 * Double(i), rise: 60)
        }
    }

    // MARK: Fit (TutorialScreen.kt · InputPage's SubcomposeLayout; text measured with Core Text at its drawn size)

    private func height(_ text: String, _ font: CTFont, width: Double) -> Double {
        Double(DelosFonts.height(text, font, width: CGFloat(width * stage.scale))) / stage.scale
    }

    private func width(_ text: String, _ font: CTFont) -> Double { Double(DelosFonts.width(text, font)) / stage.scale }

    /// The kicker, heading and note together, without their gaps.
    private var textHeight: Double {
        let open = Double(Int32.max)
        let noteWidth = stage.compact ? stage.width - 2 * stage.compactMargin - stage.safe.leading - stage.safe.trailing : min(1100, stage.width - 96)
        return height(L("tutorial_input_kicker").uppercased(), DelosFonts.figtreeFont(stage.tpx(22), weight: 600), width: open)
            + height(L("tutorial_input"), DelosFonts.unboundedFont(stage.tpx(headingSize), weight: 700), width: open)
            + height(L("tutorial_input_note"), DelosFonts.figtreeFont(stage.tpx(30)), width: noteWidth)
    }

    private func layout(_ choices: [Card]) -> Layout {
        let area = stage.contentArea(.edge, .pageHintBar)
        let areaHeight = stage.height - area.top - area.bottom
        let areaWidth = stage.width - 2 * stage.compactMargin - stage.safe.leading - stage.safe.trailing
        let titleFont = TutorialChoiceCard.titleFont(stage), noteFont = TutorialChoiceCard.noteFont(stage)
        let text = textHeight
        // Beside iPhone Duo's panel two cards side by side are too narrow for their texts, and there is the height
        let preferStack = stage.compact && (duo?.unfolded == true && duo?.rail != nil || TutorialInputFit.preferStack(width: stage.width, height: stage.height))
        if !stage.compact && !preferStack {
            let row = TutorialInputFit.fit(areaTop: area.top, areaHeight: areaHeight, text: text, icon: TutorialInputFit.cardIcon) { w in
                choices.map { height($0.title, titleFont, width: w) + TutorialInputFit.textGap + height($0.note, noteFont, width: w) }.max() ?? 0
            }
            // A row card's text column must hold each title's widest word (a title never breaks inside a word): where one does not
            // fit, the cards stack instead (L6)
            let textWidth = TutorialInputFit.cardWidth * row.card - 2 * TutorialInputFit.cardPadding * row.card
                - TutorialInputFit.cardIcon * row.icon - TutorialInputFit.iconGap
            let titlesFit = choices.allSatisfy { TutorialInputFit.titleFits($0.title, room: textWidth) { width($0, titleFont) } }
            if row.block >= 1, TutorialInputFit.rowFits(count: choices.count, card: row.card, width: areaWidth), titlesFit { return .row(row) }
        }
        let icon = TutorialInputFit.stackIcon
        let badgeSizes = choices.map { $0.badge.map { TutorialChoiceCard.badgeSize($0, stage) } }
        func texts(_ w: Double, brief: Bool) -> [TutorialInputFit.StackText] {
            choices.enumerated().map { i, card in
                TutorialInputFit.StackText(titleWidth: min(width(card.title, titleFont), w), titleHeight: height(card.title, titleFont, width: w),
                                           noteHeight: brief ? 0 : height(card.note, noteFont, width: w),
                                           badgeWidth: badgeSizes[i]?.width ?? 0, badgeHeight: badgeSizes[i]?.height ?? 0, brief: brief)
            }
        }
        if !preferStack {
            // Short rows (three cards on a standard stage, a compact stage too wide for the stack's height): the cards side by side,
            // each icon beside its text, the padding and icon giving way down to half (TutorialScreen.kt · InputPage `alternate`)
            let count = Double(choices.count)
            let cardWidth = min(TutorialInputFit.cardWidth, (areaWidth - (count - 1) * TutorialInputFit.stackGap) / (count + 0.1))
            let topText = text + TutorialInputFit.gapTitle + TutorialInputFit.gapNote
            if cardWidth >= 240 {
                for i in 0...10 {
                    let scale = 1 - 0.05 * Double(i)
                    let textWidth = TutorialInputFit.stackTextWidth(width: cardWidth, icon: icon, scale: scale)
                    guard choices.allSatisfy({ TutorialInputFit.titleFits($0.title, room: textWidth) { width($0, titleFont) } }) else { continue }
                    let cards = TutorialInputFit.stack(width: cardWidth, icon: icon, cards: texts(textWidth, brief: false), scale: scale, centered: false)
                    let block = topText + TutorialInputFit.stackGapCards + cards[0].height + 2 * TutorialInputFit.reach(cards[0].height)
                    if block <= areaHeight {
                        return .short(cards, scale: scale, top: area.top + (areaHeight - block) / 2)
                    }
                }
            }
        }
        let stackWidth = TutorialInputFit.stackWidth(stageWidth: stage.width, sides: stage.safe.leading + stage.safe.trailing + 2 * (stage.compactMargin - Compact.margin))
        func stack(brief: Bool) -> TutorialInputFit.Stack {
            TutorialInputFit.stackFit(areaTop: area.top, areaHeight: areaHeight, text: text, width: stackWidth, icon: icon) { w in
                choices.enumerated().map { i, card in
                    TutorialInputFit.StackText(titleWidth: min(width(card.title, titleFont), w), titleHeight: height(card.title, titleFont, width: w),
                                               noteHeight: brief ? 0 : height(card.note, noteFont, width: w),
                                               badgeWidth: badgeSizes[i]?.width ?? 0, badgeHeight: badgeSizes[i]?.height ?? 0, brief: brief)
                }
            }
        }
        let full = stack(brief: false)
        if full.fit.block >= 1 { return .stack(full, brief: false) }
        return .stack(stack(brief: true), brief: true)
    }
}

/// Where "How do you play?" sits: the block starts at the fit's top and the whole block scales from its top edge when even the
/// smallest cards do not fit; a compact stage keeps ``Compact/margin`` at its sides.
private struct InputPagePlacement: ViewModifier {
    let fit: TutorialInputFit.Fit
    let stage: Stage

    func body(content: Content) -> some View {
        content
            .scaleEffect(fit.block, anchor: .top)
            .padding(.leading, stage.px((stage.compact ? stage.compactMargin : 48) + stage.safe.leading))
            .padding(.trailing, stage.px((stage.compact ? stage.compactMargin : 48) + stage.safe.trailing))
            .frame(maxWidth: .infinity)
            .padding(.top, stage.px(fit.top))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
