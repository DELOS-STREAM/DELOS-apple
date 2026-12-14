import Testing
@testable import DelosUI

/// The Mac's smooth wheel scrolling (``WheelSpring``, the DELOS website's inertial wheel).
@Suite struct WheelSpringTests {
    private func run(_ spring: inout WheelSpring, limit: Double, frames: Int = 600) -> [Double] {
        var positions: [Double] = []
        for _ in 0..<frames {
            let settled = spring.step(1.0 / 120, limit: limit)
            positions.append(spring.position)
            if settled { break }
        }
        return positions
    }

    @Test func aNotchGlidesOneWheelLineAndSettlesExactlyThere() {
        var spring = WheelSpring(at: 100)
        spring.add(lines: 1, limit: 1000)
        let path = run(&spring, limit: 1000)
        #expect(path.first! > 100 && path.first! < 100 + Motion.wheelLine / 2)
        #expect(spring.position == 100 + Motion.wheelLine)
        #expect(path.count > 10)
    }

    @Test func fastNotchesAddUpAndRunFaster() {
        var one = WheelSpring(at: 0), three = WheelSpring(at: 0)
        one.add(lines: 1, limit: 1000)
        for _ in 0..<3 { three.add(lines: 1, limit: 1000) }
        _ = one.step(1.0 / 60, limit: 1000)
        _ = three.step(1.0 / 60, limit: 1000)
        #expect(three.velocity > 2.9 * one.velocity)
        _ = run(&three, limit: 1000)
        #expect(three.position == 3 * Motion.wheelLine)
    }

    @Test func itStopsAtTheContentsEnds() {
        var spring = WheelSpring(at: 10)
        spring.add(lines: -5, limit: 1000)
        #expect(spring.target == 0)
        let path = run(&spring, limit: 1000)
        #expect(path.allSatisfy { $0 >= 0 })
        var end = WheelSpring(at: 990)
        end.add(lines: 5, limit: 1000)
        #expect(end.target == 1000)
        #expect(run(&end, limit: 1000).allSatisfy { $0 <= 1000 })
    }

    @Test func aFastSpinAcceleratesAndAPauseOrATurnStartsAgain() {
        var boost = WheelBoost()
        #expect(boost.notch(1, at: 0) == 1)
        // Notches 30 ms apart (33 lines a second) grow evenly, no jump
        let brisk = (1...20).map { boost.notch(1, at: Double($0) * 0.03) }
        #expect(brisk[0] < 1.5)
        #expect(zip(brisk, brisk.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < 0.6 })
        #expect(brisk.last! > 2.5 && brisk.last! < Motion.wheelBoostMax)
        // A fast spin (15 ms apart) reaches the most
        let fast = (1...20).map { boost.notch(1, at: 0.6 + Double($0) * 0.015) }
        #expect(fast.last == Motion.wheelBoostMax)
        // A turn of direction is a fine step again
        #expect(boost.notch(-1, at: 0.93) == 1)
        _ = boost.notch(-1, at: 0.96)
        // A pause starts again at one
        #expect(boost.notch(-1, at: 2) == 1)
    }

    @Test func aSlowRollStaysPlainAndADriversSplitNotchesDoNotRunAway() {
        var slow = WheelBoost()
        // A notch every 120 ms (8 lines a second): plain notches
        #expect((0...6).map { slow.notch(1, at: Double($0) * 0.12) }.allSatisfy { $0 == 1 })
        // A smooth-scrolling driver: the same 8 lines a second in tenths of a notch 12 ms apart is no faster
        var split = WheelBoost()
        #expect((0...60).map { split.notch(0.1, at: Double($0) * 0.012) }.allSatisfy { $0 == 1 })
    }
}
