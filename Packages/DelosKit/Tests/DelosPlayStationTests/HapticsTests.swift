import Testing
@testable import DelosPlayStation

struct PlayStationHapticsTests {
    private func pcm(_ samples: [(Int16, Int16)]) -> [UInt8] {
        samples.flatMap { left, right in
            let l = UInt16(bitPattern: left), r = UInt16(bitPattern: right)
            return [UInt8(truncatingIfNeeded: l), UInt8(l >> 8), UInt8(truncatingIfNeeded: r), UInt8(r >> 8)]
        }
    }

    @Test func signedStereoPeakRetainsBriefImpactInsteadOfAveragingItAway() {
        var haptics = PSHaptics()
        var samples = Array(repeating: (Int16(0), Int16(0)), count: 64)
        samples[20] = (-960, 1280) // Mean reduction gave 0; unit peaks are 30 and 40 of 255.
        let update = haptics.receive(pcm(samples), nowMilliseconds: 0)
        #expect(update?.first == true)
        #expect(update?.strength == PSHaptics.Strength(left: 30, right: 40))
        #expect(haptics.receive(pcm([(.min, .max)]), nowMilliseconds: 10)?.strength == .init(left: 255, right: 255))
    }

    @Test func silentFirstUnitIsObservableAndMalformedUnitsDoNotRefreshIdle() {
        var haptics = PSHaptics()
        #expect(haptics.receive([0, 1, 2], nowMilliseconds: 0) == nil)
        let first = haptics.receive(pcm([(0, 0)]), nowMilliseconds: 1)
        #expect(first?.first == true)
        #expect(first?.strength == nil)
        #expect(haptics.receive(pcm([(640, -960)]), nowMilliseconds: 10)?.first == false)
        #expect(haptics.receive([0], nowMilliseconds: 100) == nil)
        #expect(haptics.stopIfIdle(nowMilliseconds: 109) == nil)
        #expect(haptics.stopIfIdle(nowMilliseconds: 110) == .zero)
        #expect(haptics.stopIfIdle(nowMilliseconds: 200) == nil)
    }

    @Test func repeatedStrengthRefreshesTimeoutAndExplicitSilenceStops() {
        var haptics = PSHaptics()
        let unit = pcm([(640, -1280)])
        #expect(haptics.receive(unit, nowMilliseconds: 0)?.strength == .init(left: 20, right: 40))
        #expect(haptics.receive(unit, nowMilliseconds: 90)?.strength == nil)
        #expect(haptics.stopIfIdle(nowMilliseconds: 100) == nil)
        #expect(haptics.receive(pcm([(0, 0)]), nowMilliseconds: 110)?.strength == .zero)
        #expect(haptics.stopIfIdle(nowMilliseconds: 210) == nil)
    }

    @Test func diagnosticsReportPeakOncePerSecondEvenWhenStrengthDoesNotChange() {
        var haptics = PSHaptics()
        for i in 0..<100 {
            let strength: Int16 = i == 50 ? 1280 : 640
            _ = haptics.receive(pcm([(strength, 0)]), nowMilliseconds: Double(i * 10))
            #expect(haptics.takeDiagnosticPeak(nowMilliseconds: Double(i * 10)) == nil)
        }
        #expect(haptics.takeDiagnosticPeak(nowMilliseconds: 1000) == 40)
        #expect(haptics.takeDiagnosticPeak(nowMilliseconds: 1001) == nil)
        _ = haptics.receive(pcm([(960, 0)]), nowMilliseconds: 1010)
        _ = haptics.stopIfIdle(nowMilliseconds: 1110)
        #expect(haptics.takeDiagnosticPeak(nowMilliseconds: 2000) == 30)
        #expect(haptics.takeDiagnosticPeak(nowMilliseconds: 3000) == nil)
        var nextSession = PSHaptics()
        #expect(nextSession.receive(pcm([(640, 0)]), nowMilliseconds: 4000)?.first == true)
    }

    @Test func classicRumbleUsesUnsignedMotorBytesAndRejectsShortMessages() {
        #expect(PSHaptics.classicRumble([7, 20, 255]) == .init(left: 20, right: 255))
        #expect(PSHaptics.classicRumble([0, 0, 0]) == .zero)
        #expect(PSHaptics.classicRumble([]) == nil)
        #expect(PSHaptics.classicRumble([7, 40]) == nil)
    }
}
