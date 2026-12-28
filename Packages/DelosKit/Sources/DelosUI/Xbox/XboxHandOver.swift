#if DELOS_XBOX
import DelosXbox
import SwiftUI

/// What starts a stream of the XBOX side: the application gives the real one.
@MainActor public protocol XboxLauncher {
    /// [target]: ``XboxTarget`` as a stream's route carries it; [name]: what the player calls it.
    func start(target: String, name: String)
}

extension EnvironmentValues {
    @Entry public var xboxLauncher: (any XboxLauncher)? = nil
}

/// Where the XBOX side hands over to what is built after it (`XboxHandOver.kt`). Everything that starts a console goes through ``play(_:_:_:_:_:)``,
/// everything that opens the cloud's library through ``openLibrary()``; nothing else knows that the library leads nowhere yet.
@MainActor enum XboxHandOver {
    /// Plays [console]. What cannot start says why; the demo's invented consoles have no stream.
    static func play(_ console: XboxEntry, _ account: XboxAccountState, _ world: XboxWorld, _ launcher: (any XboxLauncher)?, _ actions: ShellActions) {
        if let problem = problem(console.status, account) {
            go { actions.navigator.push(.xbox(.problem(problem, console: console.name, details: nil)), focus: ResultFocus.retry) }
        } else if !world.preview, let launcher {
            launcher.start(target: XboxTarget.console(console.id).text, name: console.name)
        }
    }

    /// Opens the Game Pass library. Pressing the account does nothing until the library exists (owner, 2026-12-28): no message, no loader.
    static func openLibrary() {}

    /// Why a console with this [status] cannot be started at all; nil: it can be tried.
    nonisolated static func problem(_ status: XboxStatus, _ account: XboxAccountState) -> XboxProblemPage? {
        if account.failure == .signedOut { return .signIn }
        return switch status {
        case .off: .off
        case .unreachable: .unreachable
        case .unknown where account.failure != nil: .service
        case .on, .asleep, .unknown: nil
        }
    }
}

/// What a failed start or an ended stream says (`XboxProblem`; the stream's own reasons are ``DelosXbox/XboxProblem``).
public enum XboxProblemPage: Hashable, Sendable, CaseIterable {
    case off, unreachable, service, signIn, otherDevice
    #if DELOS_XBOX_CLOUD
    /// Only of a game from the cloud.
    case cloud, idle, playtime
    #endif

    init?(_ problem: XboxProblem) {
        switch problem {
        case .unreachable: self = .unreachable
        case .service: self = .service
        case .signIn: self = .signIn
        case .otherDevice: self = .otherDevice
        #if DELOS_XBOX_CLOUD
        case .idle: self = .idle
        case .playtime: self = .playtime
        #else
        case .idle, .playtime: return nil
        #endif
        }
    }

    var title: String {
        switch self {
        case .off: L("xbox_problem_off_title")
        case .unreachable: L("xbox_problem_unreachable_title")
        case .service: L("xbox_problem_service_title")
        case .signIn: L("xbox_problem_sign_in_title")
        case .otherDevice: L("xbox_problem_other_title")
        #if DELOS_XBOX_CLOUD
        case .cloud: L("xbox_problem_cloud_title")
        case .idle: L("xbox_problem_idle_title")
        case .playtime: L("xbox_problem_playtime_title")
        #endif
        }
    }

    func text(_ console: String) -> String {
        switch self {
        case .off: L("xbox_problem_off", console)
        case .unreachable: L("xbox_problem_unreachable", console)
        case .service: L("xbox_problem_service")
        case .signIn: L("xbox_problem_sign_in")
        case .otherDevice: L("xbox_problem_other")
        #if DELOS_XBOX_CLOUD
        case .cloud: L("xbox_problem_cloud")
        case .idle: L("xbox_problem_idle")
        case .playtime: L("xbox_problem_playtime")
        #endif
        }
    }

    var action: (label: String, icon: String) {
        switch self {
        case .off, .unreachable, .service: (L("stream_result_try_again"), Symbols.refresh)
        case .signIn: (L("xbox_problem_sign_in_action"), Symbols.accountCircle)
        case .otherDevice: (L("xbox_problem_other_action"), Symbols.playArrow)
        #if DELOS_XBOX_CLOUD
        case .cloud: (L("stream_result_try_again"), Symbols.refresh)
        case .idle: (L("xbox_problem_idle_action"), Symbols.playArrow)
        case .playtime: (L("xbox_problem_playtime_action"), Symbols.consoleXbox)
        #endif
        }
    }

    var face: String {
        switch self {
        case .otherDevice: Symbols.desktopWindows
        #if DELOS_XBOX_CLOUD
        case .idle: Symbols.darkMode
        case .playtime: Symbols.timer
        #endif
        default: Symbols.sentimentDissatisfied
        }
    }
}
#endif
