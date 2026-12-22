import DelosData
import DelosInput
import Foundation
import Testing
@testable import DelosUI

/// The interface test's plan, figures and log (docs/ARCHITECTURE.md, "The interface test"), without a screen.
@Suite struct InterfaceTestPlanTests {
    private let steps = InterfaceTestPlan.steps(tabs: 8)

    /// The test cannot activate, type, open the side menu (whose Left and Right change settings) or mute anything: no press of it
    /// is such a command.
    @Test func noPressActivatesAnything() {
        let commands = Set(InterfaceTestPress.allCases.map(\.command))
        #expect(commands == [.up, .down, .left, .right, .back, .options, .nextTab, .toastAction])
        #expect(!commands.contains(.accept) && !commands.contains(.menu))
    }

    /// Left and Right change the value of a settings row, a slider's popover and a stream menu's row: never pressed there.
    @Test func leftAndRightAreOnlyPressedWhereTheyMove() {
        for press in [InterfaceTestPress.left, .right] {
            #expect(InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .home)))
            #expect(InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .home, overview: true)))
            #expect(InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .streamMenu)))
            #expect(InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .settings, search: true)))
            #expect(!InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .settings)))
            #expect(!InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .settings, popup: true)))
            #expect(!InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .streamMenu, page: true)))
        }
    }

    /// Y runs a toast's action or opens the library's filter, R1 turns the start screen to the PlayStation: both are Settings' only.
    @Test func searchAndTabsAreSettingsOnly() {
        for press in [InterfaceTestPress.search, .nextTab] {
            #expect(InterfaceTestPlace.allCases.filter { InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: $0)) } == [.settings])
            #expect(!InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: .settings, popup: true)))
        }
    }

    /// Over the problem card, the side menu, a text field or a toast with an action, and on a screen that is not the test's (a stream,
    /// pairing), nothing is pressed at all. Back at the start screen is the system's.
    @Test func nothingIsPressedWhereItCouldActOnSomethingElse() {
        for press in InterfaceTestPress.allCases {
            #expect(!InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: nil)))
            for place in InterfaceTestPlace.allCases {
                #expect(!InterfaceTestGuard.allows(press, in: InterfaceTestContext(place: place, blocked: true)))
            }
        }
        #expect(!InterfaceTestGuard.allows(.back, in: InterfaceTestContext(place: .start)))
    }

    /// What a Back closes was looked for before: where nothing opened, Back would leave the screen.
    @Test func whateverIsClosedWithBackIsKnownToBeOpen() {
        for step in steps where step.name != "settings" {
            for leg in step.legs where leg.name == "close" && leg.moves.contains(where: { if case .press(.back, _) = $0 { true } else { false } }) {
                #expect(step.legs.contains { $0.opens != nil }, "\(step.name)")
            }
        }
        #expect(!InterfaceTestOpening.popup.isOpen(in: InterfaceTestContext(place: .settings)))
        #expect(InterfaceTestOpening.popup.isOpen(in: InterfaceTestContext(place: .settings, popup: true)))
    }

    /// Every step the test is meant to have, each opening three times so the first is told apart from the later ones.
    @Test func theStepsCoverTheInterface() {
        #expect(steps.map(\.name) == ["start", "home_rest", "row_slow", "row_fast", "library", "navigation", "game_info", "context_menu", "settings",
                                      "tabs", "list", "row_popup", "search", "stream_menu"])
        for step in steps where step.legs.contains(where: { $0.name == "close" || $0.name == "home_close" }) { #expect(step.rounds == 3, "\(step.name)") }
        #expect(steps.first { $0.name == "tabs" }?.legs[0].moves.count == 8)
    }

    /// Two to three minutes with a large library on a device with three effects to compare (Apple TV), a little more with four.
    @Test func itTakesAboutThreeMinutes() {
        let tv = InterfaceTestPlan.duration(steps, effects: 3, library: 300, list: 60)
        #expect((120_000...195_000).contains(tv), "\(tv) ms")
        #expect(InterfaceTestPlan.duration(steps, effects: 4, library: 300, list: 60) < 215_000)
        #expect(InterfaceTestPlan.steps(300) == InterfaceTestCount.limit && InterfaceTestPlan.steps(5) == 4 && InterfaceTestPlan.steps(0) == 0)
    }
}

@Suite struct InterfaceTestFiguresTests {
    private let refresh = 1000.0 / 60

    /// Ticks at 60 Hz whose frames take the given numbers of refreshes.
    private func times(_ refreshes: [Int], start: Double = 10) -> [Double] {
        refreshes.reduce(into: [start]) { $0.append($0.last! + Double($1) / 60) }
    }

    @Test func aFrameThatMissesItsRefreshIsAHitchOfItsExtraTime() {
        let times = times([1, 1, 3, 1, 2, 1])
        let frames = InterfaceTestFrames(times: times, from: 10, to: 20, period: refresh)
        #expect(frames.count == 6 && frames.hitches == 2)
        // Three refreshes too many
        #expect(abs(frames.hitchMs - 3 * refresh) < 0.01)
        #expect(abs(frames.longest - 3 * refresh) < 0.01)
        #expect(abs(frames.fps! - 6 / (9.0 / 60)) < 0.01)
        // A link's own unevenness is no miss
        #expect(InterfaceTestFrames.missed(refresh * 1.4, period: refresh) == 0)
        #expect(InterfaceTestFrames.missed(refresh * 1.6, period: refresh) == 1)
    }

    @Test func onlyTheFramesOfTheLegCount() {
        let times = times([1, 6, 1, 1, 6, 1])
        // From inside the first long frame to before the second: its whole wait counts, the later one does not
        let frames = InterfaceTestFrames(times: times, from: times[1] + 0.01, to: times[4] + 0.001, period: refresh)
        #expect(frames.count == 3 && frames.hitches == 1)
        #expect(InterfaceTestFrames(times: [], from: 0, to: 1, period: refresh).fps == nil)
    }

    /// The main thread hangs past the end of the leg: no frame came at all, which is the worst there is and not a clean zero.
    @Test func aFreezeThatOutlastsTheLegCounts() {
        let closed = InterfaceTestMeter.closed([9.99], at: 11.09, after: 0.025)
        let frames = InterfaceTestFrames(times: closed, from: 10, to: 11.09, period: refresh)
        #expect(frames.count == 1 && frames.hitches == 1 && abs(frames.longest - 1100) < 0.01)
        // In time: the next frame is not due yet
        #expect(InterfaceTestMeter.closed([9.99], at: 10.01, after: 0.025) == [9.99] && InterfaceTestMeter.closed([], at: 10, after: 0.025).isEmpty)
    }

    @Test func theOnePercentLowIsTheSlowestFramesRate() {
        // 200 frames, the slowest two of 4 and 2 refreshes: 3 on average
        let frames = InterfaceTestFrames(times: times(Array(repeating: 1, count: 198) + [4, 2]), from: 10, to: 100, period: refresh)
        #expect(abs(frames.onePercentLow! - 20) < 0.01)
        // Fewer than a hundred: the single slowest
        #expect(abs(InterfaceTestFrames(times: times([1, 1, 6]), from: 10, to: 100, period: refresh).onePercentLow! - 10) < 0.01)
    }

    private func sample(_ refreshes: [Int], seconds: Double = 1, busy: Double = 0.2, first: [Double] = [], glass: [Int]? = nil) -> InterfaceTestSample {
        var sample = InterfaceTestSample(main: InterfaceTestFrames(times: times(refreshes), from: 10, to: 100, period: refresh))
        sample.glass = glass.map { InterfaceTestFrames(times: times($0), from: 10, to: 100, period: refresh) }
        sample.seconds = seconds
        sample.busy = busy
        sample.first = first
        return sample
    }

    @Test func theFirstRoundIsColdAndTheLaterOnesAreWarmTogether() {
        let result = InterfaceTestResult(step: "settings", leg: "open", samples: [
            sample([1, 9], first: [180]), sample([1, 2], first: [40]), sample([1, 1], first: [30]),
        ])
        #expect(result.cold?.shown.hitches == 1 && result.cold?.first == [180])
        #expect(result.warm?.rounds == 2 && result.warm?.seconds == 2 && result.warm?.first == [40, 30])
        #expect(abs(result.warm!.shown.hitchMs - refresh) < 0.01)
        #expect(result.runs.map(\.name) == ["cold", "warm"])
        #expect(InterfaceTestResult(step: "list", leg: "scroll", samples: [sample([1])]).runs.map(\.name) == ["all"])
        let small = InterfaceTestResult(step: "settings", leg: "move", apart: false, samples: result.samples)
        #expect(small.runs.map(\.name) == ["all"] && small.runs[0].sample.rounds == 3)
    }

    /// Where the system tells what was on the screen, the figures are the screen's: the render server's misses count although the app
    /// was in time.
    @Test func theScreensFramesGoBeforeTheAppsOwn() {
        let sample = sample([1, 1, 1, 1], glass: [1, 4])
        #expect(sample.shown.hitches == 1 && sample.main.hitches == 0)
        #expect(abs(sample.hitchRate - 3 * refresh) < 0.01)
        #expect(InterfaceTestLog.figures(sample).contains("hitch=1/50ms(50.0ms/s) app=0/0ms"))
        // Rounds with and without them cannot be added up: the app's own stay
        #expect((sample + self.sample([1])).glass == nil)
    }

    @Test func theWorstStepsAreThoseThatMissTheMostTime() {
        func result(_ step: String, _ leg: String, _ refreshes: [Int], busy: Double = 0.2, seconds: Double = 1) -> InterfaceTestResult {
            InterfaceTestResult(step: step, leg: leg, samples: [sample(refreshes, seconds: seconds, busy: busy)])
        }
        let results = [
            result("rest", "rest", [1, 1]), result("settings", "open", [1, 10]), result("settings", "close", [1, 1], seconds: 9),
            result("tabs", "next", [1, 5]), result("menu", "open", [1, 2]), result("row", "move", [1, 1], busy: 0.9),
        ]
        // Settings misses the most in one leg, but little of its ten seconds
        #expect(InterfaceTestRanking.worstSteps(results, count: 4) == ["tabs", "menu", "settings", "row"])
        #expect(InterfaceTestRanking.worstLegs(results, count: 3).map(\.name) == ["settings.open", "tabs.next", "menu.open"])
    }

    @Test func anEffectCostsWhatIsMissedLessWithoutIt() {
        let comparisons = [
            InterfaceTestComparison(step: "settings", plain: sample([7]), without: [(.ambient, sample([7])), (.glass, sample([1])), (.artwork, sample([4]))]),
            InterfaceTestComparison(step: "tabs", plain: sample([4]), without: [(.ambient, sample([4])), (.glass, sample([1])), (.artwork, sample([4]))]),
        ]
        let costs = InterfaceTestRanking.costs(comparisons)
        #expect(costs.map(\.effect) == [.glass, .artwork, .ambient])
        #expect(abs(costs[0].hitchRate - 4.5 * refresh) < 0.01 && abs(costs[2].hitchRate) < 0.01)
    }

    @Test func aLongFrameSaysWhatWentOn() {
        let times = [10.0, 10.016, 10.316, 10.332, 10.532]
        let events = [
            InterfaceTestSignals.Event(kind: .decode, time: 10.2, value: 90), .init(kind: .list, time: 10.1, value: 42),
            .init(kind: .decode, time: 10.9, value: 20),
        ]
        let misses = InterfaceTestMiss.find(times: times, from: 10, to: 11, turns: [10.02...10.30], events: events)
        #expect(misses.count == 2)
        #expect(misses[0].decodes == 1 && misses[0].rows == 42 && abs(misses[0].busy - 280) < 1)
        #expect(misses[0].cause == "images(1,90ms)+list(42rows)")
        // Nothing of the app's ran in the second: the GPU or the render server
        #expect(misses[1].cause == "main_free")
        #expect(InterfaceTestLog.long(misses) == " long=2 at=316ms screen= main=280ms images(1,90ms)+list(42rows)")
        #expect(InterfaceTestLog.long([]) == "")
    }

    @Test func anAnimationEndsByItsOwnRule() {
        let events = [InterfaceTestSignals.Event(kind: .overviewOpened, time: 5.9)]
        func ends(_ ending: InterfaceTestEnding, move: Double? = nil) -> Double? {
            InterfaceTestMeter.ends(ending, command: 5, first: 5.05, lastMove: move, events: events).first.map { $0.rounded() }
        }
        #expect(ends(.after(400)) == 450)
        // The focused item still moves after the motion's own length
        #expect(ends(.after(400), move: 5.7) == 700)
        #expect(ends(.still, move: 5.3) == 300 && ends(.still) == 50)
        // A move before the command is not its end
        #expect(ends(.still, move: 4.8) == 50)
        #expect(ends(.signal(.overviewOpened)) == 900 && ends(.signal(.overviewClosed)) == nil && ends(.none) == nil)
    }
}

@Suite struct InterfaceTestLogTests {
    private final class Lines { var all: [String] = [] }

    /// The largest figures a run can have: a device that shows three frames a second and hangs for seconds.
    private var big: InterfaceTestSample {
        let frames = InterfaceTestFrames(times: (0...30).map { Double($0) * 0.3456 } + [15], from: 0, to: 1000, period: 16.667)
        var sample = InterfaceTestSample(main: frames)
        sample.glass = frames
        sample.seconds = 15
        sample.busy = 14.9
        sample.block = 5345
        sample.cpu = 59
        sample.memory = 2345
        sample.heat = 3
        sample.first = [5345]
        sample.end = [5345]
        sample.background = [12.34]
        sample.backgroundScale = 0.55
        sample.misses = Array(repeating: InterfaceTestMiss(ms: 5345, at: 5345, busy: 2345, decodes: 99, decodeMs: 5345, rows: 99,
                                                           screen: "settings>streamMenuPreview"), count: 100)
        return sample
    }

    /// A whole run on a device where everything goes wrong stays under 25 KB, its verdict and its end included.
    @Test func aWholeRunFitsBesideTheStreamTest() {
        let lines = Lines()
        var log = InterfaceTestLog { lines.all.append($0) }
        for _ in 0..<5 { log.line(String(repeating: "x", count: 300)) }
        let steps = InterfaceTestPlan.steps(tabs: 8)
        var results: [InterfaceTestResult] = []
        for step in steps {
            for leg in step.legs {
                let result = InterfaceTestResult(step: step.name, leg: leg.name, apart: leg.apart, samples: Array(repeating: big, count: step.rounds))
                results.append(result)
                let written = log.line(InterfaceTestLog.text(result), reserve: InterfaceTestLog.reserved)
                #expect(written, "\(result.name)")
            }
        }
        let comparisons = steps.suffix(InterfaceTestPlan.repeated).map { step in
            InterfaceTestComparison(step: step.name, plain: big, without: InterfaceTestEffect.allCases.map { ($0, big) })
        }
        let last = comparisons.flatMap(InterfaceTestLog.lines) + [String(repeating: "g", count: 220)]
            + InterfaceTestLog.verdict(results, comparisons: comparisons) + ["end finished"]
        for line in last {
            let written = log.line(line)
            #expect(written, "\(line)")
        }
        let size = lines.all.reduce(0) { $0 + $1.utf8.count + InterfaceTestLog.overhead }
        #expect(size <= InterfaceTestLog.limit && size == log.bytes)
        #expect(lines.all.allSatisfy { $0.hasPrefix("[interface test] ") })
        // Even a run that never ends its steps cannot go over
        while log.line(String(repeating: "x", count: 400)) {}
        #expect(log.bytes <= InterfaceTestLog.limit)
    }

    /// The report's scrubber takes nothing out of the lines (it removes long tokens, addresses and `key=value` of secrets).
    @Test func theReportKeepsEveryLine() {
        let result = InterfaceTestResult(step: "game_info", leg: "open", samples: [big, big])
        let comparison = InterfaceTestComparison(step: "stream_menu", plain: big, without: [(.glass, big)])
        let lines = [InterfaceTestLog.text(result)]
            + InterfaceTestLog.lines(comparison) + InterfaceTestLog.verdict([result], comparisons: [comparison])
        for line in lines { #expect(LogScrubber().scrub(line) == line) }
    }
}
