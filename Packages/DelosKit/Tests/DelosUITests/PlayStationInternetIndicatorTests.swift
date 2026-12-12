import DelosData
import DelosPlayStation
@testable import DelosUI
import XCTest

/// The PlayStation start screen's internet play line (Android `PsInternetIndicatorTest`): only while a PS5 is paired, and its
/// texts are in the catalog.
final class PlayStationInternetIndicatorTests: XCTestCase {
    private func record(_ target: PSTarget, _ id: String) -> PSConsoleRecord {
        PSConsoleRecord(id: id, name: "PS", address: "192.0.2.2", mac: [], targetRawValue: target.rawValue, nickname: nil)
    }

    func testShownOnlyWhileAPs5IsPaired() {
        let ps4 = record(.ps4v10, "a"), ps5 = record(.ps5v1, "b")
        XCTAssertFalse(PlayStationInternetIndicator.shown([]), "nothing paired")
        XCTAssertFalse(PlayStationInternetIndicator.shown([ps4, record(.ps4v9, "c")]), "a PS4 has no internet play")
        XCTAssertTrue(PlayStationInternetIndicator.shown([ps4, ps5]))
        XCTAssertTrue(PlayStationInternetIndicator.shown([ps5]))
    }

    func testTheLineTextsAreTranslated() {
        for key in ["ps_internet_indicator_on", "ps_internet_indicator_off", "ps_internet_indicator_note"] {
            XCTAssertNotEqual(L(key), key, key)
        }
    }
}
