import Foundation

/// The PSN account id (3.1): the numeric user id as 8 bytes little-endian; shown and entered as base64.
public enum PSAccountID {
    public static func fromUserID(_ userID: String) throws -> [UInt8] {
        guard let value = UInt64(userID) else { throw PSControlError.invalidResponse("invalid PSN user id") }
        return (0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    public static func toBase64(_ id: [UInt8]) -> String { Data(id).base64EncodedString() }

    public static func fromBase64(_ text: String) -> [UInt8]? {
        guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), data.count == 8 else { return nil }
        return Array(data)
    }
}

/// The PSN sign-in that yields the account id (3.1): browser authorization code → token → user id → 8-byte account id.
/// No password ever reaches DELOS. The client id and secret are those of Sony's Remote Play app (owner decision 2026-11-21).
public actor PSAccount {
    private static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    private static let clientSecret = "mvaiZkRsAsI1IBkY"
    public static let redirect = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
    static let scope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"
    static let base = "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth"
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        session = URLSession(configuration: configuration)
    }

    /// The sign-in page to open; the browser ends at redirect with ?code=. A [duid] binds the tokens to this client for internet
    /// play (docs/research/ps-remote-play-internet.md of DELOS for Android, 9.2; ``PSNAuth/newDUID(random:)``).
    public static func authorizeURL(duid: String? = nil) -> URL {
        let fields = [
            ("service_entity", "urn:service-entity:psn"), ("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirect),
            ("scope", scope), ("request_locale", "en_US"), ("ui", "pr"), ("service_logo", "ps"), ("layout_type", "popup"),
            ("smcid", "remoteplay"), ("prompt", "always"), ("PlatformPrivacyWs1", "minimal")
        ] + (duid.map { [("duid", $0)] } ?? [])
        return URL(string: base + "/authorize?" + fields.map { $0 + "=" + encode($1) }.joined(separator: "&"))!
    }

    /// The code of a redirect URL, or nil when url is not the redirect.
    public static func codeFrom(url: String) -> String? {
        guard url.hasPrefix(redirect), let components = URLComponents(string: url) else { return nil }
        // URLDecoder on Android also translates a literal plus to a space.
        let query = components.percentEncodedQuery ?? ""
        for field in query.split(separator: "&") {
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2, pair[0] == "code", !pair[1].isEmpty {
                return pair[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            }
        }
        return nil
    }

    static func tokenRequest(code: String) -> URLRequest {
        tokenRequest(form: [("grant_type", "authorization_code"), ("code", code), ("scope", scope), ("redirect_uri", redirect)])
    }

    /// A POST of [form] to the token endpoint under [base] (the code, or a refresh token for internet play).
    static func tokenRequest(form: [(String, String)], base: String = base) -> URLRequest {
        var request = authorizedRequest(url: URL(string: base + "/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { encode($0) + "=" + encode($1) }.joined(separator: "&").utf8)
        return request
    }

    static func userRequest(token: String, base: String = base) -> URLRequest {
        authorizedRequest(url: URL(string: base + "/token/" + encode(token))!)
    }

    static func accessToken(from body: Data) throws -> String { try field("access_token", from: body, operation: "token") }

    static func accountID(from body: Data) throws -> [UInt8] {
        try PSAccountID.fromUserID(field("user_id", from: body, operation: "user"))
    }

    /// Code → access token → user id → 8-byte account id. Tokens remain in memory only.
    public func accountID(code: String) async throws -> [UInt8] {
        let token = try Self.accessToken(from: await perform(Self.tokenRequest(code: code), operation: "token"))
        return try Self.accountID(from: await perform(Self.userRequest(token: token), operation: "user"))
    }

    private func perform(_ request: URLRequest, operation: String) async throws -> Data {
        let (body, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw PSControlError.invalidResponse("PSN \(operation): no HTTP response") }
        guard (200..<300).contains(response.statusCode) else {
            throw PSControlError.refused("PSN \(operation)", status: response.statusCode, reason: nil)
        }
        return body
    }

    private static func authorizedRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        return request
    }

    private static func field(_ name: String, from body: Data, operation: String) throws -> String {
        let fields = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        if let value = fields?[name] as? String { return value }
        if let value = fields?[name] as? NSNumber { return value.stringValue }
        throw PSControlError.invalidResponse("PSN \(operation): no \(name)")
    }

    private static func encode(_ value: String) -> String {
        // java.net.URLEncoder's safe set, with %20 rather than + for spaces.
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._*"))!
    }
}
