import CoreGraphics
import Testing
@testable import DelosUI

/// The settings search's letter picker on non-compact stages (Android LetterPickerFitTest; Fable's audit P1 #4; owner, 2026-12-15,
/// prototype `build/audit-protos/search`, "B, then C"): more than four rows of keys used to push the Space / Delete / Clear pills out
/// of the column. Today's picker stays while it fits, then Delete and Clear go beside the field and the keys shrink to the 64 px
/// target, then the keys scroll in their box.
@Suite struct LetterPickerFitTests {
    /// The height the picker's row has: the settings' top and bottom limits less the title (Unbounded 46, line 1.24), its 14 px, the
    /// hint (Figtree 22, line 1.2) and the 32 px under it.
    private func rowHeight(_ stage: Stage) -> Double {
        let s = stage.textScale
        return stage.height - SettingsLayout.top(stage) - SettingsLayout.bottom(stage) - 46 * 1.24 * s - 14 - 22 * 1.2 * s - 32
    }

    /// 16:9, 3:2, 16:10, 20:9 at the legibility floor, and the iPads and Apple TV (its 24 pt smallest text does not touch these sizes).
    private func shapes(_ s: Double) -> [(String, Stage)] {
        let k = Stage.minPointsPerPixel
        return [("16:9", 1920.0, 1080.0), ("3:2", 1634, 1089), ("16:10", 1920, 1200), ("20:9", 2400, 1080)]
            .map { ($0.0, Stage(size: CGSize(width: $0.1 * k, height: $0.2 * k), textScale: s)) }
            + [("iPad 11", Stage(size: CGSize(width: 1194, height: 834), textScale: s)), ("iPad 13", Stage(size: CGSize(width: 1376, height: 1032), textScale: s))]
    }

    /// The alphabets' key counts and Space's word in em (Figtree SemiBold; the Cyrillic and kana words are estimates).
    private let languages: [(String, Int, Double)] = [("en", 36, 2.825), ("de", 36, 5.502), ("cs", 51, 3.324), ("uk", 43, 3.4), ("ko", 50, 3.4), ("ja", 56, 3.4)]

    private func fit(_ keys: Int, _ space: Double, _ stage: Stage) -> LetterPicker.Fit {
        LetterPicker.fit(keys: keys, height: rowHeight(stage), space: space * 28 * stage.textScale + 2 * LetterPicker.widePadding)
    }

    @Test func fourRowsOfKeysKeepTodaysPicker() {
        // English and German (36 keys, four rows) look as they always did on every full-size shape and size
        for s in [1.0, 1.2, 1.3] {
            for (name, stage) in shapes(s) where !stage.compact {
                for (lang, keys, space) in languages where lang == "en" || lang == "de" {
                    #expect(fit(keys, space, stage).mode == .today, "\(lang) \(name) \(s)")
                }
            }
        }
    }

    @Test func czechKeepsEveryKeyOnScreenWithKeysOfAtLeastTheTarget() {
        // Czech on 16:9: 74 / 70 / 66 px keys beside the field (the prototype's numbers), all six rows shown
        let k = Stage.minPointsPerPixel
        let fits = [1.0, 1.2, 1.3].map { fit(51, 3.324, Stage(size: CGSize(width: 1920 * k, height: 1080 * k), textScale: $0)) }
        #expect(fits.allSatisfy { $0.mode == .beside }, "\(fits)")
        #expect(fits.allSatisfy { $0.key >= LetterPicker.minKey })
        #expect(fits.map(\.key) == [74, 70, 66])
    }

    @Test func everyLayoutFitsItsRow() {
        // The pills (or the keys beside the field) never reach the hint bar's gap again, and a key is never under 64 px
        for s in [1.0, 1.2, 1.3] {
            for (name, stage) in shapes(s) where !stage.compact {
                for (lang, keys, space) in languages {
                    let fit = fit(keys, space, stage)
                    let height = rowHeight(stage)
                    let need: Double = switch fit.mode {
                    case .today: LetterPicker.columnHeight(rows: fit.rows, key: fit.key)
                    case .beside: LetterPicker.fieldHeight + LetterPicker.fieldToKeys.rest + LetterPicker.fieldBreath + fit.keysHeight
                    case .scroll: LetterPicker.columnHeight(rows: fit.rows, key: fit.key) - Double(fit.rows) * (fit.key + LetterPicker.gap) + LetterPicker.gap + fit.keysHeight
                    }
                    #expect(need <= height + 0.5, "\(lang) \(name) \(s) \(fit.mode): \(need) of \(height)")
                    #expect(fit.key >= LetterPicker.minKey, "\(lang) \(name) \(s)")
                    if fit.mode == .scroll { #expect(fit.visible >= 3, "\(lang) \(name) \(s): \(fit.visible) rows") }
                }
            }
        }
    }

    @Test func keysThatWouldShrinkUnderTheTargetScrollInstead() {
        // Japanese at 130 % with its taller kanji title (the prototype's 552 px row): 56 kana in six rows would need keys under the
        // target beside the field, so they keep their 71 px and scroll, three whole rows and a peek shown, the pills under them
        let fit = LetterPicker.fit(keys: 56, height: 552, space: 3.4 * 28 * 1.3 + 2 * LetterPicker.widePadding)
        #expect(fit.mode == .scroll)
        #expect(fit.key == 71)
        #expect(fit.visible == 3)
        #expect(LetterPicker.columnHeight(rows: 6, key: 71) - 6 * (71 + LetterPicker.gap) + LetterPicker.gap + fit.keysHeight <= 552)
    }
}
