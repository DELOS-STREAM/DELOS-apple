import DelosCore
import DelosPlayStation
import Foundation
import Testing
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
}
