import Foundation

/// A game the store looks up (MetadataSubject of DELOS for Android): `key` names its record. `match` picks the providers' entry for `name`, which is
/// only asked for when a search is due. `timeOnly`: neither HDR facts nor Steam's tags are asked for.
package struct MetadataSubject: Sendable {
    let key: String
    let name: @Sendable () async -> String
    let timeOnly: Bool
    let match: @Sendable (_ name: String, _ candidates: [MetadataCandidate]) -> MetadataCandidate?

    package init(key: String, name: @escaping @Sendable () async -> String, timeOnly: Bool,
                 match: @escaping @Sendable (_ name: String, _ candidates: [MetadataCandidate]) -> MetadataCandidate?) {
        self.key = key; self.name = name; self.timeOnly = timeOnly; self.match = match
    }

    /// A PC's game, known by its title.
    init(title: String) {
        self.init(key: MetadataPolicy.literalKey(title), name: { title }, timeOnly: false) { MetadataPolicy.chooseMatch(hostName: $0, candidates: $1) }
    }
}

/// Title identities belong to the host, while provider identities and manual choices belong to this store.
/// No host refresh, artwork fetch or UI work is started by constructing it.
public actor MetadataStore {
    private struct Record: Codable { let schema: Int; let data: GameMetadata }
    /// The record format written now, and the ones still read.
    static let schema = 8
    static let readableSchemas: Set<Int> = [6, 7, 8]
    private struct Pending { let id: UUID; let task: Task<GameMetadataState, Error> }
    private let providers: any MetadataProviders
    private let cache: DiskCache
    private let now: @Sendable () -> Int64
    private let network = MetadataRequestGate()
    private var states: [String: GameMetadataState] = [:]
    private var pending: [String: Pending] = [:]
    /// Who waits for the details of a record, by its key, before the rest of its lookup.
    private var awaiting: [String: [UUID: @Sendable (GameMetadata) -> Void]] = [:]

    public init(providers: any MetadataProviders = HTTPMetadataProviders(), cache: DiskCache? = nil,
                now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        self.providers = providers
        self.cache = cache ?? DiskCache(directory: Self.defaultDirectory(),
                                        budget: 32 * 1024 * 1024, maxEntryBytes: 1024 * 1024)
        self.now = now
    }

    /// Where the lookups are kept: Application Support/game-metadata; on tvOS, which allows writes only under the
    /// caches, Caches/game-metadata (a lost lookup is asked again). [tvOS] is a parameter so a test can use that path.
    static func defaultDirectory(tvOS: Bool = MetadataStore.isTVOS) -> URL {
        let base = FileManager.default.urls(for: tvOS ? .cachesDirectory : .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("game-metadata", isDirectory: true)
    }

    #if os(tvOS)
    static let isTVOS = true
    #else
    static let isTVOS = false
    #endif

    /// Whether a metadata service is configured; without one every lookup answers "unavailable" and nothing is requested.
    public nonisolated var available: Bool { providers.available }

    /// Returns cached state without starting a network request. Call again after a completed operation for its state.
    public func state(for title: String) async -> GameMetadataState { await state(key: Self.key(title)) }

    private func state(key: String) async -> GameMetadataState {
        if let state = states[key] { return state }
        let bytes = await cache.data(for: key)
        if let state = states[key] { return state }
        let record = bytes.flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
        // Schema 7 added the overview's details; a schema 6 record is the same record without them. Schema 8 details may
        // carry Steam's media: older details stay shown but are due, so the next details lookup fetches them again
        var data = record.map { Self.readableSchemas.contains($0.schema) } == true ? record?.data : nil
        if let schema = record?.schema, schema < Self.schema { data?.detailsUpdatedAt = 0 }
        let state = GameMetadataState(data: data, resolved: data != nil, error: Self.problem(data))
        states[key] = state
        return state
    }

    /// Concurrent lookups for the same title share one operation. Cancellation cancels that shared operation.
    @discardableResult
    public func lookup(title: String, force: Bool = false, builtIn: Bool = false) async throws -> GameMetadataState {
        if builtIn || Self.isBuiltIn(title) { return GameMetadataState(resolved: true) }
        guard !Self.key(title).isEmpty else { return GameMetadataState(resolved: true) }
        return try await lookup(MetadataSubject(title: title), force: force)
    }

    private func lookup(_ game: MetadataSubject, force: Bool) async throws -> GameMetadataState {
        try await operation(key: game.key, coalesce: true) { try await self.refresh(game, force: force) }
    }

    /// The record of [game]: from the device, looked up or refreshed when that is due, and with the matched entry's details. [early] is told the record as
    /// soon as its details are answered, also when another caller asked for them: the time to beat may take seconds longer.
    package func record(_ game: MetadataSubject, early: @escaping @Sendable (GameMetadata) -> Void = { _ in }) async -> GameMetadata? {
        let id = UUID()
        awaiting[game.key, default: [:]][id] = early
        defer {
            awaiting[game.key]?[id] = nil
            if awaiting[game.key]?.isEmpty == true { awaiting[game.key] = nil }
        }
        _ = await state(key: game.key)
        tellDetails(key: game.key)
        _ = try? await lookup(game, force: false)
        _ = await details(key: game.key)
        return states[game.key]?.data
    }

    /// What the device has of [game], however old.
    package func kept(_ game: MetadataSubject) async -> GameMetadata? { await state(key: game.key).data }

    /// Whether [game] is being looked up right now, so that what is kept of it may still be a part.
    package func busy(_ game: MetadataSubject) -> Bool { states[game.key]?.loading == true }

    /// Tells those who wait for them that the details are there, or that they failed; once each.
    private func tellDetails(key: String) {
        guard let data = states[key]?.data, data.detailsUpdatedAt > 0 || data.detailsFailedAt > 0 else { return }
        for one in awaiting.removeValue(forKey: key)?.values ?? [:].values { one(data) }
    }

    /// Nothing of any game stays, in memory or on the device.
    package func forget() async {
        for one in pending.values { one.task.cancel() }
        for one in pending.values { _ = try? await one.task.value }
        states = [:]
        await cache.removeAll()
    }

    public func search(_ query: String) async throws -> [MetadataCandidate] {
        guard providers.available else { throw MetadataError.unavailable }
        return try await network.withPermit { try await self.providers.search(query.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Persist the chosen identity before secondary providers run; evidence from a different game is never carried over.
    @discardableResult
    public func select(title: String, candidate: MetadataCandidate) async throws -> GameMetadataState {
        guard !candidate.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MetadataError.invalidRequest }
        let game = MetadataSubject(title: title)
        return try await operation(key: game.key, coalesce: false) {
            guard self.providers.available else { return await self.unavailable(key: game.key) }
            return try await self.selectCandidate(game, candidate: candidate)
        }
    }

    @discardableResult
    public func reset(title: String) async throws -> GameMetadataState {
        let game = MetadataSubject(title: title)
        return try await operation(key: game.key, coalesce: false) {
            await self.clear(key: game.key)
            return try await self.refresh(game, force: true)
        }
    }

    private static func key(_ title: String) -> String { MetadataPolicy.literalKey(title) }
    private static func isBuiltIn(_ title: String) -> Bool {
        ["desktop", "remoteinput", "remotemonitor", "steambigpicture"].contains(key(title))
    }
    /// The overview's details of [title]'s matched game: the cached ones, fetched first when they are due (none yet, older
    /// than 7 days, or a failed fetch outside its backoff). A failure keeps what was cached and starts the backoff; a game
    /// IGDB does not know is stored as "no details" until the next refresh. Nil without a matched game.
    public func details(title: String) async -> GameDetails? { await details(key: Self.key(title)) }

    private func details(key: String) async -> GameDetails? {
        let initial = await state(key: key)
        guard var data = initial.data, let candidate = data.candidate else { return nil }
        guard providers.available, MetadataPolicy.detailsDue(data, now: now()) else { return data.details }
        do {
            let fetched = try await network.withPermit { try await self.providers.details(candidate.id) }
            // The game may have been matched again meanwhile: the details are only kept for the same one
            guard var current = states[key]?.data, current.candidate?.id == candidate.id else { return data.details }
            current.details = fetched?.id == candidate.id ? fetched : nil
            current.detailsUpdatedAt = now(); current.detailsFailedAt = 0
            data = current
        } catch {
            guard !Task.isCancelled, var current = states[key]?.data, current.candidate?.id == candidate.id else { return data.details }
            current.detailsFailedAt = now()
            data = current
        }
        try? await persist(data, key: key)
        states[key]?.data = data
        tellDetails(key: key)
        return data.details
    }

    /// [data] with its entry's details as the provider has them now, or with the time it failed.
    private func withDetails(_ data: GameMetadata, _ candidate: MetadataCandidate) async throws -> GameMetadata {
        var data = data
        do {
            let fetched = try await providers.details(candidate.id)
            data.details = fetched?.id == candidate.id ? fetched : nil
            data.detailsUpdatedAt = now(); data.detailsFailedAt = 0
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            data.detailsFailedAt = now()
        }
        return data
    }

    private func unavailable(key: String) async -> GameMetadataState {
        var state = await state(key: key)
        state.loading = false; state.resolved = true; state.error = .unavailable
        states[key] = state
        return state
    }
    private func clear(key: String) async {
        await cache.remove(key)
        states[key] = GameMetadataState()
    }
    private func operation(key: String, coalesce: Bool,
                           body: @escaping @Sendable () async throws -> GameMetadataState) async throws -> GameMetadataState {
        if coalesce, let old = pending[key] { return try await Self.value(old.task) }
        let old = pending[key]
        let id = UUID()
        let task = Task {
            if let old { _ = try? await old.task.value }
            try Task.checkCancellation()
            return try await body()
        }
        pending[key] = Pending(id: id, task: task)
        defer { if pending[key]?.id == id { pending[key] = nil } }
        return try await Self.value(task)
    }
    private nonisolated static func value(_ task: Task<GameMetadataState, Error>) async throws -> GameMetadataState {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let state = try await task.value
            try Task.checkCancellation()
            return state
        } onCancel: { task.cancel() }
    }

    private func refresh(_ game: MetadataSubject, force: Bool) async throws -> GameMetadataState {
        let key = game.key
        let initial = await state(key: key)
        guard providers.available else { return await unavailable(key: key) }
        if !force && !MetadataPolicy.refreshDue(initial.data, now: now()) { return initial }
        states[key] = GameMetadataState(data: initial.data, loading: true, resolved: initial.resolved, error: initial.error)
        defer { states[key]?.loading = false }
        do {
            return try await network.withPermit {
                let candidate: MetadataCandidate?
                if let manual = initial.data, manual.manual, let selected = manual.candidate {
                    guard let refreshed = try await self.providers.game(selected.id) else { throw MetadataError.malformedResponse }
                    candidate = refreshed
                } else {
                    let name = await game.name()
                    candidate = game.match(name, try await self.providers.search(name))
                }
                try Task.checkCancellation()
                if let candidate {
                    return try await self.resolve(game, candidate: candidate, manual: initial.data?.manual ?? false,
                                                  previous: initial.data, force: force)
                }
                return try await self.save(GameMetadata(updatedAt: self.now()), key: key)
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            var failed = initial.data ?? GameMetadata()
            failed.updatedAt = 0; failed.igdbFailedAt = now()
            // A failed disk write must not defeat the in-memory retry window either.
            try? await persist(failed, key: key)
            let result = GameMetadataState(data: failed, resolved: true, error: .updateFailed)
            states[key] = result
            return result
        }
    }

    private func selectCandidate(_ game: MetadataSubject, candidate: MetadataCandidate) async throws -> GameMetadataState {
        let key = game.key
        let selected = GameMetadata(candidate: candidate, manual: true)
        _ = try await save(selected, key: key)
        states[key]?.loading = true
        defer { states[key]?.loading = false }
        return try await network.withPermit {
            try await self.resolve(game, candidate: candidate, manual: true, previous: nil, force: true)
        }
    }

    private func resolve(_ game: MetadataSubject, candidate: MetadataCandidate, manual: Bool,
                         previous: GameMetadata?, force: Bool) async throws -> GameMetadataState {
        var result = previous.flatMap { $0.candidate?.id == candidate.id ? $0 : nil } ?? GameMetadata()
        result.candidate = candidate; result.manual = manual; result.igdbFailedAt = 0
        let started = now()
        // A page waits for the ratings: they are asked for first and told at once. Not dated yet, so an interrupted lookup is due again
        if game.timeOnly {
            result.updatedAt = 0
            if MetadataPolicy.detailsDue(result, now: started) { result = try await withDetails(result, candidate) }
            try? await persist(result, key: game.key)
            states[game.key] = GameMetadataState(data: result, loading: true, resolved: true)
            tellDetails(key: game.key)
            try Task.checkCancellation()
        }
        if !game.timeOnly, force || !MetadataPolicy.isBackedOff(result.pcgwFailedAt, now: started) {
            do {
                result.hdr = try await providers.hdr(steamAppIDs: candidate.steamAppIDs, name: candidate.name)
                result.pcgwFailedAt = 0
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                result.pcgwFailedAt = now()
            }
        }
        if force || !MetadataPolicy.isBackedOff(result.hltbFailedAt, now: started) {
            do {
                result.completion = try await providers.completion(steamAppIDs: candidate.steamAppIDs, name: candidate.name)
                result.hltbFailedAt = 0
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                result.hltbFailedAt = now()
            }
        }
        if game.timeOnly || candidate.steamAppIDs.isEmpty { result.steamTags = []; result.steamFailedAt = 0 }
        else if force || !MetadataPolicy.isBackedOff(result.steamFailedAt, now: started) {
            do { result.steamTags = try await providers.steamTags(candidate.steamAppIDs); result.steamFailedAt = 0 }
            catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                result.steamFailedAt = now()
            }
        }
        try Task.checkCancellation()
        result.updatedAt = [result.pcgwFailedAt, result.hltbFailedAt, result.steamFailedAt].contains(where: { $0 > 0 }) ? 0 : now()
        return try await save(result, key: game.key)
    }
    private func persist(_ data: GameMetadata, key: String) async throws {
        try await cache.store(JSONEncoder().encode(Record(schema: Self.schema, data: data)), for: key)
    }
    private func save(_ data: GameMetadata, key: String) async throws -> GameMetadataState {
        try await persist(data, key: key)
        let state = GameMetadataState(data: data, resolved: true, error: Self.problem(data))
        states[key] = state
        return state
    }
    private static func problem(_ data: GameMetadata?) -> MetadataProblem? {
        guard let data else { return nil }
        if data.igdbFailedAt > 0 { return .updateFailed }
        if data.pcgwFailedAt > 0 || data.hltbFailedAt > 0 { return .partial }
        return nil // Android deliberately lets missing Steam tags fall back to genres without a warning.
    }
}

/// At most two title resolutions at once, matching Android's network gate. Waiters are cancellation-aware.
actor MetadataRequestGate {
    private var permits: Int
    init(permits: Int = 2) { self.permits = permits }
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []
    func withPermit<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await body()
    }
    private func acquire() async throws {
        try Task.checkCancellation()
        if permits > 0 { permits -= 1; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { waiters.append((id, continuation)) }
            }
        } onCancel: { Task { await self.cancel(id) } }
    }
    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.0 == id }) else { return }
        waiters.remove(at: index).1.resume(throwing: CancellationError())
    }
    private func release() {
        if waiters.isEmpty { permits += 1 }
        else { waiters.removeFirst().1.resume() }
    }
}
