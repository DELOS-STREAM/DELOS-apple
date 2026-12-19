#if os(macOS)
@testable import DelosData
import DelosHost
import Foundation
import Testing
@testable import DelosUI

/// The tablet start card's "Last played" (`PcRepository.recentApps` of DELOS for Android) after a new launch: the PC's
/// game list comes from the one kept on disk, before the library is opened.
@MainActor
@Suite struct StartRecentAppsTests {
    @Test func theCardHasThePlayedGamesAfterALaunchBeforeTheLibraryOpens() throws {
        let fixture = ShellFixture()
        let hostID = ShellFixture.hostID
        fixture.hosts.keepApps(ShellFixture.library, for: hostID)
        let profile = try #require(fixture.profiles.current?.id)
        let played = PlayedGames()
        defer { played.remove(profile: profile) }
        played.markStarted(profile: profile, hostID: hostID, appID: 12, at: Date(timeIntervalSince1970: 100))
        played.markStarted(profile: profile, hostID: hostID, appID: 10, at: Date(timeIntervalSince1970: 200))

        // The next launch: a new store over the same defaults and folder, nothing loaded from the PC
        let hosts = HostStore(defaults: UserDefaults(suiteName: fixture.suite)!, appsDirectory: fixture.appsDirectory)
        let actions = ShellActions(navigator: fixture.navigator, hosts: hosts, profiles: fixture.profiles, toasts: fixture.toasts,
                                   layers: fixture.layers, artwork: fixture.artwork, metadata: fixture.metadata,
                                   recent: RecentGamesRecorder(store: nil, auth: LaunchAuth(storage: FixtureKey(key: nil)), changed: {}))

        #expect(actions.recentApps(hostID: hostID, count: 4).map(\.title) == ["Hades", "Celeste"])
    }
}
#endif
