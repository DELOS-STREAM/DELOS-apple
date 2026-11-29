import Testing
@testable import DelosData

struct StreamEntropyTests {
    @Test(arguments: [1, 4, 16]) func systemEntropyProducesACompleteNonzeroKey(count: Int) {
        let bytes = StreamPlan.secureRandom(count)
        #expect(bytes.count == count)
        #expect(bytes.contains { $0 != 0 })
    }

    @Test func emptyEntropyRequestIsEmpty() {
        #expect(StreamPlan.secureRandom(0).isEmpty)
    }
}
