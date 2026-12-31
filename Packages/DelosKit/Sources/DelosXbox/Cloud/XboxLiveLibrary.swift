#if DELOS_XBOX && DELOS_XBOX_CLOUD
import DelosCore
import DelosData
import Foundation
import Network
import Observation
import Synchronization

/// The real ``XboxLibrary`` (XboxLiveLibrary.kt). Everything here runs on the main actor; the blocking calls and the disk elsewhere. One check at a time
/// brings the lists up to date, and one job fetches ahead what they need: the covers (what is on the screen, then the playable games, then the rest),
/// after them the full records. It goes on when the dashboard is left, rests while a stream plays or the network is metered, and what is missing after
/// a restart is seen from the files that are there.
@MainActor @Observable
package final class XboxLiveLibrary: XboxLibrary {
    package private(set) var state = CloudLibrary()

    /// Whether a stream plays: nothing is fetched ahead then. The app's shell knows.
    @ObservationIgnored package var streaming: @MainActor () -> Bool = { false }

    /// What the library works with.
    struct Parts {
        let http: any XboxHttp
        /// Opens the Keychain the first time: never asked for on the main thread.
        let tokens: @Sendable () -> XboxTokens
        let store: any XboxStore
        let files: XboxLibraryStore
        let pictures: any XboxPictures
        var bytes: any XboxBytes = URLSessionXboxBytes()
        let clock: any XboxClock
        let log: XboxLog
        /// The language of the lists, as "cs-CZ".
        let locale: @MainActor () -> String
        let metered: @Sendable () async -> Bool
        let facts: XboxGameFacts
        let played: XboxPlayed
        var wall: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
        /// How many pictures or parts of a list are fetched side by side: 2933 names came in 10 s this way, 100 covers in 2 to 8 s.
        var workers = 6
        var rest: @Sendable (Int64) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }
    }

    @ObservationIgnored private let http: any XboxHttp
    @ObservationIgnored private let store: any XboxStore
    @ObservationIgnored private let files: XboxLibraryStore
    @ObservationIgnored private let clock: any XboxClock
    @ObservationIgnored private let log: XboxLog
    @ObservationIgnored private let parts: Parts
    @ObservationIgnored private let cloud: Later<XboxCloud>

    @ObservationIgnored private var opened: String?
    @ObservationIgnored private var market = "US"
    @ObservationIgnored private var namesAt: Int64 = 0
    @ObservationIgnored private var opening: XboxJob?
    @ObservationIgnored private var check: XboxJob?
    @ObservationIgnored private var ahead: XboxJob?
    /// Takes the lists of a sign-in away that is over.
    @ObservationIgnored private var leaving: XboxJob?
    @ObservationIgnored private var triedAt: Int64?
    /// ``opening`` only reads what is kept: the dashboard does not take it for its own.
    @ObservationIgnored private var light = false
    @ObservationIgnored private var glancing: XboxJob?
    /// Asks for the games played last after a stream (``afterGame()``).
    @ObservationIgnored private var catching: XboxJob?
    /// A game was streamed since they were asked for.
    @ObservationIgnored private var streamed = false
    package private(set) var uncounted: Int64?
    /// The last glance was answered: it holds as long as a check does.
    @ObservationIgnored private var glanced = false
    @ObservationIgnored private var glancedAt: Int64?

    init(_ parts: Parts) {
        self.parts = parts
        (http, store, files, clock, log) = (parts.http, parts.store, parts.files, parts.clock, parts.log)
        cloud = Later { XboxCloud(parts.http, parts.tokens(), parts.store, parts.clock, parts.log) }
    }

    convenience init(_ service: XboxService) {
        let root = XboxLibraryStore.place, network = XboxNetwork()
        self.init(Parts(
            http: service.http, tokens: { service.tokens }, store: service.store, files: XboxLibraryStore(root, service.log), pictures: URLSessionXboxPictures(),
            clock: SystemXboxClock(), log: service.log, locale: { Self.language(.current) }, metered: { await network.isMetered() },
            facts: XboxGameFacts(records: MetadataStore(cache: DiskCache(directory: root.appending(path: "facts", directoryHint: .isDirectory),
                                                                          budget: 32 * 1024 * 1024, maxEntryBytes: 1024 * 1024))),
            played: .shared))
    }

    /// The language and the country of `locale`, "cs-CZ", or the language alone.
    nonisolated static func language(_ locale: Locale) -> String {
        [locale.language.languageCode?.identifier ?? "en", locale.region?.identifier].compactMap(\.self).joined(separator: "-")
    }

    /// Runs the blocking `call` elsewhere; a job that was ended meanwhile goes no further.
    private func away<T: Sendable>(_ call: @escaping @Sendable () throws(XboxException) -> T) async throws -> T {
        let value = try await blocking(call)
        try Task.checkCancellation()
        return value
    }

    // What is done for one game or picture, beside the three jobs above: it belongs to the account as well and ends with it
    @ObservationIgnored private var work: [Int: (cancel: () -> Void, join: () async -> Void)] = [:]
    @ObservationIgnored private var works = 0

    private func start<T: Sendable>(_ call: @escaping @MainActor () async -> T) -> Task<T, Never> {
        works += 1
        let id = works
        let task = Task {
            defer { work[id] = nil }
            return await call()
        }
        work[id] = ({ task.cancel() }, { _ = await task.value })
        return task
    }

    private func endWork() async {
        let all = Array(work.values)
        all.forEach { $0.cancel() }
        for one in all { await one.join() }
    }

    /// Runs `call` so that it outlives who asks and ends with the account; nil then.
    private func own<T: Sendable>(_ call: @escaping @MainActor () async throws -> T?) async -> T? {
        (try? await value(of: start { try? await call() })) ?? nil
    }

    /// Whether something is under way, but for the job that fetches ahead (tests).
    var isBusy: Bool { [opening, check, leaving].contains { $0?.isActive == true } || glancing?.isActive == true || !work.isEmpty }
    var fetchesAhead: Bool { ahead?.isActive == true }

    // MARK: - Opening and checking

    package func shown() {
        begin(wish: false)
        afterGame()
    }
    package func refresh() { begin(wish: true) }

    /// Reads what is kept and goes on fetching ahead, without asking the service for anything new: for the start of the app.
    package func resume() {
        if opening?.isActive == true { return }
        light = true
        opening = XboxJob { [self] in if try await open() { goAhead() } }
    }

    package func glance() {
        afterGame()
        if opening?.isActive == true && !light || check?.isActive == true { return }
        let before = opening
        light = true
        opening = XboxJob { [self] in
            await before?.join()
            guard !Task.isCancelled, try await open(), due, glancedAt.map({ clock.now() - $0 >= (glanced ? Self.freshMs : Self.againMs) }) != false else { return }
            glancedAt = clock.now()
            glanced = false
            // Not among ``work``: a refusal ends that
            glancing = XboxJob { [self] in await planAndHours() }
        }
    }

    /// Asks for the games played last once a stream ended, however old the last check is; the hours have ``awaitCount()``.
    private func afterGame() {
        if !streamed || opened == nil || streaming() { return }
        streamed = false
        let before = catching
        before?.cancel()
        catching = XboxJob { [self] in
            await before?.join()
            do {
                try await parts.rest(Self.settledMs)
                await check?.join()
                let cloud = cloud
                let offerings = try await away { () throws(XboxException) in try cloud.value.logins(anew: false) }.filter { $0.grant != nil }.map(\.offering)
                let known = Set(state.byID.keys)
                let recent = try await optional("recent titles", state.recent) { () throws(XboxException) in try Self.recent(cloud.value, offerings, known) }
                state.recent = recent
                await keep()
            } catch let error as XboxException {
                log.line("library: nothing new after the game, \(error)")
            } catch {}
        }
    }

    package func awaitCount() async {
        guard let ended = uncounted else { return }
        for after in [Self.countedMs, Self.countedLaterMs] {
            let wait = ended + after - clock.now()
            // Opened long after the game: one request says it
            if after == Self.countedLaterMs, wait <= 0 { return }
            if wait > 0 { guard (try? await parts.rest(wait)) != nil else { return } }
            if Task.isCancelled || streaming() || uncounted != ended { return }
            // Who waits may be gone before the answer, which is kept all the same
            _ = try? await value(of: start { [self] in
                guard let time = try? await time(market), !Task.isCancelled else { return }
                state.time = time
                await keep()
            })
        }
    }

    /// The hours of the plan in `market`; what was there before when they do not come, or when they do not know the last stream yet.
    private func time(_ market: String) async throws -> CloudTime? {
        if let uncounted, clock.now() - uncounted < Self.countedMs { return state.time }
        let answer: CloudTime?
        do { answer = try await playTime(market) } catch let error as XboxException {
            log.line("library: play time not there, \(error)")
            return state.time
        }
        let own = uncounted.flatMap { clock.now() - $0 < Self.countHoldsMs ? state.time : nil }
        let stays = answer?.knowsNoMoreThan(own) == true
        compared("in the library", state.time, !stays)
        if stays { return own }
        uncounted = nil
        return answer
    }

    private func playTime(_ market: String) async throws -> CloudTime? {
        let (log, tokens, bytes, wall) = (log, parts.tokens, parts.bytes, parts.wall)
        return try await away { () throws(XboxException) in try XboxPlayTime(tokens: tokens(), log: log, http: bytes, wall: wall).time(market) }
    }

    /// What Microsoft's answer, logged before, was held against; seconds only.
    private func compared(_ place: String, _ shown: CloudTime?, _ taken: Bool) {
        log.line("play time \(place): \(shown.map { "\($0.leftSeconds)" } ?? "?") s left were shown, \(taken ? "the answer is taken" : "the own count stays")")
    }

    /// The hours of a stream that begins now; `played` as ``XboxHours``.
    package func hours(played: @escaping @MainActor () -> Int64) -> XboxHours {
        let (clock, wall) = (clock, parts.wall)
        return XboxHours(state.time, played: played, clock: { clock.now() }, wall: { wall() }, ask: { [weak self] hours in
            guard let self else { return }
            _ = start { [self] in
                do {
                    let answer = try await playTime(market), own = hours.time
                    compared("in the game", own, hours.take(answer))
                } catch let error as XboxException {
                    log.line("library: play time not there, \(error)")
                } catch {}
            }
        }, ended: { [weak self] in self?.counted($0) })
    }

    /// A stream ended with `left` by DELOS's own count: shown until Microsoft has counted it as well.
    private func counted(_ left: CloudTime?) {
        if opened == nil { return }
        streamed = true
        if let left { state.time = left }
        uncounted = clock.now()
        _ = start { [self] in
            if left != nil { await keep() }
            // The page is often back before the stream's stop is through
            while streaming() { guard (try? await parts.rest(Self.settledMs)) != nil else { return } }
            afterGame()
        }
    }

    /// What the account may do and how long, for the start screen; a failure says nothing there, the dashboard's own check tells of it.
    private func planAndHours() async {
        let cloud = cloud
        do {
            let logins = try await away { () throws(XboxException) in try cloud.value.logins(anew: false) }
            let open = logins.filter { $0.grant != nil }
            if open.isEmpty {
                if state.games.isEmpty { try await refused(logins); glanced = true }
                return
            }
            var subscriptions: Set<String> = []
            for login in open {
                for title in try await away({ () throws(XboxException) in try cloud.value.titles(login.offering) }) { subscriptions.formUnion(title.subscriptions) }
            }
            let market = open.lazy.compactMap { $0.grant?.market }.first ?? market
            let time = try await time(market)
            state.access = .allowed
            state.plan = Self.plan(subscriptions) ?? state.plan
            state.time = time
            glanced = true
        } catch let error as XboxException {
            log.line("library: plan not there, \(error)")
        } catch {}
    }

    private func begin(wish: Bool) {
        if opening?.isActive == true && !light && !wish || check?.isActive == true { return }
        let before = opening
        light = false
        opening = XboxJob { [self] in
            await before?.join()
            guard !Task.isCancelled else { return }
            guard try await open() else {
                // Signed out meanwhile: the page would wait for good
                state = CloudLibrary(failure: .signedOut)
                return
            }
            if wish || due { check = XboxJob { [self] in try await runCheck() } }
            goAhead()
        }
    }

    /// Whether somebody is signed in; then the kept lists of the language are there.
    private func open() async throws -> Bool {
        let (tokens, files, store) = (parts.tokens, files, store)
        guard try await away({ tokens().signedIn }) else { return false }
        let now = parts.locale()
        if opened == now { return true }
        await check?.end()
        await ahead?.end()
        let kept = try await away { () -> KeptLibrary? in
            files.open()
            guard let kept = files.read(now) else { return nil }
            // Another account signed in since
            if let owner = kept.account, let account = store.account, owner != account { files.forget(); return nil }
            return kept
        }
        opened = now
        triedAt = nil
        namesAt = kept?.namesAt ?? 0
        if let kept { market = kept.market }
        state = kept?.library ?? CloudLibrary()
        return true
    }

    private var due: Bool {
        if let checked = state.checkedAt, (0..<Self.freshMs).contains(parts.wall() - checked) { return false }
        return triedAt.map { clock.now() - $0 >= Self.againMs } != false
    }

    private func runCheck() async throws {
        guard let language = opened else { return }
        let first = state.games.isEmpty
        triedAt = clock.now()
        func step(_ step: CloudStep, _ done: Int = 0, _ total: Int? = nil) { if first { state.opening = CloudOpening(step: step, done: done, total: total) } }
        state.checking = !first
        state.failure = nil
        step(.titles)
        let (cloud, http, log, files, tokens) = (cloud, http, log, files, parts.tokens)
        do {
            let logins = try await away { () throws(XboxException) in try cloud.value.logins(anew: false) }
            let grants = logins.compactMap(\.grant)
            if grants.isEmpty { return try await refused(logins) }
            // One login that did not work this time must not take its games, covers and records away
            let before = Set(state.games.map(\.target.offering))
            if let failed = logins.first(where: { before.contains($0.offering) && $0.refusal.map(Self.definite) == false })?.refusal { throw failed }
            market = grants.lazy.compactMap(\.market).first ?? market
            let market = market
            // A game in both lists is the plan's, unless only the other lets this account play it
            // Whether every offering said what it has: a login that did not work this time, or an empty list, says nothing of its games
            let answered = !logins.contains { $0.refusal.map(Self.definite) == false }
            var told = answered
            var titles: [String: XboxTitle] = [:]
            var order: [String] = []
            for login in logins where login.grant != nil {
                let listed = try await away { () throws(XboxException) in try cloud.value.titles(login.offering) }
                if listed.isEmpty { told = false }
                for title in listed where !title.productID.isEmpty {
                    let known = titles[title.productID]
                    if known == nil { order.append(title.productID) }
                    if known?.playable != true { titles[title.productID] = title }
                }
            }
            // Never the end of a library that was there: such an answer is a fault of the service
            if titles.isEmpty { throw XboxException(.unreadable, "titles", 200, "none") }
            state.access = .allowed

            _ = try await optional("account", true) { () throws(XboxException) in try tokens().learnAccount(); return true }
            let catalog = XboxCatalog(http: http, log: log, market: market, locale: language)
            let playableFirst = order.filter { titles[$0]!.playable } + order.filter { !titles[$0]!.playable }
            let (entries, complete) = try await names(catalog, playableFirst) { step(.names, $0, $1) }
            let old = state
            let games = order.compactMap { id -> CloudGame? in
                guard let title = titles[id], let entry = entries[id] else { return nil }
                return CloudGame(id: id, target: XboxTarget(title.offering, title.id), name: entry.name, playable: title.playable, publisher: entry.publisher,
                                 categories: entry.categories, cover: entry.cover, touch: title.touch)
            }
            log.line("library: \(games.count) games of \(titles.count) titles, \(games.count(where: \.playable)) playable")

            let known = Set(games.map(\.id))
            let offerings = logins.filter { $0.grant != nil }.map(\.offering)
            let recent = try await optional("recent titles", old.recent) { () throws(XboxException) in try Self.recent(cloud.value, offerings, known) }
            func shelf(_ id: String, _ before: [String]) async throws -> [String] {
                try await optional("shelf", before) { () throws(XboxException) in try catalog.shelf(id).filter(known.contains) }
            }
            let new = try await shelf(XboxCatalog.new, old.new)
            let leaving = try await shelf(XboxCatalog.leaving, old.leaving)
            let popular = try await shelf(XboxCatalog.popular, old.popular)
            let time = try await time(market)
            if first { try await firstCovers(games.filter(\.playable).compactMap(\.cover)) { step(.covers, $0, $1) } }

            // What full records told of a game stays, also what the job that fetches ahead learned meanwhile
            let now = state.byID
            let whole = games.map { game in
                var game = game
                if let known = now[game.id] { (game.players, game.released) = (known.players, known.released) }
                return game
            }
            // Names that did not come are asked for at the next showing
            state = CloudLibrary(access: .allowed, plan: Self.plan(titles.values.reduce(into: []) { $0.formUnion($1.subscriptions) }), time: time, games: whole, recent: recent,
                                 new: new, leaving: leaving, popular: popular, checkedAt: complete && answered ? parts.wall() : nil, ahead: state.ahead)
            await keep()
            let allTold = complete && told
            try await away {
                // Neither do names that did not come say anything of their covers, nor offerings that did not
                guard allTold else { return }
                files.dropCoversBut(games.compactMap(\.cover))
                files.dropDetails(language, files.details(language).subtracting(known))
            }
            // The games may be others than those it works on, and what had a fault gets another chance
            await ahead?.end()
            broken = broken.filter { $0.value == Self.never }
            try Task.checkCancellation()
            goAhead()
        } catch let error as XboxException {
            log.line("library: \(error)")
            // The step it stopped at stays
            state.checking = false
            state.failure = error.failure
            // Microsoft no longer accepts the sign-in: its lists are nobody's
            if error.failure == .signedOut {
                leaving = XboxJob { [self] in
                    await forget()
                    state = CloudLibrary(failure: .signedOut)
                }
            }
        } catch {
            state.opening = nil
            state.checking = false
            throw error
        }
    }

    /// How long the picture host is left alone when it gives nothing; longer each time.
    @ObservationIgnored private var awayMs = offlineMs

    /// The account may not use this offer; any other refusal may be gone at the next try.
    private static func definite(_ refusal: XboxException) -> Bool { refusal.code == "OfferingAccessDenied" || refusal.status == 404 }

    /// Neither login lets the account in: its library is over. A fault of the service is thrown and changes nothing.
    private func refused(_ logins: [XboxCloudLogin]) async throws {
        let refusals = logins.compactMap(\.refusal)
        // One offer's word is not the other's: the plan is only known when both gave theirs
        if let unsure = refusals.first(where: { !Self.definite($0) }) { throw unsure }
        let access: CloudAccess
        if refusals.contains(where: { $0.code == "OfferingAccessDenied" }) { access = .noPlan }
        else if refusals.allSatisfy({ $0.status == 404 }) { access = .notInCountry }
        else { throw refusals[0] }
        await ahead?.end()
        await endWork()
        let files = files
        try await away { files.forget() }
        await parts.facts.forget()
        try Task.checkCancellation()
        state = CloudLibrary(access: access, checkedAt: parts.wall())
    }

    /// The games played last by every login, the newest of each first; `known`: those the library has.
    private nonisolated static func recent(_ cloud: XboxCloud, _ offerings: [XboxOffering], _ known: Set<String>) throws(XboxException) -> [CloudPlayed] {
        var played: [CloudPlayed] = [], seen: Set<String> = []
        for offering in offerings {
            for title in try cloud.recent(offering) where known.contains(title.productID) && seen.insert(title.productID).inserted {
                played.append(CloudPlayed(id: title.productID, at: title.lastPlayed))
            }
        }
        return played
    }

    /// What a check can do without: `before` stays when it does not come.
    private func optional<T: Sendable>(_ what: String, _ before: T, _ call: @escaping @Sendable () throws(XboxException) -> T) async throws -> T {
        do {
            return try await away(call)
        } catch let error as XboxException {
            log.line("library: \(what) not there, \(error)")
            return before
        }
    }

    /// Runs `body` `count` times side by side, until each of them is over.
    private func workers(_ count: Int, _ body: @escaping @MainActor () async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<count { group.addTask { try await body() } }
            try await group.waitForAll()
        }
    }

    /// What the workers of one task share: what is still to do, and how it goes.
    private final class Shared<Item> {
        private var waiting: ArraySlice<Item>
        var done = 0
        var failed = 0
        var answered = false
        var failure: XboxException?
        init(_ items: [Item]) { waiting = items[...] }
        func next() -> Item? { waiting.popFirst() }
        func clear() { waiting = [] }
    }

    private static func chunks(_ ids: [String], _ size: Int) -> [[String]] { stride(from: 0, to: ids.count, by: size).map { Array(ids[$0..<min($0 + size, ids.count)]) } }

    /// The catalogue's entries of `ids`: those of new games, and once a day of all, since a name or a cover may change. `complete` is false when a part
    /// did not come; the failure is thrown when none came and none is known.
    private func names(_ catalog: XboxCatalog, _ ids: [String], _ progress: @escaping @MainActor (Int, Int) -> Void) async throws -> (entries: [String: CatalogEntry], complete: Bool) {
        final class Known { var entries: [String: CatalogEntry] = [:] }
        let known = Known()
        for game in state.games { known.entries[game.id] = CatalogEntry(name: game.name, publisher: game.publisher, categories: game.categories, cover: game.cover) }
        let all = !(0..<Self.namesFreshMs).contains(parts.wall() - namesAt)
        let asked = all ? ids : ids.filter { known.entries[$0] == nil }
        let shared = Shared(Self.chunks(asked, XboxCatalog.atOnce))
        progress(0, asked.count)
        try await workers(parts.workers) { [self] in
            while let part = shared.next() {
                do {
                    known.entries.merge(try await away { () throws(XboxException) in try catalog.entries(part) }) { $1 }
                    shared.answered = true
                } catch let error as XboxException {
                    shared.failure = error
                    // Without a connection every other part would wait as long
                    if error.failure == .noNetwork { shared.clear() }
                }
                shared.done += part.count
                progress(shared.done, asked.count)
            }
        }
        if let failure = shared.failure, !shared.answered, !ids.contains(where: { known.entries[$0] != nil }) { throw failure }
        if all, shared.failure == nil { namesAt = parts.wall() }
        return (known.entries, shared.failure == nil)
    }

    /// The covers the dashboard opens with, unless this is no time for that (``pause()``). One that does not come is left to the job that fetches ahead.
    private func firstCovers(_ addresses: [String], _ progress: @escaping @MainActor (Int, Int) -> Void) async throws {
        let shared = Shared(addresses)
        progress(0, addresses.count)
        try await workers(parts.workers) { [self] in
            while shared.failed < Self.giveUp, try await pause() == nil, let address = shared.next() {
                if case .unreached = try await fetched(address, .cover) { shared.failed += 1 }
                shared.done += 1
                progress(shared.done, addresses.count)
            }
        }
    }

    @ObservationIgnored private var keeping: Task<Void, Never>?

    /// One at a time, or two would write the same file, and an older state could be the last one.
    private func keep() async {
        let before = keeping
        let task = Task {
            await before?.value
            guard let language = opened else { return }
            let kept = KeptLibrary(library: state, market: market, namesAt: namesAt, account: store.account), files = files
            _ = try? await blocking { files.write(language, kept) }
        }
        keeping = task
        await task.value
    }

    // MARK: - Ahead

    /// Covers to fetch, in the order of the list, but for those on the screen.
    private struct Wanted {
        private var order: ArraySlice<String> = []
        private var left: Set<String> = []
        var count: Int { left.count }
        init() {}
        init(_ addresses: [String]) { (order, left) = (addresses[...], Set(addresses)) }
        func contains(_ address: String) -> Bool { left.contains(address) }
        mutating func take(_ address: String) { left.remove(address) }
        mutating func next() -> String? {
            while let address = order.popFirst() { if left.remove(address) != nil { return address } }
            return nil
        }
    }

    @ObservationIgnored private var visible: [String] = []
    @ObservationIgnored private var wanted = Wanted()
    @ObservationIgnored private var broken: [String: Int] = [:]
    @ObservationIgnored private var read: Set<String> = []
    @ObservationIgnored private var offlineUntil: Int64 = 0
    // The covers that got no answer, one after the other: from ``giveUp`` on that is the connection, not the pictures
    @ObservationIgnored private var unreached: [String] = []
    /// The device could not keep what came: nothing is fetched ahead any more until the pictures are deleted or the app starts again.
    @ObservationIgnored private var full = false
    @ObservationIgnored private var toldAt: Int64 = 0

    package func visible(_ ids: [String]) { visible = ids }

    private func goAhead() {
        if state.games.isEmpty || ahead?.isActive == true || full { return }
        offlineUntil = 0
        ahead = XboxJob { [self] in try await runAhead() }
    }

    private func pause() async throws -> CloudPause? {
        if streaming() { return .stream }
        if clock.now() < offlineUntil { return .noNetwork }
        let metered = await parts.metered()
        try Task.checkCancellation()
        return metered ? .metered : nil
    }

    private func runAhead() async throws {
        guard let language = opened else { return }
        let games = state.games.filter(\.playable) + state.games.filter { !$0.playable }
        var seen: Set<String> = []
        let covers = games.compactMap(\.cover).filter { seen.insert($0).inserted }
        while !full {
            let pause = try await pause()
            // Nothing changes through a whole stream
            if pause == .stream, state.ahead?.pause == pause { try await parts.rest(Self.pauseMs); continue }
            let missing = covers.filter { files.kept($0, .cover) == nil }
            // A cover the host does not have is not waited for
            wanted = Wanted(missing.filter { broken[$0, default: 0] < Self.tries })
            let kept = covers.count - missing.count
            let progress = CloudAhead(kept: kept, total: kept + wanted.count, pause: pause)
            if state.ahead != progress { state.ahead = progress }
            if pause != nil { try await parts.rest(Self.pauseMs); continue }
            if wanted.count > 0 { try await fetchCovers(progress.total) } else if try await !records(language, games.map(\.id)) { return }
        }
    }

    /// Fetches what is ``wanted`` until nothing is left or a pause begins.
    private func fetchCovers(_ total: Int) async throws {
        toldAt = clock.now()
        try await workers(parts.workers) { [self] in
            while !full, try await pause() == nil, let address = nextCover() {
                switch try await fetched(address, .cover) {
                case .kept:
                    unreached = []
                    awayMs = Self.offlineMs
                // The host answered, which says nothing of the connection
                case .none(forGood: true): broken[address] = Self.never
                case .full: full = true
                case .unreached, .none:
                    broken[address, default: 0] += 1
                    unreached.append(address)
                    if unreached.count >= Self.giveUp {
                        unreached.forEach { broken[$0] = nil }
                        unreached = []
                        offlineUntil = clock.now() + awayMs
                        awayMs = min(awayMs * 2, Self.awayMostMs)
                    }
                }
                if clock.now() - toldAt >= Self.tellMs {
                    toldAt = clock.now()
                    state.ahead = CloudAhead(kept: total - wanted.count, total: total)
                }
            }
        }
    }

    /// What is on the screen first, then the order of the list.
    private func nextCover() -> String? {
        for id in visible {
            if let cover = state.byID[id]?.cover, wanted.contains(cover) {
                wanted.take(cover)
                return cover
            }
        }
        return wanted.next()
    }

    /// Fetches the full records that are missing among `ids`, until a pause begins; false when there is nothing left to do.
    private func records(_ language: String, _ ids: [String]) async throws -> Bool {
        let files = files
        let there = try await away { files.details(language) }
        // Records that were written before the lists learned of them: the app was closed in between
        let silent = state.games.filter { $0.players == nil && $0.released == nil && there.contains($0.id) && read.insert($0.id).inserted }.map(\.id)
        if !silent.isEmpty { await tell(try await away { silent.compactMap { files.details(language, $0)?.record } }) }
        let parts = Self.chunks(ids.filter { !there.contains($0) && broken[$0, default: 0] < Self.tries }, XboxCatalog.detailsAtOnce)
        if parts.isEmpty { return false }
        let catalog = XboxCatalog(http: http, log: log, market: market, locale: language)
        final class Found { var records: [CloudDetails] = [] }
        let shared = Shared(parts), found = Found()
        func take() -> [CloudDetails] {
            defer { found.records = [] }
            return found.records
        }
        try await workers(min(Self.recordWorkers, self.parts.workers)) { [self] in
            while !full, try await pause() == nil, let part = shared.next() {
                do {
                    let (records, kept) = try await away { () throws(XboxException) in
                        let records = try catalog.details(part)
                        return (records, records.values.reduce(true) { files.write(language, $1) && $0 })
                    }
                    if !kept { full = true }
                    found.records += records.values
                    // Those without a record are not asked for in every round
                    for id in part where records[id] == nil { broken[id] = Self.never }
                } catch let error as XboxException {
                    let offline = error.failure == .noNetwork
                    if offline { offlineUntil = clock.now() + Self.offlineMs }
                    for id in part { broken[id] = offline ? nil : broken[id, default: 0] + 1 }
                }
                // The grid's filter knows more with every record, but a new list for each would keep it busy
                if found.records.count >= Self.factsAtOnce { await tell(take()) }
            }
        }
        await tell(take())
        return true
    }

    /// Puts what the lists need of full `records` into the games.
    private func tell(_ records: [CloudDetails]) async {
        if records.isEmpty { return }
        let now = Dictionary(records.map { ($0.id, $0) }) { $1 }
        state.games = state.games.map { game in
            guard let record = now[game.id] else { return game }
            var game = game
            (game.players, game.released) = (record.players, record.released)
            return game
        }
        await keep()
    }

    // MARK: - One game

    package func kept(_ address: String, _ kind: CloudPicture) -> URL? { files.kept(address, kind) }

    /// What became of a picture that was asked for.
    private enum Fetched: Sendable {
        case kept(URL)
        /// The host has none, or what it sent is no picture; not `forGood`: a fault on its side.
        case none(forGood: Bool)
        case unreached
        case full
    }

    private struct Place: Hashable {
        let address: String
        let kind: CloudPicture
    }

    @ObservationIgnored private var loads: [Place: Task<Fetched, Never>] = [:]

    package func picture(_ address: String, _ kind: CloudPicture) async -> URL? {
        guard case .kept(let file)? = try? await fetched(address, kind) else { return nil }
        return file
    }

    /// Several may wait for the same picture. Throws only when who asks was ended.
    private func fetched(_ address: String, _ kind: CloudPicture) async throws -> Fetched {
        if let file = files.kept(address, kind) { return .kept(file) }
        let place = Place(address: address, kind: kind)
        let load = loads[place] ?? start { [self] in
            defer { loads[place] = nil }
            return await load(address, kind)
        }
        loads[place] = load
        return try await value(of: load)
    }

    private func load(_ address: String, _ kind: CloudPicture) async -> Fetched {
        guard let url = XboxCatalogMedia.url(address, kind.width) else { return .none(forGood: true) }
        let (pictures, files) = (parts.pictures, files)
        let fetched = try? await blocking { () -> Fetched in
            let file: XboxPictureFile?
            do throws(XboxNoPicture) { file = try pictures.fetch(url, version: nil) } catch {
                switch error {
                // A host that asks for a pause has the picture all the same
                case .answered(let code): return .none(forGood: code == 404 || code == 410)
                case .unreached: return .unreached
                }
            }
            guard let file, XboxCatalogMedia.isPicture(file.bytes) else { return .none(forGood: true) }
            // Not for an account that is gone
            if XboxStop.isStopped { return .unreached }
            return files.keep(address, kind, file.bytes).map(Fetched.kept) ?? .full
        }
        return fetched ?? .unreached
    }

    package func details(_ id: String) async -> CloudDetails? { await own { [self] in try await record(id) } }

    private func record(_ id: String) async throws -> CloudDetails? {
        guard let language = opened else { return nil }
        let files = files, catalog = XboxCatalog(http: http, log: log, market: market, locale: language)
        let kept = try await away { files.details(language, id) }
        func ask() async throws -> CloudDetails? {
            let fresh = try await away { () throws(XboxException) in
                let record = try catalog.details([id])[id]
                if let record, !XboxStop.isStopped { files.write(language, record) }
                return record
            }
            if let fresh { tellSoon(fresh) }
            return fresh
        }
        guard let kept else { return try? await ask() }
        // What is kept shows at once; an old record is asked for anew behind it, once in a run
        if parts.wall() - kept.at >= Self.recordFreshMs, refreshed.insert(id).inserted {
            _ = start { do { _ = try await ask() } catch { self.refreshed.remove(id) } }
        }
        return kept.record
    }

    /// Old records asked for anew in this run.
    @ObservationIgnored private var refreshed: Set<String> = []
    @ObservationIgnored private var toTell: [CloudDetails] = []
    @ObservationIgnored private var telling: XboxJob?

    /// The lists learn of single records together: each time all games are gone through and written.
    private func tellSoon(_ record: CloudDetails) {
        toTell.append(record)
        guard toTell.count == 1 else { return }
        telling = XboxJob { [self] in
            try? await parts.rest(Self.togetherMs)
            let records = toTell
            toTell = []
            if !Task.isCancelled { await tell(records) }
        }
    }

    package func facts(_ id: String, early: @escaping @MainActor @Sendable (CloudFacts?) -> Void) async -> CloudFacts? {
        await own { [self] in try await factsOf(id, early) }
    }

    private func factsOf(_ id: String, _ early: @escaping @MainActor @Sendable (CloudFacts?) -> Void) async throws -> CloudFacts? {
        guard let game = state.byID[id] else { return nil }
        // The record names the studio and the year, which tell two games of one name apart
        guard let record = try await record(id) else { return nil }
        let facts = parts.facts
        // Kept facts at once; what is due is asked for behind them and shows the next time
        if let kept = await facts.kept(record), await !facts.busy(record) {
            _ = start { [self] in await facts.of(record) { await self.english(game) } }
            return kept
        }
        return await facts.of(record, early: { found in Task { @MainActor in early(found) } }) { [self] in await english(game) }
    }

    /// The sources know the English names; some games have another one here ("Zaklínač 3").
    private func english(_ game: CloudGame) async -> String {
        guard let opened, !opened.hasPrefix("en") else { return game.name }
        let catalog = XboxCatalog(http: http, log: log, market: market, locale: "en-US")
        // Without an answer the search fails for the same reason, or finds the game by the name there is
        return (try? await away { () throws(XboxException) in try catalog.entries([game.id]) })?[game.id]?.name ?? game.name
    }

    package func played(_ id: String) -> CloudPlayTime? { XboxPlayed.key(store.account, id).flatMap(parts.played.playtime) }

    package var playedChanges: Int { parts.played.changes }

    package func wait(_ id: String) async -> Int? {
        guard let target = state.byID[id]?.target else { return nil }
        let cloud = cloud
        return (try? await optional("wait", nil) { () throws(XboxException) in try cloud.value.wait(target).map { Int($0 / 60) } }) ?? nil
    }

    // What ``running()`` found last; nil when it could not ask
    @ObservationIgnored private var others: [XboxOffering: [String]]?

    package func running() async -> CloudRunning? {
        if state.access != .allowed { return nil }
        let cloud = cloud
        let open = (try? await optional("active sessions", nil) { () throws(XboxException) -> [(XboxOffering, XboxLeftSessions.Active)]? in
            var open: [(XboxOffering, XboxLeftSessions.Active)] = []
            for offering in XboxCloud.cloud {
                do throws(XboxException) { open += try cloud.value.activeSessions(offering).map { (offering, $0) } } catch {
                    // The offering the account has no access to has no sessions either
                    if error.failure != .refused { throw error }
                }
            }
            return open
        }) ?? nil
        others = open.map { Dictionary(grouping: $0, by: \.0).mapValues { $0.map(\.1.address) } }
        guard let open else { return nil }
        guard let (offering, session) = open.first else { return CloudRunning(game: nil, sessions: 0) }
        let game = session.title.flatMap { title in state.games.first { $0.target == XboxTarget(offering, title) } }
        return CloudRunning(game: game, sessions: open.count)
    }

    package func endRunning() async -> Bool {
        guard let sessions = others else { return false }
        let cloud = cloud
        let over = (try? await away { sessions.reduce(true) { cloud.value.end($1.key, $1.value) && $0 } }) ?? false
        if over { others = nil }
        return over
    }

    // MARK: - Settings and signing out

    package func picturesSize() async -> Int64 {
        let files = files
        return (try? await blocking { files.size() }) ?? 0
    }

    package func deletePictures() async {
        await ahead?.end()
        let files = files
        try? await blocking { files.deletePictures() }
        full = false
        state.ahead = CloudAhead(kept: 0, total: Set(state.games.compactMap(\.cover)).count)
    }

    /// The account signs out, or another one signs in: nothing of its lists stays.
    func forget() async {
        await opening?.end()
        await check?.end()
        await glancing?.end()
        await catching?.end()
        await telling?.end()
        toTell = []
        await ahead?.end()
        await endWork()
        await keeping?.value
        // Also when who asks was ended
        await Task { [files, facts = parts.facts] in
            try? await blocking { files.forget() }
            await facts.forget()
        }.value
        opened = nil
        triedAt = nil
        glancedAt = nil
        streamed = false
        uncounted = nil
        refreshed = []
        others = nil
        broken = [:]
        unreached = []
        full = false
        read = []
        state = CloudLibrary()
    }

    /// The shelves may be kept for 6 to 10 minutes, by the service's word.
    static let freshMs: Int64 = 10 * 60_000
    /// After a failed check, when the dashboard is shown again.
    static let againMs: Int64 = 60_000
    static let namesFreshMs: Int64 = 24 * 60 * 60_000
    static let recordFreshMs: Int64 = 7 * 24 * 60 * 60_000
    private static let recordWorkers = 2
    private static let tries = 2
    /// There is none, however often it is asked for (``broken``).
    private static let never = Int.max
    private static let giveUp = 6
    static let offlineMs: Int64 = 30_000
    static let pauseMs: Int64 = 15_000
    /// A picture host that gives nothing is left alone this long at most.
    private static let awayMostMs: Int64 = 8 * 60_000
    /// After a stream, before the games played last are asked for.
    static let settledMs: Int64 = 5_000
    /// After a stream, before the hours are asked for: Microsoft counted a game 22 s after its end (measured 2026-12-29).
    static let countedMs: Int64 = 30_000
    /// Once more when it had not by then.
    static let countedLaterMs: Int64 = 90_000
    /// For how long DELOS's own count stands against an answer that does not know the stream.
    static let countHoldsMs: Int64 = 30 * 60_000
    static let togetherMs: Int64 = 3_000
    private static let tellMs: Int64 = 1_000
    private static let factsAtOnce = 400

    /// The plan by the codes the service gives the account; nil for one that is not known (the owner's, 2026-12-28: XGPSTARTER).
    static func plan(_ codes: Set<String>) -> String? {
        func any(_ parts: String...) -> Bool { codes.contains { code in parts.contains(where: code.uppercased().contains) } }
        if any("ULTIMATE") { return "Game Pass Ultimate" }
        if any("PREMIUM", "STANDARD") { return "Game Pass Premium" }
        if any("ESSENTIAL", "CORE") { return "Game Pass Essential" }
        return any("STARTER") ? "Game Pass Starter Edition" : nil
    }
}

/// The catalogue's pictures and trailers: which address may be asked, a picture's in which size, and whether a file is one.
enum XboxCatalogMedia {
    private static let hosts = [".s-microsoft.com", ".xboxservices.com"]

    /// Whether `address` may play: some of the catalogue's trailers are at Steam (12 of 3933, 2026-12-31).
    static func isTrailer(_ address: String) -> Bool { host(address, hosts + [".steamstatic.com"]) != nil }

    /// The host of `address`; nil when it is not over HTTPS at one of `hosts`.
    private static func host(_ address: String, _ hosts: [String]) -> String? {
        guard let url = URLComponents(string: address), let host = url.host?.lowercased(), url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              hosts.contains(where: host.hasSuffix) else { return nil }
        return host
    }

    /// The picture at `address`, `width` wide, as a JPEG; nil when it is not at one of Microsoft's hosts.
    static func url(_ address: String, _ width: Int) -> String? {
        guard let host = host(address, hosts), let url = URLComponents(string: address) else { return nil }
        return "https://\(host)\(url.percentEncodedPath)?w=\(width)&format=jpg"
    }

    static func isPicture(_ bytes: Data) -> Bool { bytes.count > 100 && (bytes.starts(with: [0xFF, 0xD8, 0xFF]) || bytes.starts(with: [0x89, 0x50, 0x4E, 0x47])) }
}

/// Whether the network in use costs by the byte, kept up to date: asked before every picture.
final class XboxNetwork: Sendable {
    private let monitor = NWPathMonitor()
    private let metered = Mutex<Bool?>(nil)

    init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.metered.withLock { $0 = path.isExpensive || path.isConstrained } }
        monitor.start(queue: DispatchQueue(label: "io.github.meitoncz.delos.xbox.network"))
    }

    deinit { monitor.cancel() }

    func isMetered() async -> Bool {
        if let known = metered.withLock({ $0 }) { return known }
        return await NetworkPath.isMetered()
    }
}
#endif
