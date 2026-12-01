import Testing
@testable import DelosUI

@Suite struct TutorialModelTests {
    
    @Test func padNoReplayNotTv() {
        let pages = Tutorial.pages(touch: false, replay: false, tv: false, menuButtons: [])
        #expect(pages == [.input, .opening(.navigate), .learn(.move), .learn(.choose), .learn(.back), .learn(.info), .learn(.options), .learn(.side), .learn(.switchTabs), .opening(.play), .learn(.stream), .learn(.holdGuide), .learn(.windowsBack), .learn(.leave), .opening(.playStation), .learn(.psButtons), .end])
    }
    
    @Test func replayAddsIntro() {
        let pages = Tutorial.pages(touch: false, replay: true, tv: false, menuButtons: [])
        #expect(pages.first == .intro)
    }
    
    @Test func tvWithEmptyMenuButtonsDropsHoldGuideAndStream() {
        let pages = Tutorial.pages(touch: false, replay: false, tv: true, menuButtons: [])
        #expect(!pages.contains(where: { if case .learn(let lesson) = $0 { return lesson == .holdGuide || lesson == .stream } else { return false } }))
    }
    
    @Test func tvWithMenuButtonsKeepsStreamButDropsHoldGuide() {
        let pages = Tutorial.pages(touch: false, replay: false, tv: true, menuButtons: ["select", "start"])
        #expect(!pages.contains(where: { if case .learn(let lesson) = $0 { return lesson == .holdGuide } else { return false } }))
        #expect(pages.contains(where: { if case .learn(let lesson) = $0 { return lesson == .stream } else { return false } }))
    }
    
    @Test func touchHasElevenLearnPages() {
        let pages = Tutorial.pages(touch: true, replay: false, tv: false, menuButtons: [])
        let learnPages = pages.filter { if case .learn(_) = $0 { return true } else { return false } }
        #expect(learnPages.count == 11)
        let firstLesson = learnPages.first.flatMap { page in
            if case .learn(let lesson) = page {
                return lesson
            } else {
                return nil
            }
        }
        #expect(firstLesson == .swipe)
    }
    
    @Test func touchChaptersInOrder() {
        let pages = Tutorial.pages(touch: true, replay: false, tv: false, menuButtons: [])
        let chapters = pages.compactMap { if case .opening(let chapter) = $0 { return chapter } else { return nil } }
        #expect(chapters == [.navigate, .play, .playStation])
    }
    
    @Test func allLessonsHaveValidKeys() {
        for lesson in Tutorial.padLessons {
            #expect(!lesson.titleKey.isEmpty)
            #expect(!lesson.bodyKey.isEmpty)
            #expect(!lesson.actionKey.isEmpty)
            #expect(lesson.titleKey.hasPrefix("tutorial_"))
            #expect(lesson.bodyKey.hasPrefix("tutorial_"))
            #expect(lesson.actionKey.hasPrefix("tutorial_"))
        }
        
        for lesson in Tutorial.touchLessons {
            #expect(!lesson.titleKey.isEmpty)
            #expect(!lesson.bodyKey.isEmpty)
            #expect(!lesson.actionKey.isEmpty)
            #expect(lesson.titleKey.hasPrefix("tutorial_"))
            #expect(lesson.bodyKey.hasPrefix("tutorial_"))
            #expect(lesson.actionKey.hasPrefix("tutorial_"))
        }
    }
}