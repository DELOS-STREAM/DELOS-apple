import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

/// The tutorial's compact lesson pages (Android TutorialLessonFitTest; audit P1 #18, prototype `build/audit-protos/tutorial`
/// variant C with fallback A2). Texts wrap as Figtree (≈ .48 em a character) and Unbounded (≈ .7 em) do at the interface size;
/// the kicker is set in capitals with .24 em spacing (≈ .75 em). The page is the stage less 48 px a side, in the content area under
/// the edge and over the page's own hint bar.
@Suite struct TutorialLessonFitTests {
    private struct Lang { let kicker: String, title: String, body: String }
    private let en = Lang(kicker: "Getting around · 2 of 7", title: "Pick a game",
                          body: "A starts the highlighted game, or opens whatever is selected: a button, a setting, a menu item.")
    private let cs = Lang(kicker: "Orientace v aplikaci · 2 z 7", title: "Vyber hru",
                          body: "A spustí zvýrazněnou hru nebo otevře vybranou položku: tlačítko, nastavení či položku menu.")
    private let de = Lang(kicker: "Orientierung · 2 von 7", title: "Spiel auswählen",
                          body: "A startet das hervorgehobene Spiel oder öffnet die Auswahl: eine Schaltfläche, Einstellung oder einen Menüpunkt.")
    private typealias Shape = (width: Double, height: Double)
    private let fourThree: Shape = (1452, 1089), square: Shape = (1050.7, 1050.7), thor: Shape = (1098.6, 956.8)
    private let micro: Shape = (1082.4, 721.6), retroid: Shape = (1107.6, 830.7)
    private let scales = [1.0, 1.2, 1.3]
    private let progress = 8.0

    private func lines(_ chars: Int, _ em: Double, _ size: Double, _ s: Double, _ width: Double) -> Double {
        max(ceil(Double(chars) * em * size * s / width), 1)
    }

    private func text(_ lang: Lang, _ s: Double, _ width: Double, pill: Bool) -> Double {
        let body = lines(lang.body.count, 0.48, 28, s, width) * 28 * 1.45 * s
        let title = lines(lang.title.count, 0.7, 50, s, width) * 50 * 1.08 * s
        return 22 * 1.2 * s + 16 + title + 16 + body + (pill ? 16 + 18 + 32 + 48 * s : 0)
    }

    private func fit(_ shape: Shape, _ s: Double, _ scene: SceneNeed, _ lang: Lang? = nil, compact: Bool = true) -> LessonFit {
        let lang = lang ?? en
        let k = Stage.minPointsPerPixel
        let stage = Stage(size: CGSize(width: shape.width * k, height: shape.height * k), textScale: s)
        let width = shape.width - 96
        let height = stage.contentArea(.edge, .pageHintBar).height
        return lessonFit(compact: compact, width: width, height: height, text: text(lang, s, width, pill: true),
                         textNoPill: text(lang, s, width, pill: false), progress: progress, sideText: { fraction in
            let column = width * fraction
            let kicker = Double(lang.kicker.count) * 0.75 * 22 * s
            let word = Double(lang.title.split(separator: " ").map(\.count).max() ?? 0) * 0.7 * 50 * s
            return kicker > column || word > column ? nil : text(lang, s, column, pill: false)
        }, scene: scene)
    }

    @Test func coverLessonsDropThePillAndScaleTheCovers() {
        for shape in [fourThree, square, thor] {
            for s in scales {
                let f = fit(shape, s, LessonSize.covers)
                #expect(f.layout == .c, "\(shape.width) \(s)")
                #expect(TutorialCovers.row * f.elementScale >= 0.5 - 1e-4)
            }
        }
        #expect(fit(retroid, 1, LessonSize.covers).layout == .c)
        #expect(fit(retroid, 1.2, LessonSize.covers).layout == .c)
        #expect(fit(retroid, 1.3, LessonSize.covers).layout == .a2)
        for s in scales { #expect(fit(micro, s, LessonSize.covers).layout == .a2, "Micro \(s)") }
    }

    @Test func thorAt120KeepsTheCoversLargeInsteadOfSlivers() {
        #expect(TutorialCovers.row * fit(thor, 1.2, LessonSize.covers).elementScale >= 0.66)
    }

    @Test func sideBySideTextKeepsTheKickerOnOneLine() {
        for s in scales {
            let f = fit(micro, s, LessonSize.covers)
            #expect(Double(en.kicker.count) * 0.75 * 22 * s <= (micro.width - 96) * f.textFraction)
            #expect((0.46...0.7).contains(f.textFraction))
            #expect(f.elementScale == 1)
        }
    }

    @Test func theChainHoldsInCzechAndGerman() {
        for lang in [cs, de] {
            for shape in [thor, square] { #expect(fit(shape, 1.2, LessonSize.covers, lang).layout == .c) }
            #expect(fit(micro, 1.2, LessonSize.covers, lang).layout == .a2)
        }
    }

    @Test func theGameFrameScalesWithinItsBounds() {
        for shape in [square, thor] {
            for s in scales {
                let game = fit(shape, s, LessonSize.game)
                #expect(game.layout != .a2 && 450 * game.elementScale >= 220 - 0.01, "\(shape.width) \(s)")
            }
        }
    }

    // Android TutorialRemasterFitTest `onlyThePillLessLessonCanUseThe960Column`
    @Test func onlyThePillLessLessonCanUseThe960Column() {
        var attempts: [String] = []
        let fit = standardLessonFit(width: 1920, height: 830, textAt: { width, pill in
            attempts.append("\(Int(width)) \(pill)")
            return width == 960 && !pill ? 700 : 900
        }, scene: LessonSize.covers, compactChain: { Issue.record("The widest column fits"); return .today })
        #expect(attempts == ["700 true", "820 true", "700 false", "820 false", "960 false"])
        #expect(fit.layout == .side && fit.textWidth == 960 && !fit.pill)
    }

    @Test func aStandardStageKeepsThePillAndTheFirstColumnWhereTheyFit() {
        let fit = standardLessonFit(width: 1920, height: 900, textAt: { _, pill in pill ? 600 : 500 }, scene: LessonSize.covers,
                                    compactChain: { .today })
        #expect(fit == LessonFit(layout: .side, textWidth: 700, pill: true))
        // No column at all: the compact chain
        let none = standardLessonFit(width: 1920, height: 400, textAt: { _, _ in 900 }, scene: LessonSize.covers,
                                     compactChain: { LessonFit(layout: .a2) })
        #expect(none.layout == .a2)
    }

    @Test func standardStagesAndShellElementsKeepTodaysPage() {
        for s in scales {
            #expect(fit((1920, 1080), s, LessonSize.covers, compact: false) == .today)
            #expect(lessonFit(compact: true, width: thor.width - 96, height: 700, text: 300, textNoPill: 200, progress: progress,
                              sideText: { _ in nil }, scene: nil) == .today)
        }
    }
}
