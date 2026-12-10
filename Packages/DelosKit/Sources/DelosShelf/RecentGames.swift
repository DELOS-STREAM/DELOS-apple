import Foundation

/// The games last started on each PC, for the Apple TV Top Shelf: the home screen channel of DELOS for Android
/// (`TvChannelHelper`, TvChannelHelper.java:40-148). One section ("channel") per PC, named after it; in it one entry
/// ("preview program") per game started on that PC, with its poster and the link that starts it. Each start of a game
/// raises its weight, so the most recent games come first. Pure value logic: ``RecentGamesStore`` keeps it.
public struct RecentGames: Codable, Equatable, Sendable {
    /// A PC's section (`createTvChannel`: display name = the PC's name, internal provider id = its uuid).
    public struct Channel: Codable, Equatable, Sendable {
        public var hostUUID: String
        public var hostName: String
        public var programs: [Program]

        public init(hostUUID: String, hostName: String, programs: [Program] = []) {
            self.hostUUID = hostUUID
            self.hostName = hostName
            self.programs = programs
        }

        /// The weight of the game started last on this PC (0 for an empty section).
        public var weight: Int { programs.map(\.weight).max() ?? 0 }

        /// The games from the most recent (`setWeight`: the launcher shows the heaviest first).
        public var ordered: [Program] { programs.sorted { $0.weight > $1.weight } }
    }

    /// A game of a PC's section (`addGameToChannel`: title = the app's name, internal provider id = its app id).
    public struct Program: Codable, Equatable, Sendable {
        public var appID: Int
        public var title: String
        /// The signed `art://launch` link that starts the game (`ServerHelper.createAppShortcutIntent`).
        public var link: URL
        /// The file name of the poster in the store (``RecentGamesStore/posterURL(_:)``); nil: none stored.
        public var poster: String?
        /// Seconds since 2017-07-14 at the last start (``weight(at:)``).
        public var weight: Int

        public init(appID: Int, title: String, link: URL, poster: String? = nil, weight: Int) {
            self.appID = appID
            self.title = title
            self.link = link
            self.poster = poster
            self.weight = weight
        }
    }

    public var channels: [Channel]

    public init(channels: [Channel] = []) {
        self.channels = channels
    }

    /// The weight of a start at [date]: "Weight should increase each time we run the game", in whole seconds since
    /// 1 500 000 000 000 ms of the Unix epoch, as `(int)((System.currentTimeMillis() - 1500000000000L) / 1000)` does
    /// (TvChannelHelper.java:126-127).
    public static func weight(at date: Date) -> Int {
        let millis = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        return Int((millis - 1_500_000_000_000) / 1000)
    }

    /// A game was started (`ShortcutHelper.reportGameLaunched`: `createTvChannel`, then `addGameToChannel`). The PC's
    /// section is made, or its name brought up to date; the game's entry is made, or its title, link and weight brought up
    /// to date. A start without a [poster] keeps the poster stored before.
    public mutating func reportGameLaunched(
        hostUUID: String, hostName: String, appID: Int, title: String, link: URL, poster: String?, at date: Date = Date()
    ) {
        let index: Int
        if let found = channels.firstIndex(where: { $0.hostUUID == hostUUID }) {
            channels[found].hostName = hostName
            index = found
        } else {
            channels.append(Channel(hostUUID: hostUUID, hostName: hostName))
            index = channels.count - 1
        }
        let weight = Self.weight(at: date)
        if let program = channels[index].programs.firstIndex(where: { $0.appID == appID }) {
            channels[index].programs[program].title = title
            channels[index].programs[program].link = link
            channels[index].programs[program].weight = weight
            if let poster { channels[index].programs[program].poster = poster }
        } else {
            channels[index].programs.append(Program(appID: appID, title: title, link: link, poster: poster, weight: weight))
        }
    }

    /// The sections with games, the PC that started a game last first. (A launcher channel keeps the place the user
    /// gave it; the Top Shelf has no such order, so the most recent PC leads.)
    public var ordered: [Channel] {
        channels.filter { !$0.programs.isEmpty }.sorted { $0.weight > $1.weight }
    }

    /// Forgets the section of a PC removed from DELOS: its games could no longer start.
    public mutating func removeHost(_ hostUUID: String) {
        channels.removeAll { $0.hostUUID == hostUUID }
    }

    /// The poster files the entries use.
    public var posters: Set<String> {
        Set(channels.flatMap { $0.programs.compactMap(\.poster) })
    }
}
