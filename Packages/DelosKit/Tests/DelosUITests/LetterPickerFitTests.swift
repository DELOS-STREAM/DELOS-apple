import CoreGraphics
import Testing
@testable import DelosUI

/// The settings search's letter picker on non-compact stages (Android LetterPickerFitTest; Fable's audit P1 #4; owner, 2026-12-15,
/// prototype `build/audit-protos/search`, "B, then C"): more than four rows of keys used to push the Space / Delete / Clear pills out
/// of the column. Today's picker stays while it fits, then Delete and Clear go beside the field and the keys shrink to the 64 px
/// target, then the keys scroll in their box.
@Suite struct LetterPickerFitTests {
    /// The height the picker's row has: the settings' top and bottom limits less the title (Unbounded 46, line 1.24), its 14 px, the
    /// hint (Figtree 22, line 1.2) and the 32 px under it. 16:9: 651 (the audit's number) less what the zoomed bars take (94 + 74 bar px).
    private func rowHeight(_ stage: Stage) -> Double {
        stage.height - SettingsLayout.top(stage) - SettingsLayout.bottom(stage) - 46 * 1.24 - 14 - 22 * 1.2 - 32
    }

    private let panels = [
        TestPanel(name: "16:9", widthPx: 1920, heightPx: 1080, dpi: 320), TestPanel(name: "3:2", widthPx: 2160, heightPx: 1440, dpi: 492),
        TestPanel(name: "16:10", widthPx: 1920, heightPx: 1200, dpi: 320), TestPanel(name: "20:9", widthPx: 2400, heightPx: 1080, dpi: 360),
    ]

    /// The non-compact stages of the panels at every interface size, and the iPads with their physical size (Apple TV's 24 pt smallest
    /// text does not touch these sizes): where the picker stands in its column.
    private var shapes: [(String, Stage)] {
        let pad = PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2)
        return TestPanels.sizes.flatMap { size in
            panels.map { ("\($0) at \(size)", $0.stage(size)) }
                + [("iPad 11 at \(size)", Stage(size: CGSize(width: 1194, height: 834), sizing: StageSizing(mmPerPoint: pad, size: size))),
                   ("iPad 13 at \(size)", Stage(size: CGSize(width: 1376, height: 1032), sizing: StageSizing(mmPerPoint: pad, size: size)))]
        }.filter { !$0.1.compact }
    }

    /// The alphabets' key counts and Space's word in em (Figtree SemiBold; the Cyrillic and kana words are estimates).
    private let languages: [(String, Int, Double)] = [("en", 36, 2.825), ("de", 36, 5.502), ("cs", 51, 3.324), ("uk", 43, 3.4), ("ko", 50, 3.4), ("ja", 56, 3.4)]

    private func fit(_ keys: Int, _ space: Double, _ stage: Stage) -> LetterPicker.Fit {
        LetterPicker.fit(keys: keys, height: rowHeight(stage), space: space * 28 + 2 * LetterPicker.widePadding)
    }

    @Test func theRowHeightIsTheAuditsOnSixteenByNine() {
        #expect(abs(rowHeight(panels[0].stage()) - (651 - (94 + 74) * (BarZoom.defaultFactor - 1))) < 1.5)
    }

    @Test func fourRowsOfKeysKeepTodaysPicker() {
        // English and German (36 keys, four rows) look as they always did on every full-size shape at the Automatic and the smaller
        // size (the largest takes the keys beside the field on 16:10, which still fits: everyLayoutFitsItsRow)
        for (name, stage) in shapes where !name.hasSuffix("at 1.2") {
            for (lang, keys, space) in languages where lang == "en" || lang == "de" {
                #expect(fit(keys, space, stage).mode == .today, "\(lang) \(name)")
            }
        }
    }

    @Test func czechKeepsEveryKeyOnScreenWithKeysOfAtLeastTheTarget() {
        // Czech on 16:9: 74 px keys beside the field (the prototype's number), all six rows shown
        let fit = fit(51, 3.324, panels[0].stage())
        #expect(fit.mode == .beside)
        #expect(fit.key == 74)
    }

    @Test func everyLayoutFitsItsRow() {
        // The pills (or the keys beside the field) never reach the hint bar's gap again, and a key is never under 64 px
        do {
            for (name, stage) in shapes {
                for (lang, keys, space) in languages {
                    let fit = fit(keys, space, stage)
                    let height = rowHeight(stage)
                    let need: Double = switch fit.mode {
                    case .today: LetterPicker.columnHeight(rows: fit.rows, key: fit.key)
                    case .beside: LetterPicker.fieldHeight + LetterPicker.fieldToKeys.rest + LetterPicker.fieldBreath + fit.keysHeight
                    case .scroll: LetterPicker.columnHeight(rows: fit.rows, key: fit.key) - Double(fit.rows) * (fit.key + LetterPicker.gap) + LetterPicker.gap + fit.keysHeight
                    }
                    #expect(need <= height + 0.5, "\(lang) \(name) \(fit.mode): \(need) of \(height)")
                    #expect(fit.key >= LetterPicker.minKey, "\(lang) \(name)")
                    if fit.mode == .scroll { #expect(fit.visible >= 3, "\(lang) \(name): \(fit.visible) rows") }
                }
            }
        }
    }

    @Test func keysThatWouldShrinkUnderTheTargetScrollInstead() {
        // Japanese in a 552 px row (the prototype's, its taller kanji title with larger text) and a wide Space pill: 56 kana in six rows
        // would need keys under the target beside the field, so they keep their 71 px and scroll, three whole rows and a peek shown
        let fit = LetterPicker.fit(keys: 56, height: 552, space: 3.4 * 28 * 1.3 + 2 * LetterPicker.widePadding)
        #expect(fit.mode == .scroll)
        #expect(fit.key == 71)
        #expect(fit.visible == 3)
        #expect(LetterPicker.columnHeight(rows: 6, key: 71) - 6 * (71 + LetterPicker.gap) + LetterPicker.gap + fit.keysHeight <= 552)
    }

    @Test func theResultsGoUnderThePickerWhereTheirColumnWouldCutThem() {
        let margin = SettingsLayout.titleX
        // The Odin's 16:9 at 100 % (and the Steam Deck's 16:10 at 100 %) keep today's columns, whatever the language's longest name
        #expect(LetterPicker.resultsReference == 730)
        #expect(LetterPicker.beside(content: 1920 - 2 * margin, widestText: 900))
        // The Steam Deck at 120 % (a 1600 px stage): a 410 px column would cut "Video resolution" and wrap its place
        #expect(!LetterPicker.beside(content: 1600 - 2 * margin, widestText: 230))
        // A stage a little narrower than the Odin's keeps them beside while every name fits its row
        #expect(LetterPicker.beside(content: 1800 - 2 * margin, widestText: 600 - LetterPicker.resultChrome))
        #expect(!LetterPicker.beside(content: 1800 - 2 * margin, widestText: 640 - LetterPicker.resultChrome))
    }
}
