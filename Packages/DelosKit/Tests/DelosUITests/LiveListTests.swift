import Foundation
import Testing
@testable import DelosUI

/// The loading circle in a line of text and its change into the value; the order of a list that sorts itself (`OrbitTest.kt`).
struct LiveListTests {
    private func look(_ age: Double?, silent: Bool = false, calm: Bool = false, now: Double = 0) -> Orbit.Look { Orbit.look(now, age, silent: silent, calm: calm) }

    @Test func itTurnsEvenlyAndAllCirclesInStep() {
        #expect(look(nil).angle == Orbit.rest)
        #expect(abs(look(nil, now: 450).angle - Orbit.rest - 90) < 0.01)
        #expect(abs(look(nil, now: 700).angle - look(nil, now: 700 + 5 * Orbit.period).angle) < 0.01)
        #expect(look(nil, calm: true, now: 700) == Orbit.Look(angle: Orbit.rest, scale: 1, ring: 1, dot: 1, text: 0))
    }

    @Test func theCircleIsGoneBeforeTheValueIsWhole() {
        for silent in [false, true] {
            for calm in [false, true] {
                #expect(look(0, silent: silent, calm: calm).text == 0)
                let end = look(Orbit.done, silent: silent, calm: calm)
                #expect([end.ring, end.dot, end.text] == [0, 0, 1])
                // Two shapes at half strength would read as one garbled one
                for age in stride(from: 0, through: Orbit.done, by: 4) {
                    let now = look(age, silent: silent, calm: calm)
                    #expect(min(now.ring, now.text) < 0.3, "\(silent) \(calm) at \(age)")
                }
            }
        }
        let silent = look(100, silent: true)
        #expect(silent.dot < 0.2 && silent.ring == 1 && silent.scale == 1, "without an answer the dot goes first")
        #expect(look(150, calm: true).scale == 1)
    }

    /// A list of rows 64 high with 14 between them: at no time are two of them seen over each other.
    @Test func noRowIsSeenOverAnother() {
        let was = [0, 4, 1, 2, 3, 6, 5, 7]
        for focused in was.indices {
            let steady = RowMove.steady(was, focused: focused)
            let moves = was.enumerated().map { i, old in RowMove(from: Double(old - i) * 78, steady: steady.contains(old)) }, lead = RowMove.lead(moves)
            for ms in stride(from: 0, through: lead + RowMove.glide, by: 1) {
                let seen = moves.enumerated().filter { $1.alpha(ms, lead) > 0 }.map { i, move in Double(i) * 78 + move.offset(ms, lead) }.sorted()
                #expect(zip(seen, seen.dropFirst()).allSatisfy { $1 - $0 >= 64 }, "focused \(focused) at \(ms): \(seen)")
            }
            #expect(moves.allSatisfy { $0.offset(lead + 560, lead) == 0 && $0.alpha(lead + 560, lead) == 1 })
        }
    }

    @Test func theMostRowsGlideTogether() {
        #expect(RowMove.steady([0, 1, 2, 3]) == [0, 1, 2, 3])
        #expect(RowMove.steady([0, 3, 1, 2, 4]) == [0, 1, 2, 4], "one went up past three")
        #expect(RowMove.steady([3, 2, 1, 0]).count == 1)
        #expect(RowMove.steady([]).isEmpty)
        #expect(RowMove.steady([0, 4, 1, 2, 3], focused: 1) == [0, 4], "the focused one went up past three: they fade, it stands")
        #expect(RowMove.steady([0, 3, 1, 2, 4], focused: 2) == [0, 1, 2, 4])
    }
}

#if DELOS_XBOX_CLOUD
import DelosXbox

/// The row "Server" of the XBOX settings (`XboxServersTest.kt`).
@MainActor struct XboxServerRowTests {
    private let known = CloudServers(servers: ["WESTEUROPE", "UKSOUTH", "NOWHERE"], automatic: "WESTEUROPE", ms: ["WESTEUROPE": 18, "UKSOUTH": 40, "NOWHERE": CloudServers.silent])
    private func told(_ state: CloudServers) -> [String] { XboxServerRow.entries(state).map { "\($0.label) · \($0.detail ?? "-") · \($0.reading?.text ?? "-")" } }

    @Test func theListHasAutomaticOnTopAndSaysWhatEachIs() {
        #expect(told(CloudServers()) == ["Automatic · - · -"], "before anything is known")
        #expect(told(known) == ["Automatic · Western Europe · 18 ms", "Western Europe · - · 18 ms", "Southern Britain · - · 40 ms", "Nowhere · - · no answer"])
        #expect(Set(XboxServerRow.entries(known).compactMap { $0.reading?.widest }).count == 1, "the room is the same whatever it says")
    }

    @Test func theSavedServerStandsThereWhileTheServersAreNotKnown() {
        #expect(told(CloudServers(chosen: "UKSOUTH")) == ["Automatic · - · -", "Southern Britain · - · -"])
        let failed = CloudServers(chosen: "UKSOUTH", failed: true)
        #expect(told(failed) == ["Automatic · - · no answer", "Southern Britain · - · no answer"])
        #expect(XboxServerRow.entries(failed)[1].enabled && XboxServerRow.note(failed) == nil, "it is not gone")
    }

    @Test func theHelpSaysWhyTheChosenOneDoesNotPlay() {
        var gone = known, refused = known
        (gone.chosen, refused.chosen, refused.refused) = ("GONE", "UKSOUTH", ["UKSOUTH"])
        #expect(XboxServerRow.entries(gone)[1].label == "Gone" && !XboxServerRow.entries(gone)[1].enabled, "shown, but not to be chosen")
        #expect(XboxServerRow.note(gone) != nil && XboxServerRow.note(refused) != nil && XboxServerRow.note(known) == nil)
        #expect(XboxServerRow.row(refused).accessibilityValue == "Automatic, 18 ms")
    }

    @Test func everyServerHasAReadableName() {
        // The login of 2026-12-28
        for name in ["AUSTRALIAEAST", "AUSTRALIASOUTHEAST", "BRAZILSOUTH", "CENTRALINDIA", "CHILECENTRAL", "EASTUS", "EASTUS2", "JAPANEAST", "KOREACENTRAL", "MEXICOCENTRAL", "NORTHCENTRALUS",
                     "SOUTHCENTRALUS", "SOUTHINDIA", "SWEDENCENTRAL", "UKSOUTH", "WESTEUROPE", "WESTUS", "WESTUS2", "WESTUS3"] {
            #expect(!XboxServerNames.name(name).hasPrefix("xbox_server"), "\(name)")
            #expect(XboxPlaces.near("WESTEUROPE", ["WHO", name]) == [name, "WHO"], "\(name) has a place")
        }
        let en = Locale(identifier: "en")
        #expect(["NORWAYEAST", "NorthEurope"].map { XboxServerNames.name($0, en) } == ["Norway, Oslo", "Ireland"])
        #expect(XboxServerNames.name("NORWAYEAST", Locale(identifier: "cs")) == "Norsko, Oslo")
        #expect(["MARSCENTRAL2", "WESTUS9", "NORTHMOON", "ATLANTIS"].map { XboxServerNames.name($0, en) } == ["Mars Central 2", "West US 9", "North Moon", "Atlantis"], "nobody knows them")
    }
}
#endif
