import Foundation
import Testing
@testable import DelosShelf

/// The recent games of the Top Shelf (`TvChannelHelper` of DELOS for Android) and where they are kept.
@Suite struct RecentGamesTests {
    private let pcA = "6A8F2C1E-3B4D-4E5F-8A9B-0C1D2E3F4A5B"
    private let pcB = "11111111-2222-3333-4444-555555555555"
    private func link(_ id: Int) -> URL { URL(string: "art://launch?app_id=\(id)")! }
    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    @Test func theWeightIsWholeSecondsSinceAndroidsEpochOffset() {
        #expect(RecentGames.weight(at: at(1_500_000_000)) == 0)
        #expect(RecentGames.weight(at: at(1_500_000_100.999)) == 100)
        #expect(RecentGames.weight(at: at(1_796_860_800)) == 296_860_800)
    }

    @Test func aStartMakesThePCsSectionAndTheGamesEntryOnce() {
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 7, title: "Hades", link: link(7), poster: "a.png", at: at(1_600_000_000))
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk 2", appID: 7, title: "Hades II", link: link(70), poster: nil, at: at(1_600_000_500))
        #expect(recent.channels.count == 1)
        let channel = recent.channels[0]
        // The PC's name, the game's title, link and weight follow the last start; a start without a poster keeps the old one
        #expect(channel.hostName == "Desk 2")
        #expect(channel.programs == [RecentGames.Program(appID: 7, title: "Hades II", link: link(70), poster: "a.png", weight: 100_000_500)])
    }

    @Test func theMostRecentPCAndGameComeFirst() {
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "Old", link: link(1), poster: nil, at: at(1_600_000_000))
        recent.reportGameLaunched(hostUUID: pcB, hostName: "Den", appID: 5, title: "Den game", link: link(5), poster: nil, at: at(1_600_000_100))
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 2, title: "New", link: link(2), poster: nil, at: at(1_600_000_200))
        #expect(recent.ordered.map(\.hostName) == ["Desk", "Den"])
        #expect(recent.ordered[0].ordered.map(\.title) == ["New", "Old"])
        // Playing the old game again puts it first
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "Old", link: link(1), poster: nil, at: at(1_600_000_300))
        #expect(recent.ordered[0].ordered.map(\.title) == ["Old", "New"])
    }

    @Test func aRemovedPCLeavesWithItsPosters() {
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "A", link: link(1), poster: "a.png")
        recent.reportGameLaunched(hostUUID: pcB, hostName: "Den", appID: 2, title: "B", link: link(2), poster: "b.jpg")
        recent.removeHost(pcA)
        #expect(recent.channels.map(\.hostUUID) == [pcB])
        #expect(recent.posters == ["b.jpg"])
    }

    @Test func theStoreKeepsTheListAndOnlyThePostersItUses() throws {
        let store = RecentGamesStore(directory: FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        #expect(store.load() == RecentGames())
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2])
        let first = try store.storePoster(png, hostUUID: pcA, appID: 1)
        let second = try store.storePoster(Data([0xFF, 0xD8, 0xFF, 3]), hostUUID: pcA, appID: 2)
        #expect(first == "\(pcA)-1.png")
        #expect(second == "\(pcA)-2.jpg")
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "A", link: link(1), poster: first, at: at(1_600_000_000))
        try store.save(recent)
        #expect(store.load() == recent)
        #expect(try Data(contentsOf: store.posterURL(first)) == png)
        // The second poster is in no entry: saving deleted it
        #expect(!FileManager.default.fileExists(atPath: store.posterURL(second).path(percentEncoded: false)))
    }

    @Test func anUnreadableListIsAnEmptyOne() throws {
        let store = RecentGamesStore(directory: FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: store.listURL)
        #expect(store.load() == RecentGames())
    }

    @Test func aPostersNameNeverLeavesItsFolder() {
        #expect(RecentGamesStore.posterName(Data([0xFF, 0xD8]), hostUUID: "../../etc/x", appID: 3) == "etcx-3.jpg")
    }
}
