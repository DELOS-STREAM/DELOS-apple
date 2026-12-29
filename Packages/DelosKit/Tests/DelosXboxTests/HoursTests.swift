#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The plan's hours while a game of the cloud is played: DELOS's count and Microsoft's word on it (XboxHoursTest.kt).
    @MainActor @Suite final class Hours {
        private var played: Int64 = 0
        private var clock: Int64 = 0
        private var wall: Int64 = 1_800_000_000_000
        private var asked = 0
        private var ended: [CloudTime?] = []
        private let before: Int64 = 1_800_000_000 - 3_600

        private func hours(_ known: CloudTime?) -> XboxHours {
            XboxHours(known, played: { self.played }, clock: { self.clock }, wall: { self.wall }, ask: { _ in self.asked += 1 }, ended: { self.ended.append($0) })
        }
        private func time(_ minutes: Int, _ countedAt: Int64?) -> CloudTime { CloudTime(leftMinutes: minutes, totalMinutes: 600, resets: .monthly, countedAt: countedAt) }
        private func time(_ minutes: Int) -> CloudTime { time(minutes, before) }
        private func play(_ minutes: Int64) { played += minutes * 60_000; clock += minutes * 60_000; wall += minutes * 60_000 }

        @Test func itCountsDownWithTheStreamAndSaysWhenTheMinuteChanges() {
            let hours = hours(time(580))
            #expect(hours.time?.leftMinutes == 580 && hours.untilNextMinute == 1, "a whole minute ends at once")
            played = 1
            #expect(hours.time?.leftMinutes == 579 && hours.untilNextMinute == 60_000)
            played = 60_000
            #expect(hours.time?.leftMinutes == 579 && hours.untilNextMinute == 1)
            played = 60_001
            #expect(hours.time?.leftMinutes == 578)
            #expect(hours.time?.totalMinutes == 600 && hours.time?.resets == .monthly, "what else is known of the plan stays")
        }

        @Test func neverBelowZero() {
            let hours = hours(time(5))
            play(9)
            #expect(hours.time?.leftMinutes == 0 && hours.untilNextMinute == nil)
            hours.take(time(30, wall / 1000))
            #expect(hours.time?.leftMinutes == 30, "until Microsoft gives more")
        }

        @Test func unknownAndUnlimitedSayNothing() {
            for known in [nil, CloudTime(leftMinutes: 0, totalMinutes: nil, unlimited: true)] {
                let hours = hours(known)
                #expect(hours.time == nil && hours.untilNextMinute == nil)
            }
            for answer in [nil, CloudTime(leftMinutes: 0, totalMinutes: nil, unlimited: true)] {
                let hours = hours(time(60))
                hours.take(answer)
                #expect(hours.time == nil)
            }
        }

        @Test func anAnswerFromBeforeTheStreamLosesWhatWasPlayed() {
            let hours = hours(nil)
            play(20)
            hours.take(time(100))
            #expect(hours.time?.leftMinutes == 80)
            play(5)
            hours.take(time(100))
            #expect(hours.time?.leftMinutes == 75, "the same answer again says nothing new")
        }

        @Test func anAnswerCountedDuringTheStreamLosesOnlyWhatCameAfter() {
            let hours = hours(time(100))
            play(30)
            hours.take(time(77, wall / 1000 - 3 * 60))
            #expect(hours.time?.leftMinutes == 74)
        }

        @Test func aWrongClockOnTheDeviceTakesOffNoMoreThanWasPlayed() {
            for (wrong, left) in [(Int64(-86_400), 90), (86_400, 100)] {
                played = 0
                let hours = hours(nil)
                play(10)
                hours.take(time(100, wall / 1000 + wrong))
                #expect(hours.time?.leftMinutes == left)
            }
        }

        @Test func anAnswerThatDoesNotSayWhenIsOnlyTakenWhenItIsLess() {
            let hours = hours(time(100, nil))
            play(10)
            hours.take(time(100, nil))
            #expect(hours.time?.leftMinutes == 90)
            hours.take(time(80, nil))
            #expect(hours.time?.leftMinutes == 80)
        }

        @Test func itAsksAtMostEveryFewMinutes() {
            let hours = hours(time(100))
            hours.look()
            clock = XboxHours.askMs - 1
            hours.look()
            #expect(asked == 1)
            clock = XboxHours.askMs
            hours.look()
            #expect(asked == 2)
        }

        @Test func theEndTellsWhatIsLeftOnceAndNothingChangesItAfterwards() {
            let hours = hours(time(100))
            play(10)
            hours.end()
            hours.end()
            hours.take(time(5, wall / 1000))
            hours.look()
            #expect(ended.map { $0?.leftMinutes } == [90] && asked == 0)
        }
    }
}
#endif
