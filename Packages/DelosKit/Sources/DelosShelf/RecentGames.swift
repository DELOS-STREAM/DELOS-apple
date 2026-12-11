import Foundation

/// The games last started on each PC, for the Apple TV Top Shelf: the home screen row of DELOS for Android
/// (`TvChannelHelper` and the rules of `TvRecentGames`, TvChannelHelper.java, TvRecentGames.kt). One section ("channel") per PC,
/// named after it; in it one entry ("preview program") per game started on that PC, newest first, at most
/// ``maxPrograms``, each with its 16:9 card and the link that starts it. Pure value logic: ``RecentGamesStore`` keeps it.
public struct RecentGames: Codable, Equatable, Sendable {
    /// The games a PC's section keeps; the oldest beyond go when another game starts (`TvRecentGames.MAX_PROGRAMS`).
    public static let maxPrograms = 10

    /// Where a game's card comes from, in this order (`TvRecentGames.ArtSource`).
    public enum ArtSource: String, Codable, Sendable {
        /// A host utility's built-in wide art (the library ignores SteamGridDB for those as well).
        case bundledWide
        /// The wide cover from SteamGridDB, as the library's first tile shows it.
        case wide
        /// The PC's box art (portrait) on the game's colors with its name.
        case posterCard
        /// The game's colors with its name, the library's placeholder art.
        case titleCard
    }

    /// A PC's section (`createTvChannel`: display name = the PC's name, internal provider id = its uuid).
    public struct Channel: Codable, Equatable, Sendable {
        public var hostUUID: String
        public var hostName: String
        /// In the order they were added, the latest last (the provider's row ids).
        public var programs: [Program]

        public init(hostUUID: String, hostName: String, programs: [Program] = []) {
            self.hostUUID = hostUUID
            self.hostName = hostName
            self.programs = programs
        }

        /// The weight of the game started last on this PC (0 for an empty section).
        public var weight: Int { programs.map(\.weight).max() ?? 0 }

        /// The games from the most recent: the heaviest first, on equal weight the one added later.
        public var ordered: [Program] { RecentGames.newestFirst(programs) }
    }

    /// A game of a PC's section (`addGameToChannel`: title = the app's name, internal provider id = its app id).
    public struct Program: Codable, Equatable, Sendable {
        public var appID: Int
        public var title: String
        /// The signed `art://launch` link that starts the game (`ServerHelper.createAppShortcutIntent`).
        public var link: URL
        /// The file name of the 16:9 card in the store (``RecentGamesStore/cardURL(_:)``); nil: none stored.
        public var card: String?
        /// Seconds since 2017-07-14 at the last start (``weight(at:)``).
        public var weight: Int

        public init(appID: Int, title: String, link: URL, card: String? = nil, weight: Int) {
            self.appID = appID
            self.title = title
            self.link = link
            self.card = card
            self.weight = weight
        }
    }

    public var channels: [Channel]

    public init(channels: [Channel] = []) {
        self.channels = channels
    }

    /// The weight of a start at [date]: "Weight should increase each time we run the game", in whole seconds since
    /// 1 500 000 000 000 ms of the Unix epoch, as `TvRecentGames.weight` does (TvRecentGames.kt).
    public static func weight(at date: Date) -> Int {
        let millis = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        return Int((millis - 1_500_000_000_000) / 1000)
    }

    /// Where a card comes from (`TvRecentGames.artSource`).
    public static func artSource(bundled: Bool, hasWide: Bool, hasPoster: Bool) -> ArtSource {
        if bundled { return .bundledWide }
        if hasWide { return .wide }
        return hasPoster ? .posterCard : .titleCard
    }

    /// [programs] from the most recent: the heaviest first, on equal weight the one added later.
    static func newestFirst(_ programs: [Program]) -> [Program] {
        programs.enumerated().sorted { ($0.element.weight, $0.offset) > ($1.element.weight, $1.offset) }.map(\.element)
    }

    /// The programs to delete from a section (`TvRecentGames.stale`): those of games no longer in the PC's library ([apps], the
    /// app ids of a list the PC sent; nil when not known), then all but the ``maxPrograms`` newest of the rest.
    public static func stale(_ programs: [Program], apps: Set<Int>?) -> [Program] {
        let removed = programs.filter { program in apps.map { !$0.contains(program.appID) } ?? false }
        let kept = programs.filter { apps?.contains($0.appID) ?? true }
        return removed + newestFirst(kept).dropFirst(maxPrograms)
    }

    /// A game was started (`ShortcutHelper.reportGameLaunched`: `createTvChannel`, then `addGameToChannel`). The PC's
    /// section is made, or its name brought up to date; the game's earlier entry goes and a new one is added last, so the
    /// newest start is both the heaviest and the latest. A start without a [card] keeps the card stored before. The
    /// oldest games beyond ``maxPrograms`` go.
    public mutating func reportGameLaunched(
        hostUUID: String, hostName: String, appID: Int, title: String, link: URL, card: String?, at date: Date = Date()
    ) {
        let index: Int
        if let found = channels.firstIndex(where: { $0.hostUUID == hostUUID }) {
            channels[found].hostName = hostName
            index = found
        } else {
            channels.append(Channel(hostUUID: hostUUID, hostName: hostName))
            index = channels.count - 1
        }
        let earlier = channels[index].programs.first { $0.appID == appID }
        channels[index].programs.removeAll { $0.appID == appID }
        channels[index].programs.append(Program(appID: appID, title: title, link: link, card: card ?? earlier?.card, weight: Self.weight(at: date)))
        drop(Self.stale(channels[index].programs, apps: nil), from: index)
    }

    /// The PC [hostUUID] sent its game list [apps]: the entries of games no longer in it go. Returns whether any went.
    @discardableResult
    public mutating func appsChanged(hostUUID: String, apps: Set<Int>) -> Bool {
        guard let index = channels.firstIndex(where: { $0.hostUUID == hostUUID }) else { return false }
        let stale = Self.stale(channels[index].programs, apps: apps)
        drop(stale, from: index)
        return !stale.isEmpty
    }

    private mutating func drop(_ stale: [Program], from index: Int) {
        let ids = Set(stale.map(\.appID))
        channels[index].programs.removeAll { ids.contains($0.appID) }
    }

    /// The sections with games, the PC that started a game last first. (A launcher channel keeps the place the user
    /// gave it; the Top Shelf has no such order, so the most recent PC leads.)
    public var ordered: [Channel] {
        channels.filter { !$0.programs.isEmpty }.sorted { $0.weight > $1.weight }
    }

    /// Forgets the section of a PC removed from DELOS (`TvChannelHelper.computerRemoved`): its games could no longer start.
    public mutating func removeHost(_ hostUUID: String) {
        channels.removeAll { $0.hostUUID == hostUUID }
    }

    /// The card files the entries use.
    public var cards: Set<String> {
        Set(channels.flatMap { $0.programs.compactMap(\.card) })
    }
}
