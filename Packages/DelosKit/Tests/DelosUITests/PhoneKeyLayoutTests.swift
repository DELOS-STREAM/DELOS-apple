import Testing
@testable import DelosUI

/// The phone key screen (Android PhoneKeyLayoutTest; Fable's audit, 2026-12-15): its column takes its limits from the content area
/// alone (no inset of its own, L2) and the steps card holds all three steps in every language and interface size.
@Suite struct PhoneKeyLayoutTests {
    /// The steps' words in em (Figtree, fontTools), and the note's lines at 1, 1.2 and 1.3.
    private struct Page { let steps: [[Double]]; let noteLines: [Int] }

    private let pages: [String: Page] = [
        "en": Page(steps: [
            [2.223, 1.952, 2.002, 2.833, 3.296, 0.918, 2.275, 1.634, 3.751],
            [2.479, 2.002, 6.114, 1.527, 1.557, 1.654, 1.479, 2.512],
            [2.500, 3.137, 1.482, 1.557, 1.654, 2.508, 0.610, 2.196],
        ], noteLines: [1, 2, 2]),
        "cs": Page(steps: [
            [4.166, 1.651, 6.140, 2.270, 2.594, 1.894, 3.257],
            [1.984, 1.478, 1.527, 6.114, 0.510, 2.632, 1.068, 3.690],
            [3.802, 2.500, 1.478, 2.217, 0.510, 2.081, 2.208],
        ], noteLines: [1, 1, 2]),
        "de": Page(steps: [
            [3.327, 1.690, 2.433, 1.461, 1.470, 3.365, 2.050, 2.422, 2.376, 3.878],
            [2.234, 1.690, 12.664, 1.336, 1.702, 2.338, 1.437, 3.616],
            [2.500, 2.234, 1.702, 4.196, 1.690, 4.189, 1.882],
        ], noteLines: [2, 2, 2]),
        "fr": Page(steps: [
            [3.818, 2.117, 0.730, 3.297, 1.144, 4.525, 1.138, 3.033, 2.389, 3.458, 0.253],
            [2.778, 0.730, 1.308, 1.527, 6.114, 0.924, 3.652, 3.868],
            [2.500, 2.784, 0.924, 4.535, 0.730, 1.308, 1.213],
        ], noteLines: [2, 2, 2]),
    ]

    private let scales = [1.0, 1.2, 1.3]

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
    private func steps(_ page: Page, _ s: Double) -> Double {
        let width = PhoneKeyLayout.stepsWidth - 2 * PhoneKeyLayout.stepsPadH - 44 - 20
        return page.steps.enumerated().map { i, words in
            max(44, 6 + Double(lines(words, 24 * s, width)) * 24 * s * 1.2 + (i == 0 ? 14 + 22 * s * 1.2 + 24 : 0))
        }.reduce(0, +) + 2 * PhoneKeyLayout.stepGap
    }

    private func head(_ page: Page, _ i: Int, _ s: Double) -> Double { 42 * s * 1.24 + PhoneKeyLayout.headGap + Double(page.noteLines[i]) * 24 * s * 1.2 }

    private func status(_ s: Double) -> Double { max(34 * s, 26 * s * 1.2) + 12 + 22 * s * 1.2 }

    @Test func theStepsCardHoldsAllThreeSteps() {
        // A fixed 360 px card left 272 inside: German at 120 % needs 316, so step 3 was cut away
        for (language, page) in pages {
            for s in scales {
                let steps = steps(page, s)
                #expect(PhoneKeyLayout.stepsHeight(steps) >= steps + 2 * PhoneKeyLayout.stepsPadV, "\(language) at \(s)")
                #expect(PhoneKeyLayout.stepsHeight(steps) >= PhoneKeyLayout.qr, "\(language) at \(s)")
            }
        }
        #expect(PhoneKeyLayout.stepsHeight(steps(pages["de"]!, 1.2)) > PhoneKeyLayout.qr)
    }

    @Test func theColumnFitsTheContentArea() {
        // 16:9 at 100 % and 16:10 at every size. Its own 56 px inset put German 4 px past the 16:9 area at 100 %. 16:9 at 120 % and
        // 130 % does not fit in any language: that needs a layout variant (L6, prototype first)
        for (language, page) in pages {
            for (i, s) in scales.enumerated() {
                for stageHeight in [1080.0, 1200.0] where !(stageHeight == 1080 && s > 1) {
                    let area = ContentArea(stageHeight: stageHeight, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
                    let block = PhoneKeyLayout.blockHeight(
                        head: head(page, i, s), cards: PhoneKeyLayout.stepsHeight(steps(page, s)), status: status(s), inline: false)
                    #expect(area.fits(block), "\(language) at \(s) on \(stageHeight): \(block) in \(area.height)")
                }
            }
        }
    }
}
