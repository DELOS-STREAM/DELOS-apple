#if os(macOS)
@testable import DelosData
import DelosHost
import DelosShelf
import Foundation
import Testing
@testable import DelosUI

/// The Top Shelf's recent games and their signed links (`ShortcutHelper`, `TvChannelHelper`, `LaunchAuth` and the trusted
/// branch of ShortcutTrampoline of DELOS for Android).
@MainActor @Suite struct TopShelfTests {
    private func temporaryStore() -> RecentGamesStore {
        RecentGamesStore(directory: FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)"))
    }

    private func dialog(_ fx: ShellFixture) -> DialogSpec? {
        if case .dialog(let spec)? = fx.layers.layer { spec } else { nil }
    }

    @Test func aSignedLinkReadsBackWithItsSignature() throws {
        let fx = ShellFixture()
        let host = try #require(fx.hosts.host(ShellFixture.hostID))
        let app = HostApp(id: 12, title: "Rock & Roll + Co: Über?", uuid: "6A8F2C1E-3B4D-4E5F-8A9B-0C1D2E3F4A5B")
        let link = LaunchLink.signed(host: host, app: app, auth: fx.actions.recent.auth)
        #expect(link.token != nil)
        #expect(ShellLink(link.url) == .launch(link))
        #expect(fx.actions.recent.auth.isTrusted(token: link.token, fields: link.signedFields))
    }

    @Test func aLinkDelosSignedStartsWithoutAsking() {
        let fx = ShellFixture()
        var link = LaunchLink(hostName: "Other-PC", appName: "Hades")
        link.token = fx.actions.recent.auth.sign(link.signedFields)
        fx.actions.openLink(.launch(link))
        // No security prompt: it goes straight to the start, which finds no such PC
        #expect(dialog(fx) == nil)
        #expect(fx.toasts.current?.text == L("scut_pc_not_found"))
    }

    @Test func aChangedSignedLinkAsksFirst() throws {
        let fx = ShellFixture()
        var link = LaunchLink(hostName: "Other-PC", appName: "Hades")
        link.token = fx.actions.recent.auth.sign(link.signedFields)
        link.appName = "Doom Eternal"
        fx.actions.openLink(.launch(link))
        let spec = try #require(dialog(fx))
        #expect(spec.title == L("shell_link_start_title", "Doom Eternal"))
    }

    @Test func aStartedGameGoesToTheShelfWithItsPosterAndSignedLink() async throws {
        let fx = ShellFixture()
        let host = try #require(fx.hosts.host(ShellFixture.hostID))
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var changes = 0, clock = 1_600_000_000.0
        let recorder = RecentGamesRecorder(store: store, auth: fx.actions.recent.auth, changed: { changes += 1 }) {
            clock += 60
            return Date(timeIntervalSince1970: clock)
        }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 9, 9])
        await recorder.reportGameLaunched(host: host, app: ShellFixture.library[1]) { png }?.value
        await recorder.reportGameLaunched(host: host, app: ShellFixture.library[2]) { nil }?.value

        let channel = try #require(store.load().ordered.first)
        #expect(channel.hostUUID == ShellFixture.hostID)
        #expect(channel.hostName == "Meiton-PC")
        #expect(channel.ordered.map(\.title) == ["Doom Eternal", "Hades"])
        let hades = try #require(channel.programs.first { $0.title == "Hades" })
        #expect(try Data(contentsOf: store.posterURL(try #require(hades.poster))) == png)
        guard case .launch(let link)? = ShellLink(hades.link) else {
            Issue.record("not a launch link: \(hades.link)")
            return
        }
        #expect(link.appID == "10" && link.hostUUID == ShellFixture.hostID)
        #expect(fx.actions.recent.auth.isTrusted(token: link.token, fields: link.signedFields))
        #expect(changes == 2)

        await recorder.removeHost(ShellFixture.hostID)?.value
        #expect(store.load().channels.isEmpty)
        #expect(changes == 3)
        // A PC with no section changes nothing
        await recorder.removeHost("other")?.value
        #expect(changes == 3)
    }
}
#endif
