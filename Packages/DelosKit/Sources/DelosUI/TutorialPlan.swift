import DelosInput
import Foundation

// The tutorial remaster (owner, 2026-12-16; prototype `build/tutorial-remaster-proto`, variant A; Android `TutorialPlan.kt`): five short
// lessons chosen by the input in hand, every page with a way out, the rest taught by one-time hints where it is first met (``HintKind``).
// Everything here is pure: which inputs a device offers, which lessons an input gets, what each lesson asks for and says, and where Back
// goes. The screen (``TutorialScreen``) draws it and wires the real input.

/// How the player plays: the cards of "How do you play?" (`TutorialPlan.kt:18`).
enum TutorialInput: Sendable, Hashable, CaseIterable { case controller, touch, keyboard, remote }

/// The controller in hand, for the lessons' wording and the stream menu's button (`TutorialPlan.kt:25`): an Xbox-style pad ([xbox],
/// also a pad that is neither PlayStation nor Xbox: [other]), a DualSense or DualShock ([playStation]), a handheld's built-in controls
/// with the device's own Back key ([handheld]), the Steam Deck's ([deck]: L4 is its Guide). Apple's devices have neither of the last two;
/// the plan keeps them so it stays Android's.
enum PadKind: Sendable, Hashable { case xbox, playStation, other, handheld, deck }

/// Why the tutorial runs: the first launch, an existing player meeting a new tutorial once ([returning]), or Settings › About
/// ([replay]) (`TutorialPlan.kt:28`).
public enum TutorialRun: Sendable, Hashable {
    case first, returning, replay
}

/// The device the tutorial runs on (`TutorialPlan.kt:35`): a TV ([tv]), whether it has a touch screen and a keyboard or mouse, the
/// controller kind ([pad]), whether the player has a system Back to press (a phone's gesture, a handheld's key: [deviceBack]; no Apple
/// device has one), the Windows Back preference ([windowsBack]: Back is the Game Bar's, Guide alone opens the menu) and a TV's stream
/// menu buttons ([menuButtons]).
struct TutorialDevice: Sendable, Hashable {
    var tv = false
    var touchscreen = true
    var keyboard = false
    /// A real keyboard or mouse is connected now: the K + M card's badge.
    var keyboardConnected = false
    var pad = PadKind.xbox
    var deviceBack = true
    var windowsBack = false
    var menuButtons: Set<ShortcutButton> = []
}

/// The five lessons, in their order, and the group their kicker names (`TutorialPlan.kt:48`).
enum LessonId: Sendable, Hashable, CaseIterable {
    case move, back, info, stream, leave

    var group: String {
        switch self {
        case .move, .back, .info: "tutorial_chapter_navigate"
        case .stream, .leave: "tutorial_chapter_play"
        }
    }

    /// The page's name for the debug launch argument (`-DelosTutorialPage lesson_move`).
    var name: String {
        switch self {
        case .move: "move"
        case .back: "back"
        case .info: "info"
        case .stream: "stream"
        case .leave: "leave"
        }
    }
}

/// What a step completes on (`TutorialPlan.kt:60`): [focusMove] another cover focused; [select] the focused cover started; [closeMenu]
/// the open menu closed; [info] Game info opened; [options] the game's options opened; [streamMenu] the stream menu opened;
/// [disconnect] Disconnect chosen.
enum StepGoal: Sendable, Hashable { case focusMove, select, closeMenu, info, options, streamMenu, disconnect }

/// One thing to do on a lesson page (`TutorialPlan.kt:67`): its [goal], the glyphs of the controls that do it ([glyphs]: alternatives,
/// each a chord of one or more glyphs), and what the try pill says ([action], formatted with [arg] when set). A step whose control is A
/// (or a tap or a click) itself never offers Continue ([selfConfirming]).
struct LessonStep: Sendable, Hashable {
    let goal: StepGoal
    let glyphs: [[HintButton]]
    let action: String
    var arg: String? = nil

    var selfConfirming: Bool { goal == .select || goal == .disconnect }
}

/// A lesson as the input in hand gets it: its title, its text ([body] with [bodyArg], and [extra] appended) and its steps.
struct LessonText: Sendable, Hashable {
    let title: String
    let body: String
    let steps: [LessonStep]
    var bodyArg: String? = nil
    var extra: String? = nil
}

/// The tutorial's pages (`TutorialPlan.kt:75`): the intro (a replay and a returning player), "How do you play?", one lesson per page,
/// the end.
enum TutorialPage: Sendable, Hashable {
    case intro
    case input
    case learn(LessonId, index: Int, count: Int)
    case end

    /// The page's name for the debug launch argument: intro, input, lesson_<lesson>, end (`previewKey`).
    var previewKey: String {
        switch self {
        case .intro: "intro"
        case .input: "input"
        case .learn(let lesson, _, _): "lesson_" + lesson.name
        case .end: "end"
        }
    }

    var lesson: LessonId? { if case .learn(let lesson, _, _) = self { lesson } else { nil } }
}

/// How a page is left without its lesson (`TutorialPlan.wayOut`).
enum WayOut: Sendable, Hashable {
    /// Y skips the page, a held Y (F on a keyboard) the tutorial.
    case holdY
    /// The remote's focusable "Skip the tutorial" pill in the hint bar, reached with Up.
    case skipPill
    /// Tap pills: Skip and Skip the tutorial.
    case tapPills
}

/// How the input opens the stream menu (`TutorialPlan.kt:278`): the try's [glyphs] (alternatives of chords), the lesson's [body] ([arg]
/// formats it and [action]), the first stream's hint ([hint]), a TV's buttons ([chord], held together and let go), whether Back is how
/// ([backIsAction]: a remote's Back, a handheld's key, a phone's gesture) and a sentence appended to the body ([extra]).
struct StreamControl: Sendable, Hashable {
    let glyphs: [[HintButton]]
    let body: String
    let action: String
    let hint: String
    var arg: String? = nil
    var chord: Set<ShortcutButton> = []
    var backIsAction = false
    var extra: String? = nil
}

/// How long a press must last to be a hold, as the stream times Guide (``GuideTapHold``): milliseconds (Android `TUTORIAL_HOLD_MS`).
let tutorialHoldMs = 500.0

/// Uptime in milliseconds, the clock of the tutorial's holds (Android `SystemClock.uptimeMillis`).
func tutorialNow() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

enum TutorialPlan {
    /// The device's Back key (a phone's gesture, a handheld's key) and Guide (`TutorialPlan.kt:90`).
    static let backKey = HintButton.icon(Symbols.arrowBack)
    /// The handheld's own Back button: the arrow (Apple's controllers have no AYN cap).
    static let padBack = HintButton.icon(Symbols.arrowBack)
    static let guide = HintButton.pad(.guide)
    /// A touch control: the finger's gesture as the hint discs draw it.
    static let swipe = HintButton.icon(Symbols.touchGestures)
    static let pull = HintButton.icon(Symbols.swipeUp)

    /// How long a lesson waits for its control before it offers Continue, and how many wrong presses do the same (rule 1, no dead end).
    static let continueAfterMs = 6000
    static let continueAfterWrong = 2

    /// How long Y (or F) is held to skip the whole tutorial, the stream's hold.
    static let skipHoldMs = tutorialHoldMs

    /// The cards of "How do you play?": a TV offers its remote and a controller (never touch); any other device a controller, touch where
    /// it has a touch screen and the keyboard and mouse where one is connected (owner, 2026-12-16: only the inputs the device has).
    static func inputCards(_ device: TutorialDevice) -> [TutorialInput] {
        if device.tv { return [.remote, .controller] }
        return [.controller] + (device.touchscreen ? [.touch] : []) + (device.keyboard ? [.keyboard] : [])
    }

    /// The input the tutorial starts with: the kind used last where the device offers it, else the first card.
    static func startInput(_ device: TutorialDevice, used: TutorialInput) -> TutorialInput {
        let cards = inputCards(device)
        return cards.contains(used) ? used : cards[0]
    }

    /// The lessons [input] gets on [device]: all five, the stream menu only where the input can open it.
    static func lessons(_ input: TutorialInput, _ device: TutorialDevice) -> [LessonId] {
        LessonId.allCases.filter { $0 != .stream || streamControl(input, device) != nil }
    }

    /// The pages: the intro on a replay and for a returning player (1.7.0's full experience, owner 2026-12-15; the first run saw it
    /// before creating the profile), "How do you play?" where there is a choice, the lessons, the end.
    static func pages(_ input: TutorialInput, _ device: TutorialDevice, run: TutorialRun) -> [TutorialPage] {
        var pages: [TutorialPage] = []
        if run != .first { pages.append(.intro) }
        if inputCards(device).count > 1 { pages.append(.input) }
        let lessons = lessons(input, device)
        for (i, lesson) in lessons.enumerated() { pages.append(.learn(lesson, index: i, count: lessons.count)) }
        pages.append(.end)
        return pages
    }

    /// The page Back goes to from [index], or nil on the first page (Back there points at the way out, or leaves a replay).
    static func backTarget(_ index: Int) -> Int? { index - 1 >= 0 ? index - 1 : nil }

    /// What a card of "How do you play?" says about its input on this device.
    enum Presence: Sendable, Hashable { case connected, available }

    /// The badge of [input]'s card (`TutorialPlan.kt:142`): every input the device has right now wears one at once, not just the one
    /// used last (owner, 2026-12-15): a controller or a keyboard and mouse that is connected, a touch screen that is available. On a TV
    /// the controller and the remote are badged only while they are the input in use ([current]).
    static func presence(_ input: TutorialInput, _ device: TutorialDevice, padConnected: Bool, current: TutorialInput) -> Presence? {
        switch input {
        case .controller: (device.tv ? current == .controller : padConnected) ? .connected : nil
        case .keyboard: device.keyboardConnected ? .connected : nil
        case .touch: device.touchscreen ? .available : nil
        case .remote: current == .remote ? .connected : nil
        }
    }

    /// The first lesson after "How do you play?" (or the first page where there is none).
    static func firstLesson(_ pages: [TutorialPage]) -> Int { pages.firstIndex { $0.lesson != nil } ?? 0 }

    /// The end page's index: where Skip the tutorial goes.
    static func end(_ pages: [TutorialPage]) -> Int { pages.firstIndex(of: .end) ?? pages.count - 1 }

    /// How [input] opens the stream menu on [device] (`TutorialPlan.kt:160`): the try's glyphs and texts; nil where it cannot.
    static func streamControl(_ input: TutorialInput, _ device: TutorialDevice) -> StreamControl? {
        switch input {
        case .remote:
            return StreamControl(glyphs: [[.pad(.east)]], body: "tutorial_stream_body_remote", action: "tutorial_stream_try_remote",
                                 hint: "hint_stream_remote", backIsAction: true)
        case .touch:
            return StreamControl(glyphs: [[pull]] + (device.deviceBack ? [[backKey]] : []),
                                 body: device.deviceBack ? "tutorial_stream_touch_body" : "hint_stream_touch",
                                 action: "tutorial_stream_touch_try", hint: "hint_stream_touch", backIsAction: device.deviceBack)
        case .keyboard:
            return StreamControl(glyphs: [StreamMenuKeyboard.caps()], body: "tutorial_stream_body_keys", action: "tutorial_stream_try_keys",
                                 hint: "hint_stream_keys", arg: StreamMenuKeyboard.label())
        case .controller:
            // A TV keeps Guide / Home: the stored chord, else nothing (no lesson that asks for a key the TV takes)
            if device.tv {
                return device.menuButtons.isEmpty ? nil
                    // Android's text names its own TV system (Guide/Home belongs to Android on TV): the Apple text without it
                    : StreamControl(glyphs: [], body: "tutorial_stream_buttons_body", action: "tutorial_stream_tv_try", hint: "hint_stream_chord",
                                    chord: device.menuButtons)
            }
            switch device.pad {
            case .deck:
                return StreamControl(glyphs: [[guide]], body: "tutorial_stream_body_deck", action: "tutorial_stream_try_deck", hint: "hint_stream_deck")
            case .handheld where device.windowsBack:
                return StreamControl(glyphs: [[guide]], body: "tutorial_stream_guide_only_body", action: "tutorial_stream_guide_only_try",
                                     hint: "hint_stream_guide_only")
            case .handheld:
                return StreamControl(glyphs: [[padBack], [guide]], body: "tutorial_stream_body", action: "tutorial_stream_try",
                                     hint: "hint_stream_hand", backIsAction: true)
            case .playStation, .other, .xbox:
                let (body, action, hint) = switch device.pad {
                case .playStation: ("tutorial_stream_body_ps", "tutorial_stream_try_ps", "hint_stream_ps")
                case .other: ("tutorial_stream_body_guide", "tutorial_stream_try_guide", "hint_stream_guide")
                default: ("tutorial_stream_body_xbox", "tutorial_stream_try_xbox", "hint_stream_xbox")
                }
                // A pad on a phone or a handheld: the system's Back opens the menu too (not with the Windows Back preference)
                let gesture = device.deviceBack && !device.windowsBack
                return StreamControl(glyphs: [[guide]] + (gesture ? [[backKey]] : []), body: body, action: action, hint: hint,
                                     backIsAction: gesture, extra: gesture ? "tutorial_stream_back_gesture" : nil)
            }
        }
    }

    /// What lesson [id] says and asks for with [input] on [device] (`TutorialPlan.kt:193`).
    static func lesson(_ id: LessonId, _ input: TutorialInput, _ device: TutorialDevice) -> LessonText {
        let ps = input == .controller && device.pad == .playStation
        func pick(_ pad: String, _ playStation: String, _ touch: String, _ keys: String, _ remote: String) -> String {
            switch input {
            case .touch: touch
            case .keyboard: keys
            case .remote: remote
            case .controller: ps ? playStation : pad
            }
        }
        switch id {
        case .move:
            let move: HintButton = input == .touch ? swipe : input == .keyboard ? .key(.arrows) : .dpadHorizontal
            let select: [[HintButton]] = switch input {
            case .touch: [[.tap]]
            case .keyboard: [[.key(.returnKey)], [.click]]
            default: [[.pad(.south)]]
            }
            return LessonText(
                title: "tutorial_move_pick_title",
                body: pick("tutorial_move_body_pad", "tutorial_move_body_ps", "tutorial_move_body_touch", "tutorial_move_body_keys", "tutorial_move_body_remote"),
                steps: [
                    LessonStep(goal: .focusMove, glyphs: [[move]],
                               action: input == .touch ? "tutorial_swipe_try" : input == .keyboard ? "tutorial_move_try_keys" : "tutorial_move_try"),
                    LessonStep(goal: .select, glyphs: select,
                               action: pick("tutorial_choose_try", "tutorial_choose_try_ps", "tutorial_tap_try", "tutorial_choose_try_keys", "tutorial_choose_try_remote")),
                ])
        case .back:
            let glyphs: [[HintButton]] = switch input {
            case .touch: (device.deviceBack ? [[backKey]] : []) + [[.tap]]
            case .keyboard: [[.key(.escape)]]
            default: [[.pad(.east)]]
            }
            return LessonText(
                title: "tutorial_back_title",
                body: pick("tutorial_back_body", "tutorial_back_body_ps", "tutorial_back_body_touch", "tutorial_back_body_keys", "tutorial_back_body_remote"),
                steps: [LessonStep(goal: .closeMenu, glyphs: glyphs,
                                   action: pick("tutorial_back_try", "tutorial_back_try_ps", "tutorial_back_try_touch", "tutorial_back_try_keys", "tutorial_back_try_remote"))])
        case .info:
            let info: [[HintButton]] = switch input {
            case .touch: [[pull]]
            case .keyboard: [[.key(.arrowDown)], [.key(.scrollDown)]]
            default: [[.dpadDown]]
            }
            let options: [[HintButton]] = switch input {
            case .touch: [[.tap]]
            case .keyboard: [[.secondaryClick], [.key(.letterO)]]
            case .remote: [[.pad(.south)]]
            case .controller: [[.pad(.menuRight)]]
            }
            return LessonText(
                title: "tutorial_info_options_title",
                body: pick("tutorial_info_body_pad", "tutorial_info_body_ps", "tutorial_info_body_touch", "tutorial_info_body_keys", "tutorial_info_body_remote"),
                steps: [
                    LessonStep(goal: .info, glyphs: info,
                               action: input == .touch ? "tutorial_pull_try" : input == .keyboard ? "tutorial_info_try_keys" : "tutorial_info_try"),
                    LessonStep(goal: .options, glyphs: options,
                               action: pick("tutorial_options_try", "tutorial_options_try_ps", "tutorial_hold_touch_try", "tutorial_options_try_keys", "tutorial_options_try_remote")),
                ])
        case .stream:
            // lessons() offers the stream lesson only where the input has a control
            let control = streamControl(input, device)!
            return LessonText(title: "tutorial_stream_title", body: control.body,
                              steps: [LessonStep(goal: .streamMenu, glyphs: control.glyphs, action: control.action, arg: control.arg)],
                              bodyArg: control.arg, extra: control.extra)
        case .leave:
            let glyphs: [[HintButton]] = switch input {
            case .touch: [[.tap]]
            case .keyboard: [[.key(.returnKey)], [.click]]
            default: [[.pad(.south)]]
            }
            return LessonText(title: "tutorial_leave_title", body: "tutorial_leave_body",
                              steps: [LessonStep(goal: .disconnect, glyphs: glyphs,
                                                 action: input == .touch || input == .keyboard ? "tutorial_leave_touch_try" : "tutorial_leave_try")])
        }
    }

    /// Whether Back is what [id]'s page teaches with [input] (so it does not step back a page): the Back lesson, and the stream lesson
    /// where Back opens the menu.
    static func backIsLesson(_ id: LessonId?, _ input: TutorialInput, _ device: TutorialDevice) -> Bool {
        switch id {
        case .back: true
        case .stream: streamControl(input, device)?.backIsAction == true
        default: false
        }
    }

    /// The way out of every page for [input] (rule 2): Y skips a page and a held Y the tutorial; a remote has no Y, it focuses a pill.
    static func wayOut(_ input: TutorialInput) -> WayOut {
        switch input {
        case .remote: .skipPill
        case .touch: .tapPills
        case .controller, .keyboard: .holdY
        }
    }

    /// The controller kind for [family] on a device with [deck] (a Steam Deck) or a [builtIn] pad (a handheld): a PlayStation pad is
    /// one wherever it is connected; else the Deck's or the handheld's own controls; else a Nintendo or other pad, or an Xbox-style one
    /// (`FirstUseHintTexts.kt · padKind`).
    static func padKind(_ family: PadFamily, deck: Bool = false, builtIn: Bool = false) -> PadKind {
        if family == .dualSense || family == .dualShock { return .playStation }
        if deck { return .deck }
        if builtIn { return .handheld }
        if family == .nintendo { return .other }
        return .xbox
    }
}
