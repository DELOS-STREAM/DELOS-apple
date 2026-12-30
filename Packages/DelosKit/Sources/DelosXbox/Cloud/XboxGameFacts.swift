#if DELOS_XBOX && DELOS_XBOX_CLOUD
import DelosData
import Foundation
import Observation

/// Ratings and time to beat for a game of the cloud, through the PC side's sources, their pauses and their records (``DelosData/MetadataStore``, in a
/// place of its own; XboxGameFacts.kt). They know a game by its name alone, so an entry counts only when its studio or its year agrees as well;
/// anything less is no match.
struct XboxGameFacts: Sendable {
    let records: MetadataStore

    private func subject(_ record: CloudDetails, _ name: @escaping @Sendable () async -> String) -> MetadataSubject {
        MetadataSubject(key: "xbox/\(record.id)", name: { Self.title(await name()) }, timeOnly: true) { Self.match($0, record, $1) }
    }

    /// The facts of the game with the full record `record`, after asking the sources where that is due; `name`, its English name, is only then asked for.
    /// `early`: the ratings, once they are answered.
    func of(_ record: CloudDetails, early: @escaping @Sendable (CloudFacts?) -> Void = { _ in }, name: @escaping @Sendable () async -> String) async -> CloudFacts? {
        Self.facts(await records.record(subject(record, name)) { early(Self.facts($0, record)) }, record)
    }

    /// What the device has of them.
    func kept(_ record: CloudDetails) async -> CloudFacts? { Self.facts(await records.kept(subject(record) { "" }), record) }

    /// Whether the sources are being asked about it.
    func busy(_ record: CloudDetails) async -> Bool { await records.busy(subject(record) { "" }) }

    func forget() async { await records.forget() }

    /// What the Store adds to a name: which of its consoles or shops the package is for.
    private static let package = try! NSRegularExpression(pattern: #"(?i)\s*(?:[-\u2013\u2014:]\s*)?(?:for\s+)?(?:xbox (?:one|series x\s*[|/&]\s*s|series x)(?:\s*(?:&|and|\+)\s*xbox (?:one|series x\s*[|/&]\s*s))?|windows(?: 10| 11)?)(?:\s+(?:edition|version))?\s*$"#)
    /// Packages of one and the same game; its ratings stand at the plain name. "Definitive" and "Remastered" are games of their own.
    private static let bundle = try! NSRegularExpression(pattern: #"(?i)\s*[-\u2013\u2014:]?\s*(?:digital |super |cross-gen )*(?:deluxe|ultimate|gold|premium|standard|digital|launch|starter|cross-gen)(?: edition| bundle)\s*$"#)
    /// What a company's name may carry or leave out.
    private static let legal = try! NSRegularExpression(pattern: #"\b(?:inc|llc|ltd|limited|gmbh|co|corp|corporation|company|sa|ab|as|bv|srl|sro|plc|games?|studios?|entertainment|interactive|publishing|software|digital|the)\b"#)

    private static func replace(_ text: String, _ pattern: NSRegularExpression, _ with: String = "") -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: with)
    }

    static func title(_ name: String) -> String {
        let title = replace(replace(name, package), bundle).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? name : title
    }

    /// The one entry of the same name; of several the one of the same spelling, then of the same year. Nil when more than one is left.
    static func match(_ name: String, _ record: CloudDetails, _ candidates: [MetadataCandidate]) -> MetadataCandidate? {
        let key = MetadataPolicy.matchKey(name)
        if key.isEmpty { return nil }
        let same = candidates.filter { MetadataPolicy.matchKey($0.name) == key }
        let spelled = same.filter { MetadataPolicy.literalKey($0.name) == MetadataPolicy.literalKey(name) }
        let left = spelled.isEmpty ? same : spelled
        if left.count == 1 { return left[0] }
        let dated = left.filter { near($0.year, record) }
        return dated.count == 1 ? dated[0] : nil
    }

    private static func near(_ year: Int?, _ record: CloudDetails) -> Bool {
        guard let year, let released = record.released else { return false }
        return abs(released.year - year) <= 1
    }

    /// A studio's or publisher's name without what companies add to it.
    private static func company(_ name: String) -> String {
        let bare = MetadataPolicy.literalKey(replace(name.lowercased(), legal, " "))
        return bare.isEmpty ? MetadataPolicy.literalKey(name) : bare
    }

    /// Whether `entry` is the game of `record`: a company of both agrees, or at least the year does.
    static func sure(_ entry: GameDetails, _ candidate: MetadataCandidate, _ record: CloudDetails) -> Bool {
        let ours = [record.publisher, record.developer].compactMap(\.self).map(company).filter { !$0.isEmpty }
        let theirs = entry.companies.map { company($0.name) }.filter { !$0.isEmpty }
        let agrees = ours.contains { a in theirs.contains { b in a == b || a.count >= 4 && b.count >= 4 && (a.hasPrefix(b) || b.hasPrefix(a)) } }
        return agrees || near(candidate.year, record)
    }

    static func facts(_ data: GameMetadata?, _ record: CloudDetails) -> CloudFacts? {
        guard let data, let candidate = data.candidate, let entry = data.details, sure(entry, candidate, record) else { return nil }
        func score(_ value: Double?, _ count: Int) -> CloudScore? {
            guard let value, count > 0, (0...100).contains(value) else { return nil }
            return CloudScore(percent: Int(value.rounded()), count: count)
        }
        let facts = CloudFacts(critics: score(entry.criticRating, entry.criticRatingCount), players: score(entry.rating, entry.ratingCount),
                               beatMinutes: data.completion.flatMap { $0.seconds >= 60 ? Int($0.seconds / 60) : nil })
        return facts == CloudFacts() ? nil : facts
    }
}

/// DELOS's own count of the cloud's streams, by the PC side's rules (``DelosData/PlaytimeStore``), per account and game in records of its own, since those
/// of a PC go into the device's backups.
@MainActor @Observable
package final class XboxPlayed {
    package static let shared = XboxPlayed(XboxRecords("playtime"))

    /// Counts every addition: who shows a time reads it again when this changes.
    package private(set) var changes = 0
    @ObservationIgnored private let records: XboxRecords

    init(_ records: XboxRecords) { self.records = records }

    /// What a game's time is kept under; nil while the `account` (``XboxStore/account``) or the game is not known.
    static func key(_ account: String?, _ id: String?) -> String? {
        guard let account, let id, !account.isEmpty, !id.isEmpty else { return nil }
        return "\(account)/\(id)"
    }

    func playtime(_ key: String) -> CloudPlayTime? {
        guard let kept = records[key]?.object, let millis = kept.long("millis"), millis > 0 else { return nil }
        return CloudPlayTime(millis: millis, lastAt: kept.long("lastAt") ?? 0)
    }

    func add(_ seconds: Double, _ key: String, at now: Date = Date()) {
        let millis = Int64((seconds * 1000).rounded())
        if millis <= 0 { return }
        records[key] = ["millis": .number((playtime(key)?.millis ?? 0) + millis), "lastAt": .number(Int64(now.timeIntervalSince1970 * 1000))]
        changes += 1
    }

    /// Where the time of the stream of `target` that plays the game with product id `id` goes (``DelosData/PlaytimeTracker``'s sink); nil for a
    /// console, whose games DELOS does not know.
    package func ofStream(_ target: XboxTarget, _ id: String?) -> (@MainActor (Double) -> Void)? {
        guard target.isCloud, let key = Self.key(XboxService.shared.store.account, id) else { return nil }
        return { self.add($0, key) }
    }
}
#endif
