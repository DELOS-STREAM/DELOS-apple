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

    @Test(arguments: [10, 15, 20])
    func consoleSmallChangingStrengthsStayFeltWithoutRestarting(interval: Int) {
        let clock = Clock(), output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { clock.milliseconds }) { _ in
            Issue.record("Unexpected haptic output failure")
        }
        defer { motor.stop() }
        var previous = 0
        var changedAt: Double = -80
        for i in 0..<40 {
            clock.milliseconds = Double(i * interval)
            let raw = UInt16(20 + (i * 7) % 21) * 257
            motor.set(low: raw, profile: RumbleProfile(), source: .playStation)
            #expect(motor.amplitude >= 64)
            if motor.amplitude != previous {
                #expect(clock.milliseconds - changedAt >= 80)
                changedAt = clock.milliseconds
                previous = motor.amplitude
            }
        }
        #expect(output.levels.allSatisfy { $0 > 0 })
        #expect(output.pulses.allSatisfy { $0 == 0 })
        #expect(output.levels.count <= (40 * interval) / 80 + 1)
        #expect(output.stops == 0)
        #expect(output.resets == 0)

        // The protocol's 100 ms inactivity stop arrives after the final held level has expired.
        clock.milliseconds += 100
        motor.set(low: 0, profile: RumbleProfile(), source: .playStation)
        #expect(motor.amplitude == 0)
        #expect(output.levels.last == 0)
    }

    @Test func consoleShortBurstHoldsThenStopsWithoutAnotherPacket() {
        let clock = Clock(), output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { clock.milliseconds }) { _ in
            Issue.record("Unexpected haptic output failure")
        }
        defer { motor.stop() }
        motor.set(low: 30 * 257, profile: RumbleProfile(), source: .playStation)
        let held = motor.amplitude
        clock.milliseconds = 15
        motor.set(low: 0, profile: RumbleProfile(), source: .playStation)
        clock.milliseconds = 79
        motor.updateConsole()
        #expect(motor.amplitude == held)
        #expect(held >= 64)
        clock.milliseconds = 80
        motor.updateConsole()
        #expect(output.levels == [held, 0])
        // There is no minimum silence between separate bursts.
        clock.milliseconds = 90
        motor.set(low: 1 * 257, profile: RumbleProfile(), source: .playStation)
        #expect(motor.amplitude == 64)
        motor.stop()
        #expect(motor.amplitude == 0)
        #expect(output.stops == 1)
    }

    @Test func consoleChannelsAndCombinedLocalityPreserveWeakRightMotor() {
        var left = ConsoleRumbleChannel(), right = ConsoleRumbleChannel(), combined = ConsoleRumbleChannel()
        #expect(left.set(low: 0, nowMilliseconds: 0) == 0)
        #expect(right.set(low: 20 * 257, nowMilliseconds: 0) >= 64)
        #expect(combined.set(low: 0, high: 20 * 257, nowMilliseconds: 0) == right.amplitude)
        #expect(combined.set(low: 65535, high: 0, nowMilliseconds: 80) == 255)
        #expect(combined.nextUpdateMilliseconds(now: 80) == nil)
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
