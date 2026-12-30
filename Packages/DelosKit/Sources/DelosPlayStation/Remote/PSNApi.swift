import Foundation

/// A console of the PSN account (9.3).
struct PSNConsole: Sendable, Equatable {
    let duid: String
    let name: String
    let remotePlay: Bool
}

/// The PSN calls of internet play (9.3, 9.5, 9.6, 9.12; PsnApi of DELOS for Android). Every call asks [token] for the access
/// token, so a call long after the start (leaving the session after an hour's stream) uses a refreshed one, not the one the
/// session began with. Blocking.
final class PSNApi: Sendable {
    static let base = "https://web.np.playstation.com"
    static let pushServerURL = "https://mobile-pushcl.np.communication.playstation.net/np/serveraddr?version=2.1&fields=keepAliveStatus&keepAliveStatusType=3"

    let token: @Sendable () throws -> String
    private let http: any PSNHTTP
    private let base: String

    init(token: @escaping @Sendable () throws -> String, http: any PSNHTTP = PSNURLSessionHTTP.shared, base: String = PSNApi.base) {
        self.token = token
        self.http = http
        self.base = base
    }

    private func call(_ url: String, method: String = "GET", json: String? = nil, headers: [(String, String)] = [],
                      what: String) throws -> Any? {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let json {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(json.utf8)
        }
        request.setValue("Bearer \(try token())", forHTTPHeaderField: "Authorization")
        let (status, body) = try http.execute(request)
        if status == 401 { throw PSRemoteError.signInNeeded("\(what): HTTP 401") }
        guard (200..<300).contains(status) else { throw PSRemoteError.failed("\(what): HTTP \(status)", httpStatus: status) }
        guard !body.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) else { return nil }
        return try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed])
    }

    /// The account's PS5 consoles (9.3).
    func consoles() throws -> [PSNConsole] {
        Self.parseConsoles(try call("\(base)/api/cloudAssistedNavigation/v2/users/me/clients?platform=PS5&includeFields=device&limit=10&offset=0",
                                    headers: [("Accept-Language", "jp")], what: "PSN consoles"))
    }

    /// Creates the remote play session (9.5); returns its id and our numeric account id.
    func createSession(pushContextID: String) throws -> (sessionID: String, accountID: String) {
        guard let s = Self.parseSession(try call("\(base)/api/sessionManager/v1/remotePlaySessions", method: "POST",
                                                 json: Self.createSessionBody(pushContextID), what: "PSN session")) else {
            throw PSRemoteError.failed("PSN session: no session id")
        }
        return s
    }

    /// The start command for a PS5 (9.5): wakes the console and asks it to join [sessionID].
    func startPS5(consoleDUID: String, accountID: String, sessionID: String, data1: [UInt8], data2: [UInt8]) throws {
        _ = try call("\(base)/api/cloudAssistedNavigation/v2/users/me/commands", method: "POST",
                     json: Self.startBody(consoleDUID: consoleDUID, accountID: accountID, sessionID: sessionID, data1: data1, data2: data2),
                     headers: [("User-Agent", "RpNetHttpUtilImpl")], what: "PSN start")
    }

    /// Sends a session message to the console (9.6).
    func sendMessage(sessionID: String, accountID: String, consoleDUID: String, message: PSNSessionMessage) throws {
        _ = try call("\(base)/api/sessionManager/v1/remotePlaySessions/\(sessionID)/sessionMessage", method: "POST",
                     json: Self.messageBody(accountID: accountID, consoleDUID: consoleDUID, message: message), what: "PSN message")
    }

    /// Leaves the session (9.12).
    func leave(_ sessionID: String) throws {
        _ = try call("\(base)/api/sessionManager/v1/remotePlaySessions/\(sessionID)/members/me", method: "DELETE", what: "PSN leave")
    }

    /// The push server's host name (9.4 step 1).
    func pushServer(url: String = PSNApi.pushServerURL) throws -> String {
        guard let fqdn = (try call(url, what: "PSN push server") as? [String: Any])?["fqdn"] as? String else {
            throw PSRemoteError.failed("PSN push server: no fqdn")
        }
        guard Self.isPushHost(fqdn) else { throw PSRemoteError.failed("PSN push server: not Sony's") }
        return fqdn
    }

    /// Whether the access token may go to `host`: a plain name under Sony's domain (`44-234-166-159-pushcl.np.communication.playstation.net`).
    static func isPushHost(_ host: String) -> Bool {
        host.allSatisfy(\.isASCII) && host.lowercased().wholeMatch(of: /(?:[a-z0-9-]+\.)+playstation\.net/) != nil
    }

    static func parseConsoles(_ o: Any?) -> [PSNConsole] {
        guard let clients = (o as? [String: Any])?["clients"] as? [Any] else { return [] }
        return clients.compactMap { e in
            guard let c = e as? [String: Any], let duid = PSJSON.string(c["duid"]) else { return nil }
            let device = c["device"] as? [String: Any]
            let features = (device?["enabledFeatures"] as? [Any])?.compactMap { $0 as? String } ?? []
            return PSNConsole(duid: duid.lowercased(), name: device?["name"] as? String ?? "", remotePlay: features.contains("remotePlay"))
        }
    }

    static func createSessionBody(_ pushContextID: String) -> String {
        PSJSON.object([("remotePlaySessions", .array([.object([("members", .array([.object([
            ("accountId", .string("me")), ("deviceUniqueId", .string("me")), ("platform", .string("me")),
            ("pushContexts", .array([.object([("pushContextId", .string(pushContextID))])])),
        ])]))])]))]).text
    }

    /// Session id and account id (number or string in the answer: both accepted, 9.5).
    static func parseSession(_ o: Any?) -> (sessionID: String, accountID: String)? {
        guard let s = ((o as? [String: Any])?["remotePlaySessions"] as? [Any])?.first as? [String: Any],
              let id = s["sessionId"] as? String,
              let member = (s["members"] as? [Any])?.first as? [String: Any],
              let account = PSJSON.string(member["accountId"]),
              !account.isEmpty, account.allSatisfy(\.isASCIIDigit) else { return nil }
        return (id, account)
    }

    static func startBody(consoleDUID: String, accountID: String, sessionID: String, data1: [UInt8], data2: [UInt8]) -> String {
        precondition(!accountID.isEmpty && accountID.allSatisfy(\.isASCIIDigit))
        // The account id is a number in initialParams; written as the digits PSN gave, never through a double
        let initial = PSJSON.object([
            ("accountId", .number(accountID)), ("roomId", .int(0)), ("sessionId", .string(sessionID)), ("clientType", .string("Windows")),
            ("data1", .string(Data(data1).base64EncodedString())), ("data2", .string(Data(data2).base64EncodedString())),
        ]).text
        return PSJSON.object([("commandDetail", .object([
            ("commandType", .string("remotePlay")), ("duid", .string(consoleDUID.lowercased())), ("messageDestination", .string("SQS")),
            ("parameters", .object([("initialParams", .string(initial))])), ("platform", .string("PS5")),
        ]))]).text
    }

    static func messageBody(accountID: String, consoleDUID: String, message: PSNSessionMessage) -> String {
        PSJSON.object([
            ("channel", .string("remote_play:1")), ("payload", .string(PSNSessionMessage.payload(message))),
            ("to", .array([.object([("accountId", .string(accountID)), ("deviceUniqueId", .string(consoleDUID.lowercased())),
                                    ("platform", .string("PS5"))])])),
        ]).text
    }

    /// customData1 (9.5): base64 of base64 text; the first 16 bytes of the inner value.
    static func customData1(_ text: String) -> [UInt8]? {
        guard let outer = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let inner = Data(base64Encoded: String(decoding: outer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              inner.count >= 16 else { return nil }
        return Array(inner.prefix(16))
    }
}

extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
