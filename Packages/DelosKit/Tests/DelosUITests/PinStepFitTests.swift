import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The PIN step's compact layouts (Android PinStepFitTest; audit P1 #20, prototype variant B with fallback C): today on the standard
/// shapes, one column on 1:1, Thor and the Retroid Mini, the scrolling text beside the pad on the Pocket Micro; every interface size
/// keeps the keys whole; plus every iPhone in landscape and Apple TV. Texts wrap as Figtree (≈ .5 em a character, line 1.2) and
/// Unbounded (≈ .68 em, line 1.24) do.
@Suite struct PinStepFitTests {
    private struct Lang { let title: String; let note: String; let eyebrow: String; let hint: String; let steps: [String] }

    private let en = Lang(title: "Enter the PIN from your PS5", note: "On the PS5: Settings › System › Remote Play › Pair Device. Enter the 8 digits shown on the TV.",
                          eyebrow: "PS5 · ACCOUNT LINKED", hint: "Use the D-pad and A, or type the digits. The eighth digit pairs.", steps: ["Find console", "Sign in", "Enter PIN"])
    private let cs = Lang(title: "Zadej PIN ze své PS5", note: "Na PS5: Nastavení › Systém › Remote Play › Spárovat zařízení. Zadej 8 číslic z televize.",
                          eyebrow: "PS5 · ÚČET PROPOJEN", hint: "Ovládej D-padem a A, nebo čísla napiš. Osmou číslicí se spáruje.", steps: ["Najít konzoli", "Přihlásit se", "Zadat PIN"])
    private let de = Lang(title: "Gib die PIN deiner PS5 ein", note: "Auf der PS5: Einstellungen › System › Remote Play › Gerät koppeln. Gib die 8 Ziffern vom Fernseher ein.",
                          eyebrow: "PS5 · KONTO VERKNÜPFT", hint: "Steuerkreuz und A oder die Ziffern tippen. Die achte Ziffer koppelt.", steps: ["Konsole finden", "Anmelden", "PIN eingeben"])

    // At the Automatic size: 16:9 1920 x 1080, 16:10 1920 x 1200, 20:9 2400 x 1080, 4:3 1452 x 1089
    private let standard: [String: TestPanel] = ["16:9": TestPanels.odin, "16:10": TestPanels.sixteenTen, "20:9": TestPanels.twentyNine,
                                                 "4:3": TestPanels.fourThree]
    // At the Automatic size: 1080 x 1080 (the smallest stage's width), 1099 x 957, 1082 x 722, 1108 x 831
    private let square = TestPanels.square
    private let thor = TestPanels.thor
    private let micro = TestPanels.micro
    private let retroid = TestPanels.retroidMini

    private func wrap(_ chars: Int, _ em: Double, _ size: Double, _ line: Double, _ width: Double) -> Double {
        max((Double(chars) * em * size / width).rounded(.up), 1) * line * size
    }

    private func texts(_ lang: Lang, status: String? = nil) -> PinTexts {
        let labels = lang.steps.map { Double($0.count) * 0.5 * 23 }
        let line = status ?? lang.hint
        return PinTexts(
            stepsWidth: 3 * 54 + labels.reduce(0, +) + 56,
            stepsMiniWidth: 3 * 42 + 28 + 12 + labels[2],
            eyebrow: 1.2 * 20,
            title: { wrap(lang.title.count, 0.68, 40, 1.24, $0) },
            note: { wrap(lang.note.count, 0.5, 26, 1.2, $0) },
            line: { wrap(line.count, 0.5, 22, 1.2, $0) },
            status: status != nil)
    }

    /// Stage px from the stage plan; the content width is the stage less the sides.
    private func fit(_ panel: TestPanel, _ size: Double = 1, _ lang: Lang? = nil, status: String? = nil) -> PinFit {
        let stage = panel.stage(size)
        let area = ContentArea(stageHeight: stage.height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar)
        return pinStepFit(width: stage.width - 2 * 72, height: area.height, texts: texts(lang ?? en, status: status))
    }

    private let sizes = TestPanels.sizes

    @Test func standardShapesKeepToday() {
        // At the Automatic size and the smaller one; the largest makes their stages compact (the keys keep their least size there)
        for (name, panel) in standard {
            for size in [0.8, 1] {
                for lang in [en, cs, de] {
                    let f = fit(panel, size, lang)
                    #expect(f.layout == .today, "\(name) \(size)")
                    #expect(f.keyWidth == PinKey.width && f.keyHeight == PinKey.height)
                }
            }
        }
    }

    @Test func squareTakesOneColumnWithFullHeightKeysAtEverySize() {
        for size in sizes {
            let f = fit(square, size)
            #expect(f.layout == .oneColumn, "1:1 \(size)")
            #expect(f.keyHeight >= 80, "1:1 \(size) keys \(f.keyHeight)")
        }
        // The 1:1 stage is held at the smallest stage's 1080 width, so its keys are wider than on the old 1051 stage
        #expect(fit(square).keyWidth == 132)
    }

    @Test func thorTakesOneColumn() {
        // With the zoomed bars the keys give up 10 px of their height
        let f = fit(thor)
        #expect(f.layout == .oneColumn && f.keyWidth == 135 && f.keyHeight == 82 && !f.titleBesideSteps)
    }

    @Test func retroidMiniScrollsWithThePadSizedToTheArea() {
        // With the zoomed bars one column no longer holds the keys over 64: the text scrolls beside the pad
        let f = fit(retroid)
        #expect(f.layout == .scroll && f.keyHeight >= PinStepSize.keyMin, "Retroid keys \(f.keyHeight)")
    }

    @Test func pocketMicroScrollsWithThePadSizedToTheArea() {
        let f = fit(micro)
        #expect(f.layout == .scroll && f.keyHeight == 75 && f.keyWidth == 111 && f.boxGrid && !f.stepsAtEnd)
    }

    @Test func keysNeverGoUnder64AndTheChainHoldsInCzechAndGerman() {
        for panel in [square, thor, micro, retroid] + standard.values {
            for size in sizes {
                for lang in [en, cs, de] {
                    let f = fit(panel, size, lang)
                    #expect(f.keyHeight >= PinStepSize.keyMin, "\(panel) at \(size) keys \(f.keyHeight)")
                }
            }
        }
        for panel in [square, thor, micro, retroid] { for lang in [en, cs, de] { #expect(fit(panel, 1, lang).layout != .today) } }
        for lang in [cs, de] {
            #expect(fit(thor, 1, lang).layout == .oneColumn)
            #expect(fit(square, 1, lang).layout == .oneColumn)
            #expect(fit(micro, 1, lang).layout == .scroll)
        }
    }

    @Test func pairingAndAnErrorLineStillFit() {
        for size in sizes {
            let pairing = fit(thor, size, cs, status: "Párování…")
            #expect(pairing.keyHeight >= PinStepSize.keyMin, "thor at \(size) keys \(pairing.keyHeight)")
            let error = fit(micro, size, de, status: "Die Konsole hat nicht geantwortet.")
            #expect(error.keyHeight >= PinStepSize.keyMin, "micro at \(size) keys \(error.keyHeight)")
        }
        #expect(fit(thor, 1, cs, status: "Párování…").layout == .oneColumn)
        #expect(fit(micro, 1, de, status: "Die Konsole hat nicht geantwortet.").layout == .scroll)
    }

    /// The iPhones in landscape (their stage, the sides of 120 and the sensor housing's insets) and Apple TV: every key keeps the
    /// 64 px target and the chosen layout's pad fits the content area.
    @Test func everyIPhoneInLandscapeAndAppleTVKeepTheTarget() {
        let stages: [(String, Stage)] = [
            ("iPhone 16 Pro Max", Stage(size: CGSize(width: 956, height: 440), safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62))),
            ("iPhone 16", Stage(size: CGSize(width: 852, height: 393), safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59))),
            ("iPhone SE", Stage(size: CGSize(width: 667, height: 375))),
            ("Apple TV", TestPanels.appleTV()),
        ]
        let phone = PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3)
        for s in sizes {
            for (name, base) in stages {
                // The iPhones with their physical size, Apple TV by the point rule
                let stage = Stage(size: CGSize(width: base.width * base.scale, height: base.height * base.scale),
                                  safeArea: EdgeInsets(top: base.safe.top * base.scale, leading: base.safe.leading * base.scale,
                                                       bottom: base.safe.bottom * base.scale, trailing: base.safe.trailing * base.scale),
                                  sizing: StageSizing(mmPerPoint: name == "Apple TV" ? nil : phone, size: s, fitShare: name == "Apple TV" ? StageSizing.tvFitShare : 1), minimumText: nil)
                let side = stage.compact ? Compact.side : 120
                let width = stage.width - 2 * side - stage.safe.leading - stage.safe.trailing
                let area = stage.contentArea().height
                for lang in [en, cs, de] {
                    let f = pinStepFit(width: width, height: area, texts: texts(lang))
                    #expect(f.keyHeight >= PinStepSize.keyMin, "\(name) \(s)")
                    let columns = f.layout == .oneColumn ? 6 : 3
                    #expect(PinStepSize.padHeight(columns: columns, keyHeight: f.keyHeight) <= area + 0.5, "\(name) \(s) \(f.layout)")
                }
            }
        }
    }
}
