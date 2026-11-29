import Testing
@testable import DelosInput

@MainActor
struct ControllerHapticsTests {
    private final class Clock { var milliseconds: Double = 0 }
    private final class Output: HapticMotorOutput {
        var levels: [Int] = []
        var pulses: [Double] = []
        var stops = 0
        var resets = 0
        func set(amplitude: Int, pulseMilliseconds: Double) throws {
            levels.append(amplitude)
            pulses.append(pulseMilliseconds)
        }
        func stop() throws { stops += 1 }
        func reset() { resets += 1 }
    }

    @Test func pcStrengthsPresetsAndImmediateZeroRemainUnchanged() {
        let output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { 0 }) { _ in
            Issue.record("Unexpected haptic output failure")
        }
        defer { motor.stop() }
        motor.set(low: 20 * 257, profile: RumbleProfile())
        motor.set(low: 40 * 257, profile: RumbleProfile())
        motor.set(low: 0, profile: RumbleProfile())
        #expect(output.levels == [20, 40, 0])
        motor.set(low: 65535, profile: RumblePreset.soft.profile)
        #expect(motor.amplitude == 178)
        motor.set(low: 0, profile: RumblePreset.soft.profile)
        #expect(motor.amplitude == 0)
        motor.set(low: 20 * 257, profile: RumblePreset.pulsing.profile)
        #expect(output.pulses.last == 20)
    }
}
