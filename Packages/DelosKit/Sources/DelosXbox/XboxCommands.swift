#if DELOS_XBOX
import Foundation

/// Commands to a console of the account over XBOX's web API (4.2; XboxCommands.kt), without a session. Blocking.
struct XboxCommands: Sendable {
    let http: any XboxHttp
    let tokens: XboxTokens
    let log: XboxLog
    let uuid: @Sendable () -> String

    static let step = "turn off"

    /// Turns the console `id` off, which with its power mode Sleep puts it to sleep. Returns when the service accepted it, else throws. The log
    /// gets the status and the names, numbers and codes of the answer.
    func turnOff(_ id: String) throws(XboxException) {
        log.hide(id)
        let body: JsonObject = ["destination": "Xbox", "type": "Power", "command": "TurnOff", "sessionId": .text(uuid()), "sourceId": "com.microsoft.smartglass",
                                "parameters": [], "linkedXboxId": .text(id)]
        func ask(anyway: Bool) throws(XboxException) -> HttpsAnswer {
            var headers = XboxConstants.commandHeaders
            headers["Authorization"] = try tokens.web(anyway: anyway).authorization
            headers["Accept"] = XboxRequest.json
            return try http.call(.json(Self.step, XboxConstants.commandsURL, headers, body), log)
        }

        var answer = try ask(anyway: false)
        if answer.code == 401 {
            log.line("\(Self.step): HTTP 401, renewing the token once")
            answer = try ask(anyway: true)
        }
        if !answer.ok { _ = try answer.objectOrFail(Self.step, log) }
        // The answer to a command that was taken may be empty; one with a text may still say that the command was not
        let o = parseObject(answer.body)
        log.line("\(Self.step): HTTP \(answer.code) \(o.map { XboxLog.fields($0) } ?? "")")
        if let status = o?.child("status")?.text("errorCode"), status.caseInsensitiveCompare("OK") != .orderedSame {
            throw XboxException(.refused, Self.step, answer.code, XboxLog.code(status))
        }
    }
}
#endif
