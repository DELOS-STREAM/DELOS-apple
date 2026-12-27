import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

/// The tutorial's lessons about iPhone Duo's poses (owner, 2026-12-27, DELOS-apple#82).
@Suite @MainActor struct DuoLessonTests {
    private let iPhone = TutorialDevice(touchscreen: true, keyboard: true, deviceBack: false)
    private var closed: TutorialDevice { var device = iPhone; device.duo = .outer; return device }
    private var open: TutorialDevice { var device = iPhone; device.duo = .inner; return device }
    private let everywhere: [LessonId] = [.move, .back, .info, .stream, .leave]

    private func flow(_ display: DuoDisplay?, run: TutorialRun = .first) -> TutorialFlow {
        let flow = TutorialFlow(run: run, device: iPhone, input: .touch)
        flow.meet(display)
        return flow
    }

    // MARK: The plan

    @Test func onlyIPhoneDuoHasThemForEveryInputBeforeTheOthers() {
        for input in TutorialPlan.inputCards(iPhone) {
            #expect(TutorialPlan.lessons(input, iPhone) == everywhere)
            #expect(TutorialPlan.lessons(input, closed) == [.open, .book, .clamshell] + everywhere)
            #expect(TutorialPlan.lessons(input, open) == [.book, .clamshell] + everywhere, "nothing to open")
            for run in [TutorialRun.first, .returning, .replay] {
                let pages = TutorialPlan.pages(input, closed, run: run)
                #expect(pages.firstIndex(of: .input).map { pages[$0 + 1].lesson } == .open, "right after How do you play?")
            }
        }
    }

    @Test func theKickersCountTheirOwnLessons() {
        func numbers(_ device: TutorialDevice) -> [String] {
            let lessons = TutorialPlan.lessons(.touch, device)
            return lessons.map { let number = TutorialPlan.number($0, in: lessons); return "\(number.n)/\(number.of)" }
        }
        let others = ["1/5", "2/5", "3/5", "4/5", "5/5"]
        #expect(numbers(iPhone) == others)
        #expect(numbers(closed) == ["1/3", "2/3", "3/3"] + others)
        #expect(numbers(open) == ["1/2", "2/2"] + others)
    }

    @Test func theLessonsAreFixedAsTheyBegin() {
        let flow = self.flow(.outer)
        flow.meet(.inner)
        flow.meet(.outer)
        flow.pick(.controller)
        let pages = flow.pages
        #expect(flow.lessonId == .open)
        flow.meet(.inner)
        #expect(flow.pages == pages && flow.lessonId == .open, "opening the device is the lesson, not another set of them")
        // Back to How do you play? they begin anew
        flow.go(flow.index - 1)
        flow.meet(.inner)
        flow.pick(.touch)
        #expect(flow.lessonId == .book)
    }

    @Test func aReplayHasThemToo() {
        let flow = self.flow(.inner, run: .replay)
        #expect(flow.page == .intro)
        flow.go(1)
        flow.pick(.touch)
        #expect(flow.lessonId == .book)
    }

    @Test func everyTextExists() {
        for lesson in [LessonId.open, .book, .clamshell] {
            let text = TutorialPlan.lesson(lesson, .touch, closed)
            #expect(text.steps.count == 1 && !text.steps[0].selfConfirming, "Continue comes on every page")
            for key in [lesson.group, text.title, text.body, text.steps[0].action] { #expect(L(key) != key, "\(key)") }
        }
    }

    // MARK: Done by the pose

    @Test func thePoseIsTheOneOfTheLayout() {
        let duos = DuoTests.all.map { Duo($0) }
        #expect(duos.map { $0.holds(.open) } == [false, true, true, true, true], "every pose of the inner display is opened")
        #expect(duos.map { $0.holds(.book) } == [false, false, true, false, false])
        #expect(duos.map { $0.holds(.clamshell) } == [false, false, false, true, false])
        #expect(!Duo(DuoTests.held(DuoTests.all[1])).holds(.open), "the device is still opening")
    }

    @Test func aPoseTakenOnThePageIsDoneAtOnceOneFromBeforeAfterReading() {
        let flow = self.flow(.outer)
        flow.pick(.touch)
        #expect(flow.pose(held: false, taken: 880) == nil)
        #expect(flow.pose(held: true, taken: 880) == 880)
        flow.go(flow.index + 1)
        #expect(flow.pose(held: true, taken: 400) == TutorialPlan.poseReadMs, "bent already")
        // Left before it was read, and taken again
        #expect(flow.pose(held: false, taken: 400) == nil)
        #expect(flow.pose(held: true, taken: 400) == 400)
    }

    @Test func aPlayerWhoComesBackTakesThePoseAnew() {
        let flow = self.flow(.outer)
        flow.pick(.touch)
        flow.go(flow.index + 2)
        flow.go(flow.index - 1)
        #expect(flow.lessonId == .book)
        #expect(flow.pose(held: true, taken: 400) == nil)
        #expect(flow.pose(held: true, taken: 400) == nil)
        #expect(flow.pose(held: false, taken: 400) == nil)
        #expect(flow.pose(held: true, taken: 400) == 400)
    }

    // MARK: The page

    /// Where the page's parts stand in the window of each pose, points.
    @Test func nothingStandsInTheFoldAndBothHalvesAreUsed() throws {
        for window in DuoTests.all {
            let duo = Duo(window), stage = duo.stage(in: duo.column).withoutRail
            let place = PoseLessonPlace(stage: stage, duo: duo) { _, pill in pill ? 430 : 300 }
            func points(_ rect: CGRect) -> CGRect {
                CGRect(x: duo.column.minX + rect.minX * duo.unit, y: duo.column.minY + rect.minY * duo.unit, width: rect.width * duo.unit, height: rect.height * duo.unit)
            }
            let words = points(place.words), lit = points(place.lit)
            #expect(place.pill, "\(duo.pose)")
            #expect(duo.window.contains(words) && duo.window.contains(lit), "\(duo.pose)")
            #expect(min(lit.width, lit.height) > 160, "\(duo.pose): \(lit)")
            guard let fold = window.fold?.rect, duo.side != nil else {
                // One display: the stage has all the room between the words and the progress
                #expect(!place.centred && lit.maxY < words.maxY && lit.minY > words.minY && lit.minX == words.minX && lit.width == words.width)
                #expect(abs(place.lit.minY - place.words.minY - 430 - LessonSize.gap) < 0.01)
                continue
            }
            #expect(place.centred && !words.intersects(fold) && !lit.intersects(fold) && !words.intersects(lit), "\(duo.pose)")
            if fold.width > fold.height {
                #expect(words.maxY < fold.minY && lit.minY > fold.maxY)
            } else {
                #expect(words.maxX < fold.minX && lit.minX > fold.maxX)
                #expect(abs(lit.minX - fold.maxX - (window.size.width - lit.maxX)) < 0.01, "in the middle of its half")
            }
        }
    }
}
