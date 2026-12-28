#if DELOS_XBOX
import Foundation

/// A code the player enters on Microsoft's page `page`; `qr` is the address that already holds it. Never logged.
package struct XboxDeviceCode: Equatable, Sendable {
    let deviceCode: String
    package let userCode: String
    package let page: String
    package let qr: String
    let expiresAt: Int64
    let intervalMs: Int64
}

/// Microsoft's tokens. Credentials: never logged, only `refresh` is kept (in the Keychain). `expiresAt` is on the ``XboxClock``.
struct XboxAccessToken: Sendable {
    let access: String
    let refresh: String?
    let expiresAt: Int64
}

/// What one poll of the token endpoint said (2.2, "Step 2, poll results").
enum XboxPoll: Sendable {
    case pending
    case slowDown
    case done(XboxAccessToken)
    case failed(XboxFailure, status: Int, code: String?)
}

/// The device-code sign-in (2.2, steps 1 and 2; XboxSignIn.kt): the player approves on any device, DELOS never sees the password. Blocking.
struct XboxSignIn: Sendable {
    let http: any XboxHttp
    let clock: any XboxClock
    let log: XboxLog

    /// Asks for a new code.
    func start() throws(XboxException) -> XboxDeviceCode {
        let step = "sign-in code"
        let asked = clock.now()
        let answer = try http.call(.form(step, XboxConstants.deviceCodeURL, ["client_id": XboxConstants.clientID, "scope": XboxConstants.scope]), log)
        guard let code = Self.readDeviceCode(try answer.objectOrFail(step, log), asked) else { throw XboxException(.unreadable, step, answer.code) }
        log.hide(code.deviceCode, code.userCode, code.userCode.filter { $0.isLetter || $0.isNumber }, code.qr)
        return code
    }

    /// Waits until the player approved `code`; fails when he refused, or the code expired. A missed poll (no network for a while) is no failure.
    func await(_ code: XboxDeviceCode) throws(XboxException) -> XboxAccessToken {
        var interval = code.intervalMs
        while true {
            try clock.sleep(interval)
            let asked = clock.now()
            if asked >= code.expiresAt { throw XboxException(.codeExpired, Self.step) }
            let answer: HttpsAnswer
            do {
                answer = try http.call(.form(Self.step, XboxConstants.tokenURL, ["grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                                                                                 "client_id": XboxConstants.clientID, "device_code": code.deviceCode]), log)
            } catch {
                if error.failure == .noNetwork || error.failure == .serviceDown { continue }
                throw error
            }
            switch Self.readPoll(answer, asked) {
            case .pending: break
            case .slowDown: interval += 5_000
            case .done(let token):
                log.hide(token.access, token.refresh)
                log.line("\(Self.step): approved")
                return token
            case .failed(let failure, let status, let code):
                log.line("\(Self.step): HTTP \(status) \(code ?? "unknown error")")
                throw XboxException(failure, Self.step, status, code)
            }
        }
    }

    private static let step = "sign-in"

    static func readDeviceCode(_ o: JsonObject, _ askedAt: Int64) -> XboxDeviceCode? {
        guard let user = o.text("user_code"), let page = o.text("verification_uri"), let device = o.text("device_code") else { return nil }
        let qr = o.text("verification_uri_complete") ?? "\(page)?otc=\(XboxRequest.encoded(user.filter { $0 != "-" && !$0.isWhitespace }))"
        return XboxDeviceCode(deviceCode: device, userCode: user, page: page, qr: qr, expiresAt: askedAt + (o.long("expires_in") ?? 900) * 1000,
                              intervalMs: max(1, o.long("interval") ?? 5) * 1000)
    }

    /// Reads a token answer; `askedAt` is when it was asked for. Nil when it holds no access token.
    static func readToken(_ body: String, _ askedAt: Int64) -> XboxAccessToken? {
        guard let o = parseObject(body), let access = o.text("access_token") else { return nil }
        return XboxAccessToken(access: access, refresh: o.text("refresh_token"), expiresAt: askedAt + (o.long("expires_in") ?? 3600) * 1000)
    }

    static func readPoll(_ answer: HttpsAnswer, _ askedAt: Int64) -> XboxPoll {
        if answer.ok { return readToken(answer.body, askedAt).map(XboxPoll.done) ?? .failed(.unreadable, status: answer.code, code: nil) }
        let code = errorCode(answer.body)
        return switch code {
        case "authorization_pending": .pending
        case "slow_down": .slowDown
        case "expired_token", "bad_verification_code": .failed(.codeExpired, status: answer.code, code: code)
        case "authorization_declined": .failed(.declined, status: answer.code, code: code)
        default: .failed(.refused, status: answer.code, code: code)
        }
    }
}
#endif
