import Testing
@testable import DelosInput

@MainActor
struct ControllerHapticsTests {
    private final class Clock { var milliseconds: Double = 0 }
    private final class Output: HapticMotorOutput {
        var levels: [Int] = []
        var pulses: [Double] = []
        var sharpnesses: [Float?] = []
        var stops = 0
        var resets = 0
        func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
            levels.append(amplitude)
            pulses.append(pulseMilliseconds)
            sharpnesses.append(sharpness)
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

    @Test func intensityScalesClampsAndTurnsOff() {
        let output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { 0 }) { _ in Issue.record("Output failed") }
        defer { motor.stop() }
        motor.set(low: 32768, profile: .init(), strength: 50)
        #expect(motor.amplitude == 64)
        motor.set(low: 65535, profile: .init(), strength: 200)
        #expect(motor.amplitude == 255)
        motor.set(low: 65535, profile: .init(), strength: 0)
        #expect(motor.amplitude == 0)
    }

    @Test func hapticUsesMaximumSharpnessAndOtherPresetsKeepDefault() {
        let output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { 0 }) { _ in Issue.record("Output failed") }
        defer { motor.stop() }
        motor.set(low: 4096, profile: RumblePreset.haptic.profile)
        #expect(output.sharpnesses.last! == 1)
        motor.set(low: 4096, profile: RumblePreset.original.profile)
        #expect(output.sharpnesses.last! == nil)
    }

    @Test func aPatternOfFixedLengthIsStartedAgainWhenItEnds() {
        // A controller's continuous event never ends; the device's 30 s event and every pulsed pattern are restarted at
        // their end, which no event outlasts
        #expect(CoreHapticMotorOutput.patternSeconds(pulse: 0, endless: true) == nil)
        for (pulse, endless) in [(0.0, false), (0.04, true), (0.25, false)] {
            let seconds = CoreHapticMotorOutput.patternSeconds(pulse: pulse, endless: endless)
            #expect(seconds == (pulse > 0 ? CoreHapticMotorOutput.pulsedPatternSeconds : CoreHapticMotorOutput.deviceEventSeconds))
            let end = CoreHapticMotorOutput.events(pulse: pulse, endless: endless).map { $0.relativeTime + $0.duration }.max()!
            #expect(end <= seconds! + 1e-9)
        }
    }
}
