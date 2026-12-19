import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

/// The tutorial's compact lesson pages (Android TutorialLessonFitTest; audit P1 #18, prototype `build/audit-protos/tutorial`
/// variant C with fallback A2). Texts wrap as Figtree (≈ .48 em a character) and Unbounded (≈ .7 em) do in stage px; the kicker is
/// set in capitals with .24 em spacing (≈ .75 em). The page is the stage less 48 px a side, in the content area under the edge and
/// over the page's own hint bar. The interface size changes the stage.
@Suite struct TutorialLessonFitTests {
    private struct Lang { let kicker: String, title: String, body: String }
    private let en = Lang(kicker: "Getting around · 2 of 7", title: "Pick a game",
                          body: "A starts the highlighted game, or opens whatever is selected: a button, a setting, a menu item.")
    private let cs = Lang(kicker: "Orientace v aplikaci · 2 z 7", title: "Vyber hru",
                          body: "A spustí zvýrazněnou hru nebo otevře vybranou položku: tlačítko, nastavení či položku menu.")
    private let de = Lang(kicker: "Orientierung · 2 von 7", title: "Spiel auswählen",
                          body: "A startet das hervorgehobene Spiel oder öffnet die Auswahl: eine Schaltfläche, Einstellung oder einen Menüpunkt.")
    private struct Shape { let name: String; let stage: Stage; var width: Double { stage.width }; var height: Double { stage.height } }

    private static func shape(_ panel: TestPanel, _ size: Double = 1) -> Shape {
        let stage = panel.stage(size)
        return Shape(name: "\(panel) at \(size) (\(stage.width) × \(stage.height))", stage: stage)
    }

    private var fourThree: Shape { Self.shape(TestPanels.fourThree) }
    private var square: Shape { Self.shape(TestPanels.square) }
    private var thor: Shape { Self.shape(TestPanels.thor) }
    private var micro: Shape { Self.shape(TestPanels.micro) }
    private var retroid: Shape { Self.shape(TestPanels.retroidMini) }

    /// Every compact stage of the panels at every interface size.
    private var compactStages: [Shape] { TestPanels.all.flatMap { panel in TestPanels.sizes.map { Self.shape(panel, $0) } }.filter(\.stage.compact) }
    private let progress = 8.0

    private func lines(_ chars: Int, _ em: Double, _ size: Double, _ width: Double) -> Double {
        max(ceil(Double(chars) * em * size / width), 1)
    }

    private func text(_ lang: Lang, _ width: Double, pill: Bool) -> Double {
        // A body with a glyph has lines GlyphText.lineEm apart (its glyphs' air)
        let body = lines(lang.body.count, 0.48, 28, width) * 28 * max(1.45, GlyphText.lineEm)
        let title = lines(lang.title.count, 0.7, 50, width) * 50 * 1.08
        return 22 * 1.2 + 16 + title + 16 + body + (pill ? 16 + 18 + 32 + 48 : 0)
    }

    private func fit(_ shape: Shape, _ scene: SceneNeed, _ lang: Lang? = nil, compact: Bool = true) -> LessonFit {
        let lang = lang ?? en
        let width = shape.width - 96
        let height = shape.stage.contentArea(.edge, .pageHintBar).height
        return lessonFit(compact: compact, width: width, height: height, text: text(lang, width, pill: true),
                         textNoPill: text(lang, width, pill: false), progress: progress, sideText: { fraction in
            let column = width * fraction
            let kicker = Double(lang.kicker.count) * 0.75 * 22
            let word = Double(lang.title.split(separator: " ").map(\.count).max() ?? 0) * 0.7 * 50
            return kicker > column || word > column ? nil : text(lang, column, pill: false)
        }, scene: scene)
    }

    @Test func coverLessonsDropThePillAndScaleTheCovers() {
        for shape in [fourThree, square, thor, retroid] {
            let f = fit(shape, LessonSize.covers)
            #expect(f.layout == .c, "\(shape.name)")
            #expect(TutorialCovers.row * f.elementScale >= 0.5 - 1e-4, "\(shape.name)")
        }
        #expect(fit(micro, LessonSize.covers).layout == .a2, "\(micro.name)")
        // On every compact stage at every interface size the covers never go under half their row's size
        for shape in compactStages {
            let f = fit(shape, LessonSize.covers)
            if f.layout == .c { #expect(TutorialCovers.row * f.elementScale >= 0.5 - 1e-4, "\(shape.name)") }
        }
    }

    @Test func thorKeepsTheCoversLargeInsteadOfSlivers() {
        #expect(TutorialCovers.row * fit(thor, LessonSize.covers).elementScale >= 0.66)
    }

    @Test func sideBySideTextKeepsTheKickerOnOneLine() {
        for shape in compactStages {
            let f = fit(shape, LessonSize.covers)
            if f.layout != .a2 { continue }
            #expect(Double(en.kicker.count) * 0.75 * 22 <= (shape.width - 96) * f.textFraction, "\(shape.name)")
            #expect((0.46...0.7).contains(f.textFraction), "\(shape.name)")
            #expect(f.elementScale == 1, "\(shape.name)")
        }
    }

    @Test func theChainHoldsInCzechAndGerman() {
        for lang in [cs, de] {
            for shape in [thor, square] { #expect(fit(shape, LessonSize.covers, lang).layout == .c) }
            #expect(fit(micro, LessonSize.covers, lang).layout == .a2)
        }
    }

    @Test func theGameFrameScalesWithinItsBounds() {
        for panel in [TestPanels.square, TestPanels.thor] {
            for size in TestPanels.sizes {
                let shape = Self.shape(panel, size)
                let game = fit(shape, LessonSize.game)
                #expect(game.layout != .a2 && 450 * game.elementScale >= 220 - 0.01, "\(shape.name)")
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
        for size in TestPanels.sizes {
            let odin = Self.shape(TestPanels.odin, size)
            if !odin.stage.compact { #expect(fit(odin, LessonSize.covers, compact: false) == .today, "\(odin.name)") }
        }
        #expect(lessonFit(compact: true, width: thor.width - 96, height: 700, text: 300, textNoPill: 200, progress: progress,
                          sideText: { _ in nil }, scene: nil) == .today)
    }
}
