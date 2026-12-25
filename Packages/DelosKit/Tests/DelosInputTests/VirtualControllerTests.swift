import DelosCore
import Testing
@testable import DelosInput

/// DELOS Geranos on the lower half of a seated iPhone Duo is a controller to the interface (``MenuInput/virtualController(_:id:)``).
@MainActor @Suite(.serialized) struct VirtualControllerTests {
    private final class Log { var items: [(command: MenuCommand, count: Int)] = [] }
    private let device = Log(), log = Log()
    private var id: ObjectIdentifier { ObjectIdentifier(device) }

    private func input(after: Duration = .seconds(3600), every: Duration = .seconds(3600)) -> MenuInput {
        MenuInput(repeatAfter: after, repeatEvery: every, glyphs: ControllerGlyphs()) { [log] command, count in log.items.append((command, count)) }
    }

    @Test func everyButtonIsItsCommandOnceHoweverOftenTheStateComes() {
        let input = input()
        let presses: [(ControllerState, MenuCommand)] = [
            (ControllerState(buttons: .a), .accept), (ControllerState(buttons: .b), .back), (ControllerState(buttons: .x), .options),
            (ControllerState(buttons: .y), .toastAction), (ControllerState(buttons: .leftShoulder), .previousTab),
            (ControllerState(buttons: .rightShoulder), .nextTab), (ControllerState(leftTrigger: 0xFF), .previousSubTab),
            (ControllerState(rightTrigger: 0xFF), .nextSubTab), (ControllerState(buttons: .back), .menu), (ControllerState(buttons: .play), .options),
            (ControllerState(buttons: .up), .up), (ControllerState(leftStickX: 0x7FFE), .right), (ControllerState(leftStickY: -0x7FFE), .down),
        ]
        // DELOS Geranos sends each state three more times
        for (state, _) in presses {
            for _ in 0..<4 { input.virtualController(state, id: id) }
            for _ in 0..<4 { input.virtualController(ControllerState(), id: id) }
        }
        #expect(log.items.map(\.command) == presses.map(\.1))
        #expect(log.items.allSatisfy { $0.count == 0 })
        #expect(input.repeatTask == nil)
    }

    @Test func aHeldStickRepeatsUntilItIsReleased() async throws {
        let input = input(after: .milliseconds(5), every: .milliseconds(5))
        input.virtualController(ControllerState(leftStickY: 0x7FFE), id: id)
        // A thumb that trembles is no new press
        input.virtualController(ControllerState(leftStickX: 900, leftStickY: 0x7000), id: id)
        let repeating = try #require(input.repeatTask)
        for _ in 0..<400 where !log.items.contains(where: { $0.count > 0 }) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(log.items.filter { $0.count == 0 }.map(\.command) == [.up])
        #expect(log.items.contains { $0.count > 0 } && log.items.allSatisfy { $0.command == .up })
        input.virtualController(ControllerState(), id: id)
        #expect(repeating.isCancelled && input.repeatTask == nil)
    }

    @Test func theTextKeyboardGetsTheKeysFirst() {
        let input = input()
        var keys: [(MenuInput.PadKey, Bool)] = [], stick: (Double, Double)?, open = false
        input.capturePadKey = { key, down in
            guard open else { return false }
            keys.append((key, down))
            return true
        }
        input.capturePadStick = { x, y in
            guard open else { return false }
            stick = (x, y)
            return true
        }
        // A opens the keyboard and comes up while it is there; the next A outside it is a press again
        input.virtualController(ControllerState(buttons: .a), id: id)
        open = true
        input.virtualController(ControllerState(), id: id)
        input.virtualController(ControllerState(buttons: .x, leftStickY: 0x7FFF), id: id)
        #expect(log.items.map(\.command) == [.accept])
        #expect(keys.map(\.0) == [.accept, .space] && keys.map(\.1) == [false, true])
        #expect(stick.map { $0.0 == 0 && $0.1 == -1 } == true, "up, in the keyboard's downward y")
        open = false
        input.virtualController(ControllerState(), id: id)
        input.virtualController(ControllerState(buttons: .a), id: id)
        #expect(log.items.map(\.command) == [.accept, .accept])
    }

    /// The hints show a controller's buttons while DELOS Geranos drives, a finger's again without it; a real pad is not claimed.
    @Test func theHintsTakeItForAController() {
        let glyphs = ControllerGlyphs()
        let input = MenuInput(repeatAfter: .seconds(3600), repeatEvery: .seconds(3600), glyphs: glyphs) { _, _ in }
        glyphs.note(.touch)
        glyphs.virtualPad = true
        #expect(glyphs.kind == .touch)
        input.virtualController(ControllerState(buttons: .a), id: id)
        #expect(glyphs.kind == .controller && !glyphs.hasGamepad)
        glyphs.virtualPad = false
        #expect(glyphs.kind == .touch)
    }
}
