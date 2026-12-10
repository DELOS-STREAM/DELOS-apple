import DelosData
import DelosHost
import DelosShelf
import Foundation
#if os(tvOS)
import TVServices
#endif

/// Records each game started on a PC for the Apple TV Top Shelf (`ShortcutHelper.reportGameLaunched` and
/// `TvChannelHelper` of DELOS for Android, ShortcutHelper.java:22-25, TvChannelHelper.java:40-148): the PC's section and
/// the game's entry with its poster (the PC's box art, as `PosterContentProvider` serves it) and its signed link
/// (``LaunchLink/signed(host:app:auth:)``), then asks tvOS to load the Top Shelf again. Without a store (iPhone, iPad,
/// Mac, the package tests, the demo harness) nothing is recorded; the links are still signed and checked with [auth].
@MainActor
final class RecentGamesRecorder {
    let auth: LaunchAuth
    private let store: RecentGamesStore?
    private let changed: @MainActor () -> Void
    private let now: @MainActor () -> Date
    /// The last recording: each waits for the one before, so two quick starts never write over each other.
    private var last: Task<Void, Never>?

    init(store: RecentGamesStore? = RecentGamesRecorder.defaultStore, auth: LaunchAuth = .shared,
         changed: @escaping @MainActor () -> Void = RecentGamesRecorder.topShelfChanged, now: @escaping @MainActor () -> Date = Date.init) {
        self.store = store
        self.auth = auth
        self.changed = changed
        self.now = now
    }

    /// The App Group store of the Apple TV app; nil elsewhere and in the demo harness (its fake PCs stay out of the Top Shelf).
    static var defaultStore: RecentGamesStore? {
        #if DEBUG
        if DemoHarness.on { return nil }
        #endif
        return RecentGamesStore.shared()
    }

    /// A game of a PC was started (DelosStreamActivity.java:1995-2003: PC streams only, a PlayStation has no game list).
    /// [poster] brings the PC's box art; the files are written off the main actor.
    @discardableResult
    func reportGameLaunched(host: HostRecord, app: HostApp, poster: @escaping @MainActor () async -> Data?) -> Task<Void, Never>? {
        guard let store else { return nil }
        let link = LaunchLink.signed(host: host, app: app, auth: auth).url
        let hostID = host.id, hostName = host.name, previous = last, date = now()
        let task = Task { [changed] in
            let art = await poster()
            await previous?.value
            await Task.detached(priority: .utility) {
                let name = art.flatMap { try? store.storePoster($0, hostUUID: hostID, appID: app.id) }
                var recent = store.load()
                recent.reportGameLaunched(hostUUID: hostID, hostName: hostName, appID: app.id, title: app.title, link: link, poster: name, at: date)
                try? store.save(recent)
            }.value
            changed()
        }
        last = task
        return task
    }

    /// A PC was removed from DELOS: its section leaves the Top Shelf.
    @discardableResult
    func removeHost(_ hostID: String) -> Task<Void, Never>? {
        guard let store else { return nil }
        let previous = last
        let task = Task { [changed] in
            await previous?.value
            let removed = await Task.detached(priority: .utility) { () -> Bool in
                var recent = store.load()
                guard recent.channels.contains(where: { $0.hostUUID == hostID }) else { return false }
                recent.removeHost(hostID)
                try? store.save(recent)
                return true
            }.value
            if removed { changed() }
        }
        last = task
        return task
    }

    /// Tells tvOS that the Top Shelf has new content (`TvContract.requestChannelBrowsable` and the provider's update).
    static func topShelfChanged() {
        #if os(tvOS)
        TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
    }
}
