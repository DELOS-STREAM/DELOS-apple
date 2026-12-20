#if os(macOS)
import DelosData
import Testing
@testable import DelosUI

/// What the Mac's Discord status shows for the root (`presenceState`, LinuxShell.kt): nothing with the row off, the library
/// without a stream, the stream's game with its Steam id and start otherwise.
@MainActor @Suite struct DiscordPresenceFollowerTests {
    private let stream = DiscordPresenceInput.Stream(id: "pc/7", game: "Elden Ring", steamAppID: 1_245_620)

    @Test func theRowOffShowsNothingEvenWhileStreaming() {
        #expect(DiscordPresenceFollower.state(DiscordPresenceInput(enabled: false, stream: stream), startedAtMs: 5) == .off)
    }

    @Test func thePlaceWithoutAStreamAndTheGameWhileStreaming() {
        #expect(DiscordPresenceFollower.state(DiscordPresenceInput(enabled: true, stream: nil, place: .settings), startedAtMs: 5)
            == .menu(.settings))
        #expect(DiscordPresenceFollower.state(DiscordPresenceInput(enabled: true, stream: stream), startedAtMs: 5)
            == .streaming(game: "Elden Ring", startedAtMs: 5, steamAppID: 1_245_620))
    }

    @Test func eachKindOfScreenShowsItsPlace() {
        #expect(DiscordPresenceFollower.place(.home(hostID: "pc")) == .library)
        #expect(DiscordPresenceFollower.place(.start) == .start)
        #expect(DiscordPresenceFollower.place(.devices) == .start)
        #expect(DiscordPresenceFollower.place(.settings) == .settings)
        #expect(DiscordPresenceFollower.place(.playStationSettings(ps5: true)) == .settings)
        #expect(DiscordPresenceFollower.place(.pair) == .pairing)
        #expect(DiscordPresenceFollower.place(.boot) == .setup)
        #expect(DiscordPresenceFollower.place(.deviceBenchmark) == .setup)
    }
}
#endif
