import Testing
@testable import DelosInput

/// What this device plays of player 1's rumble (`ControllerHandlerRumbleTest` of DELOS for Android).
@Suite struct DeviceRumbleTests {
    private func configuration(enabled: Bool = true, fallback: Bool = false) -> RumbleConfiguration {
        var configuration = RumbleConfiguration()
        (configuration.enabled, configuration.deviceFallback) = (enabled, fallback)
        return configuration
    }

    private func held(pad: Bool = false, rumbles: Bool = false) -> DeviceRumble {
        var rumble = DeviceRumble()
        (rumble.low, rumble.high, rumble.hasPad, rumble.padRumbles) = (0x8000, 0x1000, pad, rumbles)
        return rumble
    }

    private func next(_ rumble: inout DeviceRumble, _ configuration: RumbleConfiguration, _ touch: Bool?) -> [UInt16]? {
        rumble.next(configuration, touch: touch).map { [$0.low, $0.high] }
    }

    @Test func touchPlayRumblesOnTheDeviceAndTheSwitchEndsWhatTheGameHolds() {
        var rumble = held()
        #expect(next(&rumble, configuration(), true) == [0x8000, 0x1000])
        #expect(next(&rumble, configuration(), false) == [0, 0])
        #expect(next(&rumble, configuration(), false) == nil, "once")
        #expect(next(&rumble, configuration(), true) == [0x8000, 0x1000], "and back")
        #expect(next(&rumble, configuration(enabled: false), true) == [0, 0], "with Gamepad rumble off nothing vibrates")
    }

    @Test func theTouchSwitchCountsAlsoWhereAGamepadsRumbleMayPlayHere() {
        var rumble = held()
        #expect(next(&rumble, configuration(fallback: true), false) == nil)
    }

    @Test func aGamepadThatTakesOverEndsTheTouchRumble() {
        var rumble = held()
        _ = rumble.next(configuration(), touch: true)
        (rumble.hasPad, rumble.padRumbles) = (true, true)
        #expect(next(&rumble, configuration(), true) == [0, 0])
    }

    @Test func aGamepadWithoutMotorsMayRumbleHere() {
        var rumble = held(pad: true)
        #expect(next(&rumble, configuration(), true) == nil)
        #expect(next(&rumble, configuration(fallback: true), true) == [0x8000, 0x1000])
        var own = held(pad: true, rumbles: true)
        #expect(next(&own, configuration(fallback: true), nil) == nil)
    }
}
