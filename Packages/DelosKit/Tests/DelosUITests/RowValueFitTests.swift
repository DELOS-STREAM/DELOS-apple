import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// A narrow settings list (the help beside it, ``SettingsFit/Variant/beside``) keeps each row's value beside its name whenever the two
/// fit on one line, and puts it under the name only when they do not (owner, 2026-12-18; `RowValueFitTest` of DELOS for Android): on
/// the iPhone's 1803 × 811 phone stage and the AYN Thor's lower screen (1099 × 957). Text widths are estimates of Figtree at interface
/// size 1 (the name 28 px semibold, about 15.7 px a character; a value 25 px, about 14 px a character); the row measures the real text.
@Suite struct RowValueFitTests {
    private func stage(_ width: Double, _ height: Double) -> Stage {
        let k = Stage.minPointsPerPixel
        return Stage(size: CGSize(width: width * k, height: height * k))
    }

    private var phone: Stage { stage(1803, 811) }
    private var thor: Stage { stage(1099, 957) }

    /// A row of the list beside the panel: the content between the margins, less the panel, its gap and the rows' 18 px inset on each side.
    private func rowWidth(_ s: Stage) -> Double {
        s.width - 2 * SettingsLayout.margin(s) - SettingsFit.panelWidth(s) - SettingsFit.panelGap - 2 * 18
    }

    private func name(_ text: String) -> Double { Double(text.count) * 15.7 }
    /// A choice in a narrow list: both arrows and the label at its natural width (no 260 px box).
    private func choice(_ label: String) -> Double { 2 * RowValueFit.arrow + 2 * RowValueFit.valueGap + Double(label.count) * 14 }
    private func room(_ s: Stage) -> Double { RowValueFit.room(rowWidth: rowWidth(s), compactScale: s.compactScale) }
    private func slider(_ s: Stage) -> Double { RowValueFit.sliderTrack * s.compactScale + RowValueFit.valueGap + RowValueFit.sliderNumberTight }

    private func under(_ s: Stage, _ name: Double, _ value: Double) -> Bool {
        RowValueFit.under(room: RowValueFit.room(rowWidth: rowWidth(s), compactScale: s.compactScale), name: name, value: value,
                          gap: RowValueFit.gap * s.compactScale)
    }

    @Test func bothStagesPutTheHelpBesideANarrowList() {
        for s in [phone, thor] {
            #expect(SettingsFit.variant(s, rowsTop: SettingsLayout.listTop(s) + 14 + SettingsLayout.sectionHeading) == .beside)
        }
        #expect(abs(rowWidth(phone) - 960) <= 0.5)
        #expect(abs(rowWidth(thor) - 538) <= 0.5)
    }

    /// The phone's rows have the room: a short choice and a slider stay beside their names, like a wide list.
    @Test func aPhoneKeepsShortValuesAndSlidersBeside() {
        #expect(!under(phone, name("Picture fit"), choice("Fit")))
        #expect(!under(phone, name("Resolution"), choice("1920 × 1080")))
        #expect(!under(phone, name("Interface size"), slider(phone)))
        #expect(!under(phone, name("Video bitrate"), slider(phone)))
    }

    /// Only a name and a value that are both long overflow the phone's row: that one row puts its value under the name.
    @Test func aPhonePutsALongNameWithALongValueUnder() {
        #expect(under(phone, name("Leistungsstatistiken beim Streamen anzeigen"), choice("Ausgewogen (Flüssigkeit bevorzugen)")))
        #expect(under(phone, name("Leistungsstatistiken beim Streamen anzeigen"), slider(phone)))
    }

    /// A long choice (the automatic resolution, in English and with the longest localized "Automatic", 11 letters: Bulgarian
    /// "Автоматично", as German and French) is never cut: on the phone it fits beside its name, whole; on the Thor it goes under the
    /// name, where the row's whole width holds it.
    @Test func aLongChoiceIsNeverCut() {
        for label in ["Automatic · 1564 × 720", "Автоматично · 1564 × 720"] {
            let value = choice(label)
            #expect(value > RowValueFit.choiceLabelTight)
            #expect(!under(phone, name("Video resolution"), value))
            #expect(under(thor, name("Video resolution"), value))
            #expect(value <= room(thor))
        }
    }

    /// The Thor's lower screen: a short choice still fits beside its name; a slider or a long value goes under it.
    @Test func theThorKeepsAShortChoiceBesideAndPutsASliderUnder() {
        #expect(!under(thor, name("Picture fit"), choice("Fit")))
        #expect(under(thor, name("Video bitrate"), slider(thor)))
        #expect(under(thor, name("Interface size"), slider(thor)))
        #expect(under(thor, name("Frame pacing"), choice("Balanced (prefer smoothness)")))
    }

    /// Regression (the name line's centre put a row's value high when a note stood under its name): in a one-line row the value and the
    /// text column share the row's centre, whatever stands over or under the name (Android `aOneLineRowCentresItsValueOnTheWholeRow`).
    /// Heights in px: the impact chips 28, the name 34, a note 26, a choice's arrows 40, a reset pill with its arrows 60.
    @Test func aOneLineRowCentresItsValueOnTheWholeRow() {
        let rows: [(String, CGFloat)] = [("neither", 34), ("meters", 28 + 34), ("note", 34 + 26), ("meters and note", 28 + 34 + 26)]
        for (kind, block) in rows {
            for value: CGFloat in [40, 60] {
                let at = RowValueFit.oneLine(block: block, value: value, extra: 0, lineMin: 52)
                #expect(at.height == max(block, value), "\(kind), \(value)")
                #expect(at.valueTop + value / 2 == at.height / 2, "\(kind), \(value): value")
                #expect(at.blockTop + block / 2 == at.height / 2, "\(kind), \(value): column")
            }
        }
        // The note's row: the value is not on the name's line (its centre 17 px under the column's top) but half the note lower
        let note = RowValueFit.oneLine(block: 34 + 26, value: 40, extra: 0, lineMin: 52)
        #expect(note.valueTop + 20 - note.blockTop == 30)
    }

    /// A name on two lines adds only its second line to the row's least content height; the value stays on the two lines' centre.
    @Test func aTwoLineNameAddsItsSecondLineOnly() {
        let at = RowValueFit.oneLine(block: 68, value: 40, extra: 34, lineMin: 52)
        #expect(at.height == CGFloat(52 + 34))
        #expect(at.blockTop + 34 == at.height / 2)
        #expect(at.valueTop + 20 == at.height / 2)
    }

    @Test func aResetPillLosesItsWordBeforeItLiesOverTheText() {
        #expect(RowValueFit.wholeReset(room: 600, text: 420, gap: 14, pill: 166) && !RowValueFit.wholeReset(room: 600, text: 421, gap: 14, pill: 166))
    }
}
