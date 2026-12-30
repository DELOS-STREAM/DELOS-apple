#if DELOS_XBOX
import CoreGraphics
import Foundation
import Observation

/// The player as the start screen's cloud side, the side menu and the settings show him (XboxWorld.kt): each value nil where the service gave none,
/// and what is missing is left out. Personal: shown, never logged.
package struct XboxPlayer: Equatable, Sendable {
    package var gamertag: String?
    package var picture: CGImage?
    package var gamerscore: Int?
    /// His real name, where he gave one.
    package var name: String?

    /// What he is called first: his name, or the gamertag alone.
    package var title: String? { name ?? gamertag }
    /// The gamertag under his name; nil where it already stands first.
    package var tag: String? { name == nil ? nil : gamertag }

    package init(gamertag: String? = nil, picture: CGImage? = nil, gamerscore: Int? = nil, name: String? = nil) {
        (self.gamertag, self.picture, self.gamerscore, self.name) = (gamertag, picture, gamerscore, name)
    }

    package init(_ account: XboxAccountState) {
        self.init(gamertag: account.profile?.gamertag, picture: account.profile?.picture, gamerscore: account.profile?.gamerscore, name: account.profile?.name)
    }

    #if DELOS_XBOX_CLOUD
    /// The subscription's name; with `subscribed` false there is none.
    package var plan: String?
    /// False only after the service answered that the account has no Game Pass; nil: not known (still asked, no connection, a failed query).
    package var subscribed: Bool?
    package var playtime: XboxPlaytime?

    package var pass: XboxPass {
        switch subscribed {
        case true?: .active
        case false?: .none
        case nil: .unknown
        }
    }

    /// This player with what the cloud's library knows of his plan; what it does not know stays as it is.
    package func with(_ library: CloudLibrary) -> XboxPlayer {
        var player = self
        player.plan = library.plan ?? plan
        switch library.access {
        case .allowed: player.subscribed = true
        case .noPlan: player.subscribed = false
        default: break
        }
        if let time = library.time, let total = time.totalMinutes { player.playtime = XboxPlaytime(left: time.leftMinutes, total: total) }
        return player
    }
    #endif
}

#if DELOS_XBOX_CLOUD
/// The cloud's hours of this month, in minutes.
package struct XboxPlaytime: Equatable, Sendable {
    package let left: Int
    package let total: Int
    package init(left: Int, total: Int) { (self.left, self.total) = (left, total) }
    package var share: Double { total <= 0 ? 0 : min(max(Double(left) / Double(total), 0), 1) }
}

/// What is known of the player's Game Pass. `unknown` never reads as a missing one.
package enum XboxPass: Sendable { case active, none, unknown }
#endif

/// What the XBOX side shows and does with the account. ``LiveXbox`` is the real one, the screen previews bring their own.
@MainActor
package protocol XboxSource: AnyObject, Observable {
    var account: XboxAccountState { get }
    var kept: [XboxKept] { get }
    /// Nil: not known yet.
    var player: XboxPlayer? { get }
    func signIn()
    func cancelSignIn()
    /// Asks for the consoles again; `all`: the player wished it, so for his name and picture too.
    func refresh(all: Bool)
    /// The side is on the screen: the time to ask for what only it shows.
    func shown()
    /// Signs out; the returned function takes it back.
    func signOut() -> @MainActor () -> Void
    func add(_ console: XboxConsole)
    /// Names a console in DELOS; a blank name brings Microsoft's back.
    func rename(_ id: String, to name: String)
    /// Takes a console off the start screen; the returned function puts it back.
    func remove(_ id: String) -> @MainActor () -> Void
    /// A start of console `id` failed: one that was not reached shows as unreachable until the next answer.
    func startFailed(_ id: String, _ failure: XboxFailure)
}

/// The account of this device, read once per run of the app.
@MainActor @Observable
package final class LiveXbox: XboxSource {
    package static let shared = LiveXbox(.shared)

    private let store: XboxConsoleStore
    private let owner: XboxAccount
    #if DELOS_XBOX_CLOUD
    package let library: XboxLiveLibrary
    package let consoleGames = XboxService.consoleGames
    package let servers = XboxService.servers
    #endif

    private init(_ service: XboxService) {
        store = XboxConsoleStore(service.records)
        #if DELOS_XBOX_CLOUD
        let library = XboxLiveLibrary(service)
        self.library = library
        let forgetMore: @MainActor () async -> Void = {
            XboxService.consoleGames.forget()
            XboxService.servers.forget()
            await library.forget()
        }
        #else
        let forgetMore: @MainActor () async -> Void = {}
        #endif
        owner = XboxAccount(service.http, SystemXboxClock(), service.store, store, service.profiles, service.profileStore, service.log,
                            forgetMore: forgetMore, tokens: { service.tokens })
        owner.open()
        // A crash may have left a session open
        XboxLeftSessions.endAtStart(service)
        #if DELOS_XBOX_CLOUD
        // What the last run of the app did not finish fetching for the cloud goes on
        library.resume()
        #endif
    }

    package var account: XboxAccountState { owner.state }
    package var kept: [XboxKept] { store.consoles }

    package var player: XboxPlayer? {
        if account.loading && account.profile == nil { return nil }
        #if DELOS_XBOX_CLOUD
        return XboxPlayer(account).with(library.state)
        #else
        return XboxPlayer(account)
        #endif
    }

    package func signIn() { owner.signIn() }
    package func cancelSignIn() { owner.cancelSignIn() }
    package func refresh(all: Bool) { owner.refresh(all: all) }
    package func shown() { owner.sideShown() }
    package func signOut() -> @MainActor () -> Void { owner.signOut() }
    package func add(_ console: XboxConsole) { store.add(console) }
    package func rename(_ id: String, to name: String) { store.rename(id, to: name) }
    package func remove(_ id: String) -> @MainActor () -> Void { store.remove(id) }
    package func startFailed(_ id: String, _ failure: XboxFailure) { owner.startFailed(id, failure) }
}
#endif
