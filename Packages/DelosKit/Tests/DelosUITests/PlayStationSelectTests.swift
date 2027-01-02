import DelosCore
import DelosPlayStation
import Foundation
import GameController
import Testing
@testable import DelosInput
@testable import DelosUI

@Suite struct PlayStationSelectTests {
    private final class Clock: @unchecked Sendable {
        // Tests drive all callbacks synchronously on the calling thread.
        var now = 0
        var pending: [(Int, @Sendable () -> Void)] = []
        var buttons: [UInt32] = []

        func advance(to end: Int) {
            while let next = pending.indices.min(by: { pending[$0].0 < pending[$1].0 }), pending[next].0 <= end {
                let (at, action) = pending.remove(at: next)
                now = at
                action()
            }
            now = end
        }

        func input(_ type: ControllerType) throws -> PlayStationInput {
            let input = PlayStationInput(scheduleSelect: { [self] delay, action in
                pending.append((now + delay, action))
            }, observeButtons: { [self] in buttons.append($0) })
            try input.sendControllerArrival(number: 0, activeGamepadMask: 1, type: type,
                                            supportedButtons: [.back], capabilities: [])
            return input
        }
    }

    private func send(_ buttons: ControllerButtons, to input: PlayStationInput) throws {
        try input.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(buttons: buttons))
    }

    @Test func tapPulsesTouchpadFor80MillisecondsWithoutCreate() throws {
        let clock = Clock(), cross = PSButton.cross.mask, touchpad = PSButton.touchpad.mask
        let input = try clock.input(.xbox)
        try send([.back, .a], to: input)
        clock.advance(to: 499)
        try send([.a], to: input)
        clock.advance(to: 578)
        #expect(clock.buttons == [cross, cross | touchpad])
        clock.advance(to: 579)
        #expect(clock.buttons == [cross, cross | touchpad, cross])
    }

    @Test func holdSendsCreateAt500MillisecondsUntilRelease() throws {
        let clock = Clock(), share = PSButton.share.mask
        let input = try clock.input(.nintendo)
        try send([.back], to: input)
        clock.advance(to: 499)
        #expect(clock.buttons == [0])
        clock.advance(to: 500)
        try send([.back, .a], to: input)
        clock.advance(to: 800)
        try send([], to: input)
        clock.advance(to: 1000)
        #expect(clock.buttons == [0, share, share | PSButton.cross.mask, 0])
    }

    @Test func playStationPadStillSendsNativeCreateAndTouchpad() throws {
        let clock = Clock(), share = PSButton.share.mask, touchpad = PSButton.touchpad.mask
        let input = try clock.input(.playStation)
        try send([.back], to: input)
        clock.advance(to: 600)
        try send([.touchpad], to: input)
        try send([], to: input)
        #expect(clock.buttons == [share, touchpad, 0])
    }

    @Test func pendingHoldDoesNotFireAfterChangingControllerFamily() throws {
        let clock = Clock(), share = PSButton.share.mask
        let input = try clock.input(.xbox)
        try send([.back], to: input)
        try input.sendControllerArrival(number: 0, activeGamepadMask: 1, type: .playStation,
                                        supportedButtons: [.back], capabilities: [])
        try send([.back], to: input)
        clock.advance(to: 500)
        #expect(clock.buttons == [0, share])
    }

    /// The touch controls' Create is the console's Create at once, whichever pad was used before (`PsConnection.BUTTONS`, `MISC_FLAG`).
    @Test func theTouchControlsCreateIsCreate() throws {
        for type in [ControllerType.playStation, .xbox] {
            let clock = Clock(), input = try clock.input(type)
            try send([.misc], to: input)
            try send([], to: input)
            clock.advance(to: 1000)
            #expect(clock.buttons == [PSButton.share.mask, 0], "\(type)")
        }
    }

    /// A DualSense's touchpad has 1080 lines, a DualShock 4's 942 (`PsConnection.touchHeight`).
    @Test func aFingerReachesTheTouchpadsEdges() throws {
        for (ps5, bottom) in [(true, 1079), (false, 941)] {
            let input = PlayStationInput(ps5: ps5)
            for (at, x, y) in [(Float(0), 0, 0), (1, 1919, bottom), (1.2, 1919, bottom), (-0.1, 0, 0)] {
                try input.sendControllerTouch(number: 0, .move, pointerID: 3, x: at, y: at, pressure: 1)
                let finger = try #require(input.sent.touches.first)
                #expect(finger.x == x && finger.y == y && finger.id == 3)
            }
        }
    }

    /// The menu lets every finger of the touchpad go with one event.
    @Test func cancellingAllLeavesNoFinger() throws {
        let input = PlayStationInput()
        for finger in [UInt32(0), 1] { try input.sendControllerTouch(number: 0, .down, pointerID: finger, x: 0.5, y: 0.5, pressure: 1) }
        try input.sendControllerTouch(number: 0, .cancelAll, pointerID: 0, x: 0, y: 0, pressure: 0)
        #expect(input.sent.touches.isEmpty)
    }

    /// A DualSense that goes with a finger on its touchpad leaves the console only the touch controls' finger.
    @MainActor @Test func aControllerThatGoesLeavesNoFinger() {
        let console = PlayStationInput(), input = GameInput(sink: console) {}
        input.start()
        defer { input.stop() }
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        input.touchpadContact(.down, x: 0.5, y: 0.5)
        input.touch(0, x: 0.2, y: 0.2, from: ObjectIdentifier(pad))
        #expect(console.sent.touches.map(\.id) == [0, 0x60])
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
        #expect(console.sent.touches.map(\.id) == [0x60])
    }
}
