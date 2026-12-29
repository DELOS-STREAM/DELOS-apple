#if DELOS_XBOX
import Foundation

/// Questions and commands to a console of the account over XBOX's web API (4.2; XboxCommands.kt), without a session. Each returns when the service
/// accepted it, else throws; none is repeated by itself but for a token that had to be renewed. The calls are those of the MIT-licensed
/// xbox-webapi-python (`smartglass`). Blocking.
struct XboxCommands: Sendable {
    let http: any XboxHttp
    let tokens: XboxTokens
    let log: XboxLog
    var uuid: @Sendable () -> String = { UUID().uuidString.lowercased() }

    static let turnOffStep = "turn off"
    static let openStep = "open on console"
    static let installedStep = "installed list"

    /// Turns the console `id` off, which with its power mode Sleep puts it to sleep.
    func turnOff(_ id: String) throws(XboxException) { _ = try command(Self.turnOffStep, id, "Power", "TurnOff", []) }

    /// Has the console `id` open the game `product`: one that is installed starts, for another one the console shows its page in the Store, where the
    /// player decides. `wanted` is asked right before the command goes out. The operation's id for its status, nil when the answer names none.
    @discardableResult
    func open(_ id: String, _ product: String, wanted: () -> Bool = { true }) throws(XboxException) -> String? {
        log.hide(product)
        return try command(Self.openStep, id, "Shell", "ActivateApplicationWithOneStoreProductId", [["oneStoreProductId": .text(product)]], wanted)?.text("opId")
    }

    #if DELOS_XBOX_CLOUD
    /// The product ids of the games that are installed on the console `id`, for every account on it.
    func games(_ id: String) throws(XboxException) -> Set<String> {
        log.hide(id)
        let step = Self.installedStep
        var url = URLComponents(string: XboxConstants.installedURL)!
        url.queryItems = [URLQueryItem(name: "deviceId", value: id)]
        guard let entries = try ask(step, { XboxRequest(step: step, method: "GET", url: url.string!, headers: XboxConstants.commandHeaders.merging($0) { $1 }) })?["result"]?.list
        else { throw XboxException(.unreadable, step, 200) }
        // isGame is in none of them (the owner's Series X, 2026-12-29); add-ons and apps have a type of their own
        let games = Set(entries.compactMap(\.object).filter { $0.text("contentType")?.lowercased() == "game" }.compactMap { $0.text("oneStoreProductId")?.uppercased() }.filter { !$0.isEmpty })
        log.line("\(step): \(entries.count) entries, \(games.count) games")
        return games
    }
    #endif

    private func command(_ step: String, _ id: String, _ type: String, _ command: String, _ parameters: [Json], _ wanted: () -> Bool = { true }) throws(XboxException) -> JsonObject? {
        log.hide(id)
        let body: JsonObject = ["destination": "Xbox", "type": .text(type), "command": .text(command), "sessionId": .text(uuid()), "sourceId": "com.microsoft.smartglass",
                                "parameters": .list(parameters), "linkedXboxId": .text(id)]
        return try ask(step) { headers throws(XboxException) in
            if !wanted() { throw XboxException(.cancelled, step) }
            return .json(step, XboxConstants.commandsURL, XboxConstants.commandHeaders.merging(headers) { $1 }, body)
        }
    }

    /// Sends the request of `step`, made with the headers of the sign-in. The log gets the status and the names, numbers and codes of the answer.
    private func ask(_ step: String, _ request: ([String: String]) throws(XboxException) -> XboxRequest) throws(XboxException) -> JsonObject? {
        func send(anyway: Bool) throws(XboxException) -> HttpsAnswer {
            try http.call(request(["Authorization": tokens.web(anyway: anyway).authorization, "Accept": XboxRequest.json]), log)
        }

        var answer = try send(anyway: false)
        if answer.code == 401 {
            log.line("\(step): HTTP 401, renewing the token once")
            answer = try send(anyway: true)
        }
        if !answer.ok { _ = try answer.objectOrFail(step, log) }
        // The answer to a command that was taken may be empty; one with a text may still say that the command was not
        var o = parseObject(answer.body)
        // It also describes the console: a name of one word would pass for a code
        o?["destination"] = nil
        log.hide(o?.text("opId"), o?.text("agentUserId"))
        log.line("\(step): HTTP \(answer.code) \(o.map { XboxLog.fields($0) } ?? "")")
        if let status = o?.child("status")?.text("errorCode"), status.caseInsensitiveCompare("OK") != .orderedSame {
            throw XboxException(.refused, step, answer.code, XboxLog.code(status))
        }
        return o
    }
}
#endif
