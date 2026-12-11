import Foundation
import Testing
@testable import DelosShelf

/// The recent games of the Top Shelf (`TvChannelHelper` and `TvRecentGames` of DELOS for Android, TvRecentGamesTest.kt) and
/// where they are kept.
@Suite struct RecentGamesTests {
    private let pcA = "6A8F2C1E-3B4D-4E5F-8A9B-0C1D2E3F4A5B"
    private let pcB = "11111111-2222-3333-4444-555555555555"
    private func link(_ id: Int) -> URL { URL(string: "art://launch?app_id=\(id)")! }
    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
    private func program(_ id: Int, weight: Int) -> RecentGames.Program {
        RecentGames.Program(appID: id, title: "Game \(id)", link: link(id), weight: weight)
    }

    @Test func theWeightIsWholeSecondsSinceAndroidsEpochOffset() {
        #expect(RecentGames.weight(at: at(1_500_000_000)) == 0)
        #expect(RecentGames.weight(at: at(1_500_000_100.999)) == 100)
        #expect(RecentGames.weight(at: at(1_765_000_000)) == 265_000_000)
    }

    @Test func aStartMakesThePCsSectionAndTheGamesEntryOnce() {
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 7, title: "Hades", link: link(7), card: "a.jpg", at: at(1_600_000_000))
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk 2", appID: 7, title: "Hades II", link: link(70), card: nil, at: at(1_600_000_500))
        #expect(recent.channels.count == 1)
        let channel = recent.channels[0]
        // The PC's name, the game's title, link and weight follow the last start; a start without a card keeps the old one
        #expect(channel.hostName == "Desk 2")
        #expect(channel.programs == [RecentGames.Program(appID: 7, title: "Hades II", link: link(70), card: "a.jpg", weight: 100_000_500)])
    }

    @Test func theMostRecentPCAndGameComeFirst() {
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "Old", link: link(1), card: nil, at: at(1_600_000_000))
        recent.reportGameLaunched(hostUUID: pcB, hostName: "Den", appID: 5, title: "Den game", link: link(5), card: nil, at: at(1_600_000_100))
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 2, title: "New", link: link(2), card: nil, at: at(1_600_000_200))
        #expect(recent.ordered.map(\.hostName) == ["Desk", "Den"])
        #expect(recent.ordered[0].ordered.map(\.title) == ["New", "Old"])
        // Playing the old game again puts it first
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "Old", link: link(1), card: nil, at: at(1_600_000_300))
        #expect(recent.ordered[0].ordered.map(\.title) == ["Old", "New"])
    }

    @Test func aGameStartedAgainWithinTheSameSecondStillLeads() {
        // Equal weights: the entry added later is the newer one (Android re-inserts the program, so its row id is the latest)
        var recent = RecentGames()
        for id in [1, 2, 1] {
            recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: id, title: "Game \(id)", link: link(id), card: nil, at: at(1_600_000_000))
        }
        #expect(recent.channels[0].ordered.map(\.appID) == [1, 2])
    }

    @Test func onlyTheNewestGamesStay() {
        var recent = RecentGames()
        for id in 1...12 {
            recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: id, title: "Game \(id)", link: link(id), card: "\(id).jpg",
                                      at: at(1_600_000_000 + Double(id)))
        }
        #expect(recent.channels[0].ordered.map(\.appID) == Array((3...12).reversed()))
        // The cards of the games that went are no longer used, so saving deletes them
        #expect(!recent.cards.contains("1.jpg") && !recent.cards.contains("2.jpg"))
    }

    @Test func staleKeepsTheNewestTenAndDropsGamesThePcNoLongerLists() {
        let programs = (1...11).map { program($0, weight: $0) }
        #expect(RecentGames.stale(programs, apps: nil).map(\.appID) == [1])
        // Game 11 left the library; the ten others now fit
        #expect(RecentGames.stale(programs, apps: Set(1...10)).map(\.appID) == [11])
        #expect(RecentGames.stale([program(1, weight: 1)], apps: []).map(\.appID) == [1])
        #expect(RecentGames.stale([program(1, weight: 1)], apps: nil).isEmpty)
    }

    @Test func gamesThePcNoLongerListsLeaveItsSection() {
        var recent = RecentGames()
        for id in 1...3 {
            recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: id, title: "Game \(id)", link: link(id), card: nil, at: at(1_600_000_000 + Double(id)))
        }
        let dropped = recent.appsChanged(hostUUID: pcA, apps: [1, 3])
        #expect(dropped)
        #expect(recent.channels[0].ordered.map(\.appID) == [3, 1])
        let again = recent.appsChanged(hostUUID: pcA, apps: [1, 3])
        let otherPC = recent.appsChanged(hostUUID: pcB, apps: [])
        #expect(!again && !otherPC)
    }

    @Test func builtInArtWinsThenTheWideCoverThenThePoster() {
        #expect(RecentGames.artSource(bundled: true, hasWide: true, hasPoster: true) == .bundledWide)
        #expect(RecentGames.artSource(bundled: false, hasWide: true, hasPoster: true) == .wide)
        #expect(RecentGames.artSource(bundled: false, hasWide: false, hasPoster: true) == .posterCard)
        #expect(RecentGames.artSource(bundled: false, hasWide: false, hasPoster: false) == .titleCard)
    }

    @Test func aRemovedPCLeavesWithItsCards() {
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "A", link: link(1), card: "a.jpg")
        recent.reportGameLaunched(hostUUID: pcB, hostName: "Den", appID: 2, title: "B", link: link(2), card: "b.jpg")
        recent.removeHost(pcA)
        #expect(recent.channels.map(\.hostUUID) == [pcB])
        #expect(recent.cards == ["b.jpg"])
    }

    @Test func theStoreKeepsTheListAndOnlyTheCardsItUses() throws {
        let store = RecentGamesStore(directory: FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        #expect(store.load() == RecentGames())
        let jpeg = Data([0xFF, 0xD8, 0xFF, 1, 2])
        let first = try store.storeCard(jpeg, hostUUID: pcA, appID: 1, version: 100)
        let second = try store.storeCard(Data([0xFF, 0xD8, 0xFF, 3]), hostUUID: pcA, appID: 1, version: 160)
        #expect(first == "\(pcA)-1-100.jpg")
        #expect(second == "\(pcA)-1-160.jpg")
        var recent = RecentGames()
        recent.reportGameLaunched(hostUUID: pcA, hostName: "Desk", appID: 1, title: "A", link: link(1), card: second, at: at(1_600_000_000))
        try store.save(recent)
        #expect(store.load() == recent)
        #expect(try Data(contentsOf: store.cardURL(second)) == Data([0xFF, 0xD8, 0xFF, 3]))
        // The earlier card of the game is in no entry: saving deleted it
        #expect(!FileManager.default.fileExists(atPath: store.cardURL(first).path(percentEncoded: false)))
    }

    @Test func anUnreadableListIsAnEmptyOne() throws {
        let store = RecentGamesStore(directory: FileManager.default.temporaryDirectory.appending(path: "shelf-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: store.listURL)
        #expect(store.load() == RecentGames())
    }

    @Test func aCardsNameNeverLeavesItsFolder() {
        #expect(RecentGamesStore.cardName(hostUUID: "../../etc/x", appID: 3, version: 9) == "etcx-3-9.jpg")
    }
}
