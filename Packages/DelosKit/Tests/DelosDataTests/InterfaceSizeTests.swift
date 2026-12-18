import Testing
@testable import DelosData

/// Settings → Appearance → Interface scale: its choices, the row's steps and what a stored profile reads (Android
/// InterfaceSizeTest).
@Suite struct InterfaceSizeTests {
    @Test func theChoicesRunFrom80To120WithAutomaticInTheMiddle() {
        #expect(InterfaceSize.options == [80, 85, 90, 95, 100, 105, 110, 115, 120])
        #expect(InterfaceSize.options.firstIndex(of: InterfaceSize.automatic) == InterfaceSize.options.count / 2)
        #expect(InterfaceSize.factor(InterfaceSize.automatic) == 1)
        #expect(abs(InterfaceSize.factor(120) - 1.2) < 1e-9)
    }

    @Test func aStepIsHeldAtTheEnds() {
        #expect(InterfaceSize.step(100, by: 1) == 105)
        #expect(InterfaceSize.step(100, by: -1) == 95)
        #expect(InterfaceSize.step(120, by: 1) == 120)
        #expect(InterfaceSize.step(80, by: -1) == 80)
    }

    @Test func readingKeepsTheStoredSizeOnItsSteps() {
        #expect(InterfaceSize.read(nil) == InterfaceSize.automatic)
        #expect(InterfaceSize.read(85) == 85)
        // Out of range or off its step: the nearest choice
        #expect(InterfaceSize.read(300) == 120)
        #expect(InterfaceSize.read(10) == 80)
        #expect(InterfaceSize.read(93) == 95)
    }
}
