#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation
import Network
import Synchronization
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The choice of the cloud's server: what is asked and when, the order, and what plays (XboxServersTest.kt).
    @MainActor @Suite final class Servers {
        /// What was pinged, and the answers.
        private final class Pings: Sendable {
            private let state = Mutex<(asked: [String], way: @Sendable (String) -> Int?)>(([], { ["AUSTRALIAEAST": 280, "UKSOUTH": 40, "WESTEUROPE": 18, "SWEDENCENTRAL": 31][$0] }))
            var asked: [String] { state.withLock { $0.asked } }
            var way: @Sendable (String) -> Int? {
                get { state.withLock { $0.way } }
                set { state.withLock { $0.way = newValue } }
            }
            func clear() { state.withLock { $0.asked = [] } }
            func ms(_ server: String) -> Int? { state.withLock { $0.asked.append(server); return $0.way }(server) }
        }

        private let clock = FakeClock(), log = XboxLog { _ in }, pings = Pings(), waited = Lines(), streaming = Mutex(false)
        private let service: FakeService
        private let store: FakeStore
        private let tokens: XboxTokens
        private let servers: XboxLiveServers
        private let names = ["AUSTRALIAEAST", "UKSOUTH", "WESTEUROPE", "NOWHERE", "SWEDENCENTRAL"]
        private var now: CloudServers { servers.state }

        init() {
            service = FakeService(clock)
            store = FakeStore(Secrets.refresh)
            store.account = "me"
            tokens = XboxTokens(service, clock, store, log)
            servers = XboxLiveServers(tokens: { [tokens] in tokens }, store: store, clock: clock, log: log, atOnce: 1, rest: { [waited] in waited.add("\($0)") }, ping: { [pings] in pings.ms($0) })
            servers.streaming = { [unowned self] in self.streaming.withLock { $0 } }
            login(names)
        }

        deinit { XboxRegions.rested() }

        private nonisolated static func answer(_ regions: [String]) -> HttpsAnswer {
            FakeService.ok(["gsToken": .text(Secrets.gsToken), "durationInSeconds": 14_400, "offeringSettings": ["regions": .list(regions.map { name -> Json in
                ["name": .text(name), "baseUri": .text("https://\(name.lowercased()).xboxlive.com"), "isDefault": .flag(name == "WESTEUROPE")]
            })]])
        }

        private func login(_ regions: [String]) {
            service.override = { r, _ in
                switch r.step {
                case "cloud login": Self.answer(regions)
                case "free cloud login": FakeService.error(403, "OfferingAccessDenied")
                default: nil
                }
            }
        }

        private func offline() { service.override = { _, _ throws(XboxNoAnswer) in throw XboxNoAnswer(reason: "offline") } }

        /// Until `done`, or ten seconds.
        private func until(_ done: () -> Bool) async {
            for _ in 0..<1000 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(done())
        }

        @Test func theLikelyNearestAreAskedFirstAndTheListEndsInTheOrderOfTheNumbers() async {
            await servers.measure()
            #expect(pings.asked == ["WESTEUROPE", "UKSOUTH", "SWEDENCENTRAL", "AUSTRALIAEAST", "NOWHERE"], "Microsoft's own, then by distance, an unknown place last")
            #expect(now.servers == ["WESTEUROPE", "SWEDENCENTRAL", "UKSOUTH", "AUSTRALIAEAST", "NOWHERE"])
            #expect(now.automatic == "WESTEUROPE" && now.ms["NOWHERE"] == CloudServers.silent)
            #expect(!now.failed, "the free offer refuses this account and that says nothing")
            #expect(waited.all == ["520"], "the last number is read first")
            pings.clear()
            await servers.measure()
            await servers.refresh()
            #expect(pings.asked.isEmpty, "known numbers are not asked for again within the minute")
        }

        @Test func oldNumbersChangeInTheirPlaces() async throws {
            await servers.measure()
            let order = now.servers
            try clock.sleep(XboxLiveServers.freshMs)
            pings.way = { ["UKSOUTH": 10, "WESTEUROPE": 60][$0] ?? 90 }
            await servers.refresh()
            #expect(now.servers == order && now.ms["UKSOUTH"] == 10)
            servers.arrange()
            #expect(now.servers.first == "UKSOUTH", "the next opening has the new order")
        }

        @Test func signedOutAsksNobody() async {
            let store = FakeStore(), nobody = XboxTokens(service, clock, store, log)
            let out = XboxLiveServers(tokens: { nobody }, store: store, clock: clock, log: log, rest: { _ in }, ping: { [pings] in pings.ms($0) })
            await out.measure()
            await out.refresh()
            #expect(service.requests.isEmpty && pings.asked.isEmpty && out.state.failed)
        }

        @Test func leavingCutsOffWhatStillWaitsAndTheNextScreenFinishesIt() async {
            let first = Mutex(true), asking = Lines()
            let both = XboxLiveServers(tokens: { [tokens] in tokens }, store: store, clock: clock, log: log, rest: { _ in }) { server in
                guard first.withLock({ $0 }) else { return 7 }
                asking.add(server)
                try? await Task.sleep(for: .seconds(60))
                return nil
            }
            both.enter()
            let one = Task { await both.measure() }
            await until { !asking.all.isEmpty }
            both.enter()
            let two = Task { await both.measure() }
            first.withLock { $0 = false }
            one.cancel()
            both.leave()
            await one.value
            await two.value
            #expect(both.state.ms == Dictionary(uniqueKeysWithValues: names.map { ($0, 7) }), "what was cut off is no answer")
            both.leave()
            #expect(both.state == CloudServers())
        }

        @Test func theSavedServerIsThereBeforeTheLoginAnswers() async {
            store.server = "UKSOUTH"
            servers.enter()
            #expect(service.requests.isEmpty, "nobody was asked")
            #expect(now.chosen == "UKSOUTH" && now.plays == "UKSOUTH")
            await servers.measure()
            servers.leave()
            #expect(now == CloudServers(chosen: "UKSOUTH"), "nothing but the choice stays")
        }

        @Test func withoutANetworkTheSavedServerIsNotGone() async {
            store.server = "UKSOUTH"
            offline()
            servers.enter()
            await servers.measure()
            #expect(now.failed && !now.gone && now.plays == "UKSOUTH")
            login(names)
            await servers.measure()
            #expect(!now.failed && now.ms.count == names.count)
        }

        /// The device slept past the login's end and wakes before its Wi-Fi: the round from before is worth nothing.
        @Test func aLoginThatFailsAfterAWholeRoundIsMadeUpFor() async throws {
            for opens in [true, false] {
                login(names)
                await servers.measure()
                #expect(now.ms.count == names.count)
                try clock.sleep(15_000_000)
                offline()
                await servers.measure()
                #expect(now == CloudServers(failed: true))
                login(names)
                if opens { await servers.refresh() } else { await servers.measure() }
                #expect(Set(now.servers) == Set(names) && Set(now.ms.keys) == Set(names), "the servers and all their numbers")
                #expect(now.servers.first == "WESTEUROPE", "in their order")
                servers.leave()
            }
        }

        @Test func aFaultOfOneLoginLeavesTheOthersServers() async throws {
            let names = names
            for broken in ["free cloud login", "cloud login"] {
                for fault in [FakeService.error(503, "Down"), FakeService.ok(["nothing": "in it"])] {
                    // The logins are asked anew
                    try clock.sleep(15_000_000)
                    service.override = { r, _ in r.step == broken ? fault : r.step.hasSuffix("cloud login") ? Self.answer(names) : nil }
                    servers.leave()
                    await servers.measure()
                    #expect(Set(now.servers) == Set(names) && !now.failed, "\(broken), HTTP \(fault.code)")
                }
            }
            try clock.sleep(15_000_000)
            service.override = { r, _ in r.step.hasSuffix("cloud login") ? FakeService.error(503, "Down") : nil }
            servers.leave()
            await servers.measure()
            #expect(now.failed, "none answered")
        }

        /// The two logins need not list the same servers: while one has a fault, the chosen one is not "no longer offered", and stays in the list.
        @Test func aChosenServerIsNotGoneWhileTheLoginThatHasItHasAFault() async throws {
            store.server = "SWEDENCENTRAL"
            func ask(broken: HttpsAnswer) async throws {
                try clock.sleep(15_000_000)
                servers.leave()
                service.override = { r, _ in
                    switch r.step {
                    case "cloud login": broken
                    case "free cloud login": Self.answer(["WESTEUROPE", "UKSOUTH"])
                    default: nil
                    }
                }
                await servers.measure()
            }
            try await ask(broken: FakeService.error(503, "Down"))
            #expect(!now.gone && now.plays == "SWEDENCENTRAL")
            #expect(now.servers.contains("SWEDENCENTRAL") && now.ms["SWEDENCENTRAL"] == 31, "it can be seen and measured")
            // A login that has no such offer for the account says for good that its servers are not there
            try await ask(broken: FakeService.error(403, "OfferingAccessDenied"))
            #expect(now.gone && now.plays == "WESTEUROPE")
        }

        @Test func leavingDuringTheLoginIsNoAnswerOfIt() async {
            store.server = "UKSOUTH"
            let asked = Mutex(false)
            service.override = { r, _ throws(XboxNoAnswer) in
                guard r.step == "cloud login" else { return nil }
                asked.withLock { $0 = true }
                while !XboxStop.isStopped { Thread.sleep(forTimeInterval: 0.005) }
                throw XboxNoAnswer(reason: "interrupted")
            }
            servers.enter()
            let page = Task { await servers.measure() }
            await until { asked.withLock { $0 } }
            page.cancel()
            servers.leave()
            await page.value
            #expect(now == CloudServers(chosen: "UKSOUTH"))
        }

        @Test func thePageGoesOnWithWhatAClosedListAskedFor() async throws {
            offline()
            servers.enter()
            let page = Task { await servers.attend() }
            await until { now.failed }
            login(names)
            // The list opens, and closes at once: it only asked
            servers.opened()
            servers.choose("AUSTRALIAEAST")
            await until { Set(now.ms.keys) == Set(names) && waited.all.count == 1 }
            #expect(now.plays == "AUSTRALIAEAST" && now.ms["AUSTRALIAEAST"] == 280, "every circle has its end")
            pings.clear()
            try clock.sleep(XboxLiveServers.freshMs)
            servers.opened()
            await until { pings.asked.count == names.count }
            page.cancel()
            await page.value
            #expect(Set(pings.asked) == Set(names), "old numbers, once each")
        }

        @Test func whatRefusedOneAccountIsNothingToTheNext() async throws {
            store.server = "UKSOUTH"
            await servers.measure()
            tokens.refuse(try tokens.region(.cloud))
            servers.enter()
            #expect(now.plays == "WESTEUROPE")
            // Signed out, and another one is in
            store.server = nil
            servers.forget()
            #expect(now == CloudServers())
            store.server = "UKSOUTH"
            servers.enter()
            await servers.measure()
            #expect(try now.plays == "UKSOUTH" && tokens.region(.cloud).name == "UKSOUTH")
        }

        @Test func aStreamAsksNobodyAndTheRestFollowsLater() async {
            let streaming = Mutex(false)
            servers.streaming = { streaming.withLock { $0 } }
            pings.way = { name in if name == "UKSOUTH" { streaming.withLock { $0 = true } }; return 5 }
            await servers.measure()
            #expect(pings.asked == ["WESTEUROPE", "UKSOUTH"])
            streaming.withLock { $0 = false }
            pings.way = { _ in 7 }
            await servers.measure()
            #expect(Array(pings.asked.dropFirst(2)) == ["SWEDENCENTRAL", "AUSTRALIAEAST", "NOWHERE"], "only those without a number")
            #expect(now.ms["UKSOUTH"] == 5 && now.ms["NOWHERE"] == 7)
        }

        @Test func eightAtOnceAndNoMore() async {
            login((1...19).map { "R\($0)" } + ["WESTEUROPE"])
            let running = Mutex((now: 0, most: 0))
            let many = XboxLiveServers(tokens: { [tokens] in tokens }, store: store, clock: clock, log: log, rest: { _ in }) { _ in
                running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                try? await Task.sleep(for: .milliseconds(10))
                running.withLock { $0.now -= 1 }
                return 1
            }
            await many.measure()
            #expect(running.withLock { $0.most } <= 8 && many.state.ms.count == 20)
        }

        @Test func theChoicePlaysAndFallsBackWhenItIsGoneOrRefuses() async throws {
            await servers.measure()
            servers.choose("UKSOUTH")
            #expect(try store.server == "UKSOUTH" && now.plays == "UKSOUTH" && tokens.region(.cloud).name == "UKSOUTH")
            tokens.refuse(try tokens.region(.cloud))
            #expect(try tokens.region(.cloud).name == "WESTEUROPE")
            servers.leave()
            await servers.measure()
            #expect(now.plays == "WESTEUROPE" && now.refused == ["UKSOUTH"])
            servers.choose("UKSOUTH")
            #expect(now.plays == "UKSOUTH", "chosen again it may try again")
            store.server = "GONE"
            servers.leave()
            await servers.measure()
            #expect(now.gone && now.plays == "WESTEUROPE")
            servers.choose(nil)
            #expect(store.server == nil)
        }

        @Test func eachAccountHasItsOwnChoice() throws {
            let prefs = try #require(UserDefaults(suiteName: "xbox-servers-test"))
            defer { prefs.removePersistentDomain(forName: "xbox-servers-test") }
            XboxPrefs.setServer(prefs, "a", "UKSOUTH")
            #expect(XboxPrefs.server(prefs, "a") == "UKSOUTH" && XboxPrefs.server(prefs, "b") == nil)
            XboxPrefs.setServer(prefs, "a", nil)
            #expect(XboxPrefs.server(prefs, "a") == nil)
        }

        @Test func theWayIsAConnectionAndARefusedOneIsAnAnswerToo() async throws {
            let listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { $0.start(queue: .global()) }
            listener.start(queue: .global())
            await until { listener.state == .ready }
            let port = try #require(listener.port)
            #expect(try #require(await XboxAzurePing.ms("127.0.0.1", port)) >= 1)
            listener.cancel()
            await until { listener.state == .cancelled }
            #expect(try #require(await XboxAzurePing.ms("127.0.0.1", port)) >= 1)
            #expect(await XboxAzurePing.ms("a.b") == nil, "no name of a host")
        }
    }
}
#endif
