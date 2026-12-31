import DelosHost
import Foundation
import Observation

/// The PCs DELOS knows: the paired ones (stored) and the ones found on the network this session. Each record is
/// updated only by the rules of `HostRecord` (an answer that is not verified never overwrites what pairing stored).
@MainActor
@Observable
public final class HostStore {
    /// Every known PC, paired first, then by name.
    public private(set) var hosts: [HostRecord] = []
    /// The apps of each PC as last loaded, by host id: a paired PC's list is kept on disk and comes back at launch, so the
    /// start screen's card has its games before the library opens (Android `PcRepository.recentApps` reads the "applist"
    /// cache file `ComputerManagerService.java:1001` writes).
    public internal(set) var apps: [String: [HostApp]] = [:]
    /// Called when a PC sent a game list that differs from the one kept before (the Top Shelf drops games it no longer lists).
    @ObservationIgnored public var appsChanged: (@MainActor (String, [HostApp]) -> Void)?

    /// While true no PC is asked anything, found or known: what is kept stays as it is (the interface test walks through the screens
    /// that ask the PCs as they open).
    @ObservationIgnored public var holdsRequests = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let identities: ClientIdentityStore
    @ObservationIgnored private var cachedIdentity: ClientIdentity?
    @ObservationIgnored private var discovery: Task<Void, Never>?
    private(set) var discoveryUsers = 0
    /// Counts each change of trust in a PC (pairing, unpairing). A request that waited across such a change is
    /// dropped: its answer was asked for under the old trust.
    @ObservationIgnored private var trustGenerations: [String: Int] = [:]
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let appsDirectory: URL
    private static let key = "hosts"

    /// - Parameter appsDirectory: where the paired PCs' game lists are kept (nil: ``defaultAppsDirectory``).
    public init(defaults: UserDefaults = .standard, identities: ClientIdentityStore = ClientIdentityStore(), deviceName: String = "DELOS",
                appsDirectory: URL? = nil) {
        self.defaults = defaults
        self.identities = identities
        self.deviceName = deviceName
        self.appsDirectory = appsDirectory ?? Self.defaultAppsDirectory
        hosts = Self.load(defaults)
        for record in hosts where record.pin != nil {
            if let list = loadKeptApps(record.id) { apps[record.id] = list }
        }
    }

    /// Caches/delos-app-lists, like Android's cache directory: a lost list is loaded again when the PC answers.
    public static var defaultAppsDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "delos-app-lists", directoryHint: .isDirectory)
    }

    public var paired: [HostRecord] { hosts.filter { $0.pin != nil } }

    /// The paired PCs as the start screen's PC tab shows them (owner, 2026-12-15; Android PcRepository.kt `startOrder`): the
    /// online ones first, each group by name.
    public var startOrder: [HostRecord] { Self.startOrder(hosts) }

    public static func startOrder(_ hosts: [HostRecord]) -> [HostRecord] {
        hosts.filter { $0.pin != nil }.sorted { a, b in
            let aOnline = a.reachability == .online, bOnline = b.reachability == .online
            if aOnline != bOnline { return aOnline }
            return a.name.lowercased() < b.name.lowercased()
        }
    }

    public func host(_ id: String) -> HostRecord? { hosts.first { $0.id == id } }

    /// The client's key and certificate, created on first use.
    public func identity() throws -> ClientIdentity {
        if let cachedIdentity { return cachedIdentity }
        let identity = try identities.loadOrCreate()
        cachedIdentity = identity
        return identity
    }

    private func client(_ address: HostAddress) throws -> HostClient {
        HostClient(address: address, identity: try identity(), deviceName: deviceName)
    }

    // MARK: Finding PCs

    /// Starts looking for PCs on the local network; each one found is asked for its server info.
    public func startDiscovery() {
        discoveryUsers += 1
        guard discovery == nil else { return }
        discovery = Task { [weak self] in
            for await event in HostDiscovery().events() {
                guard case let .found(found) = event else { continue }
                _ = try? await self?.ask(found.address)
            }
        }
    }

    public func stopDiscovery() {
        guard discoveryUsers > 0 else { return }
        discoveryUsers -= 1
        guard discoveryUsers == 0 else { return }
        discovery?.cancel()
        discovery = nil
    }

    /// Asks a PC at `address` (found or typed) who it is and merges the answer. Returns the record.
    @discardableResult
    public func ask(_ address: HostAddress, typed: Bool = false) async throws -> HostRecord {
        if holdsRequests { throw HostError.unreachable(address.host) }
        let reply = try await client(address).serverInfo(pin: nil)
        var record: HostRecord
        if let known = host(reply.info.uniqueID) {
            // A paired PC is refreshed over its pinned connection; this unverified answer only says it is reachable
            record = try known.updated(with: reply)
        } else {
            record = HostRecord(firstReply: reply)
        }
        if typed { record.manualAddress = address }
        store(record)
        return record
    }

    /// Asks a known PC again (over HTTPS to its pinned certificate once paired), at every address it may have, and stores the
    /// answer; a PC that answers at none is marked offline. The answer goes onto the record as it is when it arrives (a rename made meanwhile
    /// stays), and nothing is stored when the PC was paired or unpaired meanwhile.
    public func refresh(_ id: String) async {
        guard !holdsRequests, let record = host(id), !record.addresses.isEmpty else { return }
        let generation = trustGeneration(id)
        let reply = await reply(of: record)
        guard trustGeneration(id) == generation, let current = host(id) else { return }
        if let reply, let updated = try? current.updated(with: reply) {
            store(updated)
        } else {
            store(current.markedOffline())
        }
    }

    /// How long an answer waits for one from a better address. DELOS for Android waits until the better one gives up, in a poll
    /// that runs all the time; here a screen or a stream's start waits for the answer, and an address of another network takes
    /// ``HostClient``'s whole time-out.
    nonisolated static let betterAddressWait: Duration = .milliseconds(500)

    /// The PC's answer from the best of its addresses, all asked at once (`parallelPollPc` of DELOS for Android); nil when it
    /// answers at none. Another PC's answer (the same address in another network) does not count. A paired PC's answer that did
    /// not prove itself counts only when no address gives a proven one.
    private func reply(of record: HostRecord) async -> ServerInfoReply? {
        let clients = record.addresses.compactMap { try? client($0) }
        let id = record.id, pin = record.pin
        return await withTaskGroup(of: (address: Int, reply: ServerInfoReply?)?.self) { group in
            for (index, client) in clients.enumerated() {
                group.addTask {
                    guard let reply = try? await client.serverInfo(pin: pin), reply.info.uniqueID == id else { return (index, nil) }
                    return (index, reply)
                }
            }
            defer { group.cancelAll() }
            var open = Set(clients.indices), best: (address: Int, reply: ServerInfoReply)?, unproven: (address: Int, reply: ServerInfoReply)?
            while !open.isEmpty, let next = await group.next() {
                // The wait is over
                guard let next else { break }
                open.remove(next.address)
                if let reply = next.reply {
                    if pin != nil, reply.source != .pinnedHTTPS {
                        if next.address < unproven?.address ?? .max { unproven = (next.address, reply) }
                    } else {
                        if best == nil { group.addTask { try? await Task.sleep(for: Self.betterAddressWait); return nil } }
                        if next.address < best?.address ?? .max { best = (next.address, reply) }
                    }
                }
                if let best, !open.contains(where: { $0 < best.address }) { break }
            }
            return (best ?? unproven)?.reply
        }
    }

    /// ``refresh(_:)`` for every paired PC at once (the start screen and Devices, as they open).
    public func refreshPaired() async {
        let ids = paired.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { await self.refresh(id) } }
        }
    }

    // MARK: Pairing

    /// A random four-digit PIN, shown to the user to type on the PC.
    public static func newPIN() -> String {
        String(format: "%04d", Int.random(in: 0...9999))
    }

    /// Pairs with a PC: the user types `pin` on the PC while this waits. A successful pairing pins the PC's
    /// certificate on the record as it is then; a pairing during which the PC was unpaired or paired again is
    /// `.failed` and pins nothing.
    public func pair(_ id: String, pin: String, passphrase: String? = nil) async throws -> PairingOutcome {
        guard let record = host(id), let address = record.activeAddress ?? record.manualAddress ?? record.localAddress else {
            throw HostError.unreachable(id)
        }
        let generation = trustGeneration(id)
        let client = try client(address)
        let info = try await client.serverInfo(pin: nil).info
        let outcome = try await client.pair(pin: pin, passphrase: passphrase, serverInfo: info)
        if case let .paired(hostPin) = outcome {
            guard trustGeneration(id) == generation, let current = host(id) else { return .failed }
            trustChanged(id)
            store(current.paired(with: hostPin))
            await refresh(id)
        }
        return outcome
    }

    /// Forgets the pairing on both sides: locally at once, so no answer still on its way brings the pin back, then the
    /// PC is asked to unpair (the pin stays removed whatever it answers).
    public func unpair(_ id: String) async {
        guard let record = host(id) else { return }
        trustChanged(id)
        store(record.unpaired())
        forgetApps(id)
        if let address = record.activeAddress ?? record.localAddress { try? await client(address).unpair() }
    }

    /// What unpairing a PC from the Devices screen came to (`PcSetup.UnpairResult` of DELOS for Android).
    public enum UnpairResult: Equatable, Sendable {
        case unpaired
        /// The PC is not online: only an online PC can be asked to forget this client.
        case offline
        /// The PC is not paired with this client.
        case notPaired
        /// The PC still reports being paired after the request.
        case failed
        /// The PC did not answer.
        case unreachable
    }

    /// Asks an online PC to forget this client and forgets the pairing here once it has (`PcSetup.unpair`): unlike
    /// ``unpair(_:)``, a PC that cannot be reached keeps its pairing, and the result says why.
    public func unpairOnPC(_ id: String) async -> UnpairResult {
        guard let record = host(id), let address = record.activeAddress, record.reachability == .online else { return .offline }
        guard record.pin != nil else { return .notPaired }
        do {
            let http = try client(address)
            try await http.unpair()
            let info = try await http.serverInfo(pin: nil).info
            guard !info.pairStatus else { return .failed }
        } catch {
            return .unreachable
        }
        trustChanged(id)
        if let current = host(id) { store(current.unpaired()) }
        forgetApps(id)
        return .unpaired
    }

    private func trustGeneration(_ id: String) -> Int { trustGenerations[id, default: 0] }

    private func trustChanged(_ id: String) { trustGenerations[id, default: 0] += 1 }

    // MARK: Managing PCs

    /// Gives a PC a name of its own in DELOS on this device (`PcRepository.rename` of DELOS for Android); a blank name
    /// returns to the PC's own name. The name is trimmed and at most ``maxNameLength`` characters.
    public func rename(_ id: String, to name: String) {
        guard var record = host(id) else { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
        record.customName = clean.isEmpty ? nil : clean
        store(record)
    }

    /// The longest name of a PC, in characters (the rename field of DELOS for Android takes 24).
    public static let maxNameLength = 24

    /// What sending the Wake-on-LAN packet to a PC did (`WakeResult` of DELOS for Android).
    public enum WakeResult: Equatable, Sendable {
        /// The packet went out; whether the PC wakes cannot be known.
        case sent
        /// The PC never told its MAC address, so it cannot be woken from here.
        case noMAC
        /// The packet could not be sent.
        case failed
    }

    /// Sends the Wake-on-LAN packet to every known address of a PC and to the broadcast address.
    public func wake(_ id: String) async -> WakeResult {
        guard let record = host(id), let mac = record.macAddress else { return .noMAC }
        var addresses: [HostAddress] = []
        for address in [record.activeAddress, record.localAddress, record.manualAddress, record.remoteAddress] {
            if let address, !addresses.contains(address) { addresses.append(address) }
        }
        return await WakeOnLan.wake(macAddress: mac, addresses: addresses) > 0 ? .sent : .failed
    }

    /// Quits the app that runs on a paired PC (`cancel`), then asks the PC again so its record knows. Throws what the
    /// PC answered (`HostError.refused`: it did not quit the app).
    public func quitApp(_ id: String) async throws {
        let (client, _, pin) = try pairedClient(id)
        try await client.cancel(pin: pin)
        await refresh(id)
    }

    // MARK: Apps

    /// Loads a paired PC's apps.
    @discardableResult
    public func loadApps(_ id: String) async throws -> [HostApp] {
        if holdsRequests { return apps[id] ?? [] }
        guard let record = host(id), let pin = record.pin,
              let address = record.activeAddress ?? record.localAddress ?? record.manualAddress else { return [] }
        let generation = trustGeneration(id)
        let list = try await client(address).appList(pin: pin)
        // The apps of a PC that was unpaired meanwhile are not kept
        if trustGeneration(id) == generation, apps[id] != list {
            keepApps(list, for: id)
            appsChanged?(id, list)
        }
        return list
    }

    /// Takes [list] as the PC's apps and keeps it on disk for the next launch (`ComputerManagerService.java:1001` writes the
    /// "applist" cache file of DELOS for Android).
    func keepApps(_ list: [HostApp], for id: String) {
        apps[id] = list
        guard let file = appsFile(id), let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: appsDirectory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// Drops the PC's apps, here and on disk (unpaired or removed: its list was loaded under the old trust).
    private func forgetApps(_ id: String) {
        apps[id] = nil
        if let file = appsFile(id) { try? FileManager.default.removeItem(at: file) }
    }

    /// The list kept for [id] (`PcRepository.loadCachedApps` of DELOS for Android); nil when there is none or it does not decode.
    private func loadKeptApps(_ id: String) -> [HostApp]? {
        guard let file = appsFile(id), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode([HostApp].self, from: data)
    }

    /// The file of [id]'s list; the id comes from the PC, so it is percent-encoded to one safe file name
    /// (`CacheHelper.requireSafeComponent` of DELOS for Android).
    private func appsFile(_ id: String) -> URL? {
        guard !id.isEmpty, let name = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return appsDirectory.appending(path: name + ".json", directoryHint: .notDirectory)
    }

    /// A client for a paired PC's requests (launch, resume, quit, box art).
    public func pairedClient(_ id: String) throws -> (HostClient, HostRecord, HostPin) {
        guard !holdsRequests, let record = host(id), let pin = record.pin, let address = record.activeAddress ?? record.localAddress ?? record.manualAddress else {
            throw HostError.unreachable(id)
        }
        return (try client(address), record, pin)
    }

    // MARK: Storage

    /// Removes a PC from DELOS (`PcSetup.remove`): it is forgotten here, pairing included, and can be found and paired
    /// again. The PC itself is not asked to unpair.
    public func remove(_ id: String) {
        guard host(id) != nil else { return }
        trustChanged(id)
        hosts.removeAll { $0.id == id }
        forgetApps(id)
        persist()
    }

    func store(_ record: HostRecord) {
        if let index = hosts.firstIndex(where: { $0.id == record.id }) { hosts[index] = record } else { hosts.append(record) }
        hosts.sort { ($0.pin != nil ? 0 : 1, $0.name.lowercased()) < ($1.pin != nil ? 0 : 1, $1.name.lowercased()) }
        persist()
    }

    private func persist() {
        // Only paired PCs are kept across launches; found ones are found again
        if let data = try? JSONEncoder().encode(hosts.filter { $0.pin != nil }) { defaults.set(data, forKey: Self.key) }
    }

    private static func load(_ defaults: UserDefaults) -> [HostRecord] {
        guard let data = defaults.data(forKey: key), let records = try? JSONDecoder().decode([LenientRecord].self, from: data) else { return [] }
        return records.compactMap(\.record).map { $0.markedOffline() }
    }

    /// One stored record; one that no longer decodes is skipped instead of losing every PC.
    private struct LenientRecord: Decodable {
        let record: HostRecord?
        init(from decoder: any Decoder) throws {
            record = try? HostRecord(from: decoder)
        }
    }
}
