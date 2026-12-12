import DelosCore
import Foundation

/// A blocking HTTP call (OkHttp's `execute` of DELOS for Android): the status and the body; throws ``PSRemoteError/io(_:)``
/// when no answer came. Tests answer in place.
protocol PSNHTTP: Sendable {
    func execute(_ request: URLRequest) throws -> (status: Int, body: Data)
}

/// URLSession with OkHttp's 15 s call time-out; the calling thread waits (never the main thread or a Swift task's thread:
/// internet play runs its steps on its own thread).
struct PSNURLSessionHTTP: PSNHTTP {
    static let shared = PSNURLSessionHTTP()
    private let session: URLSession

    init(timeout: TimeInterval = 15) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        session = URLSession(configuration: configuration)
    }

    func execute(_ request: URLRequest) throws -> (status: Int, body: Data) {
        final class Box: @unchecked Sendable { var result: Result<(Int, Data), any Error> = .failure(PSRemoteError.io("no answer")) }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, error in
            if let response = response as? HTTPURLResponse { box.result = .success((response.statusCode, data ?? Data())) }
            else { box.result = .failure(PSRemoteError.io((error as? URLError).map { "URLError \($0.code.rawValue)" } ?? "no HTTP answer")) }
            done.signal()
        }.resume()
        done.wait()
        let (status, body) = try box.result.get()
        return (status, body)
    }
}

/// The PSN tokens of internet play (9.2), bound to the client [duid] they were signed in with, for the PSN user [account].
/// Credentials: never logged, sealed at rest (``PSNTokenStore``).
public struct PSNTokens: Sendable, Equatable, Codable {
    /// A connection refreshes a token that would expire within this time.
    public static let refreshMarginMs: Int64 = 5 * 60_000

    let access: String
    let refresh: String
    let expiresAtMs: Int64
    let duid: String
    var account = ""

    /// Whether the access token is still good for [marginMs] from [nowMs].
    func fresh(nowMs: Int64 = PSNClock.nowMs(), marginMs: Int64 = refreshMarginMs) -> Bool { nowMs + marginMs < expiresAtMs }
}

/// Wall-clock milliseconds (System.currentTimeMillis).
enum PSNClock {
    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// Sign-in with a duid and token refresh (9.2). Blocking network calls.
public enum PSNAuth {
    private static let duidPrefix = "0000000700410080"

    /// A client duid: the fixed prefix, then 16 random bytes as 32 lower-case hex digits (48 characters).
    public static func newDUID(random: [UInt8] = SecureRandom.bytes(16)) -> String {
        duidPrefix + random.map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a token answer; [previousRefresh] stays when the answer has no new refresh token.
    static func parse(_ body: Data, duid: String, requestedAtMs: Int64, previousRefresh: String? = nil) throws -> PSNTokens {
        guard let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { throw PSRemoteError.failed("PSN token: unreadable answer") }
        guard let access = o["access_token"] as? String else { throw PSRemoteError.failed("PSN token: no access token") }
        guard let refresh = o["refresh_token"] as? String ?? previousRefresh else { throw PSRemoteError.failed("PSN token: no refresh token") }
        let expires = (o["expires_in"] as? NSNumber)?.int64Value ?? 3600
        return PSNTokens(access: access, refresh: refresh, expiresAtMs: requestedAtMs + expires * 1000, duid: duid)
    }

    /// The token endpoint's answer to [form], and when it was asked; ``PSRemoteError/signInNeeded(_:)`` when PSN refuses it.
    private static func token(_ form: [(String, String)], http: any PSNHTTP, base: String) throws -> (Data, Int64) {
        let at = PSNClock.nowMs()
        let (status, body) = try http.execute(PSAccount.tokenRequest(form: form, base: base))
        if status == 400 || status == 401 { throw PSRemoteError.signInNeeded("PSN token: HTTP \(status)") }
        guard (200..<300).contains(status) else { throw PSRemoteError.failed("PSN token: HTTP \(status)", httpStatus: status) }
        return (body, at)
    }

    /// The sign-in's code (from an authorize URL made with [duid]) → the tokens of internet play and the 8-byte account id.
    /// The tokens are nil when PSN's answer cannot keep a sign-in (no refresh token): the account id, which pairing needs,
    /// still comes back.
    static func exchange(code: String, duid: String, http: any PSNHTTP = PSNURLSessionHTTP.shared,
                         base: String = PSAccount.base) throws -> (tokens: PSNTokens?, accountID: [UInt8]) {
        let (body, at) = try token([("grant_type", "authorization_code"), ("code", code), ("scope", PSAccount.scope),
                                    ("redirect_uri", PSAccount.redirect)], http: http, base: base)
        guard let access = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["access_token"] as? String else {
            throw PSRemoteError.failed("PSN token: no access token")
        }
        let (status, answer) = try http.execute(PSAccount.userRequest(token: access, base: base))
        guard (200..<300).contains(status) else { throw PSRemoteError.failed("PSN user: HTTP \(status)") }
        guard let userID = PSJSON.string(((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])?["user_id"]) else {
            throw PSRemoteError.failed("PSN user: no user id")
        }
        var tokens = try? parse(body, duid: duid, requestedAtMs: at)
        tokens?.account = userID
        return (tokens, try PSAccountID.fromUserID(userID))
    }

    /// New tokens from [tokens]' refresh token, for the same account; ``PSRemoteError/signInNeeded(_:)`` when PSN refuses it.
    static func refresh(_ tokens: PSNTokens, http: any PSNHTTP = PSNURLSessionHTTP.shared, base: String = PSAccount.base) throws -> PSNTokens {
        let (body, at) = try token([("grant_type", "refresh_token"), ("refresh_token", tokens.refresh), ("scope", PSAccount.scope),
                                    ("redirect_uri", PSAccount.redirect)], http: http, base: base)
        var renewed = try parse(body, duid: tokens.duid, requestedAtMs: at, previousRefresh: tokens.refresh)
        renewed.account = tokens.account
        return renewed
    }

    /// The sign-in's code → the account id for pairing and, when PSN gives a sign-in that can be kept, the tokens of internet
    /// play (``PSNTokenStore``). Off the caller's thread.
    public static func signIn(code: String, duid: String) async throws -> (tokens: PSNTokens?, accountID: [UInt8]) {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try exchange(code: code, duid: duid) })
            }
        }
    }
}
