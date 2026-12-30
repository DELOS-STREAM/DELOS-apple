#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation
import Observation

/// A day without a time (Java's `LocalDate`), written 2026-12-28.
package struct CloudDay: Hashable, Comparable, Sendable, CustomStringConvertible {
    package let year: Int
    package let month: Int
    package let day: Int

    /// Nil when there is no such day.
    package init?(_ year: Int, _ month: Int, _ day: Int) {
        guard (1...12).contains(month), day >= 1 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        guard day <= [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1] else { return nil }
        (self.year, self.month, self.day) = (year, month, day)
    }

    package init?(_ text: some StringProtocol) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.map(\.count) == [4, 2, 2], text.utf8.allSatisfy({ $0 == 0x2D || 0x30...0x39 ~= $0 }) else { return nil }
        self.init(Int(parts[0])!, Int(parts[1])!, Int(parts[2])!)
    }

    package var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    package static func < (a: CloudDay, b: CloudDay) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    /// Days since 1970-01-01 of the Gregorian calendar.
    var sinceEpoch: Int64 {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let ofEra = y - era * 400
        let ofYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        return Int64(era * 146_097 + ofEra * 365 + ofEra / 4 - ofEra / 100 + ofYear - 719_468)
    }
}

/// A moment as the services write it, "2026-12-28T20:15:30.1234567Z": its day in UTC and the epoch milliseconds; nil when `text` is none.
func cloudMoment(_ text: String) -> (day: CloudDay, ms: Int64)? {
    guard text.hasSuffix("Z"), let t = text.firstIndex(of: "T"), let day = CloudDay(text[..<t]) else { return nil }
    let time = text[text.index(after: t)...].dropLast().split(separator: ":", omittingEmptySubsequences: false)
    guard time.count == 3, time[0].count == 2, time[1].count == 2, let h = Int(time[0]), let m = Int(time[1]), let s = Double(time[2]),
          (0..<24).contains(h), (0..<60).contains(m), (0..<60).contains(s) else { return nil }
    return (day, (day.sinceEpoch * 86_400 + Int64(h * 3600 + m * 60)) * 1000 + Int64(s * 1000))
}

/// How a game can be played together, as far as the catalogue says it.
package enum CloudPlayers: String, Sendable, CaseIterable {
    case solo = "SOLO"
    case online = "ONLINE"
    case local = "LOCAL"
}

/// A game of the cloud's catalogue as the lists show it (XboxLibrary.kt). Personal in what it says of the account: shown, never logged.
package struct CloudGame: Hashable, Sendable, Identifiable {
    /// The product id in capitals: the key of everything here.
    package let id: String
    /// What a start asks for (a stream's route carries ``XboxTarget/text``).
    package let target: XboxTarget
    package let name: String
    /// The account may play it now. The others are the rest of the catalogue.
    package var playable: Bool
    package var publisher: String?
    /// In the language of the lists, the main one first.
    package var categories: [String] = []
    /// The address of the upright cover, for ``XboxLibrary/picture(_:_:)``.
    package var cover: String?
    /// Plays with the fingers on the screen, by the service's word.
    package var touch = false
    /// Nil until the game's full record came: neither "alone" nor "not together".
    package var players: Set<CloudPlayers>?
    /// Nil until the full record came, or when it names no day.
    package var released: CloudDay?
}

/// A game the account played in the cloud or on a console; `at`: when, in epoch milliseconds, nil when the service does not say.
package struct CloudPlayed: Hashable, Sendable, Identifiable {
    package let id: String
    package let at: Int64?
}

/// The age rating, all in the catalogue's words: "PEGI 12", "Od dvanácti let", what for.
package struct CloudRating: Hashable, Sendable {
    package let name: String
    package let description: String?
    package let age: Int?
    package let reasons: [String]
}

/// A trailer: `stream` is an HLS address, `poster` a picture's.
package struct CloudTrailer: Hashable, Sendable {
    package let title: String?
    package let stream: String
    package let poster: String?
}

/// The full record of one game. A value the catalogue does not have is nil or empty; nothing is made up.
package struct CloudDetails: Hashable, Sendable, Identifiable {
    package let id: String
    /// The catalogue answers in English where it has no text in the player's language.
    package var description: String?
    package var summary: String?
    package var publisher: String?
    package var developer: String?
    package var released: CloudDay?
    package var rating: CloudRating?
    /// Ways to play in the catalogue's words ("Online kooperativní hra (33)").
    package var features: [String] = []
    /// Addresses for ``XboxLibrary/picture(_:_:)``.
    package var wide: String?
    package var screenshots: [String] = []
    package var trailers: [CloudTrailer] = []
    /// As ``CloudGame/players``.
    package var players: Set<CloudPlayers>?
}

/// A rating of 0 to 100 and by how many it was given.
package struct CloudScore: Hashable, Sendable {
    package let percent: Int
    package let count: Int
}

/// What Microsoft does not say of a game, from DELOS's own sources as for a PC game (IGDB, HowLongToBeat). Each value is nil where the source has
/// none.
package struct CloudFacts: Hashable, Sendable {
    package var critics: CloudScore?
    package var players: CloudScore?
    /// All styles of play together.
    package var beatMinutes: Int?
}

/// DELOS's own count of a game's cloud streams on this device: the time with a picture, and when it ended last, in epoch milliseconds.
package struct CloudPlayTime: Hashable, Sendable {
    package let millis: Int64
    package let lastAt: Int64
}

/// How often the hours of the plan are full again. The service names no day (seen 2026-12-28), so neither does DELOS.
package enum CloudReset: String, Sendable, CaseIterable {
    case daily = "DAILY"
    case weekly = "WEEKLY"
    case monthly = "MONTHLY"
}

/// The cloud's hours of the plan. `resets`: nil when they never are full again, or the service does not say.
package struct CloudTime: Hashable, Sendable {
    package let leftMinutes: Int
    package let totalMinutes: Int?
    package var unlimited = false
    package var resets: CloudReset?
    package let leftSeconds: Int
    /// When Microsoft last changed it, in epoch seconds; nil: not said.
    package let countedAt: Int64?

    package init(leftMinutes: Int, totalMinutes: Int?, unlimited: Bool = false, resets: CloudReset? = nil, leftSeconds: Int? = nil, countedAt: Int64? = nil) {
        (self.leftMinutes, self.totalMinutes, self.unlimited, self.resets) = (leftMinutes, totalMinutes, unlimited, resets)
        (self.leftSeconds, self.countedAt) = (leftSeconds ?? leftMinutes * 60, countedAt)
    }

    /// The same hours with `seconds` left.
    package func leaving(_ seconds: Int) -> CloudTime {
        CloudTime(leftMinutes: seconds / 60, totalMinutes: totalMinutes, unlimited: unlimited, resets: resets, leftSeconds: seconds, countedAt: countedAt)
    }

    /// Without the seconds, so that only another minute draws anything.
    package var inMinutes: CloudTime { leaving(leftMinutes * 60) }
}

/// A cloud session of the account that still runs, on this or another device; `game` is nil when the service does not say which one, or it is not
/// in the lists.
package struct CloudRunning: Hashable, Sendable {
    package let game: CloudGame?
    /// How many run, 0: none; ``XboxLibrary/endRunning()`` ends them all.
    package var sessions = 1
}

/// What the account may do in the cloud. `unknown`: not answered yet, or no connection; it never reads as a missing plan.
package enum CloudAccess: String, Sendable, CaseIterable {
    case unknown = "UNKNOWN"
    case allowed = "ALLOWED"
    case noPlan = "NO_PLAN"
    case notInCountry = "NOT_IN_COUNTRY"
}

/// The three steps of the first opening, in this order.
package enum CloudStep: Sendable, CaseIterable { case titles, names, covers }

/// Where the first opening is: `done` of `total` games in `step`; `total` is nil until the first answer.
package struct CloudOpening: Hashable, Sendable {
    package let step: CloudStep
    package var done = 0
    package var total: Int?
}

/// The pictures ahead: `kept` of `total` covers are on the device.
package struct CloudAhead: Hashable, Sendable {
    package let kept: Int
    package let total: Int
    package var pause: CloudPause?
    package var finished: Bool { kept >= total }
}

/// Why nothing is fetched ahead now: a stream plays, the network is metered, or there is none.
package enum CloudPause: Sendable { case stream, metered, noNetwork }

/// Everything the dashboard shows of the library. Lists name games by ``CloudGame/id``, in the service's order; an empty shelf is hidden.
package struct CloudLibrary: Equatable, Sendable {
    package var access = CloudAccess.unknown
    /// The plan's name when it is one we know ("Game Pass Ultimate"); nil: say nothing.
    package var plan: String?
    package var time: CloudTime?
    /// The whole catalogue in the service's order; empty before the first answer.
    package var games: [CloudGame] = [] { didSet { sort() } }
    package var recent: [CloudPlayed] = []
    package var new: [String] = []
    package var leaving: [String] = []
    package var popular: [String] = []
    /// Set only while there is nothing to show yet.
    package var opening: CloudOpening?
    /// The lists are being checked in the background.
    package var checking = false
    /// When the lists were last checked, in epoch milliseconds.
    package var checkedAt: Int64?
    /// Why the last check failed; what was there before stays.
    package var failure: XboxFailure?
    package var ahead: CloudAhead?

    package private(set) var byID: [String: CloudGame] = [:]
    package private(set) var playable: [CloudGame] = []

    package init(access: CloudAccess = .unknown, plan: String? = nil, time: CloudTime? = nil, games: [CloudGame] = [], recent: [CloudPlayed] = [], new: [String] = [],
                 leaving: [String] = [], popular: [String] = [], opening: CloudOpening? = nil, checkedAt: Int64? = nil, failure: XboxFailure? = nil,
                 ahead: CloudAhead? = nil) {
        (self.access, self.plan, self.time, self.games, self.recent, self.new) = (access, plan, time, games, recent, new)
        (self.leaving, self.popular, self.opening, self.checkedAt, self.failure, self.ahead) = (leaving, popular, opening, checkedAt, failure, ahead)
        sort()
    }

    private mutating func sort() {
        byID = Dictionary(games.map { ($0.id, $0) }) { $1 }
        playable = games.filter(\.playable)
    }
}

/// What a picture is for: its size at the host and its place on the device.
package enum CloudPicture: String, Sendable, CaseIterable {
    /// Upright, 2 : 3.
    case cover = "cover"
    /// The background and the head of the info page, 16 : 9.
    case wide = "wide"
    /// A screenshot or a trailer's poster in a row.
    case shot = "shot"
    /// A screenshot on the whole screen.
    case shotLarge = "shot_large"

    package var width: Int {
        switch self {
        case .cover: 480
        case .wide: 1600
        case .shot: 640
        case .shotLarge: 1920
        }
    }
}

/// The signed-in account's cloud library: read from the device at once, checked in the background, and only what changed is fetched. The functions
/// return at once, but for the suspending ones, which do their work elsewhere.
@MainActor
package protocol XboxLibrary: AnyObject, Observable {
    var state: CloudLibrary { get }

    /// The dashboard is on the screen: opens the library, and checks it when the last check is some minutes old. After a game the games played last are
    /// asked for whatever its age; the hours have ``awaitCount()``.
    func shown()

    /// The start screen shows the account: asks for its plan and hours alone, without the catalogue, when they are not known or some minutes old.
    func glance()

    /// When the last stream ended, while ``state``'s hours are DELOS's own count of it; nil once they are Microsoft's.
    var uncounted: Int64? { get }

    /// Asks for the plan's hours until Microsoft has counted the last game, at most twice. For as long as they are on the screen it runs anew with every
    /// ``uncounted``.
    func awaitCount() async

    /// The player's own wish for a check, whatever the age of the last one. Also the way out of a failed first opening.
    func refresh()

    /// The games on the screen now, the focused one first: their covers come before all others.
    func visible(_ ids: [String])

    /// The file of the picture at `address` when it is on the device; does not touch the disk, so it may be asked while drawing.
    func kept(_ address: String, _ kind: CloudPicture) -> URL?

    /// The file of the picture at `address`, fetched when it is not on the device; nil when that failed.
    func picture(_ address: String, _ kind: CloudPicture) async -> URL?

    /// The full record of game `id`, from the device or the service; nil when there is none or no connection.
    func details(_ id: String) async -> CloudDetails?

    /// Ratings and time to beat of game `id`; nil without a sure match, before the first answer came, or without a connection. Asks the sources about
    /// this one game when nothing recent is kept, so it is only for a game the player opened or rests on, never for a list. `early`: the ratings as soon as
    /// they are known; the time to beat comes from a slower source.
    func facts(_ id: String, early: @escaping @MainActor @Sendable (CloudFacts?) -> Void) async -> CloudFacts?

    /// How long the signed-in account played game `id` from the cloud with DELOS here; nil: never. Cheap enough for drawing.
    func played(_ id: String) -> CloudPlayTime?

    /// Changes whenever ``played(_:)`` may say something new.
    var playedChanges: Int { get }

    /// The wait the service expects for game `id` now, in whole minutes; 0: none, or less than a minute; nil: not known.
    func wait(_ id: String) async -> Int?

    /// The sessions a start would end, none among them (`sessions` is 0 then); nil when the service gave no answer.
    func running() async -> CloudRunning?

    /// Ends the sessions ``running()`` told of, which the player agreed to; a start is refused while one runs. False when one could not be ended.
    func endRunning() async -> Bool

    /// The size of all kept pictures in bytes, for the settings.
    func picturesSize() async -> Int64

    /// Deletes all kept pictures; they are fetched ahead again once the dashboard is shown.
    func deletePictures() async
}

extension XboxLibrary {
    package func facts(_ id: String) async -> CloudFacts? { await facts(id) { _ in } }
}
#endif
