#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation

/// How one login of the cloud ended: with a `grant`, or with the reason it was refused.
struct XboxCloudLogin: Sendable {
    let offering: XboxOffering
    let grant: XboxGrant?
    let refusal: XboxException?

    /// What the refusal means as far as it is known (2.4), for a report; the interface has texts of its own.
    var meaning: String {
        if grant != nil { return "Allowed." }
        if refusal?.code == "OfferingAccessDenied" { return "The account has no access to this offer." }
        if refusal?.status == 404 { return "The offer is not available in this country." }
        return refusal?.failure.sentence ?? ""
    }
}

/// A title of a cloud offering with this account's rights (4.3). `id` and `productID` are what the player plays: never logged.
struct XboxTitle: Sendable {
    let offering: XboxOffering
    let id: String
    let productID: String
    var entitled = false
    var freeInStore = false
    var programs: Set<String> = []
    var subscriptions: Set<String> = []
    var userPrograms: Set<String> = []
    var inputs: Set<String> = []
    var maxSessionSeconds: Int64?
    /// In epoch milliseconds, in the list of what was played last.
    var lastPlayed: Int64?

    /// The title is in a program that a subscription of this account holds.
    var inPlan: Bool { !programs.isDisjoint(with: subscriptions) }

    /// The rule of 4.3.
    var playable: Bool { entitled || inPlan || offering == .cloudFree }

    /// Plays with the fingers on the screen.
    var touch: Bool { !inputs.isDisjoint(with: ["NativeTouch", "CustomTouchOverlay", "GenericTouch"]) }

    /// The account's rights, without a name: for a report and the log.
    var rights: String {
        "hasEntitlement \(Self.yes(entitled)), in the plan \(Self.yes(inPlan)), free in the store \(Self.yes(freeInStore)), "
            + "programs \(Self.codes(programs)), subscriptions \(Self.codes(subscriptions)), own programs \(Self.codes(userPrograms)), inputs \(Self.codes(inputs)), "
            + "longest session \(maxSessionSeconds.map { "\($0 / 60) min" } ?? "not stated")"
    }

    static func yes(_ value: Bool) -> String { value ? "yes" : "no" }
    static func codes(_ values: Set<String>) -> String { values.isEmpty ? "none" : values.sorted().joined(separator: "+") }

    /// Nil for an entry without a title id: it cannot be started.
    static func read(_ offering: XboxOffering, _ o: JsonObject) -> XboxTitle? {
        guard let id = o.text("titleId"), id.contains(where: { !$0.isWhitespace }) else { return nil }
        let details = o.child("details") ?? [:]
        func set(_ key: String) -> Set<String> { Set((details[key]?.list ?? []).compactMap { XboxLog.code($0.string) }) }
        return XboxTitle(offering: offering, id: id, productID: (details.text("productId") ?? "").uppercased(), entitled: details.flag("hasEntitlement"),
                         freeInStore: details.flag("isFreeInStore"), programs: set("programs"), subscriptions: set("userSubscriptions"),
                         userPrograms: set("userPrograms"), inputs: set("supportedInputTypes"), maxSessionSeconds: details.long("maxSessionLengthInSeconds"),
                         lastPlayed: (o.child("titleHistory") ?? details.child("titleHistory"))?.text("lastTimePlayed").flatMap(cloudMoment)?.ms)
    }
}

/// What a list of titles says of the account, in numbers and codes: it may be shown and logged.
struct XboxTitleCounts {
    let titles: [XboxTitle]

    private func many(_ match: (XboxTitle) -> Bool) -> Int { titles.count(where: match) }

    var lines: [String] {
        let head = "\(titles.count) titles, \(many(\.playable)) playable by the rule of the specification"
        if titles.isEmpty { return [head] }
        return [
            head,
            "hasEntitlement: \(many(\.entitled)); in the plan: \(many(\.inPlan)); free in the store: \(many(\.freeInStore))",
            "hasEntitlement and in the plan: \(many { $0.entitled && $0.inPlan }); only hasEntitlement: \(many { $0.entitled && !$0.inPlan }); "
                + "only in the plan: \(many { !$0.entitled && $0.inPlan }); neither: \(many { !$0.entitled && !$0.inPlan })",
            "Only hasEntitlement, by program: \(Self.byCode(titles.filter { $0.entitled && !$0.inPlan }, \.programs))",
            "Programs: \(Self.byCode(titles, \.programs))",
            "Subscriptions of the account: \(Self.byCode(titles, \.subscriptions))",
            "Own programs: \(Self.byCode(titles, \.userPrograms))",
            "Inputs: \(Self.byCode(titles, \.inputs))",
            "With a longest session: \(many { $0.maxSessionSeconds != nil })",
        ]
    }

    private static func byCode(_ from: [XboxTitle], _ codes: (XboxTitle) -> Set<String>) -> String {
        var counts: [String: Int] = [:]
        for title in from { for code in codes(title) { counts[code, default: 0] += 1 } }
        if counts.isEmpty { return "none" }
        return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
}

/// The account's cloud gaming (XboxCloud.kt): its two logins, the titles with their rights, their names and the wait (2.4, 4.3). Blocking. Names and
/// ids of titles are shown and never logged; the log gets numbers and codes.
final class XboxCloud: Sendable {
    private let http: any XboxHttp
    private let tokens: XboxTokens
    private let clock: any XboxClock
    private let log: XboxLog
    private let apis: [XboxOffering: XboxApi]
    private let left: XboxLeftSessions

    init(_ http: any XboxHttp, _ tokens: XboxTokens, _ store: any XboxStore, _ clock: any XboxClock, _ log: XboxLog) {
        (self.http, self.tokens, self.clock, self.log) = (http, tokens, clock, log)
        let apis = Dictionary(uniqueKeysWithValues: Self.cloud.map { ($0, XboxApi(http, tokens, .windows, log, $0)) })
        self.apis = apis
        left = XboxLeftSessions(store: store, log: log, clock: clock) { apis[$0] ?? XboxApi(http, tokens, .windows, log, $0) }
    }

    /// Tries both logins, `anew` or with what an earlier one gave while it is good; a refusal of one never fails the other. No network and a sign-in
    /// that is over are failures of all.
    func logins(anew: Bool = true) throws(XboxException) -> [XboxCloudLogin] {
        var logins: [XboxCloudLogin] = []
        for offering in Self.cloud {
            do {
                let grant = try tokens.streaming(offering, anyway: anew)
                log.line("\(offering.loginStep): \(grant.regions.count) regions, choice \(XboxTitle.yes(grant.mayChooseRegion)), good for \((grant.expiresAt - clock.now()) / 60_000) min")
                logins.append(XboxCloudLogin(offering: offering, grant: grant, refusal: nil))
            } catch {
                if Self.forAll.contains(error.failure) { throw error }
                log.line("\(offering.loginStep): refused, \(error)")
                logins.append(XboxCloudLogin(offering: offering, grant: nil, refusal: error))
            }
        }
        return logins
    }

    func endLeft() { left.endAll() }

    /// The titles of `offering` with this account's rights.
    func titles(_ offering: XboxOffering) throws(XboxException) -> [XboxTitle] { try list(offering, "titles", "v2/titles") }

    /// What was played last, the newest first as the service sends it.
    func recent(_ offering: XboxOffering) throws(XboxException) -> [XboxTitle] { try list(offering, "recent titles", "v2/titles/mru?mr=25") }

    private func list(_ offering: XboxOffering, _ step: String, _ path: String) throws(XboxException) -> [XboxTitle] {
        let api = apis[offering]!
        let o = try api.send(step, "GET", "\(tokens.home(offering).base)/\(path)", limitMs: Self.listLimitMs).objectOrFail(step, log)
        let entries = o.children("results")
        let found = entries.compactMap { XboxTitle.read(offering, $0) }
        log.line("\(step) (\(offering.id)): \(o.long("totalItems").map { "\($0)" } ?? "no") stated, \(entries.count) sent, more to come \(XboxTitle.yes(o.text("continuationToken") != nil))")
        for line in XboxTitleCounts(titles: found).lines { log.line("\(step) (\(offering.id)): \(line)") }
        return found
    }

    /// The names of `titles` by product id, from the public catalogue, which needs no account. One that has no name there is left out, and so is a
    /// part the catalogue did not answer in two tries; only when it answers none of them this fails.
    func names(_ titles: [XboxTitle], market: String, locale: String, progress: (Int, Int) -> Void = { _, _ in }) throws(XboxException) -> [String: String] {
        var seen: Set<String> = []
        let ids = titles.map(\.productID).filter { !$0.isEmpty && seen.insert($0).inserted }
        let catalog = XboxCatalog(http: http, log: log, market: market, locale: locale)
        var names: [String: String] = [:]
        var answered = false
        var failure: XboxException?
        for from in stride(from: 0, to: ids.count, by: XboxCatalog.atOnce) {
            progress(from, ids.count)
            do {
                for (id, entry) in try catalog.entries(Array(ids[from..<min(from + XboxCatalog.atOnce, ids.count)])) { names[id] = entry.name }
                answered = true
            } catch {
                if error.failure == .cancelled { throw error }
                failure = error
            }
        }
        log.line("\(XboxCatalog.names): \(names.count) of \(ids.count) found")
        if let failure, !answered { throw failure }
        return names
    }

    /// The whole wait the service expects for `target` now, in seconds.
    /// Where the chosen server refuses the question, the service's own is asked: a start would go there.
    func wait(_ target: XboxTarget) throws(XboxException) -> Int64? {
        let api = apis[target.offering]!, bases = try api.cloudBases()
        var here: Int64?, refused = false
        do throws(XboxException) { here = try Self.wait(api, target.id, log, bases[0], &refused) } catch {
            guard bases.count > 1, XboxRegions.refusals.contains(error.failure) else { throw error }
            refused = true
        }
        var ignored = false
        return refused && bases.count > 1 ? try Self.wait(api, target.id, log, bases[bases.count - 1], &ignored) : here
    }

    /// The cloud sessions of this account that DELOS did not end, on whichever device they play.
    func active(_ offering: XboxOffering) throws(XboxException) -> [String] { try activeSessions(offering).map(\.address) }
    func activeSessions(_ offering: XboxOffering) throws(XboxException) -> [XboxLeftSessions.Active] { try left.activeSessions(offering, lenient: true) }

    /// Ends `sessions`, which the player agreed to; false when one could not be ended.
    func end(_ offering: XboxOffering, _ sessions: [String]) -> Bool {
        sessions.reduce(true) { over, session in left.end(left.left(offering, session)) && over }
    }

    static let cloud: [XboxOffering] = [.cloud, .cloudFree]
    /// The whole catalogue is an answer of some megabytes.
    private static let listLimitMs: Int64 = 40_000
    /// The failures of one login that are the other's as well.
    static let forAll: Set<XboxFailure> = [.noNetwork, .signedOut, .cancelled]

    /// The account may not use this offer; any other refusal of a login may be gone at the next try.
    static func definite(_ refusal: XboxException) -> Bool { refusal.code == "OfferingAccessDenied" || refusal.status == 404 }

    static func wait(_ api: XboxApi, _ titleID: String, _ log: XboxLog) throws(XboxException) -> Int64? {
        let base = if let base = api.base { base } else { try api.cloudBase() }
        var refused = false
        return try wait(api, titleID, log, base, &refused)
    }

    /// Asks the host `base`; `refused`: it answered with a refusal.
    private static func wait(_ api: XboxApi, _ titleID: String, _ log: XboxLog, _ base: String, _ refused: inout Bool) throws(XboxException) -> Int64? {
        let step = "waiting time"
        let id = XboxRequest.encoded(titleID).replacingOccurrences(of: "+", with: "%20")
        let answer = try api.send(step, "GET", "\(base)/v1/waittime/\(id)")
        refused = !answer.ok
        let o = answer.ok ? parseObject(answer.body) : nil
        log.line("\(step): HTTP \(answer.code) \(o.map { XboxLog.fields($0, codes: false) } ?? errorCode(answer.body) ?? "")")
        return o?.long("estimatedTotalWaitTimeInSeconds")
    }
}
#endif
