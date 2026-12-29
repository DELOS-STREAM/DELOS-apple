#if DELOS_XBOX
import DelosCore
import Foundation

/// The signed-in account's parts that the interface and a stream share (XboxService.kt): one owner of the tokens, or two would renew them against
/// each other.
package final class XboxService: Sendable {
    package static let shared = XboxService()

    let log = XboxLog { DiagLog.i("XBOX", $0) }
    let http: any XboxHttp = URLSessionXboxHttp()
    /// What is kept of the account: one object for all who write to it.
    let records = XboxRecords("account")
    let store: XboxTokenStore
    let profiles: XboxProfiles
    let profileStore: XboxProfileCache
    private let owner: Later<XboxTokens>

    #if DELOS_XBOX_CLOUD
    /// The choice of the cloud's server.
    @MainActor package static let servers = XboxLiveServers(tokens: { shared.tokens }, store: shared.store, clock: SystemXboxClock(), log: shared.log)

    /// What is installed on the account's consoles.
    @MainActor package static let consoleGames = XboxLiveConsoleGames(SystemXboxClock(), shared.log) { id throws(XboxException) in
        try XboxCommands(http: shared.http, tokens: shared.tokens, log: shared.log).games(id)
    }
    #endif

    /// Opens the Keychain the first time: off the main thread.
    var tokens: XboxTokens { owner.value }

    private init() {
        let (log, http) = (log, http)
        let store = XboxTokenStore(records: records, log: log)
        self.store = store
        profiles = XboxProfiles(http: http, pictures: URLSessionXboxPictures(), log: log)
        profileStore = XboxProfileCache(folder: URL.cachesDirectory.appending(path: "xbox", directoryHint: .isDirectory), log: log)
        owner = Later { XboxTokens(http, SystemXboxClock(), store, log) }
    }
}

/// A value made at its first use, once, on whichever thread that is (Kotlin's `lazy`).
final class Later<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let make: @Sendable () -> Value
    private var made: Value?

    init(_ make: @escaping @Sendable () -> Value) { self.make = make }

    var value: Value {
        lock.withLock {
            if let made { return made }
            let value = make()
            made = value
            return value
        }
    }
}
#endif
