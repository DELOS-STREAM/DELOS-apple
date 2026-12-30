import GameController
import Foundation
#if os(macOS)
import AppKit
#endif
import Testing
@testable import DelosInput

/// One press is one command, whoever reports it and however the input kind and the keyboard's owner change around it: a
/// key's own repeat is no press, a key that came up can be pressed again, and the repeats are `MenuInput`'s alone.
@MainActor
@Suite(.serialized) struct MenuInputGatingTests {
    /// A `MenuInput` whose own repeats never fire: only presses and lifts are under test.
    private func input(_ log: Log) -> MenuInput {
        MenuInput(repeatAfter: .seconds(3600), repeatEvery: .seconds(3600)) { command, count in log.items.append((command, count)) }
    }

    final class Log {
        var items: [(MenuCommand, Int)] = []
        var commands: [MenuCommand] { items.map(\.0) }
    }

    @Test func disconnectForgetsTheDevicesButtonsAndStickButNotOtherDevices() {
        let log = Log()
        let input = input(log)
        defer { input.stop() }
        let controller = GCController.withExtendedGamepad(), other = GCController.withExtendedGamepad()
        let id = ObjectIdentifier(controller), otherID = ObjectIdentifier(other)
        input.press(.accept, from: "other", device: otherID)
        input.press(.accept, from: "button", device: id)
        input.stickMoved(x: 0.8, y: 0, from: id)
        input.disconnect(id)
        input.press(.accept, from: "other", device: otherID)
        input.press(.accept, from: "button", device: id)
        input.stickMoved(x: 0.8, y: 0, from: id)
        #expect(log.commands == [.accept, .accept, .right, .accept, .right])
    }

    /// Where holding A does something of its own, A counts when it is let go; held it is Options, once.
    @Test func aHeldAcceptIsOptionsAndAShortOneCountsOnItsRelease() async throws {
        let log = Log()
        let input = MenuInput(repeatAfter: .seconds(3600), repeatEvery: .seconds(3600), holdAfter: .milliseconds(30)) { command, count in log.items.append((command, count)) }
        defer { input.stop() }
        input.press(.accept, from: "a")
        input.lift("a")
        #expect(log.commands == [.accept], "nothing holds it back elsewhere")
        input.holdsAccept = { true }
        input.press(.accept, from: "a")
        #expect(log.commands == [.accept])
        input.lift("a")
        #expect(log.commands == [.accept, .accept])
        input.press(.accept, from: "a")
        for _ in 0..<200 where log.items.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        input.lift("a")
        #expect(log.commands == [.accept, .accept, .options])
        // A pad that goes away in the middle pressed nothing
        let pad = GCController.withExtendedGamepad(), id = ObjectIdentifier(pad)
        input.press(.accept, from: "b", device: id)
        input.disconnect(id)
        input.press(.accept, from: "a")
        input.forgetDown()
        input.lift("a")
        #expect(log.commands.count == 3)
    }

    @Test func disconnectNotificationCancelsTheHeldRepeat() throws {
        let log = Log()
        let input = MenuInput(repeatAfter: .milliseconds(1), repeatEvery: .milliseconds(1)) { command, count in
            log.items.append((command, count))
        }
        input.start()
        defer { input.stop() }
        let controller = GCController.withExtendedGamepad(), id = ObjectIdentifier(controller)
        input.press(.right, from: "button", device: id)
        let repeating = try #require(input.repeatTask)
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: controller)
        #expect(repeating.isCancelled)
        #expect(input.repeatTask == nil)
        input.press(.right, from: "button", device: id)
        #expect(log.commands == [.right, .right])
    }

    @Test func keyboardDisconnectForgetsItsHeldSources() {
        let log = Log()
        let input = input(log)
        input.start()
        defer { input.stop() }
        let keyboard = NSObject(), id = ObjectIdentifier(keyboard)
        input.press(.down, from: "key", input: .keyboard, device: id)
        NotificationCenter.default.post(name: .GCKeyboardDidDisconnect, object: keyboard)
        input.press(.down, from: "key", input: .keyboard, device: id)
        #expect(log.commands == [.down, .down])
    }

    @Test func unmappedButtonsAndTheRightStickUpdateControllerHints() {
        let log = Log()
        let glyphs = ControllerGlyphs()
        glyphs.debugForce(.controller)
        let input = MenuInput(repeatAfter: .seconds(3600), repeatEvery: .seconds(3600), glyphs: glyphs) { command, count in
            log.items.append((command, count))
        }
        let controller = GCController.withExtendedGamepad()
        let pad = controller.extendedGamepad!
        input.attach(controller)
        for button in [pad.leftTrigger, pad.rightTrigger, pad.rightThumbstickButton!] {
            glyphs.note(.touch)
            button.setValue(1)
            controller.physicalInputProfile.valueDidChangeHandler?(controller.physicalInputProfile, button)
            #expect(glyphs.kind == .controller)
            button.setValue(0)
        }
        glyphs.note(.touch)
        pad.rightThumbstick.setValueForXAxis(0.49, yAxis: 0)
        controller.physicalInputProfile.valueDidChangeHandler?(controller.physicalInputProfile, pad.rightThumbstick)
        #expect(glyphs.kind == .touch)
        pad.rightThumbstick.setValueForXAxis(0.5, yAxis: 0)
        controller.physicalInputProfile.valueDidChangeHandler?(controller.physicalInputProfile, pad.rightThumbstick)
        #expect(glyphs.kind == .controller)
    }

    /// tvOS reports a controller's X twice, as the pad's X and as Play/Pause (issue #54): one press is one `.options`, so
    /// the context menu opens and stays open, whichever report comes first; the Siri Remote's own Play/Pause still counts.
    @Test func aControllersXReportedAlsoAsPlayPauseIsOneOptions() {
        let log = Log()
        let input = input(log)
        let start = ContinuousClock.now
        var elapsed = Duration.zero
        input.clock = { start.advanced(by: elapsed) }
        let controller = GCController.withExtendedGamepad()
        let x = controller.extendedGamepad!.buttonX
        input.attach(controller)
        func press(_ pressed: Bool) { x.pressedChangedHandler?(x, pressed ? 1 : 0, pressed) }

        // The pad's X first, the system's Play/Pause at its release
        press(true)
        elapsed += .milliseconds(120)
        #expect(!input.acceptsPlayPause())
        press(false)
        elapsed += .milliseconds(5)
        #expect(!input.acceptsPlayPause())
        #expect(log.commands == [.options])

        // A held X: its Play/Pause is dropped however long it is held
        elapsed += .seconds(1)
        press(true)
        elapsed += .seconds(2)
        #expect(!input.acceptsPlayPause())
        press(false)
        #expect(log.commands == [.options, .options])

        // The system's Play/Pause first: the pad's X of the same press sends nothing more, its release frees it
        elapsed += .seconds(1)
        #expect(input.acceptsPlayPause())
        elapsed += .milliseconds(10)
        press(true)
        press(false)
        #expect(log.commands == [.options, .options])

        // The Siri Remote's Play/Pause, away from any X, and the next X are each a press
        elapsed += .seconds(1)
        #expect(input.acceptsPlayPause())
        elapsed += .seconds(1)
        press(true)
        press(false)
        #expect(log.commands == [.options, .options, .options])
    }

    #if os(macOS)
    @Test func appDeactivationForgetsHeldKeysAndStickState() {
        let log = Log()
        let input = input(log)
        input.start()
        defer { input.stop() }
        let device = GCController.withExtendedGamepad(), id = ObjectIdentifier(device)
        input.press(.down, from: "arrow", input: .keyboard)
        input.stickMoved(x: 0.8, y: 0, from: id)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        input.press(.down, from: "arrow", input: .keyboard)
        input.stickMoved(x: 0.8, y: 0, from: id)
        #expect(log.commands == [.down, .right, .down, .right])
    }
    #endif

    @Test func aSecondDownOfTheSameKeyIsTheSystemsRepeatNotAPress() {
        let log = Log()
        let input = input(log)
        input.press(.down, from: "key down", input: .keyboard)
        // The keyboard's own repeat reaches the app as more "down" events of the key that is still down
        for _ in 0..<5 { input.press(.down, from: "key down", input: .keyboard) }
        #expect(log.commands == [.down])
        input.lift("key down")
        input.press(.down, from: "key down", input: .keyboard)
        #expect(log.commands == [.down, .down])
    }

    @Test func aKeyAndAButtonAreTwoSources() {
        let log = Log()
        let input = input(log)
        input.press(.accept, from: "key return", input: .keyboard)
        input.press(.accept, from: "pad A")
        #expect(log.commands == [.accept, .accept])
        input.lift("key return")
        input.lift("pad A")
    }

    @Test func aTurnOfTheStickIsOneCommandPerDirection() {
        let log = Log()
        let input = input(log)
        input.press(.right, from: "stick right")
        input.lift("stick right")
        input.press(.down, from: "stick down")
        #expect(log.commands == [.right, .down])
    }

    @Test func forgettingWhatIsDownLetsAKeyThatLostItsUpBePressedAgain() {
        let log = Log()
        let input = input(log)
        input.press(.right, from: "key right", input: .keyboard)
        // The app lost the keyboard (another app, a locked screen) and the "up" never came
        input.forgetDown()
        input.press(.right, from: "key right", input: .keyboard)
        #expect(log.commands == [.right, .right])
    }

    @Test func endingTheRepeatsKeepsTheKeyDownSoItsOwnRepeatIsStillNoPress() {
        let log = Log()
        let input = input(log)
        input.press(.down, from: "key down", input: .keyboard)
        // The stream menu opens while the key is held: the repeats end, but the key is still down
        input.cancelRepeats()
        input.press(.down, from: "key down", input: .keyboard)
        #expect(log.commands == [.down])
    }

    @Test func theKindOfInputFollowsRealPressesAndNotTheKeyboardsRepeat() {
        let glyphs = ControllerGlyphs.shared
        let before = glyphs.kind
        defer { glyphs.note(before) }
        let log = Log()
        let input = input(log)
        input.press(.down, from: "key down", input: .keyboard)
        #expect(glyphs.kind == .keyboard)
        // The player touches the screen while the key is still down: the key's repeats must not take the hints back
        glyphs.note(.touch)
        input.press(.down, from: "key down", input: .keyboard)
        #expect(glyphs.kind == .touch)
        input.lift("key down")
        // A fresh press of the key is the keyboard again
        input.press(.down, from: "key down", input: .keyboard)
        #expect(glyphs.kind == .keyboard)
        input.lift("key down")
    }

    @Test func onlyTheDirectionsRepeat() {
        for command in [MenuCommand.up, .down, .left, .right] { #expect(MenuInput.repeats(command)) }
        for command in [MenuCommand.accept, .back, .previousTab, .nextTab, .menu, .options, .toastAction] { #expect(!MenuInput.repeats(command)) }
    }

    @Test func aHeldDirectionRepeatsWithItsCountAndAnotherPressTakesTheRepeatsOver() async {
        let log = Log()
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        let input = MenuInput(repeatAfter: .milliseconds(1), repeatEvery: .milliseconds(1)) { command, count in
            log.items.append((command, count))
            continuation.yield(count)
        }
        input.press(.right, from: "key right", input: .keyboard)
        // Wait for events, not for a time: the second repeat of the hold
        for await count in stream where count >= 2 { break }
        input.press(.up, from: "key up", input: .keyboard)
        // Up took the repeats over: from here on the commands are Up's
        for await count in stream where count >= 2 && log.commands.last == .up { break }
        input.lift("key up")
        input.lift("key right")
        continuation.finish()
        #expect(log.items.first?.0 == .right && log.items.first?.1 == 0)
        let afterTakeover = log.items.drop { $0.0 != .up }
        #expect(afterTakeover.allSatisfy { $0.0 == .up })
        #expect(afterTakeover.first?.1 == 0)
    }
}
