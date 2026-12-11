#if os(macOS)
import CoreGraphics
@testable import DelosData
import DelosHost
import DelosShelf
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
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

    @Test func aStartedGameGoesToTheShelfWithItsWideCardAndSignedLink() async throws {
        let fx = ShellFixture()
        let host = try #require(fx.hosts.host(ShellFixture.hostID))
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var changes = 0, clock = 1_600_000_000.0
        let recorder = RecentGamesRecorder(store: store, auth: fx.actions.recent.auth, changed: { changes += 1 }) {
            clock += 60
            return Date(timeIntervalSince1970: clock)
        }
        let wide = try #require(Self.png(920, 430, red: 1, blue: 0))
        await recorder.reportGameLaunched(host: host, app: ShellFixture.library[1]) { TopShelfCard.Sources(wide: wide) }?.value
        await recorder.reportGameLaunched(host: host, app: ShellFixture.library[2]) { TopShelfCard.Sources() }?.value

        let channel = try #require(store.load().ordered.first)
        #expect(channel.hostUUID == ShellFixture.hostID)
        #expect(channel.hostName == "Meiton-PC")
        #expect(channel.ordered.map(\.title) == ["Doom Eternal", "Hades"])
        let hades = try #require(channel.programs.first { $0.title == "Hades" })
        let cardName = try #require(hades.card)
        let card = try #require(Self.decode(try Data(contentsOf: store.cardURL(cardName))))
        #expect(card.width == TopShelfCard.width && card.height == TopShelfCard.height)
        guard case .launch(let link)? = ShellLink(hades.link) else {
            Issue.record("not a launch link: \(hades.link)")
            return
        }
        #expect(link.appID == "10" && link.hostUUID == ShellFixture.hostID)
        #expect(fx.actions.recent.auth.isTrusted(token: link.token, fields: link.signedFields))
        #expect(changes == 2)

        // The PC no longer lists Doom Eternal; an empty list is not taken as final
        await recorder.appsChanged(hostID: ShellFixture.hostID, apps: [ShellFixture.library[1]])?.value
        #expect(store.load().ordered.first?.ordered.map(\.title) == ["Hades"])
        #expect(changes == 3)
        #expect(recorder.appsChanged(hostID: ShellFixture.hostID, apps: []) == nil)
        await recorder.appsChanged(hostID: ShellFixture.hostID, apps: [ShellFixture.library[1]])?.value
        #expect(changes == 3)

        await recorder.removeHost(ShellFixture.hostID)?.value
        #expect(store.load().channels.isEmpty)
        #expect(changes == 4)
        // A PC with no section changes nothing
        await recorder.removeHost("other")?.value
        #expect(changes == 4)
    }

    @Test func aChangedGameListReachesTheRecorder() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let fx = ShellFixture(recentGames: store)
        let host = try #require(fx.hosts.host(ShellFixture.hostID))
        await fx.actions.recent.reportGameLaunched(host: host, app: ShellFixture.library[1]) { TopShelfCard.Sources() }?.value
        fx.hosts.appsChanged?(ShellFixture.hostID, [ShellFixture.library[2]])
        // The recorder runs one change after the other: once a later change is done, the list change before it is too
        await fx.actions.recent.removeHost("other")?.value
        #expect(store.load().ordered.isEmpty)
    }

    // MARK: The card (TvProgramArtTest.kt)

    @Test func theWideCoverShowsWholeOnItsOwnColors() throws {
        // SteamGridDB's wide covers are 920 × 430, wider than 16:9: whole, with bands of its blurred colors above and below
        let wide = try #require(Self.png(920, 430, red: 1, blue: 0))
        let poster = try #require(Self.png(200, 300, red: 0, blue: 1))
        let card = try #require(TopShelfCard.render(title: "Celeste", sources: .init(wide: wide, poster: poster)))
        #expect(card.source == .wide)
        let image = try #require(Self.decode(card.jpeg))
        #expect(image.width == TopShelfCard.width && image.height == TopShelfCard.height)
        let center = try #require(Self.pixel(image, x: 480, y: 270))
        #expect(center.red > 245 && center.blue < 10)
        let band = try #require(Self.pixel(image, x: 480, y: 4))
        #expect((120...200).contains(band.red) && band.blue < 10)
    }

    @Test func aHostUtilityUsesItsBuiltInWideArt() throws {
        let kind = try #require(BundledArtwork.kind(uuid: nil, title: "Desktop"))
        let card = try #require(TopShelfCard.render(title: "Desktop", sources: .init(bundledWide: BundledArtwork.url(kind, .wide))))
        #expect(card.source == .bundledWide)
        #expect(Self.decode(card.jpeg)?.width == TopShelfCard.width)
    }

    @Test func withoutAWideCoverThePosterSitsOnTheGamesColors() throws {
        let poster = try #require(Self.png(200, 300, red: 0, blue: 1))
        let card = try #require(TopShelfCard.render(title: "Hades", sources: .init(poster: poster)))
        #expect(card.source == .posterCard)
        // The poster stands at the right edge, inset like the library's placeholder title
        let image = try #require(Self.decode(card.jpeg))
        let inPoster = try #require(Self.pixel(image, x: TopShelfCard.width - 100, y: 270))
        #expect(inPoster.blue > 245 && inPoster.red < 10)
    }

    @Test func aLandscapeBoxArtLeavesRoomForTheName() throws {
        // A PC may send box art of any shape: it takes at most 40 % of the card's width
        let poster = try #require(Self.png(1600, 900, red: 0, blue: 1))
        let card = try #require(TopShelfCard.render(title: "Hades", sources: .init(poster: poster)))
        let image = try #require(Self.decode(card.jpeg))
        let inPoster = try #require(Self.pixel(image, x: 720, y: 270))
        let beside = try #require(Self.pixel(image, x: 300, y: 270))
        #expect(inPoster.blue > 245 && beside.blue < 200)
    }

    @Test func anUnreadableWideCoverFallsBackToTheTitleCard() throws {
        let card = try #require(TopShelfCard.render(title: "Tunic", sources: .init(wide: Data("not an image".utf8))))
        #expect(card.source == .titleCard)
        #expect(Self.decode(card.jpeg)?.height == TopShelfCard.height)
    }

    /// A PNG of one color, [width] × [height].
    private static func png(_ width: Int, _ height: Int, red: CGFloat, blue: CGFloat) -> Data? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: red, green: 0, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// The sRGB color of [image] at ([x], [y]) from the top left, 0…255.
    private static func pixel(_ image: CGImage, x: Int, y: Int) -> (red: Int, blue: Int)? {
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[2]))
    }
}
#endif
