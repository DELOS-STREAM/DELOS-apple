import DelosInput
import Testing
@testable import DelosUI

struct TutorialChordTests {
    @Test(arguments: [[ShortcutButton.select, .start], [.start, .select]])
    func bothOrdersOpenOnlyOnFinalRelease(_ order: [ShortcutButton]) {
        var chord = Harness()
        let first = order[0], second = order[1]
        #expect(chord.control.chord == [.select, .start])
        #expect(chord.press(.stream, [[first], [first, second], [first]]) == 0)
        #expect(chord.press(.stream, [[]]) == 1)
    }

    @Test func oneButtonAtATimeOpensNothing() {
        var chord = Harness()
        #expect(chord.press(.stream, [[.select], [], [.start], []]) == 0)
    }

    @Test func sameChordCompletesOnlyOnTheCurrentStreamLesson() {
        var chord = Harness()
        let press: [Set<ShortcutButton>] = [[.select], [.select, .start], [.select], []]
        #expect(chord.press(.move, press) == 0)
        #expect(chord.press(.stream, press) == 1)
    }

    private struct Harness {
        let control = TutorialPlan.streamControl(.controller, TutorialDevice(pad: .handheld))!
        var shortcut = MenuShortcut(buttons: [.select, .start])

        mutating func press(_ lesson: LessonId, _ events: [Set<ShortcutButton>]) -> Int {
            var opened = 0
            for held in events where shortcut.update(held).open {
                if TutorialChord.opensStream(lesson: lesson, control: control, success: opened > 0) { opened += 1 }
            }
            return opened
        }
    }
}
