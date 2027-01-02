#if DELOS_XBOX_CLOUD
import DelosXbox
import Foundation

/// The service's own choices of games (`XboxCloudCatalog.kt`).
enum CloudShelf: CaseIterable, Sendable {
    case all, new, leaving, popular, recent

    /// It has a tab over the grid; the others stand in the filter alone.
    var tab: Bool { self != .recent }

    var label: String {
        switch self {
        case .all: L("xbox_cloud_shelf_all")
        case .new: L("xbox_cloud_shelf_new")
        case .leaving: L("xbox_cloud_shelf_leaving")
        case .popular: L("xbox_cloud_shelf_popular")
        case .recent: L("xbox_cloud_shelf_recent")
        }
    }
}

enum CloudSort: CaseIterable, Sendable {
    case recent, name, popular

    var label: String {
        switch self {
        case .recent: L("xbox_cloud_shelf_recent")
        case .name: L("xbox_cloud_sort_name")
        case .popular: L("xbox_cloud_shelf_popular")
        }
    }
}

/// What the grid shows. `everything`: the whole catalogue, not only what the account may play.
struct CloudFilter: Hashable, Sendable {
    var everything = false
    var shelf = CloudShelf.all
    var genres: Set<String> = []
    var players: Set<CloudPlayers> = []
    var touch = false
    var sort = CloudSort.recent

    /// How many answers were given in the filter itself; the shelf and the whole catalogue have their own switches over the grid.
    var count: Int { genres.count + players.count + (touch ? 1 : 0) }
    var plain: Bool { count == 0 && shelf == .all }

    /// Everything as it was at first, but for the order, which hides nothing.
    func cleared() -> CloudFilter { CloudFilter(sort: sort) }

    func with(_ change: (inout CloudFilter) -> Void) -> CloudFilter {
        var next = self
        change(&next)
        return next
    }
}

/// The library as the page asks it: what a filter leaves, how many games an answer would leave, and the search.
struct CloudCatalog: Sendable {
    /// The most games in the box "Continue playing".
    static let box = 12

    let library: CloudLibrary
    /// The games played last that can still be played, for the box over the tabs.
    let recentGames: [CloudGame]
    private let shelves: (playable: [CloudShelf], everything: [CloudShelf])
    private let locale: Locale
    private let recent: [String: Int], popular: [String: Int]
    private let new: Set<String>, leaving: Set<String>
    private let byName: [CloudGame]
    private let folded: [String]

    init(_ library: CloudLibrary, _ locale: Locale) {
        self.library = library
        self.locale = locale
        func places(_ ids: [String]) -> [String: Int] { Dictionary(ids.enumerated().map { ($1, $0) }) { first, _ in first } }
        let recent = places(library.recent.map(\.id)), popular = places(library.popular)
        let new = Set(library.new), leaving = Set(library.leaving)
        (self.recent, self.popular, self.new, self.leaving) = (recent, popular, new, leaving)
        recentGames = Array(library.recent.compactMap { library.byID[$0.id] }.filter(\.playable).prefix(Self.box))
        // Equal names keep the service's order
        byName = library.games.enumerated().map { ($0, $1, Self.withoutArticle($1.name)) }.sorted { a, b in
            switch a.2.compare(b.2, options: .caseInsensitive, locale: locale) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.0 < b.0
            }
        }.map(\.1)
        folded = byName.map { Self.fold($0.name) }
        func shelves(_ playable: Bool) -> [CloudShelf] {
            CloudShelf.allCases.filter { shelf in
                func some(_ on: (String) -> Bool) -> Bool { library.games.contains { (!playable || $0.playable) && on($0.id) } }
                return switch shelf {
                case .all: true
                case .new: some(new.contains)
                case .leaving: some(leaving.contains)
                case .popular: some { popular[$0] != nil }
                case .recent: some { recent[$0] != nil }
                }
            }
        }
        self.shelves = (shelves(true), shelves(false))
    }

    /// The shelves with a game, of the whole catalogue (`everything`) or of what the account may play; the first with all of them.
    func shelves(everything: Bool) -> [CloudShelf] { everything ? shelves.everything : shelves.playable }

    func isNew(_ id: String) -> Bool { new.contains(id) }
    func isLeaving(_ id: String) -> Bool { leaving.contains(id) }

    private func on(_ game: CloudGame, _ shelf: CloudShelf) -> Bool {
        switch shelf {
        case .all: true
        case .new: new.contains(game.id)
        case .leaving: leaving.contains(game.id)
        case .popular: popular[game.id] != nil
        case .recent: recent[game.id] != nil
        }
    }

    private func matches(_ game: CloudGame, _ filter: CloudFilter) -> Bool {
        (filter.everything || game.playable) && on(game, filter.shelf)
            && (filter.genres.isEmpty || game.categories.contains { filter.genres.contains($0) })
            && (filter.players.isEmpty || game.players.map { !$0.isDisjoint(with: filter.players) } == true)
            && (!filter.touch || game.touch)
    }

    func list(_ filter: CloudFilter) -> [CloudGame] {
        let games = byName.filter { matches($0, filter) }
        // Both orders keep the names' under them
        func ordered(_ places: [String: Int]) -> [CloudGame] {
            games.enumerated().sorted { (places[$0.element.id] ?? .max, $0.offset) < (places[$1.element.id] ?? .max, $1.offset) }.map(\.element)
        }
        return switch filter.sort {
        case .name: games
        case .recent: ordered(recent)
        case .popular: ordered(popular)
        }
    }

    func count(_ filter: CloudFilter) -> Int { library.games.count { matches($0, filter) } }

    /// How many games each answer of the filter would leave if it stood alone in its group, the other groups as they are; in one pass.
    struct Counts: Equatable {
        var mine = 0, everything = 0, touch = 0
        var shelves: [CloudShelf: Int] = [:]
        var players: [CloudPlayers: Int] = [:]
    }

    func counts(_ filter: CloudFilter) -> Counts {
        var counts = Counts()
        for shelf in CloudShelf.allCases { counts.shelves[shelf] = 0 }
        for players in CloudPlayers.allCases { counts.players[players] = 0 }
        for game in library.games {
            if !filter.genres.isEmpty, !game.categories.contains(where: filter.genres.contains) { continue }
            let shelf = on(game, filter.shelf), touches = !filter.touch || game.touch
            let players = filter.players.isEmpty || game.players.map { !$0.isDisjoint(with: filter.players) } == true
            if shelf, players, touches {
                counts.everything += 1
                if game.playable { counts.mine += 1 }
            }
            guard filter.everything || game.playable else { continue }
            if players, touches { for one in CloudShelf.allCases where on(game, one) { counts.shelves[one]! += 1 } }
            guard shelf else { continue }
            if touches { for one in game.players ?? [] { counts.players[one]! += 1 } }
            if players, game.touch { counts.touch += 1 }
        }
        return counts
    }

    /// The genres with a game under `filter` without its own, the largest first; a chosen one stays even without a game.
    func genres(_ filter: CloudFilter) -> [(name: String, count: Int)] {
        let open = filter.with { $0.genres = [] }
        var counts: [String: Int] = [:]
        for game in library.games where matches(game, open) { for category in game.categories { counts[category, default: 0] += 1 } }
        for chosen in filter.genres { counts[chosen] = counts[chosen] ?? 0 }
        return counts.map { (name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.compare($1.name, options: .caseInsensitive, locale: locale) == .orderedAscending }
    }

    /// The whole catalogue's games with `text` in their name, whatever its accents: the playable ones first, then those that begin with it.
    func search(_ text: String) -> [CloudGame] {
        let asked = Self.fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !asked.isEmpty else { return [] }
        func rank(_ i: Int) -> (Int, Int, Int) { (byName[i].playable ? 0 : 1, folded[i].hasPrefix(asked) ? 0 : 1, i) }
        return byName.indices.filter { folded[$0].contains(asked) }.sorted { rank($0) < rank($1) }.map { byName[$0] }
    }

    static func fold(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }

    /// English titles are looked for by their first real word.
    static func withoutArticle(_ name: String) -> String {
        let bare = ["The ", "A "].reduce(name) { $0.hasPrefix($1) ? String($0.dropFirst($1.count)) : $0 }
        return bare.isEmpty ? name : bare
    }
}

/// What a check of the library changed for the player: the playable games that came and those that will go.
struct CloudChanges: Equatable, Sendable {
    var came: Set<String> = []
    var going: Set<String> = []

    var any: Bool { !came.isEmpty || !going.isEmpty }

    static func between(_ shown: CloudLibrary, _ now: CloudLibrary) -> CloudChanges {
        let before = Set(shown.playable.map(\.id)), after = Set(now.playable.map(\.id))
        return CloudChanges(came: after.subtracting(before), going: before.subtracting(after))
    }

    /// Whether both show the same games in the same order, so that one can stand in for the other under the player's hand.
    static func sameLists(_ a: CloudLibrary, _ b: CloudLibrary) -> Bool {
        a.games.count == b.games.count && a.recent == b.recent && a.new == b.new && a.leaving == b.leaving && a.popular == b.popular
            && zip(a.games, b.games).allSatisfy { $0.id == $1.id && $0.playable == $1.playable && $0.name == $1.name }
    }
}

/// What a cover says about its game, in its corner.
enum CloudMark: Sendable {
    case going, leaving, new

    static func of(_ id: String, _ catalog: CloudCatalog, _ changes: CloudChanges) -> CloudMark? {
        changes.going.contains(id) ? .going : catalog.isLeaving(id) ? .leaving : catalog.isNew(id) ? .new : nil
    }

    var label: String {
        switch self {
        case .going: L("xbox_cloud_mark_going")
        case .leaving: L("xbox_cloud_shelf_leaving")
        case .new: L("xbox_cloud_mark_new")
        }
    }

    var icon: String { self == .new ? Symbols.sparkle : Symbols.schedule }
    var warns: Bool { self != .new }
}
#endif
