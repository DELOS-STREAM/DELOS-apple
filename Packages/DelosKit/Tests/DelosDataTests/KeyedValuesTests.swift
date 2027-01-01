import Observation
import Synchronization
import Testing
@testable import DelosData

@MainActor @Suite struct KeyedValuesTests {
    /// Whether [change] is heard by a reader of [key].
    private func heard(_ values: KeyedValues<Int>, reading key: String, _ change: () -> Void) -> Bool {
        let told = Mutex(false)
        withObservationTracking { _ = values[key] } onChange: { told.withLock { $0 = true } }
        change()
        return told.withLock { $0 }
    }

    @Test func aReaderHearsOnlyOfItsOwnKey() {
        let values = KeyedValues<Int>()
        #expect(!heard(values, reading: "a") { values["b"] = 1 })
        #expect(heard(values, reading: "a") { values["a"] = 1 })
        #expect(values["a"] == 1 && values["b"] == 1 && values.count == 2)
    }

    @Test func theSameValueIsNoChangeAndNilTakesTheValueAway() {
        let values = KeyedValues<Int>()
        values["a"] = 1
        #expect(!heard(values, reading: "a") { values["a"] = 1 })
        #expect(heard(values, reading: "a") { values["a"] = nil })
        #expect(values.isEmpty)
    }
}
