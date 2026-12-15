import Testing
@testable import DelosUI

/// The filter sheet's focused chip stays in its scroll area, clear of the fades (Android LibraryFilterLayoutTest; Fable's audit #17).
@Suite struct LibraryFilterLayoutTests {
    private typealias L = LibraryFilterLayout
    private let chip = 60.0
    private var reach: Double { GlideLook.chip.reach(width: chip) }

    @Test func theFocusedChipStaysInAShortScrollArea() {
        // The Pocket Micro's chip area at interface size 1, 1.2 and 1.3: a fixed 150 px above the chip put it into the bottom fade
        for viewport in [209.0, 166, 144] {
            let m = L.bringMargins(viewport: viewport, chip: chip)
            #expect(m.before >= L.fadeTop + reach - 0.001, "\(viewport)")
            #expect(m.after >= L.fadeBottom + reach - 0.001, "\(viewport)")
            #expect(m.before + chip + m.after <= viewport + 0.001, "\(viewport)")
        }
    }

    @Test func aTallScrollAreaKeepsTheHeadingAboveTheChip() {
        for viewport in [266.0, 400, 700] {
            let m = L.bringMargins(viewport: viewport, chip: chip)
            #expect(m.before == L.bringBefore && m.after == L.bringAfter)
        }
        let m = L.bringMargins(viewport: 243, chip: chip)
        #expect(m.after == L.bringAfter)
        #expect(abs(m.before - (243 - chip - L.bringAfter)) < 0.001)
    }
}
