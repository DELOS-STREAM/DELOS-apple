#if DELOS_XBOX
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// One session on a console: its states, tries and ends (the session's part of XboxFirstLightTest.kt).
    @Suite final class Session {
        private let clock = FakeClock()
        private let service: FakeService
        private let lines = Lines()
        private let store = FakeStore(Secrets.refresh)
        private let tokens: XboxTokens
        private let api: XboxApi

        init() throws {
            service = FakeService(clock)
            tokens = XboxTokens(service, clock, store, lines.log)
            api = XboxApi(service, tokens, .windows, lines.log)
            _ = try api.consoles()
            service.forget()
            service.states = [FakeService.state("Provisioned")]
        }

        @discardableResult
        private func play(asleep: Bool = false, _ then: (XboxSession) throws(XboxException) -> Void = { _ in }) -> XboxException? {
            let session = XboxSession(api, tokens, store, clock, lines.log)
            defer { session.close() }
            return end { () throws(XboxException) in
                try session.start(.console(Secrets.consoleID), locale: "cs-CZ", timezoneOffsetMinutes: 60, asleep: asleep)
                try then(session)
            }
        }

        @Test func theOfferAndTheCandidatesAreExchanged() {
            let failure = play { session throws(XboxException) in
                #expect(try session.exchangeOffer("v=0").text("sdp") == FakeService.answerSdp())
                try session.sendCandidates([XboxCandidate("candidate:1 1 UDP 1 \(Secrets.ourAddress) 5 typ host")], Secrets.ourFragment)
                #expect(try session.candidates() == nil, "none yet")
                let batch = try session.candidates()
                #expect(batch?.candidates.count == 2 && batch?.complete == true)
                #expect(try session.configuration() == nil, "it is optional")
                try clock.sleep(50_000)
                #expect(service.count("keepalive") == 2 && session.ended == nil && session.startMs != nil)
            }
            #expect(failure == nil && service.steps().last == "DELETE session end" && store.pendingSession == nil)
            #expect(Secrets.found(in: lines.text).isEmpty)
        }

        @Test func anExchangeThatIsRefusedOrUnreadableSaysSo() {
            let rows: [(String, HttpsAnswer, XboxFailure, String?)] = [
                ("offer", HttpsAnswer(code: 404, body: ""), .sessionGone, nil), ("answer", FakeService.ok(["exchangeResponse": "x"]), .unreadable, nil),
                ("answer", FakeService.ok(["exchangeResponse": #"{"code":"Bad"}"#]), .refused, "Bad"), ("answer", FakeService.ok(["exchangeResponse": "{}"]), .refused, "no_sdp"),
                ("answer", FakeService.ok(["errorDetails": ["code": "Late"]]), .refused, "Late"), ("answer", FakeService.error(410, "x"), .sessionGone, "x"),
                ("answer", HttpsAnswer(code: 204, body: ""), .timedOut, nil)]
            for (step, answer, failure, code) in rows {
                service.override = { r, _ in r.step == step ? answer : nil }
                let end = play { session throws(XboxException) in _ = try session.exchangeOffer("v=0") }
                #expect(end?.failure == failure && end?.code == code, "\(step) \(answer.body)")
            }
            service.override = { r, _ in r.step == "candidates" ? FakeService.ok(["exchangeResponse": "no list"]) : nil }
            #expect(play { session throws(XboxException) in _ = try session.candidates() }?.failure == .unreadable)
            service.override = { r, _ in r.step == "candidates" ? FakeService.error(400, "No") : nil }
            #expect(play { session throws(XboxException) in try session.sendCandidates([], "u") }?.code == "No")
        }

        @Test func theKeepaliveTellsWhyTheServiceEndedTheSession() {
            for (answer, ended) in [(FakeService.ok(["reason": "Idle"]), "Idle"), (HttpsAnswer(code: 410, body: ""), "HTTP 410"), (HttpsAnswer(code: 500, body: ""), nil)] {
                service.override = { r, _ in r.step == "keepalive" ? answer : nil }
                play { session throws(XboxException) in
                    try clock.sleep(20_500)
                    #expect(session.ended == ended)
                }
            }
            #expect(lines.all.contains("keepalive: missed 1 (SERVICE_DOWN)"))
        }

        @Test func aRefusedStartEndsNothingAndNamesTheCode() {
            service.override = { r, _ in r.step == "session start" ? FakeService.error(400, "NotAllowed") : nil }
            #expect(play() == XboxException(.cannotStart, "session start", 400, "NotAllowed") && service.count("session end") == 0)
            service.override = { r, _ in r.step == "session start" ? FakeService.error(403, "Other") : nil }
            #expect(play()?.failure == .refused)
            service.override = { r, _ in r.step == "session start" ? FakeService.ok([:]) : nil }
            #expect(play()?.code == "no_session_path")
            #expect(end { () throws(XboxException) in
                try XboxSession(XboxApi(service, tokens, .windows, lines.log), tokens, store, clock, lines.log).start(.console("a"), locale: "cs", timezoneOffsetMinutes: 0)
            }?.failure == .unreadable, "no region is known before the consoles")
        }

        @Test func aConsoleThatSleptHasItsWholeTimeToWake() {
            let asleep = FakeService.state("Failed", code: "WNSError")
            service.states = Array(repeating: asleep, count: 16) + [FakeService.state("Provisioned")]
            #expect(play(asleep: true) == nil && service.count("session start") == 17, "80 s of refusals")
            service.states = [asleep]
            let from = clock.now()
            #expect(play(asleep: true)?.failure == .consoleOffline && (115_000...130_000).contains(clock.now() - from))
        }

        @Test func aStopEndsTheSessionAllTheSame() {
            let stop = XboxStop()
            service.override = { r, _ in
                if r.step == "session state" { stop.stop() }
                return nil
            }
            service.states = [FakeService.state("Provisioning")]
            stop.run {
                #expect(play()?.failure == .cancelled)
                #expect(XboxStop.isStopped, "the stop is still there for the caller")
            }
            #expect(service.steps().last == "DELETE session end" && store.pendingSession == nil)
        }

        @Test func aFailedStateQuotesNobody() {
            service.states = [FakeService.state("Failed", code: "Oops", message: "\(Secrets.gamertag) on \(Secrets.consoleID) in \(Secrets.session) from \(Secrets.itsAddress)")]
            #expect(play()?.code == "Oops")
            for (message, failure) in [("at xboxstreaminghelper.cpp", XboxFailure.consoleServiceFailed), ("The user disabled streaming", .remoteFeaturesOff), ("else", .refused)] {
                service.states = [FakeService.state("Error", code: "E", message: message)]
                #expect(play()?.failure == failure)
            }
            #expect(Secrets.found(in: lines.text).isEmpty)
        }

        @Test func theStateMachineFollowsEveryOrder() {
            func walk(_ states: String...) -> String {
                var machine = XboxStateMachine(0)
                return states.enumerated().map { i, state in
                    switch machine.next(XboxStateAnswer(state: state), Int64(i) * 1000) {
                    case .wait: "wait"
                    case .connect: "connect"
                    case .negotiate: "go"
                    case .fail(let failure, _): failure.rawValue
                    }
                }.joined(separator: " ")
            }
            #expect(walk("Provisioning", "ReadyToConnect", "ReadyToConnect", "Provisioned") == "wait connect wait go")
            #expect(walk("Provisioned") == "go")
            #expect(walk("WaitingForResources", "Provisioning", "ReadyToConnect", "Provisioned") == "wait wait connect go")
            #expect(walk("Provisioning", "Error") == "wait REFUSED")
            // Time in the queue does not count against the console's minute
            var machine = XboxStateMachine(0)
            func at(_ state: String, _ ms: Int64) -> XboxStep { machine.next(XboxStateAnswer(state: state), ms) }
            _ = at("WaitingForResources", 0)
            #expect(at("WaitingForResources", 20 * 60_000) == .wait)
            #expect(machine.queuedMs(20 * 60_000) == 20 * 60_000)
            #expect(at("Provisioning", 20 * 60_000 + 30_000) == .wait)
            #expect(at("Provisioning", 21 * 60_000 + 31_000) == .fail(.timedOut, code: "Provisioning"))
            #expect(machine.sequence == ["WaitingForResources", "Provisioning"])
            _ = at("WaitingForResources", 22 * 60_000)
            #expect(at("WaitingForResources", 52 * 60_000) == .fail(.timedOut, code: "WaitingForResources"))
            // Details whose fields are all null are no error
            #expect(XboxStateAnswer(parseObject(FakeService.state("Provisioning").body)!).code == nil)
        }
    }

    #if DEBUG
    /// The invented data of the interface's previews: every state is what its name says.
    @MainActor @Suite struct Fakes {
        @Test func everyStateOfTheSideCanBeWalkedThrough() {
            for name in XboxFakes.states {
                let fake = XboxFakes(name)
                let content = XboxStartContent(fake.account, kept: fake.kept, cloud: true)
                #expect(content.consoles.count == fake.kept.count || content.phase == .setup, "\(name)")
            }
            let fake = XboxFakes("ready")
            #expect(fake.player?.picture != nil && fake.kept.count == 3)
            let undo = fake.remove(fake.kept[0].id)
            #expect(fake.kept.count == 2)
            undo()
            fake.add(fake.account.listed![0])
            #expect(fake.kept.count == 3)
            let back = fake.signOut()
            #expect(fake.kept.isEmpty && fake.account.signedIn == false)
            back()
            #expect(fake.kept.count == 3 && fake.account.signedIn == true)
            let walk = XboxFakes("setup", walk: true)
            walk.signIn()
            guard case .waiting(let code) = walk.account.signIn else { Issue.record("no code"); return }
            #expect((870...872).contains(code.secondsLeft))
            walk.cancelSignIn()
            #expect(walk.account.signIn == .idle)
        }

        #if DELOS_XBOX_CLOUD
        @Test func everyStateOfTheLibraryIsItsOwn() async throws {
            func state(_ name: String) -> CloudLibrary { XboxLibraryFake(name).state }
            #expect(state("ready").games.count == 160 && state("ready").playable.count == 48 && state("few").playable.count == 3 && state("none").playable.isEmpty)
            #expect(state("names").opening == CloudOpening(step: .names, done: 1_250, total: 2_933) && state("titles").opening?.total == nil && state("covers").opening?.step == .covers)
            #expect([state("failed"), state("offline")].map(\.failure) == [.noNetwork, .noNetwork] && state("offline").games.count == 160 && state("checking").checking)
            #expect(state("no_plan").access == .noPlan && state("not_here").access == .notInCountry && state("unlimited").time?.unlimited == true && state("no_hours").time == nil)
            #expect(state("hours_low").time?.leftMinutes == 42 && state("hours_none").time?.leftMinutes == 0 && state("no_shelves").new.isEmpty)
            #expect(state("ahead_paused").ahead?.pause == .metered && state("ahead").ahead?.finished == false)
            let player = XboxPlayer(gamertag: "a")
            #expect(player.with(state("ready")).pass == .active && player.with(state("no_plan")).pass == .none && player.pass == .unknown)
            #expect(player.with(state("ready")).playtime?.share ?? 0 > 0.9 && XboxPlaytime(left: 1, total: 0).share == 0)
        }

        @Test func theLibrarysPicturesAreDrawnAndItsGamesHaveTheirFacts() async throws {
            let fake = XboxLibraryFake("other_game"), game = fake.state.games[4]
            let cover = try #require(await fake.picture(game.cover!, .cover))
            #expect(try Data(contentsOf: cover).starts(with: [0x89, 0x50, 0x4E, 0x47]) && fake.kept(game.cover!, .cover) == cover)
            #expect(await fake.picture("fake:6:wide", .wide) != nil)
            #expect(await fake.picturesSize() > 0)
            let details = await fake.details(game.id)
            #expect(details?.rating?.name == "PEGI 12" && details?.screenshots.count == 7)
            #expect(await fake.facts(game.id) == nil)
            #expect(await fake.facts(fake.state.games[5].id)?.beatMinutes == 312)
            #expect(await fake.wait(game.id) == 0)
            #expect(await fake.running()?.game?.id == fake.state.games[7].id)
            #expect(await fake.endRunning())
            #expect(await fake.running()?.sessions == 0)
            #expect(fake.played(fake.state.recent[0].id) != nil && fake.played(fake.state.recent[9].id) == nil)
            await fake.deletePictures()
            #expect(await fake.picturesSize() == 0 && fake.kept(game.cover!, .cover) == nil)
            #expect(await XboxLibraryFake("no_pictures").picture(game.cover!, .cover) == nil)
        }
        #endif
    }
    #endif
}
#endif
