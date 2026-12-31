import Foundation
import Network
import Synchronization
import Testing
@testable import DelosData
@testable import DelosHost

@MainActor
@Suite struct HostStoreTests {
    private func record(id: String, name: String, address: HostAddress = HostAddress(host: "192.168.1.5", port: 47989)) throws -> HostRecord {
        let xml = """
        <root status_code="200"><hostname>\(name)</hostname><uniqueid>\(id)</uniqueid><HttpsPort>47984</HttpsPort>\
        <appversion>7.1.431.-1</appversion><PairStatus>0</PairStatus><state>SUNSHINE_SERVER_FREE</state></root>
        """
        let info = try ServerInfo.parse(Data(xml.utf8))
        return HostRecord(firstReply: ServerInfoReply(info: info, address: address, source: .plainHTTP))
    }

    private func suite() -> UserDefaults {
        let name = "delos.tests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    /// Android StartOrderTest: the online paired PCs first, then the others, each group by name; unpaired ones are not listed.
    @Test func onlinePcsComeFirstThenEachGroupByName() throws {
        let pin = HostPin(certificate: Data([1]), httpsPort: 47984)
        func pc(_ name: String, _ online: Bool, paired: Bool = true) throws -> HostRecord {
            var record = try record(id: UUID().uuidString, name: name)
            if paired { record = record.paired(with: pin) }
            record.reachability = online ? .online : .offline
            return record
        }
        let pcs = [try pc("attic", false), try pc("Zeta", true), try pc("Living room", false), try pc("gaming", true), try pc("new", true, paired: false)]
        #expect(HostStore.startOrder(pcs).map(\.name) == ["gaming", "Zeta", "attic", "Living room"])
    }

    @Test func discoverySurvivesOverlappingScreensAndStopsAtLastDeparture() {
        let store = HostStore(defaults: suite())
        store.startDiscovery()
        store.startDiscovery()
        #expect(store.discoveryUsers == 2)
        store.stopDiscovery()
        #expect(store.discoveryUsers == 1)
        store.stopDiscovery()
        #expect(store.discoveryUsers == 0)
        store.stopDiscovery()
        #expect(store.discoveryUsers == 0)
        store.startDiscovery()
        #expect(store.discoveryUsers == 1)
        store.stopDiscovery()
    }

    @Test func onlyPairedPCsAreKeptAcrossLaunchesAndComeBackOffline() throws {
        let defaults = suite()
        let store = HostStore(defaults: defaults)
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: 47984)
        store.store(try record(id: "AAAA", name: "Found PC"))
        store.store(try record(id: "BBBB", name: "Desk PC").paired(with: pin))
        #expect(store.hosts.map(\.name) == ["Desk PC", "Found PC"])

        let again = HostStore(defaults: defaults)
        #expect(again.hosts.map(\.id) == ["BBBB"])
        #expect(again.hosts.first?.pin == pin)
        #expect(again.hosts.first?.reachability == .offline)
    }

    @Test func aStoredRecordThatNoLongerDecodesIsSkipped() throws {
        let defaults = suite()
        let good = try JSONEncoder().encode(try record(id: "CCCC", name: "Good").paired(with: HostPin(certificate: Data([9]), httpsPort: 1)))
        let list = "[{\"id\":42},\(String(decoding: good, as: UTF8.self))]"
        defaults.set(Data(list.utf8), forKey: "hosts")
        #expect(HostStore(defaults: defaults).hosts.map(\.name) == ["Good"])
    }

    @Test func thePINHasFourDigits() {
        for _ in 0..<50 {
            let pin = HostStore.newPIN()
            #expect(pin.count == 4 && pin.allSatisfy(\.isNumber))
        }
    }

    @Test func aRenamedPCKeepsItsNameAcrossLaunchesUntilTheNameIsCleared() throws {
        let defaults = suite()
        let store = HostStore(defaults: defaults)
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: 47984)
        store.store(try record(id: "BBBB", name: "DESKTOP-7Q").paired(with: pin))
        store.rename("BBBB", to: "  Living room PC with a long name  ")
        #expect(store.host("BBBB")?.name == "Living room PC with a lo")
        #expect(store.host("BBBB")?.serverName == "DESKTOP-7Q")
        #expect(HostStore(defaults: defaults).host("BBBB")?.name == "Living room PC with a lo")
        store.rename("BBBB", to: " ")
        #expect(store.host("BBBB")?.name == "DESKTOP-7Q")
        #expect(HostStore(defaults: defaults).host("BBBB")?.customName == nil)
    }

    @Test func aRecordStoredBeforeCustomNamesKeepsTheServerName() throws {
        let defaults = suite()
        let json = try JSONEncoder().encode([try record(id: "DDDD", name: "Old").paired(with: HostPin(certificate: Data([9]), httpsPort: 1))])
        var object = try #require(try JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        object[0]["customName"] = nil
        #expect(object[0]["name"] as? String == "Old")
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: "hosts")
        #expect(HostStore(defaults: defaults).host("DDDD")?.name == "Old")
    }

    @Test func removingAPCForgetsItAndItsPairingAcrossLaunches() throws {
        let defaults = suite()
        let store = HostStore(defaults: defaults)
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: 47984)
        store.store(try record(id: "AAAA", name: "Found PC"))
        store.store(try record(id: "BBBB", name: "Desk PC").paired(with: pin))
        store.remove("BBBB")
        store.remove("ZZZZ")
        #expect(store.hosts.map(\.id) == ["AAAA"])
        #expect(HostStore(defaults: defaults).hosts.isEmpty)
    }

    private func appsFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "delos-apps-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private static let games = [HostApp(id: 1, title: "Desktop"), HostApp(id: 7, title: "Hades", uuid: "U-7", isHDRSupported: true)]

    /// Android `PcRepository.recentApps` reads the "applist" cache file, so a paired PC's games are there at launch.
    @Test func aPairedPCsGameListComesBackAfterALaunch() throws {
        let defaults = suite(), folder = appsFolder()
        let store = HostStore(defaults: defaults, appsDirectory: folder)
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: 47984)
        store.store(try record(id: "6F9619FF-8B86-D011-B42D-00C04FC964FF", name: "Desk PC").paired(with: pin))
        store.keepApps(Self.games, for: "6F9619FF-8B86-D011-B42D-00C04FC964FF")

        #expect(HostStore(defaults: defaults, appsDirectory: folder).apps["6F9619FF-8B86-D011-B42D-00C04FC964FF"] == Self.games)
        #expect(HostStore(defaults: suite(), appsDirectory: folder).apps.isEmpty)
    }

    @Test func unpairingOrRemovingAPCDropsItsKeptGameList() async throws {
        let defaults = suite(), folder = appsFolder()
        let store = HostStore(defaults: defaults, identities: Self.identities, appsDirectory: folder)
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: 47984)
        // The unpair request goes to a closed loopback port and fails at once
        let closed = HostAddress(host: "127.0.0.1", port: 1)
        store.store(try record(id: "AAAA", name: "Attic PC", address: closed).paired(with: pin).markedOffline())
        store.store(try record(id: "BBBB", name: "Desk PC", address: closed).paired(with: pin).markedOffline())
        store.keepApps(Self.games, for: "AAAA")
        store.keepApps(Self.games, for: "BBBB")

        await store.unpair("AAAA")
        store.remove("BBBB")
        #expect(store.apps.isEmpty)
        // Paired again, neither brings the old list back
        store.store(try record(id: "AAAA", name: "Attic PC").paired(with: pin))
        store.store(try record(id: "BBBB", name: "Desk PC").paired(with: pin))
        #expect(HostStore(defaults: defaults, appsDirectory: folder).apps.isEmpty)
    }

    @Test func aPCThatIsNotOnlineOrNotPairedIsNotAskedToUnpair() async throws {
        let store = HostStore(defaults: suite())
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: 47984)
        store.store(try record(id: "AAAA", name: "Found PC"))
        store.store(try record(id: "BBBB", name: "Desk PC").paired(with: pin).markedOffline())
        #expect(await store.unpairOnPC("AAAA") == .notPaired)
        #expect(await store.unpairOnPC("BBBB") == .offline)
        #expect(await store.unpairOnPC("ZZZZ") == .offline)
        #expect(store.host("BBBB")?.pin == pin)
    }

    /// A store whose paired PC answers through `host`: its refresh waits there until the test releases it.
    private func storeWithPairedPC(at host: HoldingHost, defaults: UserDefaults) throws -> HostStore {
        let store = HostStore(defaults: defaults, identities: Self.identities)
        let pin = HostPin(certificate: Data([1, 2, 3]), httpsPort: host.address.port)
        store.store(try record(id: "BBBB", name: "Desk PC", address: host.address).paired(with: pin))
        return store
    }

    private static let identities = ClientIdentityStore(storage: MemoryStorage())

    @Test func anUnpairDuringARefreshStaysUnpaired() async throws {
        let host = try await HoldingHost()
        let defaults = suite()
        let store = try storeWithPairedPC(at: host, defaults: defaults)
        let refresh = Task { await store.refresh("BBBB") }
        await host.waitUntilHolding()

        await store.unpair("BBBB")
        #expect(store.host("BBBB")?.pin == nil)
        // The refresh's answer (here a broken connection) arrives after the unpair
        host.release()
        await refresh.value

        #expect(store.host("BBBB")?.pin == nil)
        #expect(HostStore(defaults: defaults).host("BBBB") == nil)
    }

    @Test func aRenameDuringARefreshIsKept() async throws {
        let host = try await HoldingHost()
        let store = try storeWithPairedPC(at: host, defaults: suite())
        let refresh = Task { await store.refresh("BBBB") }
        await host.waitUntilHolding()

        store.rename("BBBB", to: "Living room")
        host.release()
        await refresh.value

        #expect(store.host("BBBB")?.name == "Living room")
        #expect(store.host("BBBB")?.reachability == .offline)
    }

    /// A PC found at home and typed with its VPN address (`ComputerManagerService.parallelPollPc` of DELOS for Android asks both).
    private func away(local: HostAddress, manual: HostAddress?, remote: HostAddress? = nil, last: HostAddress? = nil) throws -> HostStore {
        let store = HostStore(defaults: suite(), identities: Self.identities)
        var pc = try record(id: "BBBB", name: "Desk PC", address: last ?? local)
        (pc.localAddress, pc.manualAddress, pc.remoteAddress) = (local, manual, remote)
        store.store(pc.markedOffline())
        return store
    }

    private static let closed = HostAddress(host: "127.0.0.1", port: 1)

    @Test func aPCThatDoesNotAnswerAtItsLastAddressIsFoundAtAnotherOne() async throws {
        let vpn = try await HoldingHost(id: "BBBB")
        let store = try away(local: Self.closed, manual: vpn.address)
        await store.refresh("BBBB")
        #expect(store.host("BBBB")?.reachability == .online)
        #expect(store.host("BBBB")?.activeAddress == vpn.address)
    }

    /// The home address reaches nothing and takes the whole time-out: the answer over the VPN does not wait for that.
    @Test func anAddressThatStaysSilentDoesNotHoldTheAnswerUp() async throws {
        let home = try await HoldingHost(), vpn = try await HoldingHost(id: "BBBB")
        let store = try away(local: home.address, manual: vpn.address)
        let took = await ContinuousClock().measure { await store.refresh("BBBB") }
        #expect(store.host("BBBB")?.activeAddress == vpn.address)
        #expect(took < .seconds(4), "\(took)")
    }

    @Test func theLocalNetworkIsTakenBeforeTheOthers() async throws {
        let home = try await HoldingHost(id: "BBBB", delay: 0.1), vpn = try await HoldingHost(id: "BBBB")
        let store = try away(local: home.address, manual: vpn.address, last: vpn.address)
        await store.refresh("BBBB")
        #expect(store.host("BBBB")?.activeAddress == home.address)
    }

    /// Another network may have another PC at the home address.
    @Test func anotherPCAtOneOfItsAddressesIsNotTakenForIt() async throws {
        let other = try await HoldingHost(id: "OTHER"), vpn = try await HoldingHost(id: "BBBB")
        let store = try away(local: other.address, manual: Self.closed, remote: vpn.address)
        await store.refresh("BBBB")
        #expect(store.host("BBBB")?.activeAddress == vpn.address)
        #expect(store.host("BBBB")?.serverName == "Desk PC")
        #expect(store.hosts.count == 1)
        let alone = try away(local: other.address, manual: Self.closed)
        await alone.refresh("BBBB")
        #expect(alone.host("BBBB")?.reachability == .offline)
    }

    @Test func eachAddressIsAskedOnce() throws {
        var pc = try record(id: "BBBB", name: "Desk PC")
        let home = HostAddress(host: "192.168.1.5", port: 47989), vpn = HostAddress(host: "100.64.0.2", port: 47989)
        (pc.localAddress, pc.manualAddress, pc.activeAddress) = (home, vpn, home)
        #expect(pc.addresses == [home, vpn])
    }
}

/// A PC on the loopback interface that answers `/unpair` and holds every other request (a `serverinfo` on its way,
/// over HTTP or HTTPS) until the test releases it, which breaks the connection. With an `id` it answers `serverinfo` as that PC.
private final class HoldingHost: Sendable {
    private final class Held: Sendable {
        let connections = Mutex<[NWConnection]>([])
    }

    let address: HostAddress
    private let listener: NWListener
    private let held: Held

    init(id: String? = nil, delay: TimeInterval = 0) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let held = Held()
        let queue = DispatchQueue(label: "holding-host")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                if let data, data.starts(with: Data("GET /unpair".utf8)) {
                    let body = #"<root status_code="200"/>"#
                    let answer = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                } else if let id, let data, data.starts(with: Data("GET /serverinfo".utf8)) {
                    let body = """
                    <root status_code="200"><hostname>Desk PC</hostname><uniqueid>\(id)</uniqueid><HttpsPort>47984</HttpsPort>\
                    <appversion>7.1.431.-1</appversion><PairStatus>0</PairStatus><state>SUNSHINE_SERVER_FREE</state></root>
                    """
                    let answer = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    queue.asyncAfter(deadline: .now() + delay) {
                        connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    }
                } else {
                    held.connections.withLock { $0.append(connection) }
                }
            }
        }
        let port = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
            let once = Once(continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once.resume(with: .success(Int(listener.port!.rawValue)))
                case .failed(let error): once.resume(with: .failure(error))
                default: break
                }
            }
            listener.start(queue: queue)
        }
        self.listener = listener
        self.held = held
        address = HostAddress(host: "127.0.0.1", port: port)
    }

    deinit {
        listener.cancel()
        release()
    }

    func waitUntilHolding() async {
        for _ in 0..<250 where held.connections.withLock({ $0.isEmpty }) {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func release() {
        held.connections.withLock { connections in
            connections.forEach { $0.cancel() }
            connections.removeAll()
        }
    }
}

private final class MemoryStorage: SecretStorage {
    private let items = Mutex<[String: Data]>([:])

    func read(account: String) throws -> Data? { items.withLock { $0[account] } }
    func write(_ data: Data, account: String) throws { items.withLock { $0[account] = data } }
    func delete(account: String) throws { _ = items.withLock { $0.removeValue(forKey: account) } }
}

@Suite struct StreamPlanTests {
    /// Values of DELOS for Android's getDefaultBitrate for the same inputs.
    @Test(arguments: [
        (1920, 1080, 60, 20000), (1280, 720, 60, 10000), (1920, 1080, 30, 10000),
        (3840, 2160, 120, 113000), (2400, 1080, 60, 26000), (320, 240, 60, 2000),
    ])
    func theDefaultBitrateMatchesAndroid(width: Int, height: Int, fps: Int, kbps: Int) {
        #expect(StreamPlan.defaultBitrateKbps(width: width, height: height, fps: fps) == kbps)
    }

    /// The default when no resolution is chosen is the same on every platform (owner 2026-12-13; Android
    /// `ShellSettingsTest.theDefaultResolutionFollowsTheScreensShapeAndClassOnEveryDevice`): the HD class in the screen's shape
    /// on a phone or handheld, its shape at 1080 lines on an iPad, Apple TV or Mac, whichever way the screen is held.
    @Test(arguments: [
        (1920, 1080, false, 1280, 720),   // AYN Odin 2
        (2400, 1080, false, 1600, 720),   // 20:9 phone
        (1320, 2868, false, 1564, 720),   // iPhone 17 Pro Max
        (1280, 800, false, 1280, 800),    // Steam Deck
        (2064, 2752, true, 1440, 1080),   // iPad Pro 13", portrait
        (2560, 1600, true, 1728, 1080),   // 16:10 tablet
        (3840, 2160, true, 1920, 1080),   // Apple TV 4K, 4K TV
        (1920, 1080, true, 1920, 1080),   // Mac with a 1080p display
        (2560, 1440, true, 1920, 1080),   // Mac with a 1440p display
        (5120, 2880, true, 1920, 1080),   // Mac with a 5K display
        (3440, 1440, true, 2580, 1080),   // 21:9 monitor
        (1280, 800, true, 1280, 800),     // a large screen with fewer lines keeps its own size
    ])
    func theDefaultResolutionFollowsTheScreensShapeAndClass(width: Int, height: Int, large: Bool, streamWidth: Int, streamHeight: Int) {
        #expect(StreamResolution.forDisplay(pixelWidth: width, pixelHeight: height, large: large) == StreamResolution(width: streamWidth, height: streamHeight))
    }

    @Test func theLaunchRequestAndTheStreamShareTheInputKey() {
        var counter: UInt8 = 0
        let plan = StreamPlan(
            app: HostApp(id: 7, title: "Desktop"), settings: StreamSettings(resolution: StreamResolution(width: 1920, height: 1080)),
            display: StreamResolution(width: 2796, height: 1290), decodable: .h264, refreshRate: 120, displaySupportsHDR: true, randomBytes: { n in (0..<n).map { _ in counter &+= 1; return counter } })
        #expect(plan.request.remoteInputKey == Data(plan.configuration.remoteInputKey.key))
        // The IV starts with the key id, big-endian
        let id = plan.request.remoteInputKeyID
        #expect(Array(plan.configuration.remoteInputKey.iv.prefix(4)) == withUnsafeBytes(of: id.bigEndian) { Array($0) })
        #expect(plan.configuration.bitrateKbps == 20000)
        #expect(plan.request.surroundAudioInfo == 0x3 << 16 | 2)
    }
}
