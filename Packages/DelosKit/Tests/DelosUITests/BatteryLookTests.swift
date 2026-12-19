import Testing
@testable import DelosUI

/// The status bar's battery (Android `BatteryLookTest`; Steam Deck, 2026-12-19: a charging 61 % read as a red battery over a red hero).
@MainActor @Suite struct BatteryLookTests {
    @Test func theChargeIsRedOnlyWhenLowAndNotCharging() {
        #expect(!BatteryStatus(level: 0.61, charging: true).low)
        #expect(!BatteryStatus(level: 0.61, charging: false).low)
        #expect(!BatteryStatus(level: 0.10, charging: true).low)
        #expect(BatteryStatus(level: 0.20, charging: false).low)
    }

    @Test func theEmptyWellIsOpaqueAndNeutralSoNoArtShowsThroughItAsAColour() {
        let light = RGBA(red: 0xF2 / 255, green: 0xF4 / 255, blue: 0xFA / 255)
        let dark = RGBA(red: 0x14 / 255, green: 0x16 / 255, blue: 0x1C / 255)
        for text in [light, dark] {
            let well = BatteryIndicator.well(text: text)
            #expect(well.alpha == 1)
            #expect(abs(well.red - well.green) < 0.03 && abs(well.green - well.blue) < 0.03)
        }
        // Dark under light text, light under dark text: the outline and the green stand out of it
        #expect(BatteryIndicator.well(text: light).red < 0.3)
        #expect(BatteryIndicator.well(text: dark).red > 0.7)
    }
}
