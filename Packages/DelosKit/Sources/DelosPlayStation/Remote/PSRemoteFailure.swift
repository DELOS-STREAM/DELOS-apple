import Foundation

/// What a step of internet play threw (the exceptions of DELOS for Android's ps/remote): the message is the detail for the log.
public enum PSRemoteError: Error, Sendable, CustomStringConvertible {
    /// PsException: [httpStatus] when PSN answered with an HTTP error.
    case failed(String, httpStatus: Int? = nil)
    /// PsnSignInNeeded: PSN refused the token; signing in again is needed (9.12).
    case signInNeeded(String)
    /// PsnTimeout: a wait for a PSN notification or a console message ran out of time.
    case timeout(String)
    /// PsRemoteException: a step failed for a reason the player reads.
    case remote(PSRemoteFailure, String)
    /// IOException: the network call or socket itself failed (no route, time-out, TLS, closed).
    case io(String)

    public var description: String {
        switch self {
        case .failed(let m, _), .signInNeeded(let m), .timeout(let m), .remote(_, let m), .io(let m): m
        }
    }

    /// The HTTP status PSN answered with, if any (PsException.httpStatus).
    var httpStatus: Int? { if case .failed(_, let status) = self { status } else { nil } }
}

/// Why internet play stopped, in words a player understands (the failure screen); the technical detail stays in the log
/// (PsRemoteFailure of DELOS for Android). The NAT cases are told apart: a network that blocks the connection, one whose
/// router the console cannot answer through, and one without IPv4.
public enum PSRemoteFailure: String, Sendable, CaseIterable {
    /// PSN refused the kept sign-in: internet play is off until it is turned on again.
    case signIn
    /// PSN did not answer, or not as expected.
    case psnUnreachable
    /// No console of the PSN account with Remote Play on matches the paired one.
    case noConsole
    /// The console did not join PSN's session: switched off (not in rest mode), offline, or Remote Play turned off.
    case consoleSilent
    /// No address of the console answered the checks: the two networks cannot reach each other directly.
    case nat
    /// No STUN server answered: this network blocks the UDP the connection needs.
    case udpBlocked
    /// This network has no IPv4, which the console's connection needs.
    case noIPv4
    /// The console refused the registration made for this connection.
    case registration
    /// Anything else: the connection broke off.
    case other

    /// The localized text's key (`ps_remote_reason_*` of DELOS for Android).
    public var textKey: String {
        switch self {
        case .signIn: "ps_remote_reason_sign_in"
        case .psnUnreachable: "ps_remote_reason_psn"
        case .noConsole: "ps_remote_reason_no_console"
        case .consoleSilent: "ps_remote_reason_console"
        case .nat: "ps_remote_reason_nat"
        case .udpBlocked: "ps_remote_reason_udp"
        case .noIPv4: "ps_remote_reason_ipv4"
        case .registration: "ps_remote_reason_registration"
        case .other: "ps_remote_reason_other"
        }
    }

    /// The reason [error] stands for.
    public static func of(_ error: any Error) -> PSRemoteFailure {
        switch error {
        case PSRemoteError.remote(let failure, _): failure
        case PSRemoteError.signInNeeded: .signIn
        // A wait for PSN (or the console through it) ran out
        case PSRemoteError.timeout: .psnUnreachable
        // URLSession's failures (no route, time-out, TLS) and PSN's HTTP errors
        case PSRemoteError.io: .psnUnreachable
        case is URLError: .psnUnreachable
        case PSRemoteError.failed(_, let status): status != nil ? .psnUnreachable : .other
        default: .other
        }
    }
}

/// The steps of an internet connection (PsRemoteStep of DELOS for Android): [textKey] names the step on the failure screen,
/// [stage] is the stage name the loader tells a funny line for ("ps internet hole" covers both holes, so their lines take
/// turns).
public enum PSRemoteStep: String, Sendable, CaseIterable {
    case signIn, find, session, nat, wake, ctrlHole, register, ctrl, dataHole, `switch`

    public var textKey: String {
        switch self {
        case .signIn: "ps_remote_step_sign_in"
        case .find: "ps_remote_step_find"
        case .session: "ps_remote_step_session"
        case .nat: "ps_remote_step_nat"
        case .wake: "ps_remote_step_wake"
        case .ctrlHole: "ps_remote_step_ctrl_hole"
        case .register: "ps_remote_step_register"
        case .ctrl: "ps_remote_step_ctrl"
        case .dataHole: "ps_remote_step_data_hole"
        case .switch: "ps_remote_step_switch"
        }
    }

    public var stage: String {
        switch self {
        case .signIn: "ps internet sign-in"
        case .find: "ps internet find"
        case .session: "ps internet session"
        case .nat: "ps internet nat"
        case .wake: "ps internet wake"
        case .ctrlHole: "ps internet hole (control)"
        case .register: "ps internet registration"
        case .ctrl: "ps internet ctrl"
        case .dataHole: "ps internet hole (stream)"
        case .switch: "ps internet switch"
        }
    }
}
