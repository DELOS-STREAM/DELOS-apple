#if DELOS_XBOX_CLOUD
import DelosXbox
import Foundation
import Observation

/// Where the focus is on the cloud's page: it decides what B, X and the hints do (`XboxCloudScreen.kt · CloudZone`).
enum CloudZone: Sendable { case grid, box, bar, message, search }

/// What the grid shows: one list with its own scroll. Another list is another page, turned to from the side of `travel` (-1, 0, +1).
struct XboxCloudPage: Equatable {
    let number: Int
    let games: [CloudGame]
    let travel: Int
    /// Where it starts, stage px.
    let start: Double
}

/// The cloud's page while the app runs (`XboxCloudState.kt`): the filter, the list and the focus stay when the player goes to the settings or into a game.
/// What a check of the library changes waits until he is at the page's top (``settle()``); nothing moves under his hand.
@MainActor @Observable
final class XboxCloudState {
    let library: any XboxLibrary
    @ObservationIgnored let locale: Locale
    @ObservationIgnored private let kept: XboxCloudColumns
    private(set) var catalog: CloudCatalog { didSet { counted = nil } }
    private(set) var filter = CloudFilter()
    private(set) var page: XboxCloudPage
    @ObservationIgnored private var counted: (filter: CloudFilter, answers: (counts: CloudCatalog.Counts, genres: [(name: String, count: Int)]))?

    /// How many games the answers of the filter as it is would leave, and its genres; counted once for a filter: the tabs show them, and the filter's sheet
    /// asks in each frame in which it grows.
    var answers: (counts: CloudCatalog.Counts, genres: [(name: String, count: Int)]) {
        let filter = filter, catalog = catalog
        if let counted, counted.filter == filter { return counted.answers }
        let answers = (counts: catalog.counts(filter), genres: catalog.genres(filter))
        counted = (filter, answers)
        return answers
    }

    /// Where the focus is; nil before the page showed first.
    var zone: CloudZone?
    /// The focused game of the grid; it keeps the focus in another list while it is there.
    var focused: String?
    /// The first-row cover that Down from the box went to: Up goes back to the same card, until another cover has the focus.
    @ObservationIgnored var camePast: String?
    /// The card of the box the focus was on last.
    var recent = 0
    /// How far the page was scrolled last, stage px.
    @ObservationIgnored var scrolled = 0.0
    /// What waits to be settled.
    private(set) var changes = CloudChanges()
    @ObservationIgnored private var waiting: CloudCatalog?
    /// What the player looks for; nil: he does not.
    private(set) var search: String?
    /// The game whose start card opens as soon as the page is there.
    @ObservationIgnored var asked: String?
    /// The game whose page is open.
    var info: CloudGame?
    /// The cover that is on its way into a layer: its place in the grid is empty.
    var lent: String?
    /// Counts the changes of the number of covers a row: each is another sheet of the same page.
    private(set) var sheet = 0

    init(_ library: any XboxLibrary, columns: XboxCloudColumns = XboxCloudColumns(), locale: Locale = .current) {
        (self.library, kept, self.locale) = (library, columns, locale)
        let catalog = CloudCatalog(library.state, locale)
        self.catalog = catalog
        page = XboxCloudPage(number: 0, games: catalog.list(CloudFilter()), travel: 0, start: 0)
    }

    /// The library changed to `now`; `atTop`: nothing would move under the player's hand.
    func take(_ now: CloudLibrary, atTop: () -> Bool) async {
        let before = catalog.library
        if now.games.isEmpty, !before.games.isEmpty { return reset(CloudCatalog(now, locale)) }
        // The state also changes with every cover that comes: the same lists need no new order
        if now.games == before.games, now.recent == before.recent, now.new == before.new, now.leaving == before.leaving, now.popular == before.popular { return }
        let locale = locale
        let next = await Task.detached(priority: .userInitiated) { CloudCatalog(now, locale) }.value
        guard !Task.isCancelled else { return }
        if CloudChanges.sameLists(before, now) {
            // Counts and details of the same games: the lists stay as they are
            waiting = nil
            changes = CloudChanges()
            catalog = next
            // The same games with what the check learned of them: a new cover, another offer
            if search == nil { turn(0) }
        } else if before.games.isEmpty || info == nil && atTop() {
            // Under a game's open page nothing moves: the player does not see it
            adopt(next)
        } else {
            waiting = next
            changes = .between(before, now)
        }
    }

    /// The account is gone, and with it what its player chose and looked for.
    private func reset(_ next: CloudCatalog) {
        (waiting, changes, catalog, filter) = (nil, CloudChanges(), next, CloudFilter())
        (search, info, focused, camePast, zone, lent, asked, recent, scrolled) = (nil, nil, nil, nil, nil, nil, nil, 0, 0)
        turn(0)
    }

    /// The player is at the top again, or turns to another list: what waited takes its place.
    func settle() { if info == nil, let waiting { adopt(waiting) } }

    private func adopt(_ next: CloudCatalog, _ travel: Int = 0, _ scroll: Double = 0) {
        waiting = nil
        changes = CloudChanges()
        catalog = next
        filter = offered(filter)
        if search == nil { turn(travel, scroll) }
    }

    /// A shelf without a game is not offered; its place takes the list of all.
    private func offered(_ filter: CloudFilter) -> CloudFilter {
        catalog.shelves(everything: filter.everything).contains(filter.shelf) ? filter : filter.with { $0.shelf = .all }
    }

    /// Shows what `change` makes of the filter; `travel`: the side the new list comes from. `scroll`: where it starts, stage px.
    func filter(travel: Int = 0, scroll: Double = 0, _ change: (inout CloudFilter) -> Void) {
        let next = offered(filter.with(change))
        guard next != filter else { return }
        filter = next
        if let waiting { adopt(waiting, travel, scroll) } else { turn(travel, scroll) }
    }

    private func turn(_ travel: Int, _ scroll: Double = 0) {
        let games = search.map(catalog.search) ?? catalog.list(filter)
        if games.count == page.games.count, zip(games, page.games).allSatisfy({ $0.id == $1.id }) {
            page = XboxCloudPage(number: page.number, games: games, travel: 0, start: page.start)
            return
        }
        if !games.contains(where: { $0.id == focused }) { focused = games.first?.id }
        page = XboxCloudPage(number: page.number + 1, games: games, travel: travel, start: scroll)
    }

    /// Looks for `text` in the whole catalogue; nil ends the search and brings the list back.
    func look(for text: String?) {
        guard text != search else { return }
        search = text
        focused = nil
        turn(0)
    }

    /// When the game `id` was played last, by the service or by DELOS itself.
    func lastPlayed(_ id: String, _ here: CloudPlayTime?) -> Int64? {
        [catalog.library.recent.first { $0.id == id }?.at, here?.lastAt].compactMap(\.self).max()
    }

    func shelf(_ step: Int) -> CloudShelf? {
        let tabs = catalog.shelves(everything: filter.everything).filter(\.tab), to = (tabs.firstIndex(of: filter.shelf) ?? 0) + step
        return tabs.indices.contains(to) ? tabs[to] : nil
    }

    /// The player's own number of covers a row on a stage of this `kind`; nil: the stage's.
    func columns(_ kind: String) -> Int? {
        _ = sheet
        return kept[kind]
    }

    func setColumns(_ kind: String, _ columns: Int) {
        kept[kind] = columns
        sheet += 1
    }
}

/// The numbers of covers a row the player chose, one for each kind of stage; kept on the device.
struct XboxCloudColumns {
    var defaults = UserDefaults(suiteName: "xbox_cloud") ?? .standard

    subscript(kind: String) -> Int? {
        get { defaults.integer(forKey: "columns_\(kind)").nonzero }
        nonmutating set { defaults.set(newValue, forKey: "columns_\(kind)") }
    }
}

private extension Int {
    var nonzero: Int? { self > 0 ? self : nil }
}

/// Why a game starts, or does not (`XboxCloudSheets.kt · CloudStart`). The first that is true. `offline` is what the questions asked now say, never an old
/// check; the service refuses a start while any session runs, so one of the same game is `other` too.
enum CloudStart: Int, Sendable {
    case outside, noHours, offline, other, wait, now, unknown

    /// `answer`: nil while the service is asked.
    static func of(_ game: CloudGame, _ library: CloudLibrary, _ answer: CloudAnswer?) -> CloudStart {
        if !game.playable { return .outside }
        if let time = library.time, !time.unlimited, time.leftMinutes <= 0 { return .noHours }
        guard let answer else { return .unknown }
        if (answer.running?.sessions ?? 0) > 0 { return .other }
        if answer.asking { return .unknown }
        if answer.silent { return .offline }
        guard let wait = answer.wait else { return .unknown }
        return wait > 0 ? .wait : .now
    }

    var starts: Bool { rawValue >= Self.other.rawValue }
    var warns: Bool { rawValue < Self.wait.rawValue }

    var icon: String {
        switch self {
        case .outside: Symbols.plan
        case .noHours: Symbols.timer
        case .offline: Symbols.wifiOff
        case .other: Symbols.warning
        case .wait: Symbols.hourglassTop
        case .now: Symbols.check
        case .unknown: Symbols.cloud
        }
    }
}

/// What the service says of a start now: what runs, and then the wait, while `asking`.
struct CloudAnswer: Equatable {
    let wait: Int?
    /// Nil: no answer; none running has no sessions in it.
    let running: CloudRunning?
    var asking = false

    /// Neither question was answered.
    var silent: Bool { !asking && wait == nil && running == nil }

    /// `first`: takes what runs while the wait is still asked for.
    @MainActor static func of(_ library: any XboxLibrary, _ game: CloudGame, first: (CloudAnswer) -> Void) async -> CloudAnswer {
        // The sessions first: they decide whether a start is possible at all
        let running = await library.running()
        first(CloudAnswer(wait: nil, running: running, asking: true))
        return CloudAnswer(wait: await library.wait(game.id), running: running)
    }
}

/// What the page says of a game's text (`XboxCloudInfo.kt · cloudStory`): the short one, or the long one where the short one is only a line or repeats its
/// beginning; nil without any.
func cloudStory(_ details: CloudDetails?) -> String? {
    func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
    let short = details?.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let long = details?.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let text = short.count >= 300 || long.isEmpty ? short
        : short.count < 140 || plain(long).contains(plain(short).prefix(24)) ? long : "\(short)\n\n\(long)"
    return text.isEmpty ? nil : text
}

/// How often the hours are full again, never a day: the service names none (`XboxCloudHead.kt · renewal`). Nil when it does not say how often either.
func cloudRenewal(_ time: CloudTime, narrow: Bool) -> String? {
    if time.unlimited { return "xbox_cloud_hours_month" }
    return switch time.resets {
    case .daily: narrow ? "xbox_cloud_hours_renew_day_short" : "xbox_cloud_hours_renew_day"
    case .weekly: narrow ? "xbox_cloud_hours_renew_week_short" : "xbox_cloud_hours_renew_week"
    case .monthly: narrow ? "xbox_cloud_hours_renew_short" : "xbox_cloud_hours_renew"
    case nil: nil
    }
}

/// Under an hour of play is little.
let cloudLowMinutes = 60
#endif
