import DelosCore
import Foundation

/// Quit game's request after the stream has stopped (`stopAndQuit`, DelosStreamActivity.java:1805-1822 of DELOS for Android):
/// the PC is still tearing the stream down for a while and refuses meanwhile ("Another stream operation is still running",
/// `cancel` = 0), so it is asked again until it accepts.
enum QuitRequest {
    /// Android asks up to 12 times, 1.5 s apart.
    static let attempts = 12
    static let pause: Duration = .milliseconds(1500)
    /// Android's attempts take about 20 s in all. A request may take longer here (the PC answers only once the game has
    /// ended), so none is started after that: the next stream waits for this one (``StreamStops``).
    static let limit: Duration = .seconds(20)

    /// Whether the PC quit the game. The first request goes out at once.
    static func send(
        pause: Duration = pause, limit: Duration = limit, _ ask: @Sendable () async throws -> Void
    ) async -> Bool {
        let end = ContinuousClock.now.advanced(by: limit)
        for attempt in 1...attempts {
            do {
                try await ask()
                return true
            } catch {
                guard attempt < attempts, ContinuousClock.now.advanced(by: pause) < end else { break }
                try? await Task.sleep(for: pause)
            }
        }
        DiagLog.w("Quit", "The PC did not quit the app")
        return false
    }
}
