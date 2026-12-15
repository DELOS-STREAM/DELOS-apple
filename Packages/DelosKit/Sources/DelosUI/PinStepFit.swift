import Foundation

/// The PIN step's layout (Android `ps/PinStepFit.kt`; audit P1 #20, owner 2026-12-15: prototype variant B with C as its fallback,
/// build/audit-protos/ps-pin). ``today``: the text column with the eight boxes beside the 3 × 4 pad. ``oneColumn``: the compact
/// steps, the text at full width, the boxes in one row and the pad as two rows of six keys across the width. ``scroll``: the pad
/// right, sized to the area, and the text in a column that scrolls beside it.
enum PinLayout: Equatable, Sendable { case today, oneColumn, scroll }

/// The chosen layout and its keys ([keyWidth] × [keyHeight], stage px). [titleBesideSteps]: oneColumn's tight head (the title in the
/// steps' row, no eyebrow). [stepsAtEnd]: scroll's steps after the note, so the boxes stay in the first view. [boxGrid]: scroll's
/// boxes in 2 × 4. [lineBeside]: oneColumn's line (hint, "Pairing…", an error) beside the boxes.
struct PinFit: Equatable, Sendable {
    let layout: PinLayout
    let keyWidth: Double
    let keyHeight: Double
    var titleBesideSteps = false
    var stepsAtEnd = false
    var boxGrid = false
    var lineBeside = false
}

/// The texts' measured sizes, stage px: heights at a given width for the wrapping ones, single-line sizes for the rest.
/// [stepsWidth]: today's full steps line; [stepsMiniWidth]: the compact steps line (done steps as discs). [status]: the line under
/// the boxes says "Pairing…" or an error.
struct PinTexts {
    let stepsWidth: Double
    let stepsMiniWidth: Double
    let eyebrow: Double
    let title: (Double) -> Double
    let note: (Double) -> Double
    let line: (Double) -> Double
    var status = false
}

/// The PIN pad's keys and their gap (Android PsScreens.kt `PinKey`), stage px.
enum PinKey {
    static let width = 136.0
    static let height = 92.0
    static let corner = 18.0
    static let pad = 26.0
    static let gap = 18.0
}

enum PinStepSize {
    static let boxW = 72.0
    static let boxH = 92.0
    static let boxGap = 14.0
    /// Eight boxes 14 apart and the 14 px spacer between the two groups.
    static let boxRow = 8 * boxW + 7 * boxGap + boxGap
    static let boxGridW = 4 * boxW + 3 * boxGap
    static let boxGridH = 2 * boxH + boxGap
    /// The boxes' own space above them.
    static let boxTop = 10.0
    static let stepDisc = 42.0
    static let eyebrowTop = 18.0
    static let todayGap = 26.0
    static let todaySplit = 80.0
    static let oneColumnGap = 22.0
    /// oneColumn: the widest the pad's rows get, and the room the line needs beside the boxes.
    static let oneColumnPadMax = 1100.0
    static let lineBesideMin = 300.0
    static let besideGap = 32.0
    static let oneColumnLooseFloor = 80.0
    static let scrollGap = 18.0
    static let scrollSplit = 48.0
    /// The scrolling column's bottom fade.
    static let scrollFade = 40.0
    /// Keys never go under this height (the least target, L7).
    static let keyMin = 64.0

    static func padWidth(columns: Int, keyWidth: Double) -> Double {
        2 * PinKey.pad + Double(columns) * keyWidth + Double(columns - 1) * PinKey.gap
    }

    static func padHeight(columns: Int, keyHeight: Double) -> Double {
        let rows = 12 / columns
        return 2 * PinKey.pad + Double(rows) * keyHeight + Double(rows - 1) * PinKey.gap
    }
}

/// The layout of the PIN step in a content area [width] × [height] (stage px; the width less the sides) for [texts]: today wherever
/// its column holds the eight boxes in a row and everything fits the area, else oneColumn (keys 92 → 80 high, then the title beside
/// the steps and keys down to 64), else scroll.
func pinStepFit(width: Double, height: Double, texts: PinTexts) -> PinFit {
    typealias S = PinStepSize
    let column = width - S.todaySplit - S.padWidth(columns: 3, keyWidth: PinKey.width)
    let today = S.stepDisc + S.todayGap + S.eyebrowTop + texts.eyebrow + S.todayGap + texts.title(column) + S.todayGap + texts.note(column)
        + S.todayGap + S.boxTop + S.boxH + S.todayGap + texts.line(column)
    if S.boxRow <= column && texts.stepsWidth <= column && today <= height && S.padHeight(columns: 3, keyHeight: PinKey.height) <= height {
        return PinFit(layout: .today, keyWidth: PinKey.width, keyHeight: PinKey.height)
    }
    return pinOneColumn(width: width, height: height, texts: texts) ?? pinScroll(width: width, height: height, texts: texts)
}

private func pinOneColumn(width: Double, height: Double, texts: PinTexts) -> PinFit? {
    typealias S = PinStepSize
    let keyWidth = min(PinKey.width, ((min(width, S.oneColumnPadMax) - 2 * PinKey.pad - 5 * PinKey.gap) / 6).rounded(.down))
    let besideRoom = width - S.boxRow - S.besideGap
    let beside = besideRoom >= S.lineBesideMin
    let boxRow = beside ? max(S.boxTop + S.boxH, texts.line(besideRoom)) : S.boxTop + S.boxH
    let lineUnder = !beside && texts.status ? S.oneColumnGap + texts.line(width) : 0
    for tight in [false, true] {
        let head = tight ? max(S.stepDisc, texts.title(width - texts.stepsMiniWidth - S.besideGap))
            : S.stepDisc + S.oneColumnGap + S.eyebrowTop + texts.eyebrow + S.oneColumnGap + texts.title(width)
        func need(_ keyHeight: Double) -> Double {
            head + S.oneColumnGap + texts.note(width) + S.oneColumnGap + boxRow + lineUnder + S.oneColumnGap + S.padHeight(columns: 6, keyHeight: keyHeight)
        }
        let over = need(PinKey.height) - height
        let keyHeight = over > 0 ? max(tight ? S.keyMin : S.oneColumnLooseFloor, PinKey.height - (over / 2).rounded(.up)) : PinKey.height
        if need(keyHeight) <= height + 0.5 {
            return PinFit(layout: .oneColumn, keyWidth: keyWidth, keyHeight: keyHeight, titleBesideSteps: tight, lineBeside: beside)
        }
    }
    return nil
}

private func pinScroll(width: Double, height: Double, texts: PinTexts) -> PinFit {
    typealias S = PinStepSize
    // The keys keep their proportions (L7) and never go under 64 high
    let keyHeight = max(S.keyMin, min(PinKey.height, ((height - 2 * PinKey.pad - 3 * PinKey.gap) / 4).rounded(.down)))
    let keyWidth = (PinKey.width * keyHeight / PinKey.height).rounded()
    let column = width - S.scrollSplit - S.padWidth(columns: 3, keyWidth: keyWidth)
    let grid = column < S.boxRow
    let boxes = S.boxTop + (grid ? S.boxGridH : S.boxH)
    // The steps go to the column's end when the boxes would leave the first view
    let stepsAtEnd = S.stepDisc + S.scrollGap + texts.title(column) + S.scrollGap + boxes > height + 0.5
    return PinFit(layout: .scroll, keyWidth: keyWidth, keyHeight: keyHeight, stepsAtEnd: stepsAtEnd, boxGrid: grid)
}

/// The PIN step's entry (Android `PinEntry`): the digits typed so far, whether the console is being paired ([busy]: no typing,
/// erasing or clearing then) and the last failure ([error], gone with the next digit or a clear). The eighth digit makes it
/// [complete]; a failed pairing empties it.
struct PinEntry: Equatable, Sendable {
    static let length = 8
    var pin = ""
    var busy = false
    var error: String?

    /// All ``length`` digits are in and nothing is pairing yet: pair now.
    var complete: Bool { pin.count == Self.length && !busy }

    func type(_ digit: Character) -> PinEntry {
        guard !busy, pin.count < Self.length, ("0"..."9").contains(digit) else { return self }
        return PinEntry(pin: pin + String(digit), busy: busy, error: nil)
    }

    func erase() -> PinEntry { busy ? self : PinEntry(pin: String(pin.dropLast()), busy: busy, error: error) }
    func clear() -> PinEntry { busy ? self : PinEntry(pin: "", busy: busy, error: nil) }
    func pairing() -> PinEntry { PinEntry(pin: pin, busy: true, error: error) }
    func paired() -> PinEntry { PinEntry(pin: pin, busy: false, error: error) }
    func failed(_ message: String) -> PinEntry { PinEntry(error: message) }

    /// A keyboard key: typed [characters] (each digit types) or Delete ([delete]: erases); nil for any other key (not the step's).
    func key(characters: String, delete: Bool) -> PinEntry? {
        if delete { return erase() }
        guard !characters.isEmpty, characters.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return characters.reduce(self) { $0.type($1) }
    }
}

/// The pad's rows: 1–9 and Clear, 0, erase in three columns; 1–5 Clear and 6–0 erase in six (C: Clear, ⌫: erase).
func pinPadKeys(columns: Int) -> [String] {
    let keys = Array(columns == 3 ? "123456789C0⌫" : "12345C67890⌫")
    return stride(from: 0, to: keys.count, by: columns).map { String(keys[$0..<min($0 + columns, keys.count)]) }
}
