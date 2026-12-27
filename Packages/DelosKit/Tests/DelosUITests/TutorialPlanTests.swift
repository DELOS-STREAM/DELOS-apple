import DelosInput
import Testing
@testable import DelosUI

/// The tutorial remaster's plan (owner, 2026-12-16; Android `TutorialPlanTest`): which inputs and lessons each device profile gets,
/// what they ask for, where Back goes, which inputs wear a badge.
@Suite struct TutorialPlanTests {
    private let odin = TutorialDevice(pad: .handheld)
    private let phoneXbox = TutorialDevice(pad: .xbox)
    private let phoneDualSense = TutorialDevice(pad: .playStation)
    private let tv = TutorialDevice(tv: true, touchscreen: false, menuButtons: [.select, .start])
    private var tvNoChord: TutorialDevice { var d = tv; d.menuButtons = []; return d }
    private let desktop = TutorialDevice(touchscreen: false, keyboard: true, deviceBack: false)
    private let deck = TutorialDevice(touchscreen: true, keyboard: true, pad: .deck, deviceBack: false)
    /// The Apple devices: an iPad or iPhone (touch, no system Back), a Mac (keyboard and mouse), an Apple TV.
    private let iPad = TutorialDevice(touchscreen: true, keyboard: false, deviceBack: false)
    private let mac = TutorialDevice(touchscreen: false, keyboard: true, keyboardConnected: true, deviceBack: false)

    /// The lessons of every device; iPhone Duo's own come before them (``DuoLessonTests``).
    private let everywhere: [LessonId] = [.move, .back, .info, .stream, .leave]

    private func lessons(_ input: TutorialInput, _ device: TutorialDevice) -> [LessonId] {
        TutorialPlan.pages(input, device, run: .first).compactMap(\.lesson)
    }

    @Test func aTVOffersItsRemoteAndAControllerNeverTouch() {
        #expect(TutorialPlan.inputCards(tv) == [.remote, .controller])
    }

    @Test func otherDevicesOfferOnlyTheInputsTheyHave() {
        #expect(TutorialPlan.inputCards(odin) == [.controller, .touch])
        #expect(TutorialPlan.inputCards(desktop) == [.controller, .keyboard])
        #expect(TutorialPlan.inputCards(deck) == [.controller, .touch, .keyboard])
        #expect(TutorialPlan.inputCards(iPad) == [.controller, .touch])
        #expect(TutorialPlan.inputCards(mac) == [.controller, .keyboard])
    }

    @Test func aDeviceWithOneInputHasNoInputPage() {
        let pages = TutorialPlan.pages(.controller, TutorialDevice(touchscreen: false), run: .first)
        #expect(!pages.contains(.input))
        #expect(pages.first?.lesson != nil)
    }

    @Test func everyInputOfEveryProfileGetsTheFiveLessonsItCanComplete() {
        for device in [odin, phoneXbox, phoneDualSense, desktop, deck, iPad, mac] {
            for input in TutorialPlan.inputCards(device) {
                #expect(lessons(input, device) == everywhere, "\(device) \(input)")
            }
        }
        #expect(lessons(.remote, tv) == everywhere)
        #expect(lessons(.controller, tv) == everywhere)
    }

    @Test func aPadOnATVWithoutStreamMenuButtonsGetsNoStreamLesson() {
        #expect(lessons(.controller, tvNoChord) == everywhere.filter { $0 != .stream })
        // The remote's Back still opens the menu
        #expect(lessons(.remote, tvNoChord) == everywhere)
    }

    @Test func aReplayAndAReturningPlayerStartOnTheIntroTheFirstRunOnTheInputs() {
        #expect(TutorialPlan.pages(.controller, odin, run: .replay).first == .intro)
        #expect(TutorialPlan.pages(.controller, odin, run: .first).first == .input)
        #expect(TutorialPlan.pages(.controller, odin, run: .returning).first == .intro)
        #expect(TutorialPlan.pages(.controller, odin, run: .first).last == .end)
    }

    @Test func backStepsOnePageBackAndStopsAtTheFirst() {
        let pages = TutorialPlan.pages(.controller, odin, run: .first)
        for i in 1..<pages.count { #expect(TutorialPlan.backTarget(i) == i - 1) }
        #expect(TutorialPlan.backTarget(0) == nil)
        // No chapter cards: Back from a lesson lands on the page before it, which never moves on by itself
        let stream = pages.firstIndex { $0.lesson == .stream }!
        #expect(pages[TutorialPlan.backTarget(stream)!].lesson != nil)
    }

    @Test func theStreamLessonAsksForTheControlTheDeviceHas() {
        // A pad: the stream menu buttons together (Guide is the PC's, DELOS-android#320), and a handheld's Back
        let selectStart: Set<ShortcutButton> = [.select, .start]
        let handheld = TutorialPlan.streamControl(.controller, odin)!
        #expect(handheld.chord == selectStart)
        #expect(handheld.glyphs.allSatisfy { !$0.contains(TutorialPlan.guide) })
        #expect(handheld.backIsAction)
        // The Windows Back preference keeps Back for the Game Bar: the buttons alone
        var windows = odin
        windows.windowsBack = true
        #expect(TutorialPlan.streamControl(.controller, windows)!.chord == selectStart)
        #expect(!TutorialPlan.streamControl(.controller, windows)!.backIsAction)
        // Buttons the player turned off: no lesson that asks for them
        var off = odin
        off.menuButtons = []
        #expect(TutorialPlan.streamControl(.controller, off) == nil)
        // A Steam Deck: R4 on release, text only. L4 is Guide and Steam keeps its own button.
        let deckControl = TutorialPlan.streamControl(.controller, deck)!
        #expect(deckControl.key == .deckR4)
        #expect(deckControl.glyphs.isEmpty)
        #expect(deckControl.chord.isEmpty)
        #expect(!deckControl.backIsAction)
        #expect(handheld.key == nil)
        // A TV: the stored chord, no Guide
        #expect(TutorialPlan.streamControl(.controller, tv)!.chord == tv.menuButtons)
        // A remote: its Back
        let remote = TutorialPlan.streamControl(.remote, tv)!
        #expect(remote.glyphs == [[.pad(.east)]])
        #expect(remote.backIsAction)
        // A keyboard: Control-Shift-M (three caps in one chord)
        #expect(TutorialPlan.streamControl(.keyboard, desktop)!.glyphs.first?.count == 3)
        // A pad on a phone: the buttons, or the phone's Back gesture (one sentence more); on a computer, and on every Apple device,
        // the buttons alone
        #expect(TutorialPlan.streamControl(.controller, phoneXbox)!.backIsAction)
        #expect(!TutorialPlan.streamControl(.controller, desktop)!.backIsAction)
        #expect(TutorialPlan.streamControl(.controller, desktop)!.chord == selectStart)
        #expect(TutorialPlan.streamControl(.controller, iPad)!.chord == selectStart)
        #expect(TutorialPlan.streamControl(.controller, iPad)!.extra == nil)
    }

    @Test func touchWithoutASystemBackSwipesUpFromTheBottom() {
        let touch = TutorialPlan.streamControl(.touch, iPad)!
        #expect(touch.glyphs == [[TutorialPlan.pull]])
        #expect(touch.body == "hint_stream_touch" && !touch.backIsAction)
        // A phone with a Back gesture names it too
        #expect(TutorialPlan.streamControl(.touch, odin)!.body == "tutorial_stream_touch_body")
    }

    @Test func touchLessonsUseGesturesNeverPadButtons() {
        for id in everywhere {
            for step in TutorialPlan.lesson(id, .touch, odin).steps {
                #expect(step.glyphs.joined().allSatisfy { if case .pad = $0 { false } else { true } }, "\(id) \(step.glyphs)")
            }
        }
    }

    @Test func aRemoteNeverAsksForAKeyItLacks() {
        // OK (A), Back (B), the arrows and a held OK: nothing else
        let allowed: Set<HintButton> = [.pad(.south), .pad(.east), .dpadHorizontal, .dpadDown]
        for id in everywhere {
            for step in TutorialPlan.lesson(id, .remote, tv).steps {
                #expect(step.glyphs.joined().allSatisfy(allowed.contains), "\(id) \(step.glyphs)")
            }
        }
    }

    @Test func backIsTheLessonOnlyWhereItTeachesIt() {
        #expect(TutorialPlan.backIsLesson(.back, .controller, odin))
        #expect(TutorialPlan.backIsLesson(.stream, .controller, odin))
        var windows = odin
        windows.windowsBack = true
        #expect(!TutorialPlan.backIsLesson(.stream, .controller, windows))
        #expect(!TutorialPlan.backIsLesson(.move, .controller, odin))
        #expect(!TutorialPlan.backIsLesson(.info, .remote, tv))
    }

    @Test func everyInputHasAWayOut() {
        #expect(TutorialPlan.wayOut(.remote) == .skipPill)
        #expect(TutorialPlan.wayOut(.touch) == .tapPills)
        #expect(TutorialPlan.wayOut(.controller) == .holdY)
        #expect(TutorialPlan.wayOut(.keyboard) == .holdY)
    }

    @Test func onlyTheStepsAItselfDoesNeverOfferContinue() {
        let move = TutorialPlan.lesson(.move, .controller, odin).steps
        #expect(!move[0].selfConfirming)
        #expect(move[1].selfConfirming)
        #expect(TutorialPlan.lesson(.leave, .controller, odin).steps.count == 1)
        #expect(TutorialPlan.lesson(.leave, .controller, odin).steps[0].selfConfirming)
        #expect(!TutorialPlan.lesson(.stream, .controller, odin).steps[0].selfConfirming)
    }

    @Test func theInputInUseStartsTheTutorialWhereTheDeviceOffersIt() {
        #expect(TutorialPlan.startInput(odin, used: .touch) == .touch)
        #expect(TutorialPlan.startInput(tv, used: .touch) == .remote)
        #expect(TutorialPlan.startInput(desktop, used: .remote) == .controller)
    }

    @Test func theControllerKindFollowsThePadAndTheDevice() {
        #expect(TutorialPlan.padKind(.dualSense, builtIn: true) == .playStation)
        #expect(TutorialPlan.padKind(.dualShock) == .playStation)
        #expect(TutorialPlan.padKind(.xbox, builtIn: true) == .handheld)
        #expect(TutorialPlan.padKind(.generic, deck: true, builtIn: true) == .deck)
        #expect(TutorialPlan.padKind(.nintendo) == .other)
        #expect(TutorialPlan.padKind(.generic) == .xbox)
    }

    @Test func everyInputTheDeviceHasWearsItsBadgeAtOnce() {
        let handheld = TutorialDevice(touchscreen: true, keyboard: true, keyboardConnected: true)
        func p(_ input: TutorialInput, _ d: TutorialDevice, _ pad: Bool, _ current: TutorialInput) -> TutorialPlan.Presence? {
            TutorialPlan.presence(input, d, padConnected: pad, current: current)
        }
        // A pad in hand does not hide the touch screen or the keyboard
        #expect(p(.controller, handheld, true, .controller) == .connected)
        #expect(p(.touch, handheld, true, .controller) == .available)
        #expect(p(.keyboard, handheld, true, .controller) == .connected)
        // Touching the screen does not take the pad's badge away
        #expect(p(.controller, handheld, true, .touch) == .connected)
        #expect(p(.controller, handheld, false, .touch) == nil)
        // A keyboard card offered without a keyboard plugged in has no badge
        #expect(p(.keyboard, TutorialDevice(keyboard: true, keyboardConnected: false), false, .touch) == nil)
        // A TV's own gamepad-like devices are no controller in hand
        let tv = TutorialDevice(tv: true, touchscreen: false)
        #expect(p(.controller, tv, true, .remote) == nil)
        #expect(p(.remote, tv, true, .remote) == .connected)
    }

    @Test func theEndPageNamesWhatComesNext() {
        #expect(TutorialEndKind.of(.first, benchmarkNext: true, paired: true) == .benchmark)
        #expect(TutorialEndKind.of(.replay, benchmarkNext: false, paired: false) == .done)
        #expect(TutorialEndKind.of(.returning, benchmarkNext: false, paired: true) == .done)
        #expect(TutorialEndKind.of(.returning, benchmarkNext: false, paired: false) == .pair)
        #expect(TutorialEndKind.of(.first, benchmarkNext: false, paired: true) == .pair)
    }

    @Test func everyLessonStringExists() {
        // Each key the plan names is in the catalog (a missing one would show its name)
        for device in [odin, phoneXbox, phoneDualSense, desktop, deck, tv, iPad, mac] {
            for input in TutorialPlan.inputCards(device) {
                for id in TutorialPlan.lessons(input, device) {
                    let text = TutorialPlan.lesson(id, input, device)
                    for key in [text.title, text.body] + text.steps.map(\.action) + [text.extra].compactMap({ $0 }) {
                        #expect(L(key) != key, "\(key)")
                    }
                }
                if let control = TutorialPlan.streamControl(input, device) { #expect(L(control.hint) != control.hint, "\(control.hint)") }
            }
        }
    }
}
