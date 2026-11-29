import Testing
@testable import DelosUI

@MainActor
@Suite struct FocusActivationTests {
    @Test func aDoubleTapQueuesOnlyOneAction() async {
        let activation = PendingFocusActivation()
        let (events, continuation) = AsyncStream<Int>.makeStream()
        var calls = 0
        #expect(activation.schedule(after: .zero) { calls += 1; continuation.yield(calls) })
        #expect(!activation.schedule(after: .zero) { calls += 1; continuation.yield(calls) })
        for await _ in events { break }
        #expect(calls == 1)
        #expect(activation.schedule(after: .zero) { calls += 1; continuation.yield(calls) })
        for await _ in events { break }
        #expect(calls == 2)
        continuation.finish()
    }

    @Test func disappearingCancelsThePendingActivation() async {
        let activation = PendingFocusActivation()
        let (events, continuation) = AsyncStream<Void>.makeStream()
        var cancelledActionRan = false
        activation.schedule(after: .zero) { cancelledActionRan = true }
        activation.cancel()
        activation.schedule(after: .zero) { continuation.yield(()) }
        for await _ in events { break }
        #expect(!cancelledActionRan)
        continuation.finish()
    }
}
