import CoreText
import Foundation

/// The rows the keys are arranged in (``KeyboardFit``; Android `keyboard/KeyboardFit.kt · KeyboardArrangement`).
enum KeyboardArrangement: Equatable, Sendable {
    /// The keyboard's six rows (``FullKeyboardKeys/rows``): every shape where they fit.
    case sixRows
    /// Seven rows, the function row in two (``FullKeyboardKeys/sevenRows``): compact stages where six do not fit (1:1, the Thor's
    /// lower screen).
    case sevenRows

    var rows: [[KeyDef]] { self == .sixRows ? FullKeyboardKeys.rows : FullKeyboardKeys.sevenRows }
    var grid: KeyGrid { self == .sixRows ? .standard : .sevenRows }
}

/// How the Full keyboard fits a window (layout prototype `layout-protos2/b/p4-keyboard.html`, variant C, approved 2026-12-15; Android
/// `keyboard/KeyboardFit.kt`).
///
/// Standard, tall and wide stages (16:9, 16:10, 4:3, 20:9, 21:9), and every stage with the custom size, keep the keyboard as it always
/// was (``KeyboardMetrics/metrics(screenWidth:prefs:dpPerPx:)``). On a compact stage (1:1, the Thor's lower screen) the keyboard takes
/// the 16:9 key (``key``, legends 25.5); each key needs at least ``Compact/minTarget`` and its legend ``legendPad`` clear of both
/// edges, the rest of a row goes by the weights (``tracks(_:width:legendWidth:)``). The first arrangement whose rows all meet that
/// applies: six rows, else seven. The keys keep their size whatever the interface size (the keyboard never followed it).
enum KeyboardFit {
    /// The 16:9 keyboard's key: 1840 × 3.65 % = 67.16.
    static let key = KeyboardMetrics.maxBodyWidth * KeyboardMetrics.widthPerKey

    /// A legend's least air to each edge of its key: the ring (1 + 4 px inside the key) and 6 px.
    static let legendPad = 11.0

    /// The word under the Hide key's cross.
    static let hideLabel = "HIDE" // l10n-ignore: a key legend, like Android's

    /// The keyboard on [stage], its keys across [screenWidth] (stage px, without the side insets). [measure] gives the width in stage
    /// px of a legend drawn at a size in stage px: in the legend face, or the Hide key's (bold, wide spacing) when its third argument is
    /// true. It is called only on compact stages.
    static func metrics(stage: Stage, screenWidth: Double, prefs: KeyboardPrefs,
                        measure: (_ text: String, _ size: Double, _ hide: Bool) -> Double) -> KeyboardMetrics {
        guard stage.compact, !prefs.autoFitDisabled else {
            return KeyboardMetrics.metrics(screenWidth: screenWidth, prefs: prefs, dpPerPx: stage.scale)
        }
        let body = max(min(screenWidth - 2 * KeyboardMetrics.side, KeyboardMetrics.maxBodyWidth), 1)
        let fontSize = key * KeyboardMetrics.fontPerKey
        return arrange(bodyWidth: body) { legendWidth($0, fontSize: fontSize, measure: measure) }
    }

    /// The first arrangement whose every row fits [bodyWidth] with each key at its ``need(_:)``, laid out by ``tracks(_:width:legendWidth:)``.
    /// When not even seven rows do (a stage narrower than any the keyboard runs on), seven rows by their weights alone.
    static func arrange(bodyWidth: Double, legendWidth: (KeyDef) -> Double) -> KeyboardMetrics {
        for arrangement in [KeyboardArrangement.sixRows, .sevenRows] {
            let rows = arrangement.rows.map { tracks($0, width: bodyWidth, legendWidth: legendWidth) }
            if rows.allSatisfy({ $0 != nil }) {
                return KeyboardMetrics(bodyWidth: bodyWidth, keyHeight: key, arrangement: arrangement, tracks: rows.map { $0! })
            }
        }
        return KeyboardMetrics(bodyWidth: bodyWidth, keyHeight: key, arrangement: .sevenRows)
    }

    /// The width a key with a legend [legendWidth] wide needs: the legend ``legendPad`` clear of both edges, at least the touch target.
    static func need(_ legendWidth: Double) -> Double { max(Compact.minTarget, legendWidth + 2 * legendPad) }

    /// The track of each key of [row] in a row [width] wide (``KeyGrid/layoutSpans(_:width:gap:sep:)`` with floors): the weights share
    /// what the gaps leave, a key whose share is under its ``need(_:)`` (plus its margins) gets that and the others share the rest by
    /// weight. A track includes the key's margins. Nil when even the needs do not fit.
    static func tracks(_ row: [KeyDef], width: Double, legendWidth: (KeyDef) -> Double) -> [Double]? {
        let required = row.map { need(legendWidth($0)) + ($0.marginStart ? KeyboardMetrics.sep : 0) + ($0.marginEnd ? KeyboardMetrics.sep : 0) }
        let free = width - KeyboardMetrics.gap * Double(row.count - 1)
        if required.reduce(0, +) > free + 0.01 { return nil }
        var floored = [Bool](repeating: false, count: row.count)
        while true {
            var rest = free
            var weight = 0.0
            for (i, key) in row.enumerated() { if floored[i] { rest -= required[i] } else { weight += key.weight } }
            let tracks = row.enumerated().map { i, key in floored[i] ? required[i] : rest * key.weight / weight }
            var under = false
            for (i, track) in tracks.enumerated() where !floored[i] && track < required[i] - 0.001 {
                floored[i] = true
                under = true
            }
            if !under { return tracks }
        }
    }

    /// The widest legend [key] shows, Shift down or not, with legends [fontSize] tall ([measure] as in
    /// ``metrics(stage:screenWidth:prefs:measure:)``): the drawn arrows and the Hide cross are as wide as they are tall (× 1.1, × 1.05),
    /// the space bar has none.
    static func legendWidth(_ key: KeyDef, fontSize: Double, measure: (_ text: String, _ size: Double, _ hide: Bool) -> Double) -> Double {
        switch key.glyph {
        case .space: return 0
        case .arrow: return fontSize * 1.1
        case .hide: return max(fontSize * 1.05, measure(hideLabel, fontSize * 0.52, true))
        case .stacked:
            return [false, true].map { shift in
                let label = FullKeyboardKeys.label(key, shift: shift, caps: false)
                return max(measure(label.secondary ?? "", fontSize * 0.7, false), measure(label.primary, fontSize, false))
            }.max()!
        case .text:
            let size = key.small ? fontSize * 0.8 : fontSize
            return [false, true].map { measure(FullKeyboardKeys.label(key, shift: $0, caps: false).primary, size, false) }.max()!
        }
    }

    /// The width in stage px of [text] in the legend face (Figtree SemiBold, 0.01 em; the Hide key's Bold, 0.1 em when [hide]) at
    /// [size] stage px (FullKeyboard.kt `measureLegend`).
    static func measureLegend(_ text: String, _ size: Double, _ hide: Bool) -> Double {
        guard !text.isEmpty else { return 0 }
        let font = DelosFonts.figtreeFont(CGFloat(size), weight: hide ? 700 : 600)
        let kern = size * (hide ? 0.1 : 0.01)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: kern]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}
