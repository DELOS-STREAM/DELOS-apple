import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// The shell's ambient clock (DELOS-apple#102): at most 60 frames a second, every view on the same instants.
@Suite struct AmbientScheduleTests {
    private func ticks(_ schedule: AmbientSchedule, from start: Date, count: Int, mode: TimelineScheduleMode = .normal) -> [Double] {
        let it = schedule.entries(from: start, mode: mode)
        return (0..<count).compactMap { _ in it.next()?.timeIntervalSinceReferenceDate }
    }

    private func schedule(fps: Double = AmbientSchedule.rate, paused: Bool = false, refresh: Int = 60) -> AmbientSchedule {
        AmbientSchedule(fps: fps, paused: paused, refresh: refresh)
    }

    @Test func viewsStartedAtDifferentMomentsTickOnTheSameInstants() {
        let a = ticks(schedule(), from: Date(timeIntervalSinceReferenceDate: 1000.0031), count: 60)
        let b = ticks(schedule(), from: Date(timeIntervalSinceReferenceDate: 1000.0107), count: 20)
        let key = { (t: Double) in (t * 600).rounded() }
        // The later view joins the earlier one's grid
        #expect(Set(b.map(key)).isSubset(of: Set(a.map(key))))
        // A 30 fps view ticks on every other instant of the 60 fps grid
        let half = ticks(schedule(fps: 30), from: Date(timeIntervalSinceReferenceDate: 1000.0031), count: 10)
        #expect(Set(half.map(key)).isSubset(of: Set(a.map(key))))
    }

    @Test func ticksLandOnWholeRefreshesAtSixtyFramesASecondAtMost() {
        // 144 Hz: every third refresh (48 fps), never the uneven 60
        #expect(abs(AmbientSchedule.period(fps: 60, refresh: 144) - 3.0 / 144) < 1e-12)
        #expect(abs(AmbientSchedule.period(fps: 60, refresh: 120) - 2.0 / 120) < 1e-12)
        #expect(abs(AmbientSchedule.period(fps: 60, refresh: 60) - 1.0 / 60) < 1e-12)
        #expect(abs(AmbientSchedule.period(fps: 30, refresh: 144) - 5.0 / 144) < 1e-12)
        let t = ticks(schedule(fps: 144, refresh: 144), from: Date(timeIntervalSinceReferenceDate: 50), count: 30)
        #expect(zip(t.dropFirst(), t).allSatisfy { $0 - $1 >= 1 / AmbientSchedule.rate - 1e-9 })
    }

    @Test func aPausedViewDrawsOnceAndAnInactiveWindowSlowsDown() {
        #expect(ticks(schedule(paused: true), from: Date(timeIntervalSinceReferenceDate: 7), count: 5) == [7])
        let slow = ticks(schedule(), from: Date(timeIntervalSinceReferenceDate: 7), count: 3, mode: .lowFrequency)
        #expect(abs((slow[1] - slow[0]) - 0.25) < 1e-9)
    }
}
