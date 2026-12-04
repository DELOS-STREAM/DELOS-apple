import DelosData
import DelosPlayStation
@testable import DelosUI
import XCTest

final class PlayStationConsoleIconTests: XCTestCase {
    private func record(_ target: PSTarget) -> PSConsoleRecord {
        PSConsoleRecord(id: target.rawValue, name: "PS", address: "10.0.0.2", mac: [], targetRawValue: target.rawValue, nickname: nil)
    }

    func testSavedPs4ConsolesUseThePs4Glyph() {
        for target in [PSTarget.ps4v8, .ps4v9, .ps4v10] {
            XCTAssertEqual(PlayStationConsoleIcon.glyph(record(target)), Symbols.consolePs4)
        }
    }

    func testSavedPs5ConsoleKeepsThePs5Glyph() {
        XCTAssertEqual(PlayStationConsoleIcon.glyph(record(.ps5v1)), Symbols.consolePs5)
    }

    func testDiscoveredGenerationPicksTheGlyph() {
        XCTAssertEqual(PlayStationConsoleIcon.glyph(ps5: false), Symbols.consolePs4)
        XCTAssertEqual(PlayStationConsoleIcon.glyph(ps5: true), Symbols.consolePs5)
        XCTAssertNotEqual(Symbols.consolePs4, Symbols.consolePs5)
    }
}
