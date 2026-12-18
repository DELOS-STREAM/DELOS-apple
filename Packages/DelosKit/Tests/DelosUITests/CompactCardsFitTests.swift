import Testing
@testable import DelosUI

/// The benchmark's "can't benchmark" page and the "Which console?" card on small screens (Android BenchmarkCannotFitTest,
/// PsModelCard.kt).
struct CompactCardsFitTests {
    @Test func theMarkKeepsItsSizeShrinksToWhatIsLeftThenStepsOut() {
        #expect(DeviceBenchmarkCannotFit.logoSize(room: 900, texts: 400) == 240)
        #expect(DeviceBenchmarkCannotFit.logoSize(room: 580, texts: 400) == 180)
        #expect(DeviceBenchmarkCannotFit.logoSize(room: 520, texts: 400) == 120)
        #expect(DeviceBenchmarkCannotFit.logoSize(room: 519, texts: 400) == nil)
    }

    @MainActor @Test func theConsoleCardKeepsTheMarginsOfASmallStage() {
        // A 3:2 stage of 1082 px: the card is the stage less 48 on each side, the tiles share what the padding leaves
        let small = PsModelLayer.sizes(stageWidth: 1082, compact: true)
        #expect(small.card == 986)
        #expect(small.padX == 64 && small.tile == (986 - 128 - 56) / 2)
        // A standard stage keeps the prototype's card and tiles
        let standard = PsModelLayer.sizes(stageWidth: 1920, compact: false)
        #expect(standard.card == 1100 && standard.padX == 64 && standard.tile == 458)
    }
}
