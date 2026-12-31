#if DELOS_XBOX_CLOUD
import Foundation
import Network
import Observation

/// The cloud's servers as the settings show them (`XboxServers.kt`). `servers`: by name, in the order of the list; empty until the login told them, or when
/// it did not (`failed`). `automatic`: the one Microsoft gives. `chosen`: the player's own, also when the login no longer lists it. `ms`: the way there and
/// back, ``silent`` without an answer; one that is missing is on its way. `refused`: those that refused a start and rest for a while.
package struct CloudServers: Equatable, Sendable {
    package static let silent = -1

    package var servers: [String] = []
    package var automatic: String?
    package var chosen: String?
    package var ms: [String: Int] = [:]
    package var refused: Set<String> = []
    package var failed = false

    package init(servers: [String] = [], automatic: String? = nil, chosen: String? = nil, ms: [String: Int] = [:], refused: Set<String> = [], failed: Bool = false) {
        (self.servers, self.automatic, self.chosen, self.ms, self.refused, self.failed) = (servers, automatic, chosen, ms, refused, failed)
    }

    /// The chosen one is not there any more: Automatic plays.
    package var gone: Bool { chosen.map { !servers.isEmpty && !servers.contains($0) } ?? false }
    /// The one that would play now, as far as it is known: until the login tells its servers, the chosen one is taken to be there.
    package var plays: String? { chosen.flatMap { (servers.isEmpty || servers.contains($0)) && !refused.contains($0) ? $0 : nil } ?? automatic }

    /// The servers without an answer or a number at the end.
    fileprivate mutating func arrange() {
        servers = servers.enumerated().sorted { a, b in
            let (x, y) = (ms[a.element].flatMap { $0 == Self.silent ? nil : $0 } ?? .max, ms[b.element].flatMap { $0 == Self.silent ? nil : $0 } ?? .max)
            return (x, a.offset) < (y, b.offset)
        }.map(\.element)
    }

    fileprivate var likely: [String] {
        var seen = Set<String>()
        return ([plays, automatic].compactMap(\.self) + servers).filter { seen.insert($0).inserted }
    }
}

/// The choice of the cloud's server. Nothing is measured but while ``attend()`` runs, and nothing but the choice is kept beyond ``leave()``.
@MainActor package protocol XboxServers: AnyObject {
    var state: CloudServers { get }

    /// The XBOX settings open: the choice is known from now on, whatever the login says later.
    func enter()
    /// The XBOX settings are on the screen: learns the servers and measures those without a number, the likely nearest first; once all are in the list is in
    /// their order. Then does what ``opened()`` asks for, until its caller leaves: a list that closes cuts nothing off.
    func attend() async
    /// The list is about to open: it stands in the order of the numbers.
    func arrange()
    /// The list is open: what is missing, and numbers older than a minute, are to be measured in their places.
    func opened()
    /// The player chose `name`; nil: Automatic.
    func choose(_ name: String?)
    /// The settings are gone, and the numbers with them.
    func leave()
    /// The account is gone, and what servers refused it.
    func forget()
}

@MainActor @Observable package final class XboxLiveServers: XboxServers {
    package private(set) var state = CloudServers()
    /// Whether a stream runs or starts.
    @ObservationIgnored package var streaming: () -> Bool = { false }

    @ObservationIgnored private let tokens: @Sendable () -> XboxTokens
    @ObservationIgnored private let store: any XboxStore
    @ObservationIgnored private let clock: any XboxClock
    @ObservationIgnored private let log: XboxLog
    @ObservationIgnored private let atOnce: Int
    @ObservationIgnored private let rest: @Sendable (Int64) async -> Void
    /// There and back, in ms; nil without an answer.
    @ObservationIgnored private let ping: @Sendable (String) async -> Int?
    /// When the last whole round was in; nil: there was none yet.
    @ObservationIgnored private var roundAt: Int64?
    /// One round at a time; the next waits, since the one before may be cut off with its screen.
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var wanted: AsyncStream<Void>.Continuation?
    /// The settings open: while one screen follows another there may be two.
    @ObservationIgnored private var screens = 0

    init(tokens: @escaping @Sendable () -> XboxTokens, store: any XboxStore, clock: any XboxClock, log: XboxLog, atOnce: Int = 8,
         rest: @escaping @Sendable (Int64) async -> Void = { try? await Task.sleep(for: .milliseconds($0)) }, ping: @escaping @Sendable (String) async -> Int? = XboxAzurePing.ms) {
        (self.tokens, self.store, self.clock, self.log, self.atOnce, self.rest, self.ping) = (tokens, store, clock, log, atOnce, rest, ping)
    }

    package func enter() {
        screens += 1
        show(&state)
    }

    package func attend() async {
        let (asked, ask) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wanted = ask
        await measure()
        for await _ in asked { await refresh() }
    }

    package func opened() { wanted?.yield() }

    func measure() async { await round { await first() } }

    /// The first round, or the rest of it.
    private func first() async {
        state.failed = false
        guard await learn(), roundAt == nil else { return }
        await ask(state.likely.filter { state.ms[$0] == nil })
        guard !Task.isCancelled, state.servers.allSatisfy({ state.ms[$0] != nil }) else { return }
        roundAt = clock.now()
        // The last number is read before the rows go
        await rest(Self.settledMs)
        if !Task.isCancelled { arrange() }
    }

    /// The first round if there was none, else a new one once the numbers are old.
    func refresh() async {
        await round {
            guard let before = roundAt else { return await first() }
            guard clock.now() - before >= Self.freshMs else { return }
            await ask(state.likely)
            if !Task.isCancelled { roundAt = clock.now() }
        }
    }

    private func round(_ what: () async -> Void) async {
        if asking { await withCheckedContinuation { waiting.append($0) } }
        asking = true
        if !Task.isCancelled { await what() }
        // The turn goes on to the next one, without a moment in which another could take it
        if waiting.isEmpty { asking = false } else { waiting.removeFirst().resume() }
    }

    package func arrange() { if roundAt != nil { state.arrange() } }

    package func choose(_ name: String?) {
        store.server = name
        XboxRegions.rested()
        show(&state)
    }

    package func leave() {
        screens = max(0, screens - 1)
        if screens == 0 { clear() }
    }

    package func forget() {
        XboxRegions.rested()
        clear()
    }

    private func clear() {
        var none = CloudServers()
        show(&none)
        state = none
        roundAt = nil
    }

    private func show(_ state: inout CloudServers) {
        let now = clock.now()
        state.chosen = store.server
        state.refused = Set((state.servers + [state.chosen].compactMap(\.self)).filter { XboxRegions.rests($0, now) })
    }

    /// Both logins' servers, each once; false when there are none.
    private func learn() async -> Bool {
        let told: (regions: [XboxRegion], faulty: Bool)?
        do {
            let (tokens, log) = (tokens, log)
            told = try await blocking { () throws(XboxException) in tokens().signedIn ? try Self.regions(tokens(), log) : nil }
        } catch {
            told = nil
        }
        // The settings were left: the interrupted call says nothing about the servers
        guard !Task.isCancelled else { return false }
        guard let (regions, faulty) = told, !regions.isEmpty else {
            var none = CloudServers(failed: true)
            show(&none)
            // The numbers go, and the round that brought them is none any more
            (state, roundAt) = (none, nil)
            return false
        }
        var next = state, seen = Set<String>()
        let automatic = (regions.first(where: \.isDefault) ?? regions[0]).name
        // While a login has a fault, nobody knows whether it still has the chosen one
        let names = (regions.map(\.name) + (faulty ? [store.server].compactMap(\.self) : [])).filter { seen.insert($0).inserted }
        if Set(next.servers) != seen { next.servers = XboxPlaces.near(automatic, names) }
        (next.automatic, next.failed) = (automatic, false)
        show(&next)
        state = next
        return true
    }

    /// What the logins that work list; each is asked only when it is not known, and a refusal or a fault of one says nothing about the other. `faulty`: one is
    /// left out for a fault, not because the account may not use its offer.
    private nonisolated static func regions(_ tokens: XboxTokens, _ log: XboxLog) throws(XboxException) -> (regions: [XboxRegion], faulty: Bool) {
        var regions: [XboxRegion] = [], faulty = false
        for offering in XboxOffering.allCases where offering.isCloud {
            do throws(XboxException) {
                regions += try tokens.streaming(offering).regions
            } catch {
                log.line("servers: \(error)")
                if XboxCloud.forAll.contains(error.failure) { throw error }
                if !XboxCloud.definite(error) { faulty = true }
            }
        }
        return (regions, faulty)
    }

    /// Leaves at once when its caller does: what still waits for an answer is cut off and is no answer.
    private func ask(_ names: [String]) async {
        let ping = ping
        await withTaskGroup(of: (String, Int?).self) { group in
            var left = names[...], running = 0
            while true {
                while running < atOnce, !streaming(), !Task.isCancelled, let name = left.popFirst() {
                    running += 1
                    group.addTask { (name, await Self.limited { await ping(name) }) }
                }
                guard let (name, ms) = await group.next() else { break }
                running -= 1
                if !Task.isCancelled { state.ms[name] = ms ?? CloudServers.silent }
            }
        }
    }

    private nonisolated static func limited(_ call: @escaping @Sendable () async -> Int?) async -> Int? {
        await withTaskGroup(of: Int?.self) { group in
            group.addTask { await call() }
            group.addTask { try? await Task.sleep(for: .milliseconds(limitMs)); return nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// For one server, its name looked up and every try.
    private nonisolated static let limitMs = 5_000
    /// As long as a number takes to come in (`Orbit`).
    static let settledMs: Int64 = 520
    /// So long the numbers are good for another opening of the list.
    static let freshMs: Int64 = 60_000
}

/// The way to Azure in the server's own region, by opening a connection and closing it: nothing is sent. The service's test servers, which its login
/// names, answered nothing at all (2026-12-28), and the names of its servers are Azure's.
enum XboxAzurePing {
    /// Microsoft's own endpoint with one address in every region.
    private static let host = "handler.control.monitor.azure.com"
    private static let tries = 3, waitMs = 2_000

    @Sendable static func ms(_ server: String) async -> Int? {
        let name = server.lowercased()
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return await ms(NWEndpoint.Host("\(name).\(host)"), 443)
    }

    /// The shortest of some tries, so the first one's look for the address does not count. One that did not answer once is not asked again: its row would only
    /// wait longer.
    static func ms(_ host: NWEndpoint.Host, _ port: NWEndpoint.Port) async -> Int? {
        var best: Double?
        for _ in 0..<tries {
            guard let ms = await connect(host, port) else { break }
            best = min(best ?? ms, ms)
        }
        return best.map { max(Int($0.rounded()), 1) }
    }

    private static func connect(_ host: NWEndpoint.Host, _ port: NWEndpoint.Port) async -> Double? {
        let connection = NWConnection(host: host, port: port, using: .tcp), from = ContinuousClock.now
        let answers = AsyncStream<Double?> { stream in
            connection.stateUpdateHandler = { state in
                let ms = (ContinuousClock.now - from) / .milliseconds(1)
                switch state {
                case .ready: stream.yield(ms)
                // Refused comes from the server itself, as fast as any answer; other failures do not
                case .waiting(.posix(.ECONNREFUSED)), .failed(.posix(.ECONNREFUSED)): stream.yield(ms)
                case .waiting, .failed: stream.yield(nil)
                case .cancelled: stream.finish()
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
        let limit = Task { try? await Task.sleep(for: .milliseconds(waitMs)); connection.cancel() }
        defer { limit.cancel(); connection.cancel() }
        return await withTaskCancellationHandler {
            for await answer in answers { return answer }
            return nil
        } onCancel: { connection.cancel() }
    }
}

/// Where Azure's regions are, roughly: enough to ask the likely nearest first.
package enum XboxPlaces {
    private static let at: [String: (north: Int, east: Int)] = [
        "WESTEUROPE": (52, 5), "SWEDENCENTRAL": (61, 17), "UKSOUTH": (51, 0), "EASTUS": (37, -79), "EASTUS2": (37, -78), "NORTHCENTRALUS": (42, -88), "SOUTHCENTRALUS": (29, -98),
        "WESTUS": (37, -122), "WESTUS2": (47, -120), "WESTUS3": (33, -112), "MEXICOCENTRAL": (21, -100), "BRAZILSOUTH": (-23, -47), "CHILECENTRAL": (-33, -71), "JAPANEAST": (36, 140),
        "KOREACENTRAL": (37, 127), "CENTRALINDIA": (19, 74), "SOUTHINDIA": (13, 80), "AUSTRALIAEAST": (-34, 151), "AUSTRALIASOUTHEAST": (-38, 145),
    ]

    /// `names` by their distance from `server`, itself first; those of unknown place at the end, by name.
    package static func near(_ server: String, _ names: [String]) -> [String] {
        let here = at[server.uppercased()]
        return names.map { name in (name == server ? 0 : 1, distance(here, at[name.uppercased()]), name) }.sorted { $0 < $1 }.map(\.2)
    }

    private static func distance(_ a: (north: Int, east: Int)?, _ b: (north: Int, east: Int)?) -> Double {
        guard let a, let b else { return .greatestFiniteMagnitude }
        let east = ((b.east - a.east + 180) % 360 + 360) % 360 - 180
        return hypot(Double(b.north - a.north), Double(east) * cos(Double(a.north + b.north) / 2 * .pi / 180))
    }
}
#endif
