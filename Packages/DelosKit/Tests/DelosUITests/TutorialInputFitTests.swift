import Foundation
import Testing
@testable import DelosUI

/// "How do you play?" stays inside its content area (owner, 2026-12-13): the cards give way first, then the whole block
/// (DELOS for Android `TutorialInputFitTest.kt`).
@Suite struct TutorialInputFitTests {
    /// Kicker, heading and the two-line note of the English page, stage pixels.
    let text = 198.0

    /// A card's title (58) + 12 + its note at 27 px, 650 px long, wrapping to the width.
    static func cardText(_ width: Double) -> Double { 58 + 12 + (650 / width).rounded(.up) * 36.45 }

    func iconGap(_ card: Double) -> Double {
        let f = TutorialInputFit.self
        return (f.cardHeight - 2 * f.cardPadding - f.cardIcon) * card - Self.cardText((f.cardWidth - 2 * f.cardPadding) * card)
    }

    /// The stage height minus the hint bar (24 + 92) minus 48 clear above it and below the top edge.
    func area(_ stageHeight: Double) -> Double { stageHeight - 116 - 2 * 48 }

    @Test func theOdinKeepsFullSizeCardsCentredClearOfTheHintBar() {
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(1080), text: text, cardText: Self.cardText)
        #expect(fit.card == 1)
        #expect(fit.block == 1)
        let height = TutorialInputFit.blockHeight(text: text, card: 1)
        #expect(abs(fit.top - (48 + (area(1080) - height) / 2)) < 0.01)
        #expect(fit.top + height <= 48 + area(1080))
    }

    @Test func aHighDensityPhoneShrinksOnlyTheCards() {
        // 2340 × 1080 at 420 dpi on Android, an iPhone in landscape here: a stage 957 tall
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(957), text: text, cardText: Self.cardText)
        #expect(fit.card < 1)
        #expect(fit.block == 1)
        #expect(abs(TutorialInputFit.blockHeight(text: text, card: fit.card) - area(957)) < 0.01)
        #expect(abs(fit.top - 48) < 0.01)
        #expect(iconGap(fit.card) >= TutorialInputFit.iconGap)
    }

    @Test func belowTheIconGapTheWholeBlockScales() {
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(837), text: text, cardText: Self.cardText)
        #expect(iconGap(fit.card) >= TutorialInputFit.iconGap)
        #expect(iconGap(fit.card - 0.01) < TutorialInputFit.iconGap)
        #expect(fit.block < 1)
        #expect(abs(TutorialInputFit.blockHeight(text: text, card: fit.card) * fit.block - area(837)) < 0.01)
    }

    @Test func aCardTextThatCrowdsTheIconAtFullSizeKeepsTheCardsWhole() {
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(957), text: text) { 58 + 12 + (1600 / $0).rounded(.up) * 36.45 }
        #expect(fit.card == 1)
        #expect(abs(TutorialInputFit.blockHeight(text: text, card: 1) * fit.block - area(957)) < 0.01)
    }
}
