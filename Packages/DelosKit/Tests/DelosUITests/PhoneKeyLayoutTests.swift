import Testing
@testable import DelosUI

/// The phone key screen (Android PhoneKeyLayoutTest; Fable's audit, 2026-12-15): its column takes its limits from the content area
/// alone (no inset of its own, L2) and the steps card holds all three steps in every language.
@Suite struct PhoneKeyLayoutTests {
    /// The steps' words in em (Figtree, fontTools), and the note's lines.
    private struct Page { let steps: [[Double]]; let noteLines: Int }

    private let pages: [String: Page] = [
        "en": Page(steps: [
            [2.223, 1.952, 2.002, 2.833, 3.296, 0.918, 2.275, 1.634, 3.751],
            [2.479, 2.002, 6.114, 1.527, 1.557, 1.654, 1.479, 2.512],
            [2.500, 3.137, 1.482, 1.557, 1.654, 2.508, 0.610, 2.196],
        ], noteLines: 1),
        "cs": Page(steps: [
            [4.166, 1.651, 6.140, 2.270, 2.594, 1.894, 3.257],
            [1.984, 1.478, 1.527, 6.114, 0.510, 2.632, 1.068, 3.690],
            [3.802, 2.500, 1.478, 2.217, 0.510, 2.081, 2.208],
        ], noteLines: 1),
        "de": Page(steps: [
            [3.327, 1.690, 2.433, 1.461, 1.470, 3.365, 2.050, 2.422, 2.376, 3.878],
            [2.234, 1.690, 12.664, 1.336, 1.702, 2.338, 1.437, 3.616],
            [2.500, 2.234, 1.702, 4.196, 1.690, 4.189, 1.882],
        ], noteLines: 2),
        "fr": Page(steps: [
            [3.818, 2.117, 0.730, 3.297, 1.144, 4.525, 1.138, 3.033, 2.389, 3.458, 0.253],
            [2.778, 0.730, 1.308, 1.527, 6.114, 0.924, 3.652, 3.868],
            [2.500, 2.784, 0.924, 4.535, 0.730, 1.308, 1.213],
        ], noteLines: 2),
    ]

    private func lines(_ words: [Double], _ size: Double, _ width: Double) -> Int {
        var count = 1
        var line = -1.0
        for word in words {
            let next = line < 0 ? word : line + 0.247 + word
            if line >= 0 && next * size > width { count += 1; line = word } else { line = next }
        }
        return count
    }

    /// The three steps and their gaps: each the 44 px disc or its text (24, line 1.2) 6 under its top; the first with the address pill.
    private func steps(_ page: Page) -> Double {
        let width = PhoneKeyLayout.stepsWidth - 2 * PhoneKeyLayout.stepsPadH - 44 - 20
        return page.steps.enumerated().map { i, words in
            max(44, 6 + Double(lines(words, 24, width)) * 24 * 1.2 + (i == 0 ? 14 + 22 * 1.2 + 24 : 0))
        }.reduce(0, +) + 2 * PhoneKeyLayout.stepGap
    }

    /// The title (Unbounded 42, line 1.24, one line) and its note (24, line 1.2).
    private func head(_ page: Page) -> Double { 42 * 1.24 + PhoneKeyLayout.headGap + Double(page.noteLines) * 24 * 1.2 }

    /// The status line (its 34 px glyph or 26 px text) and the countdown (22).
    private let status = max(34, 26 * 1.2) + 12 + 22 * 1.2

    @Test func theStepsCardHoldsAllThreeSteps() {
        // A fixed 360 px card left 272 inside: German with larger text needed 316, so step 3 was cut away
        for (language, page) in pages {
            let steps = steps(page)
            #expect(PhoneKeyLayout.stepsHeight(steps) >= steps + 2 * PhoneKeyLayout.stepsPadV, "\(language)")
            #expect(PhoneKeyLayout.stepsHeight(steps) >= PhoneKeyLayout.qr, "\(language)")
        }
    }

    @Test func theColumnFitsTheContentArea() {
        // 16:9 and 16:10 at every interface size that keeps the stage standard or tall. Its own 56 px inset put German 4 px past the
        // 16:9 area; on 16:10 at 120 % the gaps around the cards give way to their floor and then the QR card gets smaller
        for (language, page) in pages {
            for panel in [TestPanels.odin, TestPanels.sixteenTen] {
                for size in TestPanels.sizes {
                    let stage = panel.stage(size)
                    if stage.compact { continue }
                    let area = ContentArea(stageHeight: stage.height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
                    let fit = PhoneKeyLayout.fit(area: area.height, head: head(page), steps: steps(page), status: status)
                    let block = PhoneKeyLayout.blockHeight(head: head(page), steps: steps(page), status: status, fit: fit)
                    let name = "\(language) on \(panel) at \(size) (\(stage.height) high)"
                    #expect(area.fits(block), "\(name): \(block) in \(area.height)")
                    #expect(fit.gap >= PhoneKeyLayout.gapFloor, "\(name) gap \(fit.gap)")
                    #expect(fit.qr >= PhoneKeyLayout.qrMin, "\(name) QR \(fit.qr)")
                }
            }
        }
        // Where the column fits, today's gaps and QR card
        let area = TestPanels.odin.stage().contentArea(.statusBar, .hintBar)
        #expect(PhoneKeyLayout.fit(area: area.height, head: head(pages["en"]!), steps: steps(pages["en"]!), status: status) == .full)
    }

    @Test func theGapsGiveWayBeforeTheQrCard() {
        // 20 px too tall: both gaps 10 px tighter, the QR card whole; 60 px: the gaps at their floor, the QR card 32 px smaller
        let steps = 239.0
        let full = PhoneKeyLayout.blockHeight(head: 95, steps: steps, status: 72)
        #expect(PhoneKeyLayout.fit(area: full - 20, head: 95, steps: steps, status: 72) == .init(gap: PhoneKeyLayout.gap - 10, qr: PhoneKeyLayout.qr))
        #expect(PhoneKeyLayout.fit(area: full - 60, head: 95, steps: steps, status: 72) == .init(gap: PhoneKeyLayout.gapFloor, qr: PhoneKeyLayout.qr - 32))
        // Never under the steps card beside it: a smaller code would not make the row lower
        #expect(abs(PhoneKeyLayout.fit(area: full - 200, head: 95, steps: steps, status: 72).qr - (steps + 2 * PhoneKeyLayout.stepsPadV)) < 0.001)
    }

    @Test func thePlanTightensTheGapsBeforeTheStatusGoesBesideThePill() {
        // Side by side, 20 px too tall: Android's fit (tighter gaps, the QR whole), not the inline variant of DELOS for Apple
        let cards = PhoneKeyLayout.cardsHeight(qr: PhoneKeyLayout.qr, steps: 239, stacked: false)
        let full = PhoneKeyLayout.blockHeight(head: 95, cards: cards, status: 72, inline: false)
        let plan = PhoneKeyLayout.plan(area: full - 20, head: 95, steps: 239, status: 72, stacked: false)
        #expect(!plan.inline && plan.qr == PhoneKeyLayout.qr && abs(plan.gap - (PhoneKeyLayout.gap - 10)) < 0.001)
        // Far too tall for it: the status beside the pill with today's gaps
        let short = PhoneKeyLayout.plan(area: full - 260, head: 95, steps: 239, status: 72, stacked: false)
        #expect(short.inline && short.gap == PhoneKeyLayout.gap)
    }
}
