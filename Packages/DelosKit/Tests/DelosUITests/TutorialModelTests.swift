import DelosInput
import Testing
@testable import DelosUI

@Suite struct TutorialModelTests {
    private func lessons(_ pages: [Tutorial.Page]) -> [Tutorial.Lesson] {
        pages.compactMap { if case .learn(let lesson) = $0 { lesson } else { nil } }
    }

    @Test func padOnAPhone() {
        let pages = Tutorial.pages(touch: false, replay: false, tv: false, shortcut: false)
        #expect(pages == [
            .input, .opening(.navigate), .learn(.move), .learn(.choose), .learn(.back), .learn(.info), .learn(.options),
            .learn(.side), .learn(.switchTabs), .opening(.play), .learn(.stream), .learn(.holdGuide), .learn(.windowsBack),
            .learn(.leave), .opening(.playStation), .learn(.psButtons), .end,
        ])
    }

    // Android TutorialPressTest `a PlayStation pad gets no lesson on a handheld's stand-ins`
    @Test func aPlayStationPadGetsNoLessonOnAHandheldsStandIns() {
        let pad = Tutorial.pages(touch: false, replay: false, tv: false, shortcut: false, playStationPad: true)
        #expect(!pad.contains(.learn(.psButtons)))
        #expect(!pad.contains(.opening(.playStation)))
        #expect(Tutorial.pages(touch: false, replay: false, tv: false, shortcut: false).contains(.learn(.psButtons)))
    }

    @Test func appleTVKeepsHomeSoTeachesNoPlayStationButtons() {
        #expect(!lessons(Tutorial.pages(touch: false, replay: false, tv: true, shortcut: true)).contains(.psButtons))
    }

    @Test func replayStartsWithTheIntro() {
        let pages = Tutorial.pages(touch: false, replay: true, tv: false, shortcut: false)
        #expect(Array(pages.prefix(2)) == [.intro, .input])
    }

    @Test func appleTVWithoutStreamMenuButtonsHasNoGuideLessons() {
        let shown = lessons(Tutorial.pages(touch: false, replay: false, tv: true, shortcut: false))
        #expect(!shown.contains(.holdGuide))
        #expect(!shown.contains(.stream))
    }

    @Test func appleTVWithStreamMenuButtonsTeachesThem() {
        let shown = lessons(Tutorial.pages(touch: false, replay: false, tv: true, shortcut: true))
        #expect(!shown.contains(.holdGuide))
        #expect(shown.contains(.stream))
    }

    @Test func siriRemoteSkipsTheButtonsItLacks() {
        let shown = lessons(Tutorial.pages(touch: false, replay: false, tv: true, shortcut: true, remote: .siriRemote))
        #expect(shown == [.move, .choose, .back, .info, .options, .windowsBack, .leave])
    }

    @Test func touchKeepsThePlayStationTouchpad() {
        let pages = Tutorial.pages(touch: true, replay: false, tv: false, shortcut: false)
        #expect(lessons(pages) == [.swipe, .tap, .pull, .hold, .edge, .nav, .streamTouch, .trackpad, .osc, .leaveTouch, .psTouch])
        let chapters = pages.compactMap { if case .opening(let chapter) = $0 { chapter } else { nil } }
        #expect(chapters == [.navigate, .play, .playStation])
    }
}
