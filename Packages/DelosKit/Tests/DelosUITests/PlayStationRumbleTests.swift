import Testing
@testable import DelosInput
@testable import DelosPlayStation

/// The wire reducer and actual motor scheduler meet here, with only the physical output replaced by a recording sink.
@MainActor
struct PlayStationRumbleTests {
    private final class Clock { var now: Double = 0 }
    private final class Output: HapticMotorOutput {
        var levels: [Int] = []
        var resets = 0
        var onLevel: ((Int) -> Void)?
        func set(amplitude: Int, pulseMilliseconds: Double) throws {
            #expect(pulseMilliseconds == 0)
            levels.append(amplitude)
            onLevel?(amplitude)
        }
        func stop() throws {}
        func reset() { resets += 1 }
    }

    @Test(arguments: [10, 15, 20])
    func realisticPCMUnitsReachSustainedConsoleMotors(interval: Int) {
        let clock = Clock(), output = Output()
        let motor = ControllerHaptics.Motor(output: output, nowMilliseconds: { clock.now }) { _ in
            Issue.record("Unexpected haptic output failure")
        }
        defer { motor.stop() }
        var haptics = PSHaptics()
        for unit in 0..<40 {
            clock.now = Double(unit * interval)
            let strength = 20 + (unit * 7) % 21
            let sample = UInt16(strength * 32)
            // One stereo impulse in 64 frames; the old mean reducer returned zero for all of these units.
            var pcm = [UInt8](repeating: 0, count: 64 * 4)
            pcm[80] = UInt8(truncatingIfNeeded: sample)
            pcm[81] = UInt8(sample >> 8)
            pcm[82] = pcm[80]
            pcm[83] = pcm[81]
            if let level = haptics.receive(pcm, nowMilliseconds: clock.now)?.strength {
                // PlayStationLiveStream expands each unsigned byte into the full UInt16 host-event range.
                motor.set(low: UInt16(level.left) * 257, high: UInt16(level.right) * 257,
                          profile: RumbleProfile(), source: .playStation)
            }
            #expect(motor.amplitude >= 64)
        }
        #expect(output.levels.allSatisfy { $0 >= 64 })
        #expect(output.resets == 0)
        clock.now += 99
        #expect(haptics.stopIfIdle(nowMilliseconds: clock.now) == nil)
        clock.now += 1
        if let stop = haptics.stopIfIdle(nowMilliseconds: clock.now) {
            motor.set(low: UInt16(stop.left) * 257, high: UInt16(stop.right) * 257,
                      profile: RumbleProfile(), source: .playStation)
        }
        #expect(motor.amplitude == 0)
        #expect(output.levels.last == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func heldSilenceIsIssuedByTheTimerWithoutAnotherPCMUnit() async {
        let output = Output()
        let motor = ControllerHaptics.Motor(output: output) { _ in Issue.record("Unexpected haptic output failure") }
        defer { motor.stop() }
        motor.set(low: 30 * 257, profile: RumbleProfile(), source: .playStation)
        let held = motor.amplitude
        // Await the actual scheduled output, not a wall-clock sleep: unrelated main-actor UI tests may occupy the actor.
        await withCheckedContinuation { continuation in
            output.onLevel = { amplitude in
                guard amplitude == 0 else { return }
                output.onLevel = nil
                continuation.resume()
            }
            motor.set(low: 0, profile: RumbleProfile(), source: .playStation)
            #expect(motor.amplitude == held)
        }
        #expect(motor.amplitude == 0)
        #expect(output.levels == [held, 0])
    }
}
