import Testing
@testable import DelosPlayStation

struct FrameClockTests {
    /// Deterministic jitter of 0 to 8 ms (a linear congruential sequence).
    private struct Jitter {
        var state: UInt64 = 12345
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (state >> 33) % 8000
        }
    }

    @Test func jitteryArrivalsGetEvenSourceTimesNeverAfterTheirArrival() {
        var clock = PSFrameClock(fps: 60)
        var jitter = Jitter()
        let period = 1_000_000.0 / 60
        var previous: UInt64?
        var arrivalSteps: [Double] = [], sourceSteps: [Double] = []
        var previousArrival: UInt64?
        for i in 0..<600 {
            let arrival = 5_000_000 + UInt64(Double(i) * period) + jitter.next()
            let source = clock.sourceTimeUs(index: (40_000 + i) & 0xFFFF, receivedUs: arrival)
            #expect(source <= arrival)
            if i >= 60, let previous, let previousArrival {
                sourceSteps.append(Double(source) - Double(previous))
                arrivalSteps.append(Double(arrival) - Double(previousArrival))
            }
            previous = source
            previousArrival = arrival
        }
        // The arrivals move by up to 8 ms around the period, the source times by at most a few hundred microseconds
        #expect(arrivalSteps.contains { abs($0 - period) > 4000 })
        #expect(sourceSteps.allSatisfy { abs($0 - period) < 1500 })
    }

    @Test func theIndexWrapsAroundWithoutAJump() {
        var clock = PSFrameClock(fps: 60)
        let period = 1_000_000.0 / 60
        var last: UInt64 = 0
        for i in 0..<10 {
            let index = (65_530 + i) & 0xFFFF
            let source = clock.sourceTimeUs(index: index, receivedUs: 1_000_000 + UInt64(Double(i) * period))
            if i > 0 { #expect(abs(Double(source) - Double(last) - period) < 60) }
            last = source
        }
    }

    @Test func aLongPauseStartsTheClockAgainAtTheNextFrame() {
        var clock = PSFrameClock(fps: 60)
        _ = clock.sourceTimeUs(index: 1, receivedUs: 1_000_000)
        _ = clock.sourceTimeUs(index: 2, receivedUs: 1_016_667)
        // Three seconds later the next frame arrives, one index on: its own arrival is its source time
        #expect(clock.sourceTimeUs(index: 3, receivedUs: 4_016_667) == 4_016_667)
        // A jump of many frames does the same
        #expect(clock.sourceTimeUs(index: 1_003, receivedUs: 4_033_334) == 4_033_334)
    }

    @Test func aRepeatedIndexKeepsItsTime() {
        var clock = PSFrameClock(fps: 60)
        let first = clock.sourceTimeUs(index: 7, receivedUs: 2_000_000)
        #expect(clock.sourceTimeUs(index: 7, receivedUs: 2_003_000) == first)
    }
}
