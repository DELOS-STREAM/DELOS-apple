#if os(macOS)
import Testing
@testable import DelosUI

@Suite struct MacUpdateCardTests {
    /// Check now is a row of every platform's settings, and its offer comes over the page it was pressed on.
    @Test func anOfferAskedForComesOverEverySettingsScreen() {
        var settings: [Screen] = [.settings, .playStationSettings(ps5: true), .playStationSettings(ps5: false)]
        #if DELOS_XBOX
        settings.append(.xboxSettings)
        #endif
        for screen in settings {
            #expect(MacUpdates.shows(on: screen, requested: true), "\(screen)")
            #expect(!MacUpdates.shows(on: screen, requested: false), "\(screen): an offer nobody asked for waits")
        }
        #expect(MacUpdates.shows(on: .start, requested: false) && !MacUpdates.shows(on: .profile, requested: true))
    }
}
#endif
