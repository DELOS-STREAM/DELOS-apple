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
        let playing = try tokens.region(offering)
        region = playing
        base = playing.base
        return playing.base
    }

    /// The region in use refused a start. True when the service's default is there to try instead, which is in use from now on.
    func refuseRegion() throws(XboxException) -> Bool {
        guard let refusing = region, !refusing.isDefault else { return false }
        tokens.refuse(refusing)
        try cloudBase()
        return region?.name != refusing.name
    }

    /// One call to a region host; a refused token (401, 403) is renewed and the call repeated once.
    func send(_ step: String, _ method: String, _ url: String, _ body: JsonObject? = nil, limitMs: Int64 = 15_000) throws(XboxException) -> HttpsAnswer {
        let answer = try http.call(request(step, method, url, body, tokens.streaming(offering).token, limitMs), log)
        if answer.code != 401 && answer.code != 403 { return answer }
        log.line("\(step): HTTP \(answer.code), renewing the token once")
        return try http.call(request(step, method, url, body, tokens.streaming(offering, anyway: true).token, limitMs), log)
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
