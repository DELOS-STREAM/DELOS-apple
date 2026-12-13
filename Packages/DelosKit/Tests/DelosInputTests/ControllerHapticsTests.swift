import Testing
@testable import DelosInput

@MainActor
struct ControllerHapticsTests {
    private final class Clock { var milliseconds: Double = 0 }
    private struct Failure: Error {}
    private final class Output: HapticMotorOutput {
        var levels: [Int] = []
        var pulses: [Double] = []
        var sharpnesses: [Float?] = []
        var stops = 0
        /// How many of the next set calls fail (CoreHaptics -4899 on the Kishi).
        var failing = 0
        var interrupted: (@MainActor () -> Void)?
        func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
            if failing > 0 { failing -= 1; throw Failure() }
            levels.append(amplitude)
            pulses.append(pulseMilliseconds)
            sharpnesses.append(sharpness)
        }
        func stop() throws { stops += 1 }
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

    @Test func aFailedEngineIsStoppedAndANewOneTakesTheHeldLevel() {
        // A failed engine let go while running left the Kishi's haptics failing with -4899 on every new engine; the level a
        // PC host holds must reach the new engine at once, not wait for the host's next change
        let failed = Output()
        failed.failing = 1
        let replacement = Output()
        var made = 0
        var failures = 0
        let motor = ControllerHaptics.Motor(output: failed, remake: { made += 1; return replacement }, nowMilliseconds: { 0 }) { _ in
            failures += 1
        }
        motor.set(low: 40 * 257, profile: RumbleProfile())
        #expect(failed.stops == 1)
        #expect(made == 1)
        #expect(failures == 1)
        #expect(replacement.levels == [40])
        #expect(motor.amplitude == 40)
        motor.set(low: 60 * 257, profile: RumbleProfile())
        #expect(failed.levels.isEmpty)
        #expect(replacement.levels == [40, 60])
    }

    @Test func aFailedPulsePlaysSteadyOnTheNewEngine() {
        let failed = Output()
        failed.failing = 1
        let replacement = Output()
        let motor = ControllerHaptics.Motor(output: failed, remake: { replacement }, nowMilliseconds: { 0 }) { _ in }
        motor.set(low: 65535, profile: RumblePreset.pulsing.profile)
        #expect(replacement.pulses == [0])
    }

    @Test func aFailingReplacementIsStoppedTooAndTheNextLevelMakesAnother() {
        let first = Output()
        first.failing = 1
        let second = Output()
        second.failing = 1
        let third = Output()
        var outputs = [second, third]
        var failures = 0
        let motor = ControllerHaptics.Motor(output: first, remake: { outputs.removeFirst() }, nowMilliseconds: { 0 }) { _ in
            failures += 1
        }
        motor.set(low: 40 * 257, profile: RumbleProfile())
        #expect(failures == 2)
        #expect(first.stops == 1 && second.stops == 1)
        #expect(motor.amplitude == 0)
        motor.set(low: 50 * 257, profile: RumbleProfile())
        #expect(third.levels == [50])
    }

    @Test func aSystemStoppedEngineGetsTheSameLevelAgain() {
        let output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { 0 }) { _ in Issue.record("Output failed") }
        motor.set(low: 40 * 257, profile: RumbleProfile())
        output.interrupted?()
        motor.set(low: 40 * 257, profile: RumbleProfile())
        #expect(output.levels == [40, 40])
    }

    @Test func anotherFeelStartsWithoutTheOldProblem() {
        // Android makes a new RumblePlayback for a new profile; the stream menu marked every preset "Problem" after one failed
        guard !ControllerHaptics.deviceAvailable else { return }
        let haptics = ControllerHaptics()
        haptics.rumble(low: 65535, high: 65535)
        #expect(haptics.problem == .noAmplitudeControl)
        var configuration = RumbleConfiguration()
        configuration.applyPreset(.soft)
        haptics.rumble(low: 0, high: 0)
        haptics.configuration = configuration
        #expect(haptics.problem == nil)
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
