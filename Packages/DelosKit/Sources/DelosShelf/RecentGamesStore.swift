import Foundation

/// Where ``RecentGames`` and the games' posters are kept: a folder the app writes and its Top Shelf extension reads (the
/// place of the launcher's channel database and of `PosterContentProvider` in DELOS for Android). The list is one JSON
/// file, written whole; the posters are files next to it, and a poster no entry uses any more is deleted when the list is
/// saved. A missing or unreadable list is an empty one.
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
    var postersDirectory: URL { directory.appending(path: "posters", directoryHint: .isDirectory) }

    /// The file of a poster named in ``RecentGames/Program/poster``.
    public func posterURL(_ name: String) -> URL { postersDirectory.appending(path: name) }

    public func load() -> RecentGames {
        guard let data = try? Data(contentsOf: listURL), let recent = try? JSONDecoder().decode(RecentGames.self, from: data) else {
            return RecentGames()
        }
        return recent
    }

    /// Writes the list (atomically) and deletes the posters it no longer uses.
    public func save(_ recent: RecentGames) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(recent).write(to: listURL, options: .atomic)
        let used = recent.posters
        let files = (try? FileManager.default.contentsOfDirectory(atPath: postersDirectory.path(percentEncoded: false))) ?? []
        for file in files where !used.contains(file) {
            try? FileManager.default.removeItem(at: posterURL(file))
        }
    }

    /// Keeps a game's poster ([data] as the PC sent it, PNG or JPEG) and returns its file name. The name holds the PC and
    /// the game, so a new poster of the same game replaces the old one.
    public func storePoster(_ data: Data, hostUUID: String, appID: Int) throws -> String {
        let name = Self.posterName(data, hostUUID: hostUUID, appID: appID)
        try FileManager.default.createDirectory(at: postersDirectory, withIntermediateDirectories: true)
        try data.write(to: posterURL(name), options: .atomic)
        return name
    }

    /// `<PC>-<app id>.png` or `.jpg` by the image's signature; the PC's id keeps only letters, digits and dashes, so it
    /// can never leave the folder.
    static func posterName(_ data: Data, hostUUID: String, appID: Int) -> String {
        let host = String(hostUUID.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(Character.init))
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        let ext = data.starts(with: png) ? "png" : "jpg"
        return "\(host)-\(appID).\(ext)"
    }
}
