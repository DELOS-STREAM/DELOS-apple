import Testing
@testable import DelosUI

@MainActor
struct DisplayFramesTests {
    /// A sequence that was cancelled ends a moment later: it must not take the frames of the one begun meanwhile (a settings list stayed at its first
    /// rows after quick tab changes).
    @Test func aCancelledSequenceLeavesTheNextOneItsFrames() async throws {
        let display = DisplayFrames()
        guard let first = display.frames() else { return }
        let old = Task { @MainActor in for await _ in first {} }
        await Task.yield()
        old.cancel()
        let next = try #require(display.frames())
        var ended = false
        let new = Task { @MainActor in
            for await _ in next {}
            ended = true
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!ended)
        new.cancel()
        display.stop()
    }
}
