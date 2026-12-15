import CoreGraphics
import Testing
@testable import DelosUI

/// The tutorial's presses and Back: the PlayStation buttons lesson's taps and holds, and where Back goes (Android
/// `TutorialPressTest`). Apple's controllers report no Back: Guide (Home) held is the PS button.
@MainActor
@Suite struct TutorialPressTests {
    private let start = 10_000.0

    @Test func selectHeldPastTheHoldTimeIsCreateNotTheTouchpad() {
        let press = PsButtonsPresses()
        press.down(select: true, at: start)
        press.up(select: true, at: start + 800)
        #expect(press.tried == [.create])
    }

    @Test func aHeldSelectIsCreateWhileItIsStillDown() {
        let press = PsButtonsPresses()
        press.down(select: true, at: start)
        press.tick(start + tutorialHoldMs - 1)
        #expect(press.tried.isEmpty)
        press.tick(start + tutorialHoldMs)
        #expect(press.tried == [.create])
        press.up(select: true, at: start + 900)
        #expect(press.tried == [.create], "letting go of a hold is no touchpad tap")
    }

    @Test func selectTappedIsTheTouchpad() {
        let press = PsButtonsPresses()
        press.down(select: true, at: start)
        press.down(select: true, at: start + 100) // a repeat
        press.up(select: true, at: start + tutorialHoldMs - 1)
        #expect(press.tried == [.touchpad])
    }

    @Test func guideHeldIsThePSButtonATapIsNothing() {
        let press = PsButtonsPresses()
        press.down(select: false, at: start)
        press.tick(start + tutorialHoldMs)
        #expect(press.tried == [.ps])
        #expect(!press.up(select: false, at: start + 700))

        let tap = PsButtonsPresses()
        tap.down(select: false, at: start)
        #expect(tap.up(select: false, at: start + 120))
        #expect(tap.tried.isEmpty)
    }

    @Test func aCanceledPressIsNothing() {
        let press = PsButtonsPresses()
        press.down(select: true, at: start)
        press.up(select: true, at: start + 800, canceled: true)
        press.down(select: false, at: start)
        #expect(!press.up(select: false, at: start + 100, canceled: true))
        #expect(press.tried.isEmpty)
    }

    @Test func theLessonIsDoneWithAllThreeStandIns() {
        let press = PsButtonsPresses()
        press.down(select: true, at: start); press.up(select: true, at: start + 100)
        press.down(select: true, at: start + 1000); press.up(select: true, at: start + 1600)
        #expect(!press.done)
        press.down(select: false, at: start + 2000); press.up(select: false, at: start + 2600)
        #expect(press.done)
    }

    private func list(replay: Bool) -> [Tutorial.Page] {
        Tutorial.pages(touch: false, replay: replay, tv: false, shortcut: false)
    }

    @Test func backFromAChaptersFirstLessonSkipsTheChapterCard() {
        let list = list(replay: false)
        let ps = list.firstIndex(of: .learn(.psButtons))!
        #expect(list[tutorialBackTarget(list, index: ps, replay: false)!] == .learn(.leave))
        let move = list.firstIndex(of: .learn(.move))!
        #expect(list[tutorialBackTarget(list, index: move, replay: false)!] == .input)
        // From a chapter card, the lesson before it
        let card = list.firstIndex(of: .opening(.playStation))!
        #expect(list[tutorialBackTarget(list, index: card, replay: false)!] == .learn(.leave))
    }

    @Test func backFromTheFirstPageGoesNowhereInTheTutorial() {
        #expect(tutorialBackTarget(list(replay: false), index: 0, replay: false) == nil)
        let replay = list(replay: true)
        #expect(tutorialBackTarget(replay, index: replay.firstIndex(of: .input)!, replay: true) == nil)
        #expect(replay[tutorialBackTarget(replay, index: replay.firstIndex(of: .learn(.move))!, replay: true)!] == .input)
    }

    /// The rows' need, measured in every language: the two-column grid is lower than one column of three rows.
    @Test func theRowsNeedIsMeasured() {
        let need = PsButtonRows.need(Stage(size: CGSize(width: 1920, height: 1080)))
        #expect(need.width == PsButtonRows.rowWidth)
        #expect(need.height >= 3 * (PsButtonRows.glyph + 44) + 2 * PsButtonRows.rowGap)
        #expect(need.twoColumns.first.map { $0.height < need.height } == true)
    }
}
