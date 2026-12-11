import Foundation

/// Where ``RecentGames`` and the games' cards are kept: a folder the app writes and its Top Shelf extension reads (the
/// place of the launcher's channel database and of `files/tvchannel` with `PosterContentProvider` in DELOS for Android). The
/// list is one JSON file, written whole; the cards are files next to it, and a card no entry uses any more is deleted when
/// the list is saved. A missing or unreadable list is an empty one.
public struct RecentGamesStore: Sendable {
    /// The Info.plist key with the App Group the app and its Top Shelf extension share (`group.<app bundle id>`).
    public static let appGroupKey = "DelosAppGroup"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The store in the App Group container of [bundle]'s group, on Apple TV only (the Top Shelf is a tvOS feature).
    /// Nil elsewhere, without the Info.plist key (the package tests) or without the group's entitlement: nothing is
    /// recorded then. tvOS may empty an app's caches, so the folder is the container's Library/Caches; a list the system
    /// deleted fills again with the next games started.
    public static func shared(bundle: Bundle = .main) -> RecentGamesStore? {
        #if os(tvOS)
        guard let group = bundle.object(forInfoDictionaryKey: appGroupKey) as? String, !group.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return RecentGamesStore(directory: container.appending(path: "Library/Caches/RecentGames", directoryHint: .isDirectory))
        #else
        return nil
        #endif
    }

    var listURL: URL { directory.appending(path: "recent-games.json") }
    var cardsDirectory: URL { directory.appending(path: "cards", directoryHint: .isDirectory) }

    /// The file of a card named in ``RecentGames/Program/card``.
    public func cardURL(_ name: String) -> URL { cardsDirectory.appending(path: name) }

    public func load() -> RecentGames {
        guard let data = try? Data(contentsOf: listURL), let recent = try? JSONDecoder().decode(RecentGames.self, from: data) else {
            return RecentGames()
        }
        return recent
    }

    /// Writes the list (atomically) and deletes the cards it no longer uses.
    public func save(_ recent: RecentGames) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(recent).write(to: listURL, options: .atomic)
        let used = recent.cards
        let files = (try? FileManager.default.contentsOfDirectory(atPath: cardsDirectory.path(percentEncoded: false))) ?? []
        for file in files where !used.contains(file) {
            try? FileManager.default.removeItem(at: cardURL(file))
        }
    }

    /// Keeps a game's card ([jpeg]) and returns its file name. The name holds the PC, the game and the start's [version], so
    /// each start's card has its own address and tvOS loads it again, as Android's card address carries `?v=`
    /// (`PosterContentProvider.createTvCardUri`); the card it replaces is deleted with the next ``save(_:)``.
    public func storeCard(_ jpeg: Data, hostUUID: String, appID: Int, version: Int) throws -> String {
        let name = Self.cardName(hostUUID: hostUUID, appID: appID, version: version)
        try FileManager.default.createDirectory(at: cardsDirectory, withIntermediateDirectories: true)
        try jpeg.write(to: cardURL(name), options: .atomic)
        return name
    }

    /// `<PC>-<app id>-<version>.jpg`; the PC's id keeps only letters, digits and dashes, so it can never leave the folder.
    static func cardName(hostUUID: String, appID: Int, version: Int) -> String {
        let host = String(hostUUID.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(Character.init))
        return "\(host)-\(appID)-\(version).jpg"
    }
}
