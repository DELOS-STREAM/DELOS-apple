import Testing
@testable import DelosInput

@Suite struct InputTimesTests {
    @Test func aLineASecondWithThePercentiles() {
        var times = InputTimes()
        var line: String?
        for i in 0...100 {
            let now = 50 + Double(i) / 100
            // Nineteen of twenty take 0.5 ms, one 8 ms
            line = times.add(event: now - (i % 20 == 19 ? 0.008 : 0.0005), now: now)
            if i < 100 { #expect(line == nil) }
        }
        #expect(line == "event->send ms p50=0.50 p95=0.50 max=8.00 n=101 unknown=0")
    }

    @Test func aTimeStampFromAnotherClockIsNotMeasured() {
        var times = InputTimes()
        let line1 = times.add(event: 0, now: 50)
        #expect(line1 == nil)
        let line2 = times.add(event: 790_000_000, now: 51)
        #expect(line2 == "event->send n=0 unknown=2")
    }
}
