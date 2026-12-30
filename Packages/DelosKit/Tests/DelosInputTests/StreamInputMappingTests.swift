import CoreGraphics
import DelosCore
import Foundation
import Testing
@testable import DelosInput

@Suite struct GamepadMappingTests {
    @Test func eachButtonSetsItsFlag() {
        let cases: [(WritableKeyPath<GamepadSnapshot, Bool>, ControllerButtons)] = [
            (\.a, .a), (\.b, .b), (\.x, .x), (\.y, .y), (\.up, .up), (\.down, .down), (\.left, .left), (\.right, .right),
            (\.leftShoulder, .leftShoulder), (\.rightShoulder, .rightShoulder),
            (\.leftStickButton, .leftStick), (\.rightStickButton, .rightStick),
            (\.menu, .play), (\.options, .back), (\.home, .special),
            (\.paddle1, .paddle1), (\.paddle2, .paddle2), (\.paddle3, .paddle3), (\.paddle4, .paddle4),
            (\.touchpadButton, .touchpad), (\.share, .misc),
        ]
        for (button, flag) in cases {
            var pad = GamepadSnapshot()
            pad[keyPath: button] = true
            #expect(GamepadMapping.buttons(pad) == flag, "\(flag)")
        }
        // The flags are the protocol's values (Limelight.h)
        #expect(ControllerButtons.a.rawValue == 0x1000)
        #expect(ControllerButtons.play.rawValue == 0x0010)
        #expect(ControllerButtons.back.rawValue == 0x0020)
        #expect(ControllerButtons.special.rawValue == 0x0400)
    }

    @Test func sticksScaleToSigned16BitWithUpPositive() {
        #expect(GamepadMapping.stick(1) == 32767)
        #expect(GamepadMapping.stick(-1) == -32767)
        #expect(GamepadMapping.stick(0) == 0)
        #expect(GamepadMapping.stick(0.5) == 16384)
        // Out of range and invalid values never overflow
        #expect(GamepadMapping.stick(1.7) == 32767)
        #expect(GamepadMapping.stick(-3) == -32767)
        #expect(GamepadMapping.stick(.nan) == 0)
        var pad = GamepadSnapshot()
        pad.leftStickY = 1
        pad.rightStickX = -1
        let state = GamepadMapping.state(pad)
        #expect(state.leftStickY == 32767 && state.rightStickX == -32767 && state.leftStickX == 0)
    }

    @Test func triggersScaleTo0Through255() {
        #expect(GamepadMapping.trigger(0) == 0)
        #expect(GamepadMapping.trigger(1) == 255)
        #expect(GamepadMapping.trigger(0.5) == 128)
        #expect(GamepadMapping.trigger(-0.2) == 0)
        #expect(GamepadMapping.trigger(2) == 255)
    }

    @Test func controllersGetTheLowestFreeNumber() {
        var slots = ControllerSlots<String>()
        #expect(slots.number(for: "a") == 0)
        #expect(slots.number(for: "b") == 1)
        #expect(slots.number(for: "a") == 0)
        #expect(slots.mask == 0b11)
        #expect(slots.remove("a") == 0)
        #expect(slots.mask == 0b10)
        #expect(slots.number(for: "c") == 0)
        for i in 0..<14 { _ = slots.number(for: "x\(i)") }
        #expect(slots.mask == 0xFFFF)
        #expect(slots.number(for: "seventeenth") == nil)
    }
}

/// Select + Start and the player's own buttons beside them (`ButtonShortcutTest.kt`).
@Suite struct MenuShortcutsTests {
    /// Presses and lets go of [order] with what a profile [stored]; returns how often the menu opens and what the host still sees pressed.
    private func press(_ stored: [String], _ order: [ShortcutButton], release: [ShortcutButton]? = nil) -> (opened: Int, stuck: Set<ShortcutButton>) {
        var menu = MenuShortcuts(additional: MenuShortcuts.additional(stored))
        var held: Set<ShortcutButton> = [], opened = 0, onTheHost: Set<ShortcutButton> = []
        func send() {
            let (swallowed, open) = menu.update(held)
            onTheHost = held.subtracting(swallowed)
            if open { opened += 1 }
        }
        for button in order { held.insert(button); send() }
        for button in release ?? order { held.remove(button); send() }
        return (opened, onTheHost)
    }

    /// The owner's rule (2026-12-28) for every stream and controller: whatever is stored, Select + Start open the menu, once.
    @Test(arguments: [[], ["paddle1"], ["l3", "r3"], ["select", "start"], ["start"], ["select"], ["select", "start", "l3"], ["select", "l3"]] as [[String]])
    func selectAndStartAlwaysOpenTheMenuOnceAndNothingStaysPressed(stored: [String]) {
        for order in [[ShortcutButton.select, .start], [.start, .select]] {
            for release in [order, order.reversed()] {
                let result = press(stored, order, release: release)
                #expect(result.opened == 1 && result.stuck.isEmpty, "\(stored) \(order) \(release)")
            }
        }
    }

    @Test func thePlayersOwnButtonsOpenItToo() {
        let own: [([String], [ShortcutButton])] = [
            (["paddle1"], [.paddle1]), (["l3", "r3"], [.l3, .r3]), (["select", "start", "l3"], [.select, .l3, .start]), (["start"], [.start]),
            (["key:58"], [.key(58)])]
        for (stored, buttons) in own {
            let result = press(stored, buttons)
            #expect(result.opened == 1 && result.stuck.isEmpty, "\(stored)")
        }
        #expect(press([], [.paddle1]).opened + press([], [.l3, .r3]).opened + press(["paddle1"], [.l3, .r3]).opened == 0, "nothing else does")
    }

    /// A combination recorded by an earlier version is kept; absent, cleared and Select + Start itself (the old default) are none.
    @Test func whatIsStoredIsReadAsTheButtonsBesideSelectAndStart() {
        #expect(MenuShortcuts.additional([]).isEmpty)
        #expect(MenuShortcuts.additional(["start", "select"]).isEmpty)
        #expect(MenuShortcuts.additional(["l3", "r3"]) == [.l3, .r3])
    }
}

/// One shortcut of the stream menu (`ButtonShortcutTest` of DELOS for Android), fed the buttons held at each moment.
@Suite struct MenuShortcutTests {
    /// The buttons kept from the host and whether the menu opened, for each moment in turn.
    private func run(_ buttons: Set<ShortcutButton>, _ states: [Set<ShortcutButton>]) -> (kept: [Set<ShortcutButton>], open: Int) {
        var shortcut = MenuShortcut(buttons: buttons)
        let results = states.map { shortcut.update($0) }
        return (results.map(\.swallowed), results.filter(\.open).count)
    }

    @Test func l3AndR3OpenTheMenuWhenReleasedInEitherOrder() {
        #expect(run([.l3, .r3], [[.l3], [.l3, .r3], [.r3], []]).open == 1)
        #expect(run([.l3, .r3], [[.r3], [.l3, .r3], [.r3], []]).open == 1)
        #expect(run([.l3, .r3], [[.l3], [.l3, .r3], [.l3], []]).open == 1)
    }

    @Test func opensOnTheLastReleaseNotBefore() {
        var shortcut = MenuShortcut(buttons: [.l3, .r3])
        let opened = [[.l3], [.l3, .r3], [.l3], []].map { shortcut.update($0).open }
        #expect(opened == [false, false, false, true])
    }

    @Test func oneButtonAloneNeverOpensAndAlwaysReachesTheGame() {
        let result = run([.l3, .r3], [[.l3], [], [.r3], [], [.l3], [], [.r3], []])
        #expect(result.open == 0)
        #expect(result.kept.allSatisfy { $0.isEmpty })
    }

    @Test func aButtonHeldAndReportedAgainDoesNotCountTwice() {
        #expect(run([.l3, .r3], [[.l3], [.l3], [.l3], []]).open == 0)
    }

    @Test func otherButtonsPressedAlongDoNotOpenOrDisturbIt() {
        let result = run([.l3, .r3], [[.a], [.a, .l3], [.a, .l3, .x], [.l3, .x], [.l3, .r3, .x], [.l3, .x], [.x], []])
        #expect(result.open == 1)
        #expect(result.kept.allSatisfy { !$0.contains(.a) && !$0.contains(.x) })
    }

    @Test func onlyTheCompletingButtonIsKeptFromTheGameSoEveryPressedButtonGetsItsRelease() {
        // The game saw L3 go down, so it must see it go up; R3 (and its release) never reaches it
        #expect(run([.l3, .r3], [[.l3], [.l3, .r3], [.l3], []]).kept == [[], [.r3], [], []])
        // The other release order: L3's release completes it and still reaches the game
        #expect(run([.l3, .r3], [[.l3], [.l3, .r3], [.r3], []]).kept == [[], [.r3], [.r3], []])
        // Both at once: both are kept
        #expect(run([.l3, .r3], [[.l3, .r3, .x], []]).kept == [[.l3, .r3], []])
    }

    @Test func theSameStateSeenTwiceChangesNothing() {
        #expect(run([.l3, .r3], [[.l3], [.l3], [.l3, .r3], [.l3, .r3], [.r3], [.r3], [], []]).open == 1)
    }

    @Test func otherCombinationsWork() {
        let combos: [Set<ShortcutButton>] = [[.start, .select], [.l1, .r1], [.home], [.l1, .r1, .start], [.l2, .paddle1]]
        for combo in combos {
            #expect(run(combo, [combo, []]).open == 1, "\(combo)")
        }
    }

    @Test func theButtonsAreReadFromTheControllerAndTakenOutOfTheStateThePCGets() {
        var pad = GamepadSnapshot()
        pad.leftStickButton = true
        pad.rightTriggerPressed = true
        pad.rightTrigger = 0.9
        pad.home = true
        pad.share = true
        pad.up = true
        // The D-pad is never part of a shortcut
        #expect(ShortcutButton.pressed(pad) == [.l3, .r2, .home, .share])
        var state = GamepadMapping.state(pad)
        ShortcutButton.remove([.l3, .r2, .share], from: &state)
        #expect(state.buttons == [.special, .up])
        #expect(state.rightTrigger == 0)
    }

    @Test func storedNamesRoundTripInLabelOrderAndUnknownNamesAreDropped() {
        #expect(ShortcutButton.stored([.r3, .l3, .start]) == ["l3", "r3", "start"])
        #expect(ShortcutButton.parse(["r3", "l3", "touchpad", "dpadUp"]) == [.l3, .r3])
    }
}

/// Recording the stream menu's buttons (`ButtonCaptureLayer` of DELOS for Android).
@Suite struct MenuButtonRecorderTests {
    /// What the recorder returns for each moment in turn.
    private func record(_ states: [Set<ShortcutButton>]) -> (results: [Set<ShortcutButton>?], combination: [ShortcutButton]) {
        var recorder = MenuButtonRecorder()
        let results = states.map { recorder.update($0) }
        return (results, recorder.combination)
    }

    @Test func theButtonsHeldTogetherAreSavedOnceAllAreLetGo() {
        let run = record([[.l1], [.l1, .r1], [.r1], [], [.a], []])
        // Saved when the last is let go; once saved, nothing more
        #expect(run.results == [nil, nil, nil, [.l1, .r1], nil, nil])
        #expect(run.combination == [.l1, .r1])
    }

    @Test func oneButtonWorksAndNothingIsSavedBeforeAPress() {
        #expect(record([[], [.paddle1], []]).results == [nil, nil, [.paddle1]])
    }

    @Test func aButtonLetGoAndPressedAgainWhileAnotherIsHeldCountsOnce() {
        let run = record([[.start], [.start, .select], [.select], [.start, .select], []])
        #expect(run.combination == [.start, .select])
        #expect(run.results.last == [.start, .select])
    }

    @Test func itGivesUpAfterTenSeconds() {
        #expect(MenuButtonRecorder.idle == .seconds(10))
    }
}

/// The capture of every controller's buttons: a combination from two controllers, an idle timeout and a cancel.
@MainActor
@Suite struct MenuButtonCaptureTests {
    @Test func buttonsOfTwoControllersFormOneCombination() {
        var saved: Set<ShortcutButton>??
        let capture = MenuButtonCapture { saved = .some($0) }
        let pads = (NSObject(), NSObject())
        let one = ObjectIdentifier(pads.0), two = ObjectIdentifier(pads.1)
        capture.update([.l3], from: one)
        capture.update([.r3], from: two)
        #expect(capture.combination == [.l3, .r3])
        capture.update([], from: one)
        #expect(saved == nil)
        capture.update([], from: two)
        #expect(saved == .some([.l3, .r3]))
    }

    @Test func withoutAPressItEndsUnchanged() async throws {
        var saved: Set<ShortcutButton>?? = nil
        let capture = MenuButtonCapture(idle: .milliseconds(30)) { saved = .some($0) }
        capture.start()
        try await Task.sleep(for: .milliseconds(300))
        #expect(saved == .some(nil))
    }

    /// The A that opened the recording is still down as it begins: it counts only once it was let go and pressed again.
    @Test func whatIsHeldAtTheStartCountsOnlyAfterItWasLetGo() {
        var saved: Set<ShortcutButton>??
        let capture = MenuButtonCapture { saved = .some($0) }
        let pad = NSObject(), id = ObjectIdentifier(pad)
        capture.begin(holding: [id: [.a]], keys: [0x28])
        capture.update([.a], from: id, at: .now + .seconds(1))
        capture.key(0x28, pressed: true, at: .now + .seconds(1))
        #expect(capture.combination.isEmpty)
        // Another button beside it is the player's choice
        capture.update([.a, .paddle1], from: id, at: .now + .seconds(1))
        capture.update([.a], from: id, at: .now + .seconds(1))
        #expect(saved == .some([.paddle1]), "the held A is not waited for")
        saved = nil
        let again = MenuButtonCapture { saved = .some($0) }
        again.begin(holding: [id: [.a]], keys: [0x28])
        again.update([], from: id, at: .now + .seconds(1))
        again.key(0x28, pressed: false, at: .now + .seconds(1))
        #expect(saved == nil && again.combination.isEmpty, "letting go of it saves nothing")
        again.update([.a], from: id, at: .now + .seconds(2))
        again.key(0x28, pressed: true, at: .now + .seconds(2))
        again.update([], from: id, at: .now + .seconds(2))
        again.key(0x28, pressed: false, at: .now + .seconds(2))
        #expect(saved == .some([.a, .key(0x28)]))
    }

    /// The press that opened it may reach this listener only after the start (the Mac's keys come to the interface another way), and a double press
    /// is still the opening one.
    @Test func aPressRightAfterTheStartIsTheOneThatOpenedIt() {
        var saved: Set<ShortcutButton>??
        let capture = MenuButtonCapture { saved = .some($0) }
        capture.begin(holding: [:], keys: [])
        capture.key(0x28, pressed: true)
        capture.key(0x28, pressed: false, at: .now + .seconds(1))
        #expect(saved == nil && capture.combination.isEmpty)
        capture.key(0x28, pressed: true, at: .now + .seconds(1))
        capture.key(0x28, pressed: false, at: .now + .seconds(1))
        #expect(saved == .some([.key(0x28)]))
    }

    /// The interface acts on a press and the recording ends with a release: the button that ends it does nothing under it.
    @Test func theButtonThatEndsItIsNoCommand() {
        var commands: [MenuCommand] = [], recording = true
        let input = MenuInput(repeatAfter: .seconds(9), repeatEvery: .seconds(9), glyphs: ControllerGlyphs()) { command, _ in
            if !recording { commands.append(command) }
        }
        let capture = MenuButtonCapture { _ in recording = false }
        let pad = NSObject(), id = ObjectIdentifier(pad)
        for (command, button) in [(MenuCommand.accept, ShortcutButton.a), (.back, .b), (.accept, .key(0x28))] {
            input.press(command, from: AnyHashable("\(button)"))
            capture.update([button], from: id)
        }
        capture.update([], from: id)
        #expect(!recording)
        for button in [ShortcutButton.a, .b, .key(0x28)] { input.lift(AnyHashable("\(button)")) }
        #expect(commands.isEmpty)
        input.press(.accept, from: AnyHashable("a"))
        #expect(commands == [.accept], "the next one is")
    }

    @Test func aCancelEndsItUnchangedOnce() {
        var calls = 0
        let capture = MenuButtonCapture { result in
            calls += 1
            #expect(result == nil)
        }
        capture.cancel()
        capture.cancel()
        capture.update([.a], from: ObjectIdentifier(NSObject()))
        capture.update([], from: ObjectIdentifier(NSObject()))
        #expect(calls == 1)
    }
}

/// Home is Guide on the PC from the press and never opens the stream menu (`GuideTapHoldTest` of DELOS for Android,
/// DELOS-android#320), driven by a fake clock.
@Suite struct GuideTapHoldTests {
    /// The gesture with a fake clock: milliseconds since the test started.
    private final class Clock {
        var now: Int64 = 1_000
        var g = GuideTapHold()
        func advance(_ ms: Int64) { now += ms }
        func down() -> Bool { g.pressGuide(now) }
        func up() -> GuideTapHold.Action { g.onUp() }
        func reset() -> Bool { g.reset() }
    }

    private let c = Clock()

    @Test func guideIsGuideOnThePcFromThePressAndNeverOpensTheMenu() {
        #expect(c.down(), "Guide goes down at once")
        #expect(c.g.isGuideDown)
        c.advance(50)
        #expect(!c.down(), "a repeat of the held button changes nothing")
        c.advance(30)
        #expect(c.up() == .guideUp, "a short press is still Guide, no menu")
        #expect(!c.g.isGuideDown)
    }

    @Test func aStrayUpDoesNothing() {
        _ = c.down()
        _ = c.up()
        #expect(c.up() == GuideTapHold.Action.none)
    }

    @Test func resetForgetsAPressAndSaysWhetherGuideWasDown() {
        _ = c.down()
        #expect(c.reset())
        #expect(c.up() == GuideTapHold.Action.none)
        #expect(c.down(), "a new press works after a reset")
        _ = c.up()
        #expect(!c.reset())
    }

    @Test func theHoldTimeIsHalfASecond() {
        #expect(GuideTapHold.holdMilliseconds == 500)
    }
}

@Suite struct KeyboardMappingTests {
    @Test func lettersDigitsAndFunctionKeys() {
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x04) == 0x41)  // A
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x1D) == 0x5A)  // Z
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x1E) == 0x31)  // 1
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x27) == 0x30)  // 0
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x62) == 0x60)  // keypad 0
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x61) == 0x69)  // keypad 9
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x3A) == 0x70)  // F1
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x45) == 0x7B)  // F12
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x68) == 0x7C)  // F13
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x73) == 0x87)  // F24
    }

    @Test func specialKeysFollowMoonlight() {
        let expected: [Int: UInt8] = [
            0x28: 0x0D, 0x29: 0x1B, 0x2A: 0x08, 0x2B: 0x09, 0x2C: 0x20, 0x4F: 0x27, 0x50: 0x25, 0x51: 0x28, 0x52: 0x26,
            0x4C: 0x2E, 0x58: 0x0D, 0xE0: 0xA2, 0xE1: 0xA0, 0xE2: 0xA4, 0xE3: 0x5B, 0xE7: 0x5C, 0x64: 0xE2,
        ]
        for (usage, vk) in expected { #expect(KeyboardMapping.virtualKey(hidUsage: usage) == vk, "\(usage)") }
        // Keys the host has no code for
        #expect(KeyboardMapping.virtualKey(hidUsage: 0x32) == nil)
        #expect(KeyboardMapping.virtualKey(hidUsage: 0) == nil)
        #expect(KeyboardMapping.mappedUsages.contains(0x04) && !KeyboardMapping.mappedUsages.contains(0x32))
    }

    @Test func codesCarryThePrefixAndModifiersFollowTheHeldKeys() {
        #expect(KeyboardMapping.keyCode(0x41) == Int16(bitPattern: 0x8041))
        #expect(KeyboardMapping.modifiers(held: []) == [])
        #expect(KeyboardMapping.modifiers(held: [0xE5, 0x04]) == .shift)
        #expect(KeyboardMapping.modifiers(held: [0xE0, 0xE6, 0xE3]) == [.control, .alt, .meta])
    }
}

@Suite struct TouchMouseTests {
    // `StreamMenuSwipeTest` of DELOS for Android

    /// The band is the bottom 18 % of the window, down to the edge itself: the player swipes "up from the bottom edge", and what
    /// the system leaves to the stream there is the menu's. (Android keeps a strip at the edge for its system.)
    @Test(arguments: [1080.0, 1320, 1398, 2007, 2853])
    func theSwipeStartsInTheBandDownToTheEdge(height: Double) {
        #expect(StreamMenuSwipe.starts(y: height * 0.82 + 1, height: height))
        #expect(!StreamMenuSwipe.starts(y: height * 0.82 - 1, height: height))
        #expect(StreamMenuSwipe.starts(y: height - 1, height: height))
        #expect(StreamMenuSwipe.starts(y: height, height: height))
    }

    @Test func aSurfaceWithoutASizeHasNoBand() {
        #expect(!StreamMenuSwipe.starts(y: 0, height: 0))
    }

    @Test func opensAtDistanceThreshold() {
        let start = CGPoint(x: 500, y: 1000)
        #expect(StreamMenuSwipe.opens(start: start, now: CGPoint(x: 500, y: 1000 - 130), height: 1080))
        #expect(!StreamMenuSwipe.opens(start: start, now: CGPoint(x: 500, y: 1000 - 129), height: 1080))
        #expect(!StreamMenuSwipe.opens(start: start, now: CGPoint(x: 500, y: 1010), height: 1080))
    }

    @Test func mostlyHorizontalDragIsRejected() {
        #expect(!StreamMenuSwipe.opens(start: CGPoint(x: 100, y: 1000), now: CGPoint(x: 400, y: 800), height: 1080))
        #expect(!StreamMenuSwipe.opens(start: CGPoint(x: 400, y: 1000), now: CGPoint(x: 100, y: 800), height: 1080))
        #expect(!StreamMenuSwipe.opens(start: CGPoint(x: 100, y: 1000), now: CGPoint(x: 300, y: 800), height: 1080))
        #expect(StreamMenuSwipe.opens(start: CGPoint(x: 100, y: 1000), now: CGPoint(x: 150, y: 800), height: 1080))
    }

    @Test func aTouchInTheBandReachesTheGameUntilItIsAClearSwipe() {
        var swipe = MenuSwipe()
        // A tap in the band is the game's
        #expect(swipe.began(1, at: CGPoint(x: 500, y: 1000), height: 1080) == .pass)
        #expect(swipe.moved(1, to: CGPoint(x: 505, y: 995), height: 1080) == .pass)
        #expect(swipe.ended(1) == .pass)
        // A swipe up: passes until recognized, captured once, then consumed to its end
        #expect(swipe.began(2, at: CGPoint(x: 500, y: 1000), height: 1080) == .pass)
        let moves = [950.0, 870, 700].map { swipe.moved(2, to: CGPoint(x: 500, y: $0), height: 1080) }
        #expect(moves == [.pass, .capture, .consume])
        #expect(swipe.ended(2) == .consume)
        // Above the band: never the menu's
        #expect(swipe.began(3, at: CGPoint(x: 500, y: 500), height: 1080) == .pass)
        #expect(swipe.moved(3, to: CGPoint(x: 500, y: 100), height: 1080) == .pass)
        #expect(swipe.ended(3) == .pass)
    }

    @Test func aSecondFingerKeepsTheGestureForTheGame() {
        var swipe = MenuSwipe()
        #expect(swipe.began(1, at: CGPoint(x: 500, y: 1000), height: 1080) == .pass)
        #expect(swipe.began(2, at: CGPoint(x: 700, y: 1000), height: 1080) == .pass)
        #expect(swipe.moved(1, to: CGPoint(x: 500, y: 700), height: 1080) == .pass)
        #expect(swipe.ended(1) == .pass)
        #expect(swipe.ended(2) == .pass)
    }
}
