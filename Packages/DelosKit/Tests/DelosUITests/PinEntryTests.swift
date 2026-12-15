import Testing
@testable import DelosUI

/// The PIN step's entry (Android PinEntryTest): typing, erasing and clearing, the eighth digit pairing, a failure emptying the
/// boxes, the keyboard and the pad.
@Suite struct PinEntryTests {
    private func typed(_ digits: String) -> PinEntry { digits.reduce(PinEntry()) { $0.type($1) } }

    @Test func theEighthDigitCompletesItAndANinthIsIgnored() {
        let seven = typed("1234567")
        #expect(!seven.complete)
        let eight = seven.type("8")
        #expect(eight.complete)
        #expect(eight.type("9").pin == "12345678")
    }

    @Test func nothingChangesWhileTheConsoleIsPairing() {
        let pairing = typed("12345678").pairing()
        #expect(!pairing.complete)
        #expect(pairing.type("1") == pairing)
        #expect(pairing.erase() == pairing)
        #expect(pairing.clear() == pairing)
        #expect(pairing.paired().pin == "12345678")
        #expect(!pairing.paired().busy)
    }

    @Test func aFailureEmptiesTheBoxesSaysWhyAndTheNextDigitOrAClearRemovesTheMessage() {
        let failed = typed("12345678").pairing().failed("The console did not answer.")
        #expect(failed.pin.isEmpty && !failed.busy)
        #expect(failed.error == "The console did not answer.")
        #expect(failed.erase().error == "The console did not answer.")
        #expect(failed.type("4").error == nil)
        #expect(failed.type("4").pin == "4")
        #expect(failed.clear().error == nil)
    }

    @Test func eraseDropsTheLastDigitAndDoesNothingOnEmptyBoxes() {
        #expect(typed("123").erase().pin == "12")
        #expect(PinEntry().erase() == PinEntry())
        #expect(typed("123").clear().pin.isEmpty)
    }

    @Test func onlyDigitsType() {
        #expect(PinEntry().type("C").pin.isEmpty)
        #expect(PinEntry().type("⌫").pin.isEmpty)
    }

    @Test func keyboardDigitsTypeAndDeleteErasesOtherKeysAreNotTheSteps() {
        #expect(PinEntry().key(characters: "0", delete: false)?.pin == "0")
        #expect(PinEntry().key(characters: "9", delete: false)?.pin == "9")
        #expect(typed("12").key(characters: "", delete: true)?.pin == "1")
        #expect(PinEntry().key(characters: "a", delete: false) == nil)
        #expect(PinEntry().key(characters: "", delete: false) == nil)
    }

    @Test func thePadHasEveryDigitOnceWithClearAndEraseInThreeOrSixColumns() {
        #expect(pinPadKeys(columns: 3) == ["123", "456", "789", "C0⌫"])
        #expect(pinPadKeys(columns: 6) == ["12345C", "67890⌫"])
        for columns in [3, 6] {
            let keys = pinPadKeys(columns: columns).joined()
            #expect(Set(keys) == Set("0123456789C⌫"))
            #expect(keys.count == 12)
            #expect(pinPadKeys(columns: columns).allSatisfy { $0.count == columns })
        }
    }
}
