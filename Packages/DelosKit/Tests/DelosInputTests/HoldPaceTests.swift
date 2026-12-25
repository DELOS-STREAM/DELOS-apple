import Testing
@testable import DelosInput

/// The pace of a held direction (Android's HoldPaceTest).
@MainActor @Suite struct HoldPaceTests {
    private let origin = ContinuousClock.now

    /// The steps of [command] held for [ms], repeated like Android's key repeat: first after 400 ms, then every 50 ms.
    private func held(_ command: MenuCommand, _ ms: Int, _ pace: HoldPace) -> [Int] {
        ([0] + Array(stride(from: 400, through: ms, by: 50))).enumerated()
            .filter { !pace.drops(command, repeatCount: $0.offset, at: origin + .milliseconds($0.element)) }.map(\.element)
    }

    @Test(arguments: [MenuCommand.right, .up])
    func aHeldDirectionStepsAtOneSteadyPace(_ command: MenuCommand) {
        #expect(held(command, 1300, HoldPace()) == [0, 400, 550, 700, 850, 1000, 1150, 1300])
    }

    @Test func pressesHoweverFastAllCount() {
        let pace = HoldPace()
        for ms in stride(from: 0, through: 300, by: 30) {
            #expect(!pace.drops(.left, repeatCount: 0, at: origin + .milliseconds(ms)))
        }
    }

    @Test func otherCommandsPass() {
        let pace = HoldPace()
        _ = pace.drops(.left, repeatCount: 0, at: origin)
        #expect(!pace.drops(.accept, repeatCount: 3, at: origin + .milliseconds(10)))
        #expect(!pace.holding)
    }

    @Test func aFocusedSliderKeepsTheRepeatsPaceSideways() {
        let pace = HoldPace(), slider = SliderHold(pace: pace)
        slider.active = true
        #expect(held(.right, 950, pace).count == 13)
        #expect(held(.down, 950, pace).count == 5)
        slider.active = false
        #expect(held(.right, 950, pace).count == 5)
    }

    /// A slider that left without saying so holds nothing back.
    @Test func aSliderThatIsGoneCountsNoMore() {
        let pace = HoldPace()
        var slider: SliderHold? = SliderHold(pace: pace)
        slider?.active = true
        slider = nil
        #expect(held(.right, 950, pace).count == 5)
    }

    @Test func theFocusRunsOnlyWhileADirectionRepeats() {
        let pace = HoldPace()
        _ = pace.drops(.right, repeatCount: 0, at: origin)
        #expect(!pace.holding)
        _ = pace.drops(.right, repeatCount: 1, at: origin + .milliseconds(400))
        #expect(pace.holding)
        _ = pace.drops(.right, repeatCount: 2, at: origin + .milliseconds(450))
        #expect(pace.holding)
        pace.release()
        #expect(!pace.holding)
    }

    /// `HoldPaceTest.aRunThatReachedItsEndRestsThoughTheButtonStaysDown`.
    @Test func aRunThatReachedItsEndRestsThoughTheButtonStaysDown() {
        let pace = HoldPace()
        _ = pace.drops(.right, repeatCount: 0, at: origin)
        _ = pace.drops(.right, repeatCount: 1, at: origin + .milliseconds(400))
        pace.end()
        #expect(!pace.holding)
        // The repeats go on, those the pace drops too
        for i in 2...9 {
            _ = pace.drops(.right, repeatCount: i, at: origin + .milliseconds(400 + i * 50))
            #expect(!pace.holding && pace.repeats)
        }
        pace.release()
        #expect(!pace.repeats)
        _ = pace.drops(.right, repeatCount: 0, at: origin + .milliseconds(1000))
        #expect(!pace.repeats)
        _ = pace.drops(.right, repeatCount: 1, at: origin + .milliseconds(1400))
        #expect(pace.holding)
    }

    /// Through ``MenuInput``: the repeats a direction loses are counted all the same, and a slider gets every one of them, so its
    /// acceleration grows as before.
    @Test(arguments: [false, true])
    func theRepeatCountGrowsWithEveryRepeat(slider: Bool) async {
        let pace = HoldPace(), hold = SliderHold(pace: pace)
        hold.active = slider
        let (counts, sink) = AsyncStream.makeStream(of: Int.self)
        let input = MenuInput(repeatAfter: .milliseconds(1), repeatEvery: .milliseconds(1), pace: pace) { _, count in sink.yield(count) }
        input.press(.right, from: "key")
        var seen: [Int] = []
        for await count in counts {
            seen.append(count)
            if seen.count == 3 { break }
        }
        #expect(pace.holding)
        input.lift("key")
        #expect(!pace.holding)
        if slider {
            #expect(seen == [0, 1, 2])
        } else {
            // The clock ran 150 ms between two steps, many repeats of a millisecond
            #expect(seen[0] == 0 && seen[2] > seen[1] + 1, "\(seen)")
        }
    }

    /// tvOS: the focus engine repeats, the app only knows that a direction is down.
    @Test func aDirectionThatStaysDownIsHeldOnAppleTV() async {
        let pace = HoldPace(), watch = HoldWatch(pace: pace, after: .milliseconds(1))
        watch.began("ring")
        #expect(!pace.holding)
        while !pace.holding { await Task.yield() }
        // The end of the row, with the direction still down
        pace.end()
        #expect(!pace.holding && pace.repeats)
        watch.ended("ring")
        #expect(!pace.holding && !pace.repeats)
        // Let go before it counts as held
        let slow = HoldWatch(pace: pace, after: .seconds(3600))
        slow.began("ring")
        slow.ended("ring")
        #expect(!pace.holding)
    }
}
