#if DELOS_XBOX
/// Why a step failed, as far as the player (or the next step) needs to know (2.3, 5.5). The raw value is its name in the log.
package enum XboxFailure: String, Error, Sendable, CaseIterable {
    case noNetwork = "NO_NETWORK"
    case serviceDown = "SERVICE_DOWN"
    case signedOut = "SIGNED_OUT"
    case codeExpired = "CODE_EXPIRED"
    case declined = "DECLINED"
    case refused = "REFUSED"
    case unreadable = "UNREADABLE"
    case cannotStart = "CANNOT_START"
    case consoleBusy = "CONSOLE_BUSY"
    case consoleOffline = "CONSOLE_OFFLINE"
    case remoteFeaturesOff = "REMOTE_FEATURES_OFF"
    case consoleServiceFailed = "CONSOLE_SERVICE_FAILED"
    case sessionGone = "SESSION_GONE"
    case timedOut = "TIMED_OUT"
    case noPath = "NO_PATH"
    case notSecured = "NOT_SECURED"
    case connectionLost = "CONNECTION_LOST"
    case endedByService = "ENDED_BY_SERVICE"
    case decoder = "DECODER"
    case transport = "TRANSPORT"
    case cancelled = "CANCELLED"

    /// What the report of a first connection says. The interface has texts of its own, in the player's language.
    var sentence: String {
        switch self {
        case .noNetwork: "The service could not be reached. Check the internet connection and try again."
        case .serviceDown: "The service answers with an error on its side. Try again later."
        case .signedOut: "The sign-in is no longer valid. Sign in again."
        case .codeExpired: "The code expired before it was used. Ask for a new one."
        case .declined: "The sign-in was refused on the sign-in page."
        case .refused: "The service refused this step."
        case .unreadable: "The service gave an answer DELOS does not understand."
        case .cannotStart: "The console cannot be started for this account."
        case .consoleBusy: "The console did not accept the request. It may still be waking up."
        case .consoleOffline: "The console is not connected to the XBOX service."
        case .remoteFeaturesOff: "Remote features are turned off in the console's settings."
        case .consoleServiceFailed: "The console's streaming service failed. Restart the console."
        case .sessionGone: "The session ended on the service's side."
        case .timedOut: "The console took too long to answer."
        case .noPath: "No network path to the console was found."
        case .notSecured: "The console was found, but the secured connection was not finished."
        case .connectionLost: "The connection to the console broke."
        case .endedByService: "The service ended the stream."
        case .decoder: "This device's video decoder could not be started."
        case .transport: "The connection part of DELOS could not be started on this device."
        case .cancelled: "Stopped."
        }
    }
}

/// The step `step` failed: with the HTTP `status` and the service's error `code` when it gave them. The message holds nothing else.
package struct XboxException: Error, Equatable, CustomStringConvertible {
    package let failure: XboxFailure
    package let step: String
    package let status: Int?
    package let code: String?

    package init(_ failure: XboxFailure, _ step: String, _ status: Int? = nil, _ code: String? = nil) {
        (self.failure, self.step, self.status, self.code) = (failure, step, status, code)
    }

    package var description: String { [step, failure.rawValue, status.map { "HTTP \($0)" }, code].compactMap(\.self).joined(separator: " · ") }

    /// The player quit the game in XBOX's own menu (seen 2026-12-28): the stream's normal end, not a failure.
    package var quitByPlayer: Bool { failure == .endedByService && code == "KickForStopCommand" }
}
#endif
