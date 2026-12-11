import DelosData
import DelosHost
import DelosShelf
import Foundation
#if os(tvOS)
import TVServices
#endif

/// Records each game started on a PC for the Apple TV Top Shelf (`ShortcutHelper.reportGameLaunched` and
/// `TvChannelHelper` of DELOS for Android, ShortcutHelper.java, TvChannelHelper.java): the PC's section and the game's entry
/// with its 16:9 card (``TopShelfCard``, `TvProgramArt`) and its signed link (``LaunchLink/signed(host:app:auth:)``), drops
/// the entries of games the PC no longer lists and the section of a removed PC, then asks tvOS to load the Top Shelf again.
/// Without a store (iPhone, iPad, Mac, the package tests, the demo harness) nothing is recorded; the links are still signed
/// and checked with [auth].
@MainActor
final class RecentGamesRecorder {
    let auth: LaunchAuth
    private let store: RecentGamesStore?
    private let changed: @MainActor () -> Void
    private let now: @MainActor () -> Date
    /// The last recording: each waits for the one before, so two quick changes never write over each other (Android's one
    /// background thread, `TvChannelHelper.WORKER`).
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

    /// A game of a PC was started (DelosStreamActivity.java: PC streams only, a PlayStation has no game list). [sources]
    /// brings what its card is drawn from; the card is drawn and the files written off the main actor.
    @discardableResult
    func reportGameLaunched(host: HostRecord, app: HostApp, sources: @escaping @MainActor () async -> TopShelfCard.Sources) -> Task<Void, Never>? {
        guard let store else { return nil }
        let link = LaunchLink.signed(host: host, app: app, auth: auth).url
        let hostID = host.id, hostName = host.name, date = now()
        return enqueue { () -> Bool in
            let art = await sources()
            return await Task.detached(priority: .utility) {
                let weight = RecentGames.weight(at: date)
                let card = TopShelfCard.render(title: app.title, sources: art).flatMap {
                    try? store.storeCard($0.jpeg, hostUUID: hostID, appID: app.id, version: weight)
                }
                var recent = store.load()
                recent.reportGameLaunched(hostUUID: hostID, hostName: hostName, appID: app.id, title: app.title, link: link, card: card, at: date)
                try? store.save(recent)
                return true
            }.value
        }
    }

    /// The PC [hostID] sent its game list [apps] (`TvChannelHelper.appsChanged`): entries of games no longer in it leave the
    /// Top Shelf. An empty list is not taken as final: Android believes an empty list only after three in a row
    /// (ComputerManagerService's `EMPTY_LIST_THRESHOLD`), and ``DelosData/HostStore/loadApps(_:)`` keeps no such count.
    @discardableResult
    func appsChanged(hostID: String, apps: [HostApp]) -> Task<Void, Never>? {
        guard let store, !apps.isEmpty else { return nil }
        let ids = Set(apps.map(\.id))
        return enqueue {
            await Task.detached(priority: .utility) { () -> Bool in
                var recent = store.load()
                guard recent.appsChanged(hostUUID: hostID, apps: ids) else { return false }
                try? store.save(recent)
                return true
            }.value
        }
    }

    /// A PC was removed from DELOS (`TvChannelHelper.computerRemoved`): its section and its cards leave the Top Shelf.
    @discardableResult
    func removeHost(_ hostID: String) -> Task<Void, Never>? {
        guard let store else { return nil }
        return enqueue {
            await Task.detached(priority: .utility) { () -> Bool in
                var recent = store.load()
                guard recent.channels.contains(where: { $0.hostUUID == hostID }) else { return false }
                recent.removeHost(hostID)
                try? store.save(recent)
                return true
            }.value
        }
    }

    /// Runs [work] after the recording before it; when it changed the list, tvOS is asked to load the Top Shelf again.
    private func enqueue(_ work: @escaping @MainActor () async -> Bool) -> Task<Void, Never> {
        let previous = last
        let task = Task { [changed] in
            await previous?.value
            if await work() { changed() }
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
