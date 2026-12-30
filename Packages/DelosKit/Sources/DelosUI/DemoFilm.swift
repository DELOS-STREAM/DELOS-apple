#if DEBUG
import DelosData
import DelosHost
import Foundation

/// DEBUG only: the world of the showcase film for the demo harness, `-DelosDemoFilm <folder>`: invented games, short names, nothing running, no
/// first-use hints, no XBOX side, 9:41 and a full battery. The folder has the painted pictures `<n>-cover.png` and `<n>-hero.png`, n the game's
/// number (a simulator reads the Mac's files); they are not part of the app.
enum DemoFilm {
    struct Game: Sendable {
        let id: Int, name: String, year: Int, hdr: Bool, genres: [Int], themes: [Int], hours: Int, summary: String
    }

    static let folder: String? = DemoHarness.on ? UserDefaults.standard.string(forKey: "DelosDemoFilm") : nil
    static var on: Bool { folder != nil }

    static let profile = "Alex", clock = "9:41"
    static let games = [
        Game(id: 1, name: "Emberwake Saga", year: 2026, hdr: true, genres: [12, 31], themes: [17, 38], hours: 42,
             summary: "The old forest burns, and the last of its guardians has turned to ash. Take up the ember blade, cross a world that changes with every fire you light, and decide what is worth saving."),
        Game(id: 2, name: "Neon Halcyon", year: 2026, hdr: true, genres: [10, 31], themes: [18, 1], hours: 18,
             summary: "The city never sleeps, and neither do its couriers. Ride the neon roads above the harbor, outrun the company that built you, and find out who has been sending the packages."),
        Game(id: 3, name: "Tidebound Relics", year: 2025, hdr: true, genres: [31, 9], themes: [43, 38], hours: 24,
             summary: "A drowned kingdom rises with every low tide. Dive for its relics, read its doors, and be back at the surface before the sea remembers what you took."),
        Game(id: 4, name: "Skyforge Rally", year: 2026, hdr: true, genres: [10, 14], themes: [1], hours: 15,
             summary: "Eight islands in the sky, one broken road between them. Build your buggy from what the wind leaves behind and race it over the edge."),
        Game(id: 5, name: "The Last Lanternkeeper", year: 2025, hdr: false, genres: [31, 32], themes: [17], hours: 11,
             summary: "The lamps along the forest path are going out one by one. Carry the last flame through the night, and listen to what the dark has to say."),
        Game(id: 6, name: "Hollow Orbit", year: 2026, hdr: true, genres: [31, 5], themes: [18, 19], hours: 14,
             summary: "The station went quiet on the far side of the moon. You are the only one still awake, and something is knocking on the hull from the outside."),
        Game(id: 7, name: "Paper Foxes", year: 2024, hdr: false, genres: [9, 32], themes: [17], hours: 7,
             summary: "Two foxes folded from a single sheet set out to find the hand that made them. Fold, unfold and solve your way across a table as wide as a world."),
        Game(id: 8, name: "Ironvale Siege", year: 2025, hdr: true, genres: [13, 12], themes: [17, 1], hours: 55,
             summary: "Winter is at the gate, and so are nine armies. Raise the walls of Ironvale, choose who holds them, and keep the forges burning until spring."),
    ]
    private static let genres = [5: "Shooter", 9: "Puzzle", 10: "Racing", 12: "Role-playing (RPG)", 13: "Simulator", 14: "Sport", 31: "Adventure", 32: "Indie"]
    private static let themes = [1: "Action", 17: "Fantasy", 18: "Science fiction", 19: "Horror", 38: "Open world", 43: "Mystery"]

    static var apps: [HostApp] { games.map { HostApp(id: $0.id, title: $0.name, uuid: nil, isHDRSupported: $0.hdr) } }

    @MainActor static func seed(hosts: HostStore, profiles: ProfileStore) {
        // What an earlier demo stored under this suite is not the film's
        for host in hosts.hosts { hosts.remove(host.id) }
        if profiles.current?.name != Self.profile { _ = profiles.create(name: Self.profile, avatar: 2) }
        hosts.demoInstall(id: DemoHarness.hostID, name: "GAMING-PC", online: true, apps: apps, running: 0)
        hosts.demoInstall(id: "demo-pc-2", name: "LIVING ROOM", online: true, apps: apps, running: 0)
        hosts.demoInstall(id: "demo-pc-3", name: "WORKSTATION", online: false, apps: [], running: 0)
        profiles.setDefaultPC(DemoHarness.hostID)
        guard let profile = profiles.current?.id else { return }
        // The last played games of the start screen's cards; on the PC whose library opens they are its first three, so its order stays
        let played = PlayedGames(suiteName: DemoHarness.suite), now = Date()
        played.remove(profile: profile)
        for (host, ids) in [(DemoHarness.hostID, [1, 2, 3]), ("demo-pc-2", [7, 4, 8])] {
            for (i, id) in ids.enumerated() { played.markStarted(profile: profile, hostID: host, appID: id, at: now.addingTimeInterval(Double(-i) * 3600)) }
        }
    }

    /// The painted picture `<n>-<kind>.png`.
    static func picture(_ n: Int, _ kind: String) -> Data? {
        folder.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0).appending(path: "\(n)-\(kind).png")) }
    }

    /// SteamGridDB's answers: each game's one cover and one background, which is its wide cover too; no logos.
    static let transport: SteamGridDB.Transport = { request in
        let url = request.url!, path = url.path()
        let answer = { (status: Int, data: Data) in (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!) }
        if url.host() == "film.example" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            guard parts.count == 2, let n = Int(parts[0]), let data = picture(n, String(parts[1])) else { return answer(404, Data()) }
            return answer(200, data)
        }
        let last = url.lastPathComponent
        if path.contains("search/autocomplete/") {
            let found = games.first { $0.name == last }.map { #"{"id":\#($0.id),"name":"\#($0.name)"}"# } ?? ""
            return answer(200, Data(#"{"success":true,"data":[\#(found)]}"#.utf8))
        }
        let sizes = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "dimensions" }?.value ?? ""
        let wide = SteamGridDB.wideDimensions.contains { sizes.contains($0) }
        let kind: (file: String, width: Int, height: Int)? = path.contains("logos/") ? nil : path.contains("heroes/") ? ("hero", 1920, 620) : wide ? ("hero", 920, 430) : ("cover", 600, 900)
        guard let kind, let n = Int(last) else { return answer(200, Data(#"{"success":true,"data":[]}"#.utf8)) }
        let file = "https://film.example/\(n)-\(kind.file).png"
        return answer(200, Data(#"{"success":true,"data":[{"id":\#(n * 10 + (wide ? 1 : 0)),"url":"\#(file)","thumb":"\#(file)","width":\#(kind.width),"height":\#(kind.height),"style":"alternate","score":1,"author":{"name":"DELOS"},"date":1700000000,"mime":"image/png"}]}"#.utf8))
    }

    struct Providers: MetadataProviders {
        let available = true
        private func candidate(_ game: Game) -> MetadataCandidate {
            MetadataCandidate(id: Int64(game.id), name: game.name, year: game.year, genres: tags(game.genres, DemoFilm.genres), summary: game.summary, platformIDs: [6], ratingCount: 100,
                              themes: tags(game.themes, DemoFilm.themes))
        }
        private func tags(_ ids: [Int], _ names: [Int: String]) -> [GameGenre] { ids.map { GameGenre(id: $0, name: names[$0]!) } }
        private func game(named name: String) -> Game? { games.first { $0.name == name } }

        func search(_ title: String) async throws -> [MetadataCandidate] { game(named: title).map { [candidate($0)] } ?? [] }
        func game(_ id: Int64) async throws -> MetadataCandidate? { games.first { Int64($0.id) == id }.map(candidate) }
        func hdr(steamAppIDs: [Int64], name: String) async throws -> HDREvidence { HDREvidence(support: game(named: name)?.hdr == true ? .hdr : .sdr) }
        func completion(steamAppIDs: [Int64], name: String) async throws -> CompletionTime? {
            game(named: name).map { CompletionTime(id: Int64($0.id), name: name, seconds: Int64($0.hours) * 3600, url: "") }
        }
        func steamTags(_ steamAppIDs: [Int64]) async throws -> [String] { [] }
        func details(_ id: Int64) async throws -> GameDetails? {
            guard let game = games.first(where: { Int64($0.id) == id }) else { return nil }
            let released = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .gmt, year: game.year, month: 3, day: 15).date!
            let others = (1...4).map { games[(game.id - 1 + $0) % games.count] }
            return GameDetails(
                id: id, name: game.name, summary: game.summary, firstReleaseDate: Int64(released.timeIntervalSince1970),
                rating: Double(92 - game.id), ratingCount: 150 * (10 - game.id), criticRating: Double(94 - game.id), criticRatingCount: 40 - game.id,
                genres: game.genres.map { DemoFilm.genres[$0]! }, themes: game.themes.map { DemoFilm.themes[$0]! }, modes: ["Single player", "Co-operative"], perspectives: ["Third person"],
                platforms: [.init(name: "PC (Microsoft Windows)", abbreviation: "PC"), .init(name: "PlayStation 5", abbreviation: "PS5")],
                companies: [.init(name: "Lantern & Ash", developer: true), .init(name: "Northlight Row", publisher: true)],
                ageRatings: [.init(organization: "PEGI", rating: "16", descriptors: ["Violence"])],
                screenshots: (1...4).map { .init(imageId: "film\(id)hero-\($0)", width: 1920, height: 1080) },
                similarGames: others.map { .init(id: Int64($0.id), name: $0.name, coverImageId: "film\($0.id)cover") },
                languages: ["English", "German", "French", "Spanish", "Japanese", "Czech"])
        }
    }

    /// The painted picture behind an image address of ``Providers``' details; nil for any other.
    static func picture(for url: URL) -> Data? {
        guard let match = url.path().firstMatch(of: /film(\d)(hero|cover)/), let n = Int(match.1) else { return nil }
        return picture(n, String(match.2))
    }
}
#endif
