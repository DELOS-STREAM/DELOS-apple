import Testing
@testable import DelosUI

/// The two-line labels' line breaking (Android `LabelWrapTest`; owner, 2026-12-19: "LIVING-ROOM-PC" showed as "LIVING-ROOM-P / C" on
/// the start screen): a label breaks only at a space or after a hyphen, never inside a word, and a word that does not fit ends in an
/// ellipsis. Widths in characters (every character, the ellipsis too, is 1 wide).
@Suite struct LabelWrapTests {
    private func lines(_ text: String, _ width: Int, maxLines: Int = 2) -> [String] {
        LabelWrap.lines(text, width: Double(width), maxLines: maxLines) { Double($0.count) }
    }

    @Test func textWithoutSpacesBreaksBetweenItsCharacters() {
        // Between two words where the rest has room, not as late as possible
        #expect(lines("新しいPCをペアリング", 7) == ["新しいPCを", "ペアリング"])
        #expect(lines("配对新的电脑设备", 5) == ["配对新的电", "脑设备"])
        // Never before a small kana or a long vowel mark, nor inside a Latin word; one that fits stays on one line
        #expect(lines("コントローラー設定", 6) == ["コントロー", "ラー設定"])
        #expect(lines("新しいPCをペアリング", 20) == ["新しいPCをペアリング"])
        #expect(lines("Supercalifragilistic", 8) == ["Superca…"])
    }

    @Test func aHyphenatedNameBreaksAfterAHyphenNeverInsideAWord() {
        #expect(lines("LIVING-ROOM-PC", 13) == ["LIVING-ROOM-", "PC"])
        #expect(lines("LIVING-ROOM-PC", 11) == ["LIVING-", "ROOM-PC"])
        #expect(lines("LIVING-ROOM-PC", 14) == ["LIVING-ROOM-PC"])
    }

    @Test func wordsBreakAtSpacesAndTheRestEndsInAnEllipsis() {
        #expect(lines("Pair a new PC", 20) == ["Pair a new PC"])
        #expect(lines("Pair a new PC", 8) == ["Pair a", "new PC"])
        #expect(lines("Meiton's Workstation in the Upstairs Home Office", 21) == ["Meiton's Workstation", "in the Upstairs Home…"])
        #expect(lines("Meiton's Workstation in the Upstairs Home Office", 15) == ["Meiton's", "Workstation in…"])
    }

    @Test func aWordTooWideAloneEndsInAnEllipsisOnItsOwnLine() {
        #expect(lines("Supercalifragilistic", 10) == ["Supercali…"])
        #expect(lines("My Supercalifragilistic PC", 10) == ["My", "Supercali…"])
        #expect(lines("Supercalifragilistic PC", 10) == ["Supercali…", "PC"])
    }

    @Test func everyLineFitsAndNoWordIsCut() {
        let labels = ["LIVING-ROOM-PC", "Meiton's Workstation in the Upstairs Home Office", "Spárovat nové PC", "GAMING-PC", "A - B"]
        for label in labels {
            for width in 6...30 {
                let shown = lines(label, width)
                #expect((1...2).contains(shown.count) && shown.allSatisfy { $0.count <= width }, "\(label) at \(width): \(shown)")
                // A line without an ellipsis ends where a word ends: at the label's end, before a space or after a hyphen
                let chars = Array(label)
                var at = 0
                for line in shown {
                    if line.hasSuffix(LabelWrap.ellipsis) { break }
                    let l = Array(line)
                    guard let start = (at...max(at, chars.count - l.count)).first(where: { chars.count >= $0 + l.count && Array(chars[$0..<$0 + l.count]) == l }) else {
                        Issue.record("\(label) at \(width): \(shown)")
                        break
                    }
                    let end = start + l.count
                    #expect(end == chars.count || chars[end] == " " || chars[end - 1] == "-", "\(label) at \(width): \(shown)")
                    at = end
                }
            }
        }
    }
}
