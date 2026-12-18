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
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(1080), text: text, icon: TutorialInputFit.cardIcon, cardText: Self.cardText)
        #expect(fit.card == 1)
        #expect(fit.block == 1)
        let height = TutorialInputFit.blockHeight(text: text, card: 1)
        #expect(abs(fit.top - (48 + (area(1080) - height) / 2)) < 0.01)
        #expect(fit.top + height <= 48 + area(1080))
    }

    @Test func aHighDensityPhoneShrinksOnlyTheCards() {
        // 2340 × 1080 at 420 dpi on Android, an iPhone in landscape here: a stage 957 tall
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(957), text: text, icon: TutorialInputFit.cardIcon, cardText: Self.cardText)
        #expect(fit.card < 1)
        #expect(fit.block == 1)
        #expect(abs(TutorialInputFit.blockHeight(text: text, card: fit.card) - area(957)) < 0.01)
        #expect(abs(fit.top - 48) < 0.01)
        #expect(iconGap(fit.card) >= TutorialInputFit.iconGap)
    }

    @Test func belowTheIconGapTheWholeBlockScales() {
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(837), text: text, icon: TutorialInputFit.cardIcon, cardText: Self.cardText)
        #expect(iconGap(fit.card) >= TutorialInputFit.iconGap)
        #expect(iconGap(fit.card - 0.01) < TutorialInputFit.iconGap)
        #expect(fit.block < 1)
        #expect(abs(TutorialInputFit.blockHeight(text: text, card: fit.card) * fit.block - area(837)) < 0.01)
    }

    @Test func aCardTextThatCrowdsTheIconAtFullSizeShrinksTheIconNotTheGap() {
        let long = { (width: Double) in 58 + 12 + (1600 / width).rounded(.up) * 36.45 }
        let fit = TutorialInputFit.fit(areaTop: 48, areaHeight: area(957), text: text, icon: TutorialInputFit.cardIcon, cardText: long)
        #expect(fit.icon < 1)
        #expect(drawnGap(fit, TutorialInputFit.cardIcon, long) >= TutorialInputFit.iconGap - 0.01)
    }

    /// A card's title (Unbounded Bold) and note (Figtree): the em widths of their words (fontTools).
    private struct Card { let title: [Double]; let note: [Double] }

    /// Both cards of a language and its kicker, heading and note together at interface size 1, 1.2 and 1.3.
    private struct Page { let cards: [Card]; let text: [Double] }

    private let pages: [String: Page] = [
        "en": Page(cards: [
            Card(title: [6.384], note: [0.677, 4.407, 0.918, 1.482, 3.181, 3.661, 0.949, 0.510, 4.122]),
            Card(title: [3.928], note: [1.917, 2.002, 3.096, 1.138, 1.482, 2.995]),
        ], text: [200.1, 240.1, 260.1]),
        "cs": Page(cards: [
            Card(title: [6.201], note: [4.354, 2.270, 4.592, 3.714, 4.680]),
            Card(title: [3.841], note: [1.619, 2.299, 1.068, 4.692]),
        ], text: [200.1, 240.1, 260.1]),
        "de": Page(cards: [
            Card(title: [6.384], note: [1.382, 4.354, 2.050, 1.364, 5.605, 3.010, 2.348, 4.781]),
            Card(title: [3.928], note: [1.670, 1.461, 1.690, 3.362, 1.437, 1.983, 4.635]),
        ], text: [200.1, 240.1, 260.1]),
        "fr": Page(cards: [
            Card(title: [5.525], note: [1.811, 3.767, 1.138, 1.232, 5.489, 4.199, 2.429, 3.491, 3.749]),
            Card(title: [4.377], note: [2.463, 1.390, 2.829, 1.362, 2.895]),
        ], text: [200.1, 283.3, 306.9]),
    ]

    /// The lines [words] take at [size] px in [width] px, broken between words (a space is .248 em in both fonts).
    private func lines(_ words: [Double], _ size: Double, _ width: Double) -> Int {
        var count = 1
        var line = -1.0
        for word in words {
            let next = line < 0 ? word : line + 0.248 + word
            if line >= 0 && next * size > width { count += 1; line = word } else { line = next }
        }
        return count
    }

    /// The tallest card text at a text width: the title at 48 (line 1.24), 12, the note at 27 (line 1.35).
    private func measuredText(_ page: Page) -> (Double) -> Double {
        { width in
            page.cards.map { card in
                Double(self.lines(card.title, 48, width)) * 48 * 1.24 + TutorialInputFit.textGap
                    + Double(self.lines(card.note, 27, width)) * 27 * 1.35
            }.max()!
        }
    }

    /// The clear space between the icon as drawn (its glyph box) and the card's text, at the fit's card scale.
    private func drawnGap(_ fit: TutorialInputFit.Fit, _ icon: Double, _ cardText: (Double) -> Double) -> Double {
        let f = TutorialInputFit.self
        return (f.cardHeight - 2 * f.cardPadding) * fit.card - icon * fit.icon * fit.card - cardText((f.cardWidth - 2 * f.cardPadding) * fit.card)
    }

    @Test func theDrawnIconStaysClearOfTheTitleAtEveryInterfaceSize() {
        // Fable's audit (2026-12-15): the fit counted 150 and checked the gap only below card scale 1, so the icon overlapped the title;
        // 16:9 and 16:10 at every interface size that keeps the stage standard
        for (language, page) in pages {
            for panel in [TestPanels.odin, TestPanels.sixteenTen] {
                for size in TestPanels.sizes {
                    let stage = panel.stage(size)
                    if stage.compact { continue }
                    let area = ContentArea(stageHeight: stage.height, safeTop: 0, safeBottom: 0, header: .edge, footer: .pageHintBar)
                    let icon = TutorialInputFit.cardIcon
                    let cardText = measuredText(page)
                    let fit = TutorialInputFit.fit(areaTop: area.top, areaHeight: area.height, text: page.text[0], icon: icon, cardText: cardText)
                    let name = "\(language) on \(panel) at \(size)"
                    #expect(drawnGap(fit, icon, cardText) >= TutorialInputFit.iconGap - 0.01, "\(name)")
                    #expect(icon * fit.icon >= TutorialInputFit.cardIconMin - 0.01, "\(name)")
                }
            }
        }
    }
}
