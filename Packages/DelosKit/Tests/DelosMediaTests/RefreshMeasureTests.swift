import Testing
@testable import DelosMedia

/// The refresh a display link really runs at, also when iOS slows the panel under it.
@Suite struct RefreshMeasureTests {
    /// The refresh after pictures `intervals` seconds apart.
    private func measured(_ measure: inout RefreshMeasure, _ intervals: [Double], from start: Double = 1) -> Double {
        var at = start, refresh = measure.next(at)
        for interval in intervals {
            at += interval
            refresh = measure.next(at)
        }
        return refresh
    }

    @Test func aPanelCutToSixtyHertzIsFollowedAndItsFullRateAgain() {
        var measure = RefreshMeasure(nominal: 1.0 / 120)
        #expect(abs(measured(&measure, Array(repeating: 1.0 / 60, count: 20)) - 1.0 / 60) < 1e-9)
        #expect(abs(measured(&measure, Array(repeating: 1.0 / 120, count: 2), from: 1 + 21.0 / 60) - 1.0 / 120) < 1e-9)
    }

    @Test func missingCallbacksChangeNothing() {
        var measure = RefreshMeasure(nominal: 1.0 / 120)
        #expect(abs(measured(&measure, [1.0 / 120, 2.0 / 120, 1.0 / 120, 3.0 / 120]) - 1.0 / 120) < 1e-9)
        // A burst of skipped callbacks of different lengths is no new rate either
        var burst = RefreshMeasure(nominal: 1.0 / 120)
        #expect(abs(measured(&burst, (0..<20).map { Double($0 % 2 + 2) / 120 }) - 1.0 / 120) < 1e-9)
    }

    @Test func aPanelThatDoesNotRunAtWholeRatesIsMeasured() {
        var measure = RefreshMeasure(nominal: 1.0 / 60)
        #expect(abs(measured(&measure, Array(repeating: 1.0 / 59.94, count: 3)) - 1.0 / 59.94) < 1e-9)
    }
}
