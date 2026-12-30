#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The cloud against the scripted service: who is let in, what the titles say, and that no session is ever left open (XboxCloudTest.kt).
    @Suite final class Cloud {
        private let clock = FakeClock()
        private let service: FakeService
        private let lines = Lines()
        private let log: XboxLog
        private let store = FakeStore(Secrets.refresh)
        private let tokens: XboxTokens
        private let cloud: XboxCloud
        private var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

        init() {
            service = FakeService(clock)
            log = lines.log
            tokens = XboxTokens(service, clock, store, log)
            cloud = XboxCloud(service, tokens, store, clock, log)
        }

        deinit {
            XboxRegions.rested()
            try? left.starting()
        }

        private var left: XboxLeftSessions {
            XboxLeftSessions(store: store, log: log, clock: clock) { [service, tokens, log] in XboxApi(service, tokens, .windows, log, $0) }
        }

        /// The answers of some steps; nil: no network.
        private func answer(_ answers: [String: HttpsAnswer?]) {
            service.override = { r, _ throws(XboxNoAnswer) in
                guard let answer = answers[r.step] else { return nil }
                guard let answer else { throw XboxNoAnswer(reason: "offline") }
                return answer
            }
        }

        private func silent() { #expect(Secrets.found(in: lines.text).isEmpty, "\(lines.text)") }

        // MARK: - Logins

        @Test func aRefusedLoginSaysWhyAndLeavesTheOtherAlone() throws {
            answer(["cloud login": FakeService.error(403, "OfferingAccessDenied")])
            let both = try cloud.logins()
            #expect(both[0].grant == nil && both[0].meaning == "The account has no access to this offer.")
            #expect(both[0].refusal?.status == 403 && both[0].refusal?.code == "OfferingAccessDenied")
            #expect(both[1].grant?.market == "CZ" && both[1].grant?.regions.map(\.name) == ["Second", "First"] && both[1].meaning == "Allowed.")
            #expect(service.requests.contains { $0.url == "https://xgpuwebf2p.gssv-play-prod.xboxlive.com/v2/login/user" && $0.body!.contains(#""offeringId":"xgpuwebf2p""#) })
            answer(["cloud login": HttpsAnswer(code: 404, body: ""), "free cloud login": HttpsAnswer(code: 503, body: "")])
            #expect(try cloud.logins().map(\.meaning) == ["The offer is not available in this country.", XboxFailure.serviceDown.sentence])
            answer(["cloud login": HttpsAnswer?.none])
            #expect(end { () throws(XboxException) in _ = try cloud.logins() }?.failure == .noNetwork, "no network is no answer about the account")
            silent()
        }

        @Test func aTestServerIsANameAndNothingElse() {
            for (host, taken) in [("a.b.example", true), ("192.168.1.1", false), ("a.example:80", false), ("a.example/x", false), ("localhost", false)] {
                let o: JsonObject = ["gsToken": "t", "offeringSettings": ["regions": [["name": "R", "baseUri": "https://r.xboxlive.com", "networkTestHostname": .text(host)]]]]
                #expect((XboxTokens.readGrant(o, 0)?.regions.first?.testHost != nil) == taken, "\(host)")
            }
        }

        // MARK: - Titles

        private func title(_ id: String, entitled: Bool = false, programs: [String] = [], free: Bool = false) -> JsonObject {
            ["titleId": .text(id), "details": ["productId": .text("9product\(id)"), "hasEntitlement": .flag(entitled), "isFreeInStore": .flag(free),
                                               "programs": .list(programs.map(Json.text)), "userSubscriptions": ["GPULTIMATE"], "supportedInputTypes": ["Controller"],
                                               "maxSessionLengthInSeconds": 3600]]
        }

        @Test func theRightsOfEveryTitleAreCountedWithoutNamingOne() throws {
            answer(["titles": FakeService.ok(["totalItems": 5, "results": .list([
                title(Secrets.title, entitled: true, programs: ["GPULTIMATE"]), title("B", programs: ["GPULTIMATE"]), title("C", entitled: true, programs: ["BYOG"]),
                title("D", programs: ["OTHER"], free: true), ["details": [:]]].map(Json.object))])])
            let titles = try cloud.titles(.cloud)
            #expect(titles.map(\.id) == [Secrets.title, "B", "C", "D"], "an entry without an id cannot be played")
            #expect(titles.map(\.playable) == [true, true, true, false])
            #expect(XboxTitleCounts(titles: titles).lines.prefix(5) == [
                "4 titles, 3 playable by the rule of the specification", "hasEntitlement: 2; in the plan: 2; free in the store: 1",
                "hasEntitlement and in the plan: 1; only hasEntitlement: 1; only in the plan: 1; neither: 1", "Only hasEntitlement, by program: BYOG 1",
                "Programs: GPULTIMATE 2, BYOG 1, OTHER 1"])
            #expect(titles[2].rights == "hasEntitlement yes, in the plan no, free in the store no, programs BYOG, subscriptions GPULTIMATE, own programs none, inputs Controller, longest session 60 min")
            #expect(lines.all.contains { $0.contains("5 stated, 5 sent, more to come no") })
            let request = service.requests.last!
            #expect(request.url == "https://first.xboxlive.com/v2/titles" && request.headers["Authorization"] == "Bearer \(Secrets.gsToken)xgpuweb")
            #expect(XboxTitleCounts(titles: []).lines == ["0 titles, 0 playable by the rule of the specification"])
            silent()
        }

        private func titles(_ n: Int) -> [XboxTitle] { (1...n).map { XboxTitle.read(.cloudFree, title("\($0)"))! } }
        private static func ids(_ r: XboxRequest) -> [String] { parseObject(r.body!)!["Products"]!.list!.compactMap(\.string) }

        @Test func namesComeFromThePublicCatalogueInPartsWithoutTheAccount() throws {
            service.override = { r, _ in
                if r.step != "title names" { return nil }
                let ids = Self.ids(r)
                // One part as a map, one as a list, and one product without a name
                if ids.count == XboxCatalog.atOnce { return FakeService.ok(["Products": .object(JsonObject(ids.map { ($0.lowercased(), ["ProductTitle": .text("Game \($0)")]) }))]) }
                return FakeService.ok(["Products": [["StoreId": .text(ids[0]), "ProductTitle": .text(Secrets.game)], ["StoreId": .text(ids[1])]]])
            }
            let names = try cloud.names(titles(XboxCatalog.atOnce + 2), market: "CZ", locale: "cs-CZ")
            #expect(names.count == XboxCatalog.atOnce + 1 && names["9PRODUCT7"] == "Game 9PRODUCT7" && names["9PRODUCT\(XboxCatalog.atOnce + 1)"] == Secrets.game)
            let asked = service.requests.filter { $0.step == "title names" }
            #expect(asked.count == 2 && asked.allSatisfy { $0.headers["Authorization"] == nil && $0.url.contains("market=CZ&language=cs-CZ") })
            silent()
        }

        @Test func aPartOfTheNamesThatDoesNotComeIsAskedForAgainAndThenLeftOut() throws {
            // The first part comes at the second try, the second part never
            service.override = { r, before in
                if r.step != "title names" { return nil }
                if before != 1 { return HttpsAnswer(code: 504, body: "") }
                return FakeService.ok(["Products": .list(Self.ids(r).map { ["StoreId": .text($0), "ProductTitle": "Game"] })])
            }
            #expect(try cloud.names(titles(XboxCatalog.atOnce + 2), market: "CZ", locale: "cs-CZ").count == XboxCatalog.atOnce)
            #expect(service.count("title names") == 4)
            answer(["title names": HttpsAnswer(code: 504, body: "")])
            #expect(end { () throws(XboxException) in _ = try cloud.names(titles(2), market: "CZ", locale: "cs-CZ") }?.failure == .serviceDown)
        }

        // MARK: - One session

        private let waits = Box<[XboxQueue]>([])

        private func session(notEnded: @escaping @Sendable () -> Void = {}) -> XboxSession {
            XboxSession(XboxApi(service, tokens, .windows, log, .cloud), tokens, store, clock, log, notEnded: notEnded, waiting: { [waits] queue in waits.value.append(queue) })
        }

        /// Plays a title and leaves; `then` runs while it plays.
        @discardableResult
        private func play(_ session: XboxSession? = nil, _ then: (XboxSession) throws(XboxException) -> Void = { _ in }) -> XboxException? {
            let session = session ?? self.session()
            defer { session.close() }
            return end { () throws(XboxException) in
                try session.start(XboxTarget(.cloud, Secrets.title), locale: "cs-CZ", timezoneOffsetMinutes: 60)
                try then(session)
            }
        }

        private func states(_ names: String...) { service.states = names.map { FakeService.state($0) } }

        @Test func aQueueIsAskedForItsLengthNowAndThenAndTheSessionIsEnded() {
            service.states = [FakeService.state("Provisioning")] + Array(repeating: FakeService.state("WaitingForResources"), count: 40)
                + [FakeService.state("ReadyToConnect"), FakeService.state("Provisioned")]
            service.override = { r, before in r.step == "waiting time" && before == 1 ? HttpsAnswer(code: 500, body: "") : nil }
            let failure = play { session in
                #expect(session.states == ["play", "Provisioning", "WaitingForResources", "ReadyToConnect", "Provisioned"])
                #expect(session.queueMs == 40_000)
                #expect(waits.value == [XboxQueue(state: "Provisioning", waitSeconds: nil), XboxQueue(state: "WaitingForResources", waitSeconds: 400),
                                                  XboxQueue(state: "WaitingForResources", waitSeconds: nil), XboxQueue(state: "WaitingForResources", waitSeconds: 400)],
                        "at once and every 15 s, and a failed question changes nothing")
                let body = parseObject(service.requests.first { $0.step == "session start" }!.body!)!
                #expect(body.text("titleId") == Secrets.title && body.text("serverId") == "" && body.child("settings")?.text("osName") == "windows")
                #expect(store.pendingSession!.hasPrefix("xgpuweb https://first.xboxlive.com/v5/sessions/cloud/\(Secrets.session) "), "while it plays, a crash can still end it")
            }
            #expect(failure == nil && service.steps().last == "DELETE session end" && store.pendingSession == nil)
            silent()
        }

        @Test func everyCallOfASessionGoesToTheChosenRegion() throws {
            states("ReadyToConnect", "Provisioned")
            store.server = "Second"
            play()
            let hosts = Set(service.requests.filter { $0.url.contains("/v5/sessions/") && $0.step != "active sessions" }.map { URLComponents(string: $0.url)!.host! })
            #expect(hosts == ["second.xboxlive.com"])
            store.server = "Gone"
            #expect(try tokens.region(.cloud).name == "First", "a region the login no longer lists")
        }

        @Test func aGameOnTheServicesOwnServerIsFoundFromAChosenOne() throws {
            store.server = "Second"
            @Sendable func list(_ paths: String...) -> HttpsAnswer { FakeService.ok(["sessions": .list(paths.map { ["sessionPath": .text($0)] })]) }
            service.override = { r, _ in
                r.step != "active sessions" ? nil : r.url.contains("second.") ? list("/v5/sessions/cloud/both") : list("/v5/sessions/cloud/both", "/v5/sessions/cloud/there")
            }
            #expect(try cloud.active(.cloud) == ["https://second.xboxlive.com/v5/sessions/cloud/both", "https://first.xboxlive.com/v5/sessions/cloud/there"], "each once, each at its own host")
            service.override = { r, _ in r.step != "active sessions" ? nil : r.url.contains("first.") ? FakeService.error(500, "Down") : list() }
            #expect(try cloud.active(.cloud).isEmpty, "the second look keeps no start back")
            store.server = nil
            let before = service.count("active sessions")
            answer(["active sessions": list()])
            _ = try cloud.active(.cloud)
            #expect(service.count("active sessions") == before + 1, "Automatic asks once")
        }

        @Test func aRegionThatRefusesGivesWayToTheDefaultForAWhile() throws {
            states("ReadyToConnect", "Provisioned")
            store.server = "Second"
            service.override = { r, _ in r.step == "session start" && r.url.contains("second.") ? FakeService.error(400, "RegionNotAllowed") : nil }
            func starts() -> [String] { service.requests.filter { $0.step == "session start" }.map { String($0.url.dropFirst(8).prefix { $0 != "." }) } }
            #expect(play() == nil)
            #expect(starts() == ["second", "first"] && store.pendingSession == nil)
            states("ReadyToConnect", "Provisioned")
            #expect(play() == nil)
            #expect(starts() == ["second", "first", "first"], "not tried again at once")
            try clock.sleep(XboxRegions.refusedMs)
            #expect(try tokens.region(.cloud).name == "Second")
            // The default's own refusal is the start's
            store.server = nil
            answer(["session start": FakeService.error(400, "NotEntitled")])
            #expect(play()?.code == "NotEntitled" && starts().count == 4)
        }

        private let refusals = Lines()
        private func telling() -> XboxSession {
            XboxSession(XboxApi(service, tokens, .windows, log, .cloud), tokens, store, clock, log, serverRefused: { [refusals] in refusals.add($0) })
        }

        /// The look at the running sessions is a server's first answer of a start, and may be its refusal.
        @Test func aChosenServerThatRefusesTheListOfSessionsGivesWayToo() throws {
            func starts() -> [String] { service.requests.filter { $0.step == "session start" }.map(\.url) }
            for status in [401, 403, 500, 503] {
                XboxRegions.rested()
                refusals.forget()
                service.forget()
                store.server = "Second"
                states("ReadyToConnect", "Provisioned")
                service.override = { r, _ in r.step == "active sessions" && r.url.contains("second.") ? FakeService.error(status, "RegionNotAllowed") : nil }
                #expect(play(telling()) == nil)
                #expect(starts() == ["https://first.xboxlive.com/v5/sessions/cloud/play"], "\(status)")
                #expect(try tokens.region(.cloud).name == "First")
                #expect(refusals.all == ["Second"], "it rests, and the player is told once")
            }
            // What plays on another device is still asked about, now that the default's list was looked at
            XboxRegions.rested()
            service.forget()
            let other = FakeService.ok(["a": ["path": "v5/sessions/cloud/tv"]])
            service.override = { r, _ in r.step != "active sessions" ? nil : r.url.contains("second.") ? FakeService.error(403, "RegionNotAllowed") : other }
            #expect(play(telling())?.code == "other_session")
            // And one the chosen server itself lists is no refusal of it
            answer(["active sessions": other])
            #expect(play(telling())?.code == "other_session")
            #expect(try service.count("session start") == 0 && tokens.region(.cloud).name == "Second")
        }

        @Test func theDefaultGetsThePatienceAChosenServerUsedUp() throws {
            store.server = "Second"
            states("ReadyToConnect", "Provisioned")
            let lost = Lines()
            service.override = { r, _ in
                guard r.step == "session state" else { return nil }
                if !r.url.contains("second.") {
                    guard lost.all.isEmpty else { return nil }
                    lost.add("the default's first answer")
                }
                return FakeService.error(503, "Down")
            }
            #expect(play(telling()) == nil)
            #expect(try tokens.region(.cloud).name == "First" && refusals.all == ["Second"])
        }

        @Test func aRefusalOfEveryServerIsNoneOfTheChosenOnes() throws {
            store.server = "Second"
            for (name, refusal) in [("NoPlaytime", FakeService.error(400, "NoPlaytime")), ("Down", FakeService.error(503, "Down"))] {
                service.forget()
                answer(["session start": refusal])
                #expect(play(telling())?.code == name)
                #expect(service.requests.filter { $0.step == "session start" }.map { String($0.url.dropFirst(8).prefix { $0 != "." }) } == ["second", "first"], "the default had its try")
                #expect(try tokens.region(.cloud).name == "Second" && refusals.all.isEmpty, "\(name): the next game tries it again")
            }
            // The default takes the start and the session then fails
            service.override = { r, _ in r.step == "session start" && r.url.contains("second.") ? FakeService.error(400, "RegionNotAllowed") : nil }
            states("Failed")
            #expect(play(telling()) != nil)
            #expect(try tokens.region(.cloud).name == "Second" && refusals.all.isEmpty)
        }

        @Test func aGameOnAnotherDeviceIsNeverEndedWithoutAsking() throws {
            answer(["active sessions": FakeService.ok(["sessions": [["sessionPath": "/v5/sessions/cloud/other-1/"], ["path": "/v5/titles/x"]]])])
            #expect(play()?.code == "other_session")
            #expect(service.count("session start") == 0 && service.count("session end") == 0, "nothing was started or ended")
            // The player agreed: it goes, and the list that lags behind is no obstacle
            let open = try cloud.active(.cloud)
            #expect(open == ["https://first.xboxlive.com/v5/sessions/cloud/other-1"] && cloud.end(.cloud, open))
            states("Provisioned")
            #expect(play() == nil && service.count("session end") == 2)
        }

        @Test func aRefusedStartLeavesNothing() {
            answer(["session start": FakeService.error(400, "NoPlaytime")])
            #expect(play() == XboxException(.cannotStart, "session start", 400, "NoPlaytime"))
            #expect(store.pendingSession == nil && service.count("session end") == 0 && service.count("session start") == 1, "a refusal has no session to end, and is not repeated")
            states("Failed")
            answer([:])
            #expect(play()?.failure == .refused)
            #expect(service.steps().last == "DELETE session end" && store.pendingSession == nil, "one that failed later is ended")
        }

        @Test func aStartWhoseAnswerWasLostIsFoundInTheListAndEnded() {
            let service = service
            func active(_ list: Json) { service.override = { r, _ throws(XboxNoAnswer) in
                if r.step == "session start" { throw XboxNoAnswer(reason: "offline") }
                return r.step == "active sessions" && service.count("session start") > 0 ? HttpsAnswer(code: 200, body: list.description) : nil
            } }
            func ends() -> [String] { service.requests.filter { $0.step == "session end" }.map(\.url) }
            active([["sessionPath": "v5/sessions/cloud/lost-1", "titleId": .text(Secrets.title)], ["sessionPath": "v5/sessions/cloud/tv", "titleId": "ANOTHER"],
                    ["sessionPath": "v5/sessions/cloud/silent"]])
            #expect(play()?.failure == .noNetwork)
            #expect(ends() == ["https://first.xboxlive.com/v5/sessions/cloud/lost-1"], "one of another title, or of none, is another device's")
            #expect(store.pendingSession == nil)
            // Still offline at the end: asked again
            service.override = { r, _ throws(XboxNoAnswer) in
                if r.step == "session start" || r.step == "active sessions" && service.count("session start") > 1 { throw XboxNoAnswer(reason: "offline") }
                return nil
            }
            play()
            #expect(store.pendingSession == nil, "nothing for the next start of the app, when it may play somewhere else")
            answer(["active sessions": FakeService.ok(["path": "v5/sessions/cloud/lost-2", "titleId": .text(Secrets.title)])])
            cloud.endLeft()
            #expect(ends().last == "https://first.xboxlive.com/v5/sessions/cloud/lost-2")
            let asked = service.count("active sessions")
            cloud.endLeft()
            #expect(service.count("active sessions") == asked, "and then it is over")
        }

        @Test func anUnansweredStartIsForgottenSoonAndByAnotherAccount() throws {
            let later = FakeService.ok(["sessionPath": "v5/sessions/cloud/later", "titleId": .text(Secrets.title)])
            answer(["session start": HttpsAnswer?.none])
            play()
            answer(["active sessions": later])
            try clock.sleep(40_000)
            cloud.endLeft()
            #expect(service.count("session end") == 0, "the same game, on the TV by now")
            store.account = "a"
            answer(["session start": HttpsAnswer?.none])
            play()
            store.account = "b"
            answer(["active sessions": later])
            cloud.endLeft()
            #expect(service.count("session end") == 0)
        }

        @Test func aSessionIsEndedWithItsOwnAccountOnly() throws {
            // The login learns the account: it is there before
            _ = try tokens.streaming(.cloud)
            func line(_ path: String, _ account: String, _ at: Int64) -> String { "xgpuweb https://first.xboxlive.com/v5/sessions/cloud/\(path) \(account) \(at)" }
            func ended() -> [String] { service.requests.filter { $0.step == "session end" }.map { String($0.url.split(separator: "/").last!) } }
            store.pendingSession = [line("hers", "b", now), line("mine", "a", now), line("unknown", "-", now), line("old", "a", now - 25 * 60 * 60_000)].joined(separator: "\n")
            store.account = nil
            cloud.endLeft()
            #expect(ended() == ["unknown"], "whose sign-in this is, is not known yet")
            store.account = "a"
            cloud.endLeft()
            #expect(ended() == ["unknown", "mine"] && store.pendingSession == nil)
        }

        @Test func anEndThatWasNotConfirmedIsTriedUntilItIs() {
            states("Provisioned")
            service.override = { r, before throws(XboxNoAnswer) in if r.step == "session end", before < 3 { throw XboxNoAnswer(reason: "offline") } else { nil } }
            let told = Box(0)
            #expect(play(session { told.value += 1 }) == nil)
            #expect(told.value == 1)
            left.endInTime()
            #expect(store.pendingSession == nil && service.count("session end") == 4)
        }

        /// Signed out, or another account in its place, while a game plays: its session is ended with the token it was started with, never with another's.
        @Test func aSessionThatPlaysIsEndedWithItsOwnAccountAfterASignOut() throws {
            states("Provisioned")
            let signIn = XboxSignIn(http: service, clock: clock, log: log)
            for another in [false, true] {
                service.override = { _, _ in nil }
                if !tokens.signedIn || another { tokens.signIn(try signIn.await(signIn.start())) }
                let failure = play { _ throws(XboxException) in
                    tokens.signOut()
                    guard another else { return }
                    let live = FakeService.ok(["Token": .text(Secrets.xsts), "DisplayClaims": ["xui": [["uhs": .text(Secrets.hash), "gtg": .text(Secrets.gamertag), "xid": "2533274899999999"]]]])
                    answer(["user token": live, "web token": live, "streaming token": live, "cloud login": FakeService.ok(["gsToken": "another account's", "offeringSettings": [
                        "regions": [["name": "First", "baseUri": "https://first.xboxlive.com/", "isDefault": true]]]])])
                    tokens.signIn(try signIn.await(signIn.start()))
                    #expect(try tokens.streaming(.cloud).token == "another account's")
                }
                #expect(failure == nil)
                #expect(service.requests.last { $0.step == "session end" }?.headers["Authorization"] == "Bearer \(Secrets.gsToken)xgpuweb")
                #expect(store.pendingSession == nil)
            }
            #expect(service.count("session end") == 2)
        }

        /// A network that is back after minutes: the tries start over instead of sleeping on.
        @Test func aNewReasonStartsTheWaitsOver() {
            states("Provisioned")
            answer(["session end": HttpsAnswer?.none])
            play()
            let waits = Box<[Int64]>([])
            left.endInTime { [service] wait in
                waits.value.append(wait)
                if waits.value.count == 5 { service.override = { _, _ in nil } }
                return waits.value.count == 5
            }
            #expect(waits.value == [3_000, 5_000, 10_000, 20_000, 40_000], "woken in the fifth wait, done at once")
            #expect(store.pendingSession == nil)
            answer(["session end": HttpsAnswer?.none])
            play()
            waits.value = []
            left.endInTime { waits.value.append($0); return waits.value.count == 5 }
            #expect(waits.value[5..<7] == [3_000, 5_000], "then from the start")
        }

        /// The clean-up of an unanswered start may ask for half a minute: a player who starts the next game and leaves again must get away.
        @Test func aStartThatWaitsForAnothersCleanUpCanBeLeft() throws {
            let asked = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0), over = DispatchSemaphore(value: 0)
            _ = try tokens.streaming(.cloud)
            left.unanswered(.cloud, Secrets.title)
            service.override = { r, before in
                guard r.step == "active sessions", before == 0 else { return nil }
                asked.signal()
                go.wait()
                return FakeService.ok(["results": []])
            }
            let left = left
            Thread.detachNewThread { left.endUnanswered(); over.signal() }
            asked.wait()
            let failure = Box<XboxFailure?>(nil), session = session(), title = Secrets.title
            let next = XboxThread("next") {
                do throws(XboxException) { try session.start(XboxTarget(.cloud, title), locale: "cs-CZ", timezoneOffsetMinutes: 60) } catch { failure.value = error.failure }
            }
            next.stop.stop()
            #expect(next.join(ms: 5_000), "it does not wait")
            #expect(failure.value == .cancelled)
            go.signal()
            over.wait()
        }

        /// B while the console's start is under way: its session is ended all the same, though nobody waits for the answer.
        @Test func aConsoleStartThatWasLeftIsEndedWhenItIsAnswered() throws {
            let asked = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0), over = DispatchSemaphore(value: 0)
            let api = XboxApi(service, tokens, .windows, log)
            _ = try api.consoles()
            service.override = { r, _ in
                if r.step == "session end" { over.signal(); return HttpsAnswer(code: 202, body: "") }
                guard r.step == "session start" else { return nil }
                asked.signal()
                go.wait()
                return HttpsAnswer(code: 202, body: #"{"sessionPath":"v5/sessions/home/\#(Secrets.session)"}"#)
            }
            let failure = Box<XboxFailure?>(nil), session = XboxSession(api, tokens, store, clock, log)
            let player = XboxThread("player") {
                do throws(XboxException) { try session.start(.console(Secrets.consoleID), locale: "cs-CZ", timezoneOffsetMinutes: 60) } catch { failure.value = error.failure }
                session.close()
            }
            asked.wait()
            player.stop.stop()
            #expect(player.join(ms: 5_000), "the player waits for nothing")
            #expect(failure.value == .cancelled && service.count("session end") == 0)
            go.signal()
            #expect(over.wait(timeout: .now() + 5) == .success)
            let from = ContinuousClock.now
            while store.pendingSession != nil, ContinuousClock.now - from < .seconds(5) { usleep(2_000) }
            #expect(store.pendingSession == nil, "and forgotten")
        }

        @Test func oneLostAnswerGivesNoPlaceInTheQueueAway() {
            service.states = Array(repeating: FakeService.state("WaitingForResources"), count: 62) + ["ReadyToConnect", "ReadyToConnect", "Provisioned"].map { FakeService.state($0) }
            // Now and then nothing, once a fault for twenty seconds, and the transfer token that did not get there
            service.override = { r, before throws(XboxNoAnswer) in
                if r.step == "session state", before == 5 || (30...50).contains(before) {
                    if before % 2 == 0 { return HttpsAnswer(code: 502, body: "") }
                    throw XboxNoAnswer(reason: "handover")
                }
                if r.step == "session connect", before == 0 { throw XboxNoAnswer(reason: "handover") }
                return nil
            }
            #expect(play() == nil)
            #expect(service.count("session start") == 1 && service.count("session connect") == 2)
            // Nothing for good
            states("WaitingForResources")
            service.override = { r, before throws(XboxNoAnswer) in if r.step == "session state", before > 0 { throw XboxNoAnswer(reason: "offline") } else { nil } }
            let from = clock.now()
            #expect(play()?.failure == .noNetwork)
            #expect((30_000...40_000).contains(clock.now() - from))
        }

        private func noEndOfTheCloud() { service.override = { r, _ throws(XboxNoAnswer) in if r.step == "session end", r.url.contains("/cloud/") { throw XboxNoAnswer(reason: "offline") } else { nil } } }

        @Test func aConsoleStartedMeanwhileDoesNotMakeTheCloudsSessionForgotten() throws {
            let crashed = "xgpuweb https://first.xboxlive.com/v5/sessions/cloud/c - \(now)"
            store.pendingSession = crashed
            noEndOfTheCloud()
            states("Provisioned")
            let api = XboxApi(service, tokens, .windows, log)
            _ = try api.consoles()
            let session = XboxSession(api, tokens, store, clock, log)
            try session.start(.console(Secrets.consoleID), locale: "cs-CZ", timezoneOffsetMinutes: 60)
            session.close()
            #expect(store.pendingSession == crashed)
        }

        @Test func aLeftSessionStaysWrittenDownUntilTheServiceConfirms() {
            let crashed = "xgpuweb https://first.xboxlive.com/v5/sessions/cloud/c2 - \(now)"
            store.pendingSession = "xhome https://first.xboxlive.com/v5/sessions/home/h2\n\(crashed)\nxgpuwebf2p https://evil.example/x"
            noEndOfTheCloud()
            cloud.endLeft()
            #expect(store.pendingSession == crashed, "the console's is over, and a foreign address gets no token")
            #expect(!service.requests.contains { $0.url.contains("evil") })
            answer([:])
            cloud.endLeft()
            #expect(store.pendingSession == nil && service.requests.last?.headers["Authorization"] == "Bearer \(Secrets.gsToken)xgpuweb")
        }

        @Test func aSessionThatPlaysIsNoLeftOne() {
            states("Provisioned")
            play { [cloud, service] _ in
                cloud.endLeft()
                #expect(service.count("session end") == 0)
            }
            #expect(service.count("session end") == 1)
        }

        @Test func theServiceMayWantItsPulseMoreOften() {
            states("Provisioned")
            answer(["session configuration": FakeService.ok(["keepAlivePulseInSeconds": 10, "title": .text(Secrets.title)])])
            play { session throws(XboxException) in
                #expect(try session.configuration() != nil)
                try clock.sleep(60_500)
            }
            #expect(service.count("keepalive") == 6)
            silent()
        }

        @Test func aTargetSurvivesTheRouteAndAConsoleIsItsIdAlone() {
            for target in [XboxTarget.console("F4001122334455AA"), XboxTarget(.cloudFree, "A TITLE")] { #expect(XboxTarget.read(target.text) == target) }
            #expect(XboxTarget.console("F4001122334455AA").text == "F4001122334455AA")
        }
    }
}
#endif
