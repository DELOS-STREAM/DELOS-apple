#if DELOS_XBOX
import CryptoKit
import Foundation
import Synchronization

/// A region host of the streaming service (2.4).
package struct XboxRegion: Equatable, Sendable {
    package let name: String
    let base: String
    package let isDefault: Bool
    package var testHost: String?
}

/// The streaming service's token for one offering and the regions it is good for.
struct XboxGrant: Sendable {
    let token: String
    let expiresAt: Int64
    let regions: [XboxRegion]
    var market: String?
    var mayChooseRegion = false
}

/// A token of XBOX Live for one relying party.
struct XboxLiveToken: Sendable {
    let token: String
    let userHash: String
    let gamertag: String?
    /// The `Authorization` value of XBOX's web API.
    var authorization: String { "XBL3.0 x=\(userHash);\(token)" }
}

/// The signed-in account (XboxTokens.kt): owns the token chain (2.2, steps 3 to 6) and its renewal (2.3). Everything but the refresh token
/// lives in memory only. Calls are blocking and one at a time; a sign-out waits for none of them.
package final class XboxTokens: @unchecked Sendable {
    private let http: any XboxHttp
    private let clock: any XboxClock
    private let store: any XboxStore
    private let log: XboxLog
    /// Held by the calls, several requests long.
    private let calls = NSLock()

    /// What is kept of a sign-in; the store is written with it, so the two never disagree.
    private struct SignIn {
        /// Which one it is, for ``belongs(_:_:)``: counts the ends of the ones before.
        var number = 0
        // Also here, for a device whose Keychain cannot keep it: the sign-in then lasts as long as the app
        var refresh: String?
        var access: XboxAccessToken?
        var grants: [XboxOffering: XboxGrant] = [:]

        mutating func end(_ store: any XboxStore) {
            self = SignIn(number: number + 1)
            store.refreshToken = nil
            store.account = nil
        }

        mutating func keep(_ fresh: String?, _ store: any XboxStore) {
            guard let fresh else { return }
            refresh = fresh
            store.refreshToken = fresh
        }
    }
    private let signIn: Mutex<SignIn>
    var signInNumber: Int { signIn.withLock { $0.number } }
    var account: String? { store.account }

    /// Whether the tokens are still those of the sign-in `number`, or again of its `account` (``XboxStore/account``).
    func belongs(_ number: Int, _ account: String?) -> Bool { number == signInNumber || account != nil && account == store.account }

    init(_ http: any XboxHttp, _ clock: any XboxClock, _ store: any XboxStore, _ log: XboxLog) {
        (self.http, self.clock, self.store, self.log) = (http, clock, store, log)
        signIn = Mutex(SignIn(refresh: store.refreshToken))
    }

    /// Never waits for a call that runs.
    var signedIn: Bool { signIn.withLock { $0.refresh != nil } }

    /// Takes the tokens of a finished sign-in. Nothing of the account before stays, also when the new one brings no refresh token.
    func signIn(_ token: XboxAccessToken) {
        log.hide(token.access, token.refresh)
        signIn.withLock {
            $0.end(store)
            $0.access = token
            $0.keep(token.refresh, store)
        }
    }

    /// Forgets the sign-in, here and on the device, at once: the app may be closed at any moment, and a login that runs takes several requests. The
    /// returned function takes it back, unless someone has signed in since.
    @discardableResult
    func signOut() -> @Sendable () -> Void {
        let gone = signIn.withLock { signIn in
            defer { signIn.end(store) }
            return signIn.refresh
        }
        return { [self] in signIn.withLock { if $0.refresh == nil { $0.keep(gone, store) } } }
    }

    /// One call at a time; `body` gets the number of the sign-in it is for.
    private func call<T>(_ body: (_ number: Int) throws(XboxException) -> T) throws(XboxException) -> T {
        try calls.locked { () throws(XboxException) in try body(signInNumber) }
    }

    /// Changes what is kept of the sign-in `number`. An answer that comes after its end leaves nothing behind.
    private func keep(_ number: Int, _ step: String, _ change: (inout SignIn) -> Void) throws(XboxException) {
        let there = signIn.withLock { signIn in
            guard signIn.number == number else { return false }
            change(&signIn)
            return true
        }
        if !there { throw XboxException(.signedOut, step) }
    }

    /// A Microsoft access token, renewed when it has under a minute left or `anyway`.
    private func accessToken(_ number: Int, anyway: Bool = false) throws(XboxException) -> String {
        if !anyway, let access = signIn.withLock({ $0.access }), clock.now() + Self.marginMs < access.expiresAt { return access.access }
        let step = "token renewal"
        let asked = clock.now()
        let answer = try http.call(.form(step, XboxConstants.tokenURL, ["grant_type": "refresh_token", "client_id": XboxConstants.clientID,
                                                                        "refresh_token": keptToken(step), "scope": XboxConstants.scope]), log)
        if !answer.ok, errorCode(answer.body) == "invalid_grant" {
            // Microsoft no longer accepts the kept sign-in: it goes. Any other refusal keeps it
            log.line("\(step): HTTP \(answer.code) invalid_grant, signed out")
            try keep(number, step) { $0.end(store) }
            throw XboxException(.signedOut, step, answer.code, "invalid_grant")
        }
        _ = try answer.objectOrFail(step, log)
        guard let token = XboxSignIn.readToken(answer.body, asked) else { throw XboxException(.unreadable, step, answer.code) }
        log.hide(token.access, token.refresh)
        try keep(number, step) {
            $0.access = token
            $0.keep(token.refresh, store)
        }
        return token.access
    }

    private func keptToken(_ step: String) throws(XboxException) -> String {
        guard let refresh = signIn.withLock({ $0.refresh }) else { throw XboxException(.signedOut, step) }
        return refresh
    }

    private func liveToken(_ number: Int, _ party: String, anyway: Bool = false) throws(XboxException) -> XboxLiveToken {
        func user(_ ticket: String) throws(XboxException) -> HttpsAnswer {
            try http.call(.json("user token", XboxConstants.userTokenURL, Self.contract, [
                "RelyingParty": "http://auth.xboxlive.com", "TokenType": "JWT",
                "Properties": ["AuthMethod": "RPS", "SiteName": "user.auth.xboxlive.com", "RpsTicket": .text("d=\(ticket)")]]), log)
        }

        var answer = try user(accessToken(number, anyway: anyway))
        if answer.code == 401, !anyway { answer = try user(accessToken(number, anyway: true)) }
        let user = try readLiveToken(number, answer.objectOrFail("user token", log), "user token")
        let step = switch party {
        case XboxConstants.streamingParty: "streaming token"
        case XboxConstants.webParty: "web token"
        default: "store token"
        }
        return try readLiveToken(number, http.call(.json(step, XboxConstants.xstsURL, Self.contract, [
            "RelyingParty": .text(party), "TokenType": "JWT",
            "Properties": ["SandboxId": "RETAIL", "UserTokens": [.text(user.token)]]]), log).objectOrFail(step, log), step)
    }

    /// Learns which account this is, when that is not known yet (``XboxStore/account``).
    func learnAccount() throws(XboxException) { if store.account == nil { _ = try web() } }

    private func readLiveToken(_ number: Int, _ o: JsonObject, _ step: String) throws(XboxException) -> XboxLiveToken {
        let claims = o.child("DisplayClaims")?.children("xui").first
        let account = claims?.text("xid").map { id in
            SHA256.hash(data: Data("delos-xbox-\(id)".utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        }
        try keep(number, step) { _ in if let account { store.account = account } }
        // The names of the account come with the claims: kept out of the log
        log.hide(o.text("Token"), claims?.text("uhs"), claims?.text("gtg"), claims?.text("xid"))
        guard let token = o.text("Token") else { throw XboxException(.unreadable, step) }
        return XboxLiveToken(token: token, userHash: claims?.text("uhs") ?? "", gamertag: claims?.text("gtg"))
    }

    /// The grant of `offering`, renewed when it has under a minute left or `anyway` (a region host refused it). Each login stands alone (2.4).
    func streaming(_ offering: XboxOffering = .home, anyway: Bool = false) throws(XboxException) -> XboxGrant {
        try call { number throws(XboxException) in
            if !anyway, let grant = signIn.withLock({ $0.grants[offering] }), clock.now() + Self.marginMs < grant.expiresAt { return grant }
            let step = offering.loginStep
            let token = try liveToken(number, XboxConstants.streamingParty).token
            let asked = clock.now()
            let o = try http.call(.json(step, offering.loginURL, ["x-gssv-client": XboxConstants.streamingClient],
                                        ["token": .text(token), "offeringId": .text(offering.id)]), log).objectOrFail(step, log)
            guard let fresh = Self.readGrant(o, asked) else { throw XboxException(.unreadable, step, nil, "no_token_or_region") }
            log.hide(fresh.token)
            try keep(number, step) { $0.grants[offering] = fresh }
            return fresh
        }
    }

    /// The account's name on XBOX, which the web party's token states; nil when it does not.
    func gamertag() throws(XboxException) -> String? { try web().gamertag }

    /// A token for XBOX's web API; `anyway`: from a renewed sign-in, after the API refused the one before.
    func web(anyway: Bool = false) throws(XboxException) -> XboxLiveToken {
        try call { number throws(XboxException) in try liveToken(number, XboxConstants.webParty, anyway: anyway) }
    }

    #if DELOS_XBOX_CLOUD
    /// A token for the Store's services.
    func storeToken() throws(XboxException) -> XboxLiveToken {
        try call { number throws(XboxException) in try liveToken(number, XboxConstants.storeParty) }
    }
    #endif

    /// The region of `offering` that plays: the chosen one, else the service's default.
    func region(_ offering: XboxOffering) throws(XboxException) -> XboxRegion { XboxRegions.of(try streaming(offering).regions, store.server, clock.now()) }

    /// The service's own region of `offering`: the lists are the same everywhere, and a chosen region that refuses must not take them away.
    func home(_ offering: XboxOffering) throws(XboxException) -> XboxRegion { XboxRegions.home(try streaming(offering).regions) }

    func refuse(_ region: XboxRegion) { XboxRegions.refuse(region, clock.now()) }

    /// A transfer token for one connection (2.2, step 6); a new refresh token in the answer replaces the kept one.
    func transferToken() throws(XboxException) -> String {
        try call { number throws(XboxException) in
            let step = "transfer token"
            let asked = clock.now()
            let answer = try http.call(.form(step, XboxConstants.transferTokenURL, ["client_id": XboxConstants.clientID, "grant_type": "refresh_token",
                                                                                   "refresh_token": keptToken(step), "scope": XboxConstants.transferScope]), log)
            // A refusal for this one purpose does not say that the sign-in is over: the next renewal tells
            _ = try answer.objectOrFail(step, log)
            guard let token = XboxSignIn.readToken(answer.body, asked) else { throw XboxException(.unreadable, step, answer.code) }
            log.hide(token.access, token.refresh)
            try keep(number, step) { $0.keep(token.refresh, store) }
            return token.access
        }
    }

    private static let marginMs: Int64 = 60_000
    private static let contract = ["x-xbl-contract-version": "1"]

    /// Reads a streaming login (2.4); nil without a token or a region.
    static func readGrant(_ o: JsonObject, _ askedAt: Int64) -> XboxGrant? {
        let settings = o.child("offeringSettings")
        let regions = (settings?.children("regions") ?? []).compactMap { r -> XboxRegion? in
            // The token goes to this address: nothing but the service's own hosts
            guard var base = r.text("baseUri") else { return nil }
            while base.hasSuffix("/") { base.removeLast() }
            guard isServiceHost(base) else { return nil }
            return XboxRegion(name: r.text("name") ?? "", base: base, isDefault: r.flag("isDefault"),
                              testHost: r.text("networkTestHostname").flatMap { isHostName($0) ? $0 : nil })
        }
        guard !regions.isEmpty, let token = o.text("gsToken") else { return nil }
        return XboxGrant(token: token, expiresAt: askedAt + (o.long("durationInSeconds") ?? 14_400) * 1000, regions: regions, market: o.text("market"),
                         mayChooseRegion: settings?.flag("allowRegionSelection") == true)
    }

    /// A name in the public DNS: no address, no port.
    private static func isHostName(_ text: String) -> Bool {
        text.range(of: #"^([A-Za-z0-9-]{1,63}\.)+[A-Za-z]{2,}$"#, options: .regularExpression) != nil
    }

    /// Whether `address` is an HTTPS address of the streaming service.
    static func isServiceHost(_ address: String) -> Bool {
        guard let url = URLComponents(string: address) else { return false }
        return url.scheme == "https" && url.user == nil && url.password == nil && url.host?.hasSuffix(".xboxlive.com") == true
    }
}
#endif
