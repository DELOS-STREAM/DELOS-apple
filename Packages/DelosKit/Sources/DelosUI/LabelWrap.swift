import CoreText
import Foundation

/// The two-line labels pattern's line breaking (Android LabelWrap.kt; owner, 2026-12-19: the start screen broke "LIVING-ROOM-PC"
/// inside its last word, as "LIVING-ROOM-P / C"): a label breaks only at a space or after a hyphen, never inside a word. Each line takes
/// as many words as fit [width]; a word wider than [width] on its own ends in an ellipsis on its line, and where the label needs more
/// than [maxLines] lines the last one holds the rest and ends in an ellipsis after its last whole word that fits. [measure] is a
/// text's width as drawn, in the unit of [width]. Every line it returns fits [width].
enum LabelWrap {
    static let ellipsis = "…"

    static func lines(_ text: String, width: Double, maxLines: Int, measure: (String) -> Double) -> [String] {
        let label = Array(text.trimmingCharacters(in: .whitespaces))
        guard !label.isEmpty else { return [] }
        func part(_ from: Int, _ to: Int) -> String { String(label[from..<to]) }
        func trimEnd(_ s: String) -> String { String(s.reversed().drop(while: { $0 == " " }).reversed()) }
        // Where a line may start: after a space (the space is dropped) or after a hyphen (it stays at the end of the line before)
        let breaks = (1..<label.count).filter { (label[$0 - 1] == " " || label[$0 - 1] == "-") && label[$0] != " " } + [label.count]
        var lines: [String] = []
        var start = 0
        while start < label.count {
            if lines.count == maxLines - 1 {
                lines.append(fit(part(start, label.count).trimmingCharacters(in: .whitespaces), width: width, measure: measure))
                break
            }
            let ends = breaks.filter { $0 > start }
            func fits(_ end: Int) -> Bool { measure(trimEnd(part(start, end))) <= width }
            // The furthest break whose line fits; where even a single word does not, one between its CJK characters, which have no spaces; else the
            // first one (it ends in an ellipsis)
            let end = ends.last(where: fits) ?? cjkBreak(label, start + 1..<max(ends[0], start + 1), fits: fits) { measure(part($0, ends[0])) <= width } ?? ends[0]
            lines.append(fit(trimEnd(part(start, end)), width: width, measure: measure))
            start = end
            while start < label.count && label[start] == " " { start += 1 }
        }
        return lines
    }

    /// Where in [range] a line of [label] without spaces ends: after a Japanese word's hiragana ending (を, の) if the rest then has room in the next line
    /// ([restFits]), else wherever two characters may part.
    private static func cjkBreak(_ label: [Character], _ range: Range<Int>, fits: (Int) -> Bool, restFits: (Int) -> Bool) -> Int? {
        func hiragana(_ c: Character) -> Bool { ("\u{3041}"..."\u{309F}").contains(c) }
        let places = range.filter { DockLabels.breaksCJK(label[$0 - 1], label[$0]) && fits($0) }
        return places.last { hiragana(label[$0 - 1]) && !hiragana(label[$0]) && restFits($0) } ?? places.last
    }

    /// [line] as it is where it fits [width], else its longest start that fits with an ellipsis after it: whole words where one fits
    /// ("Workstation in…"), else the first word cut ("Supercali…").
    private static func fit(_ line: String, width: Double, measure: (String) -> Double) -> String {
        if measure(line) <= width { return line }
        let chars = Array(line)
        func cut(_ n: Int) -> String { String(String(chars[0..<n]).reversed().drop(while: { $0 == " " }).reversed()) + ellipsis }
        for end in stride(from: chars.count - 1, through: 1, by: -1) where chars[end - 1] == " " || chars[end - 1] == "-" {
            let words = cut(end)
            if measure(words) <= width { return words }
        }
        var keep = chars.count - 1
        while keep > 0 && measure(cut(keep)) > width { keep -= 1 }
        return cut(keep)
    }

    /// The width in points of [text] in Figtree at [size] points and [weight] (the circles' labels are SemiBold, 600).
    static func figtreeWidth(_ text: String, size: CGFloat, weight: Double) -> Double {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: DelosFonts.figtreeFont(size, weight: weight)]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}
