import Testing
@testable import DelosUI

/// The overview header's ratings (two rings and the age rating) on the stages that keep the header beside the cover: every item
/// keeps its own width and goes on the next line where it does not fit (Android OverviewRatingsFitTest).
@Suite struct OverviewRatingsFitTests {
    /// Per language: Critics and Players (Figtree Bold), then the subs of a game without reviews or an age rating (Figtree
    /// Regular): no critic reviews, not rated yet, "12 ratings · few so far", Not rated, no age rating on IGDB. Em, figtree.ttf.
    private let texts: [String: [Double]] = [
        "en": [3.043, 3.357, 9.239, 6.034, 9.492, 4.337, 10.056],
        "cs": [2.78, 2.464, 12.318, 9.05, 11.575, 6.634, 15.301],
        "de": [3.443, 3.202, 8.693, 9.316, 14.203, 7.348, 13.339],
        "es": [3.11, 4.832, 14.071, 6.559, 12.129, 5.61, 15.342],
    ]

    /// The header's text column: the stage less the two 150 sides, the 340 cover and its 72 gap.
    private let columns: [String: Double] = ["16:9": 1920 - 712, "3:2": 1633.6 - 712, "4:3": 1452 - 712, "dds top": 1488.4 - 712]

    private func ring(_ labelEm: Double, _ subEm: Double, _ ts: Double) -> Double { 104 + 18 + max(labelEm * 22 * ts, subEm * 18 * ts) }
    private func age(_ titleEm: Double, _ reasonEm: Double, _ ts: Double) -> Double { 54 + 12 + max(titleEm * 22 * ts, reasonEm * 16 * ts) }

    @Test func everyRatingKeepsItsWidthAndWrapsWhereTheRowIsFull() {
        for (shape, width) in columns {
            for ts in [1.0, 1.2, 1.3] {
                for (lang, t) in texts {
                    for players in [t[3], t[4]] {
                        let items = [ring(t[0], t[2], ts), ring(t[1], players, ts), age(t[5], t[6], ts)]
                        let lines = OverviewRatingsFit.lines(width: width, widths: items)
                        #expect(lines.flatMap { Array($0) } == Array(items.indices), "\(lang) \(shape) at \(ts)")
                        for line in lines {
                            let used = line.reduce(0) { $0 + items[$1] } + OverviewRatingsFit.gap * Double(line.count - 1)
                            #expect(used <= width, "\(lang) \(shape) at \(ts) line \(line): \(used) of \(width)")
                        }
                    }
                }
            }
        }
    }

    @Test func aRowThatFitsStaysOneLine() {
        let t = texts["en"]!
        let items = [ring(t[0], t[2], 1), ring(t[1], t[3], 1), age(t[5], t[6], 1)]
        #expect(OverviewRatingsFit.lines(width: 1208, widths: items) == [0..<3])
        // Spanish on 4:3: the age rating goes under the rings
        let es = texts["es"]!
        let esItems = [ring(es[0], es[2], 1), ring(es[1], es[3], 1), age(es[5], es[6], 1)]
        #expect(esItems.reduce(0, +) + 2 * OverviewRatingsFit.gap > 740)
        #expect(OverviewRatingsFit.lines(width: 740, widths: esItems).count > 1)
    }
}
