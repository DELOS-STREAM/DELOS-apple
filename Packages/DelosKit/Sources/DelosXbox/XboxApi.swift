#if DELOS_XBOX
import Foundation

/// A console of the account (4.1). `id` and `name` are personal: shown, never logged.
package struct XboxConsole: Equatable, Sendable, CustomStringConvertible {
    package let id: String
    package let name: String
    package let type: String
    package let power: String
    let awayWarning: Bool
    let wirelessWarning: Bool

    /// Everything about it that may be logged.
    package var description: String { "\(type), power \(power), outOfHomeWarning \(awayWarning), wirelessWarning \(wirelessWarning)" }
}

/// The calls to a region host (3.1) and the console lists (4.1; XboxApi.kt). Blocking.
final class XboxApi: @unchecked Sendable {
    private let http: any XboxHttp
    private let tokens: XboxTokens
    let identity: XboxIdentity
    private let log: XboxLog
    let offering: XboxOffering
    private let lock = NSLock()
    private var baseHost: String?
    private var cloudRegion: XboxRegion?

    init(_ http: any XboxHttp, _ tokens: XboxTokens, _ identity: XboxIdentity, _ log: XboxLog, _ offering: XboxOffering = .home) {
        (self.http, self.tokens, self.identity, self.log, self.offering) = (http, tokens, identity, log, offering)
    }

    /// The region host in use; set by ``consoles()``, of a cloud by ``cloudBase()``.
    private(set) var base: String? {
        get { lock.withLock { baseHost } }
        set { lock.withLock { baseHost = newValue } }
    }

    /// The cloud region in use, for the report.
    private(set) var region: XboxRegion? {
        get { lock.withLock { cloudRegion } }
        set { lock.withLock { cloudRegion = newValue } }
    }

    private func request(_ step: String, _ method: String, _ url: String, _ body: JsonObject?, _ token: String, _ limitMs: Int64) -> XboxRequest {
        XboxRequest(step: step, method: method, url: url, headers: [
            "Authorization": "Bearer \(token)", "Accept": XboxRequest.json, "Content-Type": XboxRequest.json,
            "X-Gssv-Client": XboxConstants.streamingClient, "X-MS-Device-Info": identity.deviceInfo], body: body?.description, limitMs: limitMs)
    }

    /// The same account at another offering.
    func at(_ other: XboxOffering) -> XboxApi { other == offering ? self : XboxApi(http, tokens, identity, log, other) }

    /// The host of the cloud's region that plays (2.4, ``XboxRegions``); from now on the one in use.
    @discardableResult
    func cloudBase() throws(XboxException) -> String {
        let playing = home ? try tokens.home(offering) : try tokens.region(offering)
        region = playing
        base = playing.base
        return playing.base
    }

    /// ``cloudBase()``, and the service's own region where the player chose another one: a session may stand in either.
    func cloudBases() throws(XboxException) -> [String] {
        let here = try cloudBase(), own = try tokens.home(offering).base
        return here == own ? [here] : [here, own]
    }

    /// The chosen region refused this start: the service's own plays.
    private var left = false
    private var home: Bool {
        get { lock.withLock { left } }
        set { lock.withLock { left = newValue } }
    }

    /// The region in use refused a start: the service's default is in use from now on, and the one that refused is returned. Nil when that was the default.
    /// Whether the refusal was the region's own shows only when the default starts (``XboxTokens/refuse(_:)``).
    func leaveRegion() throws(XboxException) -> XboxRegion? {
        guard let refusing = region, !refusing.isDefault else { return nil }
        home = true
        try cloudBase()
        return region?.name == refusing.name ? nil : refusing
    }

    private struct Owner { let number: Int, account: String?, grant: XboxGrant }
    private var owned: Owner?
    private var owner: Owner? {
        get { lock.withLock { owned } }
        set { lock.withLock { owned = newValue } }
    }

    /// A session was started: from now on every call here is made for the account that is signed in now, also after it signed out or another one signed in.
    /// Its last grant, good for hours, then ends the session; it is kept in memory only.
    func keepAccount() throws(XboxException) { owner = Owner(number: tokens.signInNumber, account: tokens.account, grant: try tokens.streaming(offering)) }

    /// Nil when a renewed one is wanted (`anyway`) and the account is no longer there to renew it.
    private func grant(anyway: Bool = false) throws(XboxException) -> XboxGrant? {
        guard let mine = owner else { return try tokens.streaming(offering, anyway: anyway) }
        func there() -> Bool { tokens.belongs(mine.number, mine.account) }
        if there() {
            do throws(XboxException) {
                let now = try tokens.streaming(offering, anyway: anyway)
                if there() {
                    owner = Owner(number: mine.number, account: mine.account ?? tokens.account, grant: now)
                    return now
                }
            } catch {
                if error.failure != .signedOut { throw error }
            }
        }
        return anyway ? nil : mine.grant
    }

    /// One call to a region host; a refused token (401, 403) is renewed and the call repeated once.
    func send(_ step: String, _ method: String, _ url: String, _ body: JsonObject? = nil, limitMs: Int64 = 15_000) throws(XboxException) -> HttpsAnswer {
        guard let now = try grant() else { throw XboxException(.signedOut, step) }
        let answer = try http.call(request(step, method, url, body, now.token, limitMs), log)
        if answer.code != 401 && answer.code != 403 { return answer }
        guard let renewed = try grant(anyway: true) else { return answer }
        log.line("\(step): HTTP \(answer.code), renewed the token once")
        return try http.call(request(step, method, url, body, renewed.token, limitMs), log)
    }

    /// The account's consoles: from the default region, else from the first other region that has some (that region is kept), else from XBOX's
    /// device list.
    func consoles() throws(XboxException) -> [XboxConsole] {
        let all = try tokens.streaming(offering).regions
        let regions = all.filter(\.isDefault) + all.filter { !$0.isDefault }
        base = regions[0].base
        for (index, region) in regions.enumerated() {
            let step = "console list"
            let found: [XboxConsole]
            do {
                found = read(try send(step, "GET", "\(region.base)/v6/servers/home?mr=50").objectOrFail(step, log), "results", "serverId")
            } catch {
                // The default region's failure is the list's; another region is only a further try
                if index == 0 || error.failure == .cancelled { throw error }
                continue
            }
            if !found.isEmpty {
                base = region.base
                log.line("console list: \(found.count) from \(region.isDefault ? "the default region" : "another region")")
                return noted(found)
            }
        }
        let step = "device list"
        let answer = try http.call(XboxRequest(step: step, method: "GET", url: XboxConstants.deviceListURL, headers: [
            "Authorization": tokens.web().authorization, "x-xbl-contract-version": "2", "Accept": XboxRequest.json]), log)
        let found = read(try answer.objectOrFail(step, log), "result", "id")
        log.line("device list: \(found.count)")
        return noted(found)
    }

    private func noted(_ consoles: [XboxConsole]) -> [XboxConsole] {
        for (i, console) in consoles.enumerated() { log.line("console \(i + 1): \(console)") }
        return consoles
    }

    private func read(_ o: JsonObject, _ list: String, _ id: String) -> [XboxConsole] {
        o.children(list).compactMap { c in
            log.hide(c.text(id), c.text("deviceName"), c.text("serverName"), c.text("name"))
            let nameKey = Self.nameKeys.first { c.text($0)?.contains { !$0.isWhitespace } == true }
            log.line("a console's name is in \(nameKey ?? "no known field")")
            guard let console = c.text(id) else { return nil }
            return XboxConsole(id: console, name: nameKey.flatMap(c.text) ?? "XBOX", type: XboxLog.code(c.text("consoleType")) ?? "unknown",
                               power: XboxLog.code(c.text("powerState")) ?? "unknown", awayWarning: c.flag("outOfHomeWarning"),
                               wirelessWarning: c.flag("wirelessWarning"))
        }
    }

    private static let nameKeys = ["deviceName", "serverName", "name"]
}
#endif
