import Testing
@testable import DelosUI

/// A full-size circle's label (Android CircleLabelTest; Fable's audit, 2026-12-15): one clipped line dropped its last words
/// ("Spárovat nové PC" showed as "Spárovat nové" at 120 %). Every label now wraps between words within
/// ``CircleRowLayout/labelLines`` lines of the item's width.
@Suite struct CircleLabelTests {
    /// The words of "Pair a new PC", "Add console" and the Profile screen's five labels in em, Figtree SemiBold (fontTools).
    private let labels: [String: [[Double]]] = [
        "en": [[1.731, 0.524, 1.930, 1.317], [1.884, 3.523], [3.522, 2.870], [3.691], [3.176, 2.962], [1.884, 2.962], [2.977, 2.962]],
        "cs": [[4.130, 2.240, 1.317], [2.716, 3.211], [3.259, 2.870], [5.808], [4.207, 2.411], [2.716, 2.411], [3.395, 2.411]],
        "de": [[3.004, 1.317, 3.643], [3.623, 5.083], [3.046, 3.155], [6.069], [2.408, 4.292], [2.408, 5.083], [2.408, 3.507]],
        "fr": [[3.921, 1.128, 3.890, 1.317], [3.434, 1.679, 3.523], [3.885, 3.666], [4.974], [3.885, 1.143, 2.411], [3.434, 1.128, 2.411], [4.757, 0.787, 2.411]],
        "es": [[4.657, 1.128, 1.317, 2.802], [2.993, 3.496], [3.839, 2.870], [5.039], [3.839, 1.143, 2.381], [2.993, 2.381], [3.640, 2.381]],
        "pt-BR": [[2.919, 1.427, 2.268, 1.317], [4.368, 3.523], [3.130, 2.870], [4.635], [2.947, 1.143, 2.381], [4.368, 2.381], [3.059, 2.381]],
    ]

    /// The lines [words] take at [size] px in [width] px, broken between words (a space is .242 em), or -1 where a word alone is wider.
    private func lines(_ words: [Double], _ size: Double, _ width: Double) -> Int {
        var count = 1
        var line = -1.0
        for word in words {
            if word * size > width { return -1 }
            let next = line < 0 ? word : line + 0.242 + word
            if line >= 0 && next * size > width { count += 1; line = word } else { line = next }
        }
        return count
    }

    @Test func everyLabelShowsAllItsWordsAtEveryInterfaceSize() {
        for (language, list) in labels {
            for words in list {
                for s in [1.0, 1.2, 1.3] {
                    let n = lines(words, 26 * s, CircleRowLayout.itemWidth)
                    #expect((1...CircleRowLayout.labelLines).contains(n), "\(language) \(words) at \(s): \(n) lines")
                }
            }
        }
    }
}
