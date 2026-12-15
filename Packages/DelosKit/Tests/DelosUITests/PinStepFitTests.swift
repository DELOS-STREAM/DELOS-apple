import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The PIN step's compact layouts (Android PinStepFitTest; audit P1 #20, prototype variant B with fallback C): today on the standard
/// shapes, one column on 1:1, Thor and the Retroid Mini at 100 %, the scrolling text beside the pad on the Pocket Micro and the
/// Retroid Mini at 120 / 130 %; plus every iPhone in landscape and Apple TV. Texts wrap as Figtree (≈ .5 em a character, line 1.2)
/// and Unbounded (≈ .68 em, line 1.24) do at each size.
@Suite struct PinStepFitTests {
    private struct Lang { let title: String; let note: String; let eyebrow: String; let hint: String; let steps: [String] }

    private let en = Lang(title: "Enter the PIN from your PS5", note: "On the PS5: Settings › System › Remote Play › Pair Device. Enter the 8 digits shown on the TV.",
                          eyebrow: "PS5 · ACCOUNT LINKED", hint: "Use the D-pad and A, or type the digits. The eighth digit pairs.", steps: ["Find console", "Sign in", "Enter PIN"])
    private let cs = Lang(title: "Zadej PIN ze své PS5", note: "Na PS5: Nastavení › Systém › Remote Play › Spárovat zařízení. Zadej 8 číslic z televize.",
                          eyebrow: "PS5 · ÚČET PROPOJEN", hint: "Ovládej D-padem a A, nebo čísla napiš. Osmou číslicí se spáruje.", steps: ["Najít konzoli", "Přihlásit se", "Zadat PIN"])
    private let de = Lang(title: "Gib die PIN deiner PS5 ein", note: "Auf der PS5: Einstellungen › System › Remote Play › Gerät koppeln. Gib die 8 Ziffern vom Fernseher ein.",
                          eyebrow: "PS5 · KONTO VERKNÜPFT", hint: "Steuerkreuz und A oder die Ziffern tippen. Die achte Ziffer koppelt.", steps: ["Konsole finden", "Anmelden", "PIN eingeben"])

    /// Stage height and the content width (the stage less the sides).
    private struct Shape { let height: Double; let width: Double }

    private let standard: [String: Shape] = ["16:9": Shape(height: 1080, width: 1776), "16:10": Shape(height: 1200, width: 1776),
                                             "20:9": Shape(height: 1080, width: 2256), "4:3": Shape(height: 1089, width: 1308)]
    private let square = Shape(height: 1050.7, width: 906.7)
    private let thor = Shape(height: 956.8, width: 954.6)
    private let micro = Shape(height: 721.6, width: 938.4)
    private let retroid = Shape(height: 830.7, width: 963.6)

    private func wrap(_ chars: Int, _ em: Double, _ size: Double, _ line: Double, _ s: Double, _ width: Double) -> Double {
        max((Double(chars) * em * size * s / width).rounded(.up), 1) * line * size * s
    }

    private func texts(_ lang: Lang, _ s: Double, status: String? = nil) -> PinTexts {
        let labels = lang.steps.map { Double($0.count) * 0.5 * 23 * s }
        let line = status ?? lang.hint
        return PinTexts(
            stepsWidth: 3 * 54 + labels.reduce(0, +) + 56,
            stepsMiniWidth: 3 * 42 + 28 + 12 + labels[2],
            eyebrow: 1.2 * 20 * s,
            title: { wrap(lang.title.count, 0.68, 40, 1.24, s, $0) },
            note: { wrap(lang.note.count, 0.5, 26, 1.2, s, $0) },
            line: { wrap(line.count, 0.5, 22, 1.2, s, $0) },
            status: status != nil)
    }

    private func fit(_ shape: Shape, _ s: Double, _ lang: Lang? = nil, status: String? = nil) -> PinFit {
        let area = ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        return pinStepFit(width: shape.width, height: area.height, texts: texts(lang ?? en, s, status: status))
    }

    private let scales = [1.0, 1.2, 1.3]

    @Test func standardShapesKeepToday() {
        for (name, shape) in standard {
            for s in scales {
                for lang in [en, cs, de] {
                    let f = fit(shape, s, lang)
                    #expect(f.layout == .today, "\(name) \(s)")
                    #expect(f.keyWidth == PinKey.width && f.keyHeight == PinKey.height)
                }
            }
        }
    }

    @Test func squareTakesOneColumnWithFullHeightKeysAtEverySize() {
        for s in scales {
            let f = fit(square, s)
            #expect(f.layout == .oneColumn, "1:1 \(s)")
            #expect(f.keyWidth == 127)
            #expect(f.keyHeight >= 80, "1:1 \(s) keys \(f.keyHeight)")
        }
    }

    @Test func thorTakesOneColumnAndTheTitleJoinsTheStepsFrom120() {
        let f100 = fit(thor, 1)
        #expect(f100.layout == .oneColumn && f100.keyWidth == 135 && f100.keyHeight == PinKey.height && !f100.titleBesideSteps)
        let f120 = fit(thor, 1.2)
        #expect(f120.layout == .oneColumn && f120.titleBesideSteps && f120.keyHeight == PinKey.height)
        let f130 = fit(thor, 1.3)
        #expect(f130.layout == .oneColumn && f130.titleBesideSteps)
        #expect((80...88).contains(f130.keyHeight), "Thor 130 keys \(f130.keyHeight)")
    }

    @Test func retroidMiniTakesOneColumnAt100AndScrollsAbove() {
        let f100 = fit(retroid, 1)
        #expect(f100.layout == .oneColumn && f100.keyWidth == 136 && f100.titleBesideSteps)
        #expect((64...74).contains(f100.keyHeight), "Retroid 100 keys \(f100.keyHeight)")
        for s in [1.2, 1.3] {
            let f = fit(retroid, s)
            #expect(f.layout == .scroll && f.keyHeight == PinKey.height && !f.stepsAtEnd)
        }
    }

    @Test func pocketMicroScrollsWithThePadSizedToTheArea() {
        let f100 = fit(micro, 1)
        #expect(f100.layout == .scroll && f100.keyHeight == 81 && f100.keyWidth == 120 && f100.boxGrid && !f100.stepsAtEnd)
        let f120 = fit(micro, 1.2)
        #expect(f120.keyHeight == 73 && f120.keyWidth == 108 && f120.stepsAtEnd)
        let f130 = fit(micro, 1.3)
        #expect(f130.keyHeight == 69 && f130.keyWidth == 102 && f130.stepsAtEnd)
    }

    @Test func keysNeverGoUnder64AndTheChainHoldsInCzechAndGerman() {
        for shape in [square, thor, micro, retroid] {
            for s in scales {
                for lang in [en, cs, de] {
                    let f = fit(shape, s, lang)
                    #expect(f.keyHeight >= PinStepSize.keyMin)
                    #expect(f.layout != .today)
                }
            }
        }
        for lang in [cs, de] {
            #expect(fit(thor, 1.2, lang).layout == .oneColumn)
            #expect(fit(square, 1.2, lang).layout == .oneColumn)
            #expect(fit(micro, 1.2, lang).layout == .scroll)
        }
    }

    @Test func pairingAndAnErrorLineStillFit() {
        let pairing = fit(thor, 1.2, cs, status: "Párování…")
        #expect(pairing.layout == .oneColumn && pairing.keyHeight >= PinStepSize.keyMin)
        let error = fit(micro, 1.3, de, status: "Die Konsole hat nicht geantwortet.")
        #expect(error.layout == .scroll && error.stepsAtEnd)
    }

    /// The iPhones in landscape (their stage, the sides of 120 and the sensor housing's insets) and Apple TV: every key keeps the
    /// 64 px target and the chosen layout's pad fits the content area.
    @Test func everyIPhoneInLandscapeAndAppleTVKeepTheTarget() {
        let stages: [(String, Stage)] = [
            ("iPhone 16 Pro Max", Stage(size: CGSize(width: 956, height: 440), safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62))),
            ("iPhone 16", Stage(size: CGSize(width: 852, height: 393), safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59))),
            ("iPhone SE", Stage(size: CGSize(width: 667, height: 375))),
            ("Apple TV", Stage(size: CGSize(width: 1920, height: 1080), safeArea: Stage.tvTitleSafeArea)),
        ]
        for s in scales {
            for (name, base) in stages {
                let stage = Stage(size: CGSize(width: base.width * base.scale, height: base.height * base.scale),
                                  safeArea: EdgeInsets(top: base.safe.top * base.scale, leading: base.safe.leading * base.scale,
                                                       bottom: base.safe.bottom * base.scale, trailing: base.safe.trailing * base.scale),
                                  textScale: s, minimumText: 0)
                let side = stage.compact ? Compact.side : 120
                let width = stage.width - 2 * side - stage.safe.leading - stage.safe.trailing
                let area = stage.contentArea().height
                for lang in [en, cs, de] {
                    let f = pinStepFit(width: width, height: area, texts: texts(lang, s))
                    #expect(f.keyHeight >= PinStepSize.keyMin, "\(name) \(s)")
                    let columns = f.layout == .oneColumn ? 6 : 3
                    #expect(PinStepSize.padHeight(columns: columns, keyHeight: f.keyHeight) <= area + 0.5, "\(name) \(s) \(f.layout)")
                }
            }
        }
    }
}
