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
/// everything that opens the cloud's library through ``openLibrary(_:)``.
@MainActor enum XboxHandOver {
    /// Plays [console]. What cannot start says why; the demo's invented consoles have no stream.
    static func play(_ console: XboxEntry, _ account: XboxAccountState, _ world: XboxWorld, _ launcher: (any XboxLauncher)?, _ actions: ShellActions) {
        if let problem = problem(console.status, account) {
            go { actions.navigator.push(.xbox(.problem(problem, console: console.name, details: nil, target: XboxTarget.console(console.id).text)), focus: ResultFocus.retry) }
        } else if !world.preview, let launcher {
            launcher.start(target: XboxTarget.console(console.id).text, name: console.name)
        }
    }

    #if DELOS_XBOX_CLOUD
    /// Opens the Game Pass library.
    static func openLibrary(_ actions: ShellActions) { go { actions.navigator.push(.xboxCloud, focus: XboxCloudOpening.first) } }

    /// Plays [game] from the cloud; the demo's invented games have no stream.
    static func start(_ game: CloudGame, _ world: XboxWorld, _ launcher: (any XboxLauncher)?, _ actions: ShellActions) {
        guard !world.preview, let launcher else { return }
        launcher.start(target: game.target.text, name: game.name)
    }

    /// Plays [game] on [console]: starts its stream, which wakes it and has it open the game. What cannot start says why, as with ``play(_:_:_:_:_:)``.
    static func startOnConsole(_ console: XboxEntry, _ game: CloudGame, _ world: XboxWorld, _ launcher: (any XboxLauncher)?, _ actions: ShellActions) {
        let target = XboxTarget.console(console.id, open: game.id).text
        if let problem = problem(console.status, world.source.account) {
            go { actions.navigator.push(.xbox(.problem(problem, console: console.name, details: nil, target: target)), focus: ResultFocus.retry) }
        } else if !world.preview, let launcher {
            launcher.start(target: target, name: console.name)
        }
    }

    /// The page of `game`'s start, from the start screen: what a start ends elsewhere is said and asked there first.
    private static func ask(_ target: String, _ world: XboxWorld, _ actions: ShellActions) {
        let state = XboxCloudStates.of(world.library)
        state.asked = world.library.state.games.first { $0.target.text == target }?.id
        go { actions.navigator.toStart(then: .xboxCloud, focus: XboxCloudOpening.first) }
    }

    /// Back to the start screen, to the player's own consoles.
    static func toConsoles(_ world: XboxWorld, _ actions: ShellActions) {
        go {
            actions.navigator.toStart()
            world.pick(false, actions.navigator.focus)
        }
    }
    #endif

    /// The button of a [problem]'s page: it does what it says, for the console or the game ([target], [name]) it was about.
    static func again(_ problem: XboxProblemPage, _ target: String?, _ name: String, _ world: XboxWorld, _ launcher: (any XboxLauncher)?, _ actions: ShellActions) {
        let cloud = target.map { XboxTarget.read($0).isCloud } ?? false
        if problem == .signIn {
            #if DELOS_XBOX_CLOUD
            let want: XboxWant = cloud ? .cloud : .console
            #else
            let want = XboxWant.console
            #endif
            return go { actions.navigator.toStart(then: .xbox(.code(want)), focus: XboxPages.first) }
        }
        #if DELOS_XBOX_CLOUD
        if problem == .playtime { return toConsoles(world, actions) }
        if cloud, let target, problem == .running || problem == .otherDevice { return ask(target, world, actions) }
        #endif
        guard let target, !world.preview, let launcher else {
            // Nothing was started: the next answer of the service decides whether the console can be tried
            world.source.refresh(all: false)
            return go { actions.navigator.toStart() }
        }
        go {
            #if DELOS_XBOX_CLOUD
            actions.navigator.toStart(then: cloud ? .xboxCloud : nil, focus: cloud ? XboxCloudOpening.first : nil)
            #else
            actions.navigator.toStart()
            #endif
            launcher.start(target: target, name: name)
        }
    }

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
    case cloud, running, idle, playtime
    #endif

    init?(_ problem: XboxProblem) {
        switch problem {
        case .unreachable: self = .unreachable
        case .service: self = .service
        case .signIn: self = .signIn
        case .otherDevice: self = .otherDevice
        #if DELOS_XBOX_CLOUD
        case .cloud: self = .cloud
        case .running: self = .running
        case .idle: self = .idle
        case .playtime: self = .playtime
        #else
        case .cloud, .running, .idle, .playtime: return nil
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
        case .running: L("xbox_cloud_running_title")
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
        case .running: L("xbox_cloud_running")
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
        case .running: (L("xbox_continue"), Symbols.playArrow)
        case .idle: (L("xbox_problem_idle_action"), Symbols.playArrow)
        case .playtime: (L("xbox_problem_playtime_action"), Symbols.consoleXbox)
        #endif
        }
    }

    var face: String {
        switch self {
        case .otherDevice: Symbols.desktopWindows
        #if DELOS_XBOX_CLOUD
        case .running: Symbols.desktopWindows
        case .idle: Symbols.darkMode
        case .playtime: Symbols.timer
        #endif
        default: Symbols.sentimentDissatisfied
        }
    }
}
#endif
