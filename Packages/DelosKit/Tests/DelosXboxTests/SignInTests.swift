#if DELOS_XBOX
import Foundation
import Testing
@testable import DelosXbox

/// The failure `body` ends with.
func end(_ body: () throws(XboxException) -> Void) -> XboxException? { do { try body(); return nil } catch { return error } }

extension XboxTests {
    /// The device-code sign-in and the token chain: every poll result, renewal, and which failures end the sign-in (XboxSignInTest.kt).
    @Suite struct SignIn {
        private let clock = FakeClock()
        private let service: FakeService
        private let log = XboxLog { _ in }
        private let signIn: XboxSignIn

        init() {
            service = FakeService(clock)
            signIn = XboxSignIn(http: service, clock: clock, log: log)
        }

        @Test func everyPollResultMeansWhatTheSpecificationSays() {
            let rows: [(Int, String, XboxFailure?)] = [
                (400, "authorization_pending", nil), (400, "slow_down", nil), (400, "expired_token", .codeExpired), (400, "bad_verification_code", .codeExpired),
                (400, "authorization_declined", .declined), (400, "invalid_client", .refused), (403, "anything_else", .refused)]
            for (status, error, failure) in rows {
                switch XboxSignIn.readPoll(FakeService.error(status, error), 0) {
                case .failed(let found, let code, let name): #expect(found == failure && code == status && name == error)
                case .pending: #expect(error == "authorization_pending")
                case .slowDown: #expect(error == "slow_down")
                case .done: Issue.record("\(error)")
                }
            }
            guard case .done(let token) = XboxSignIn.readPoll(FakeService.tokens("r"), 5_000) else { Issue.record("no token"); return }
            #expect(token.expiresAt == 5_000 + 3_600_000 && token.refresh == "r")
            // An answer that is no token answer is no sign-in
            guard case .failed(.unreadable, _, _) = XboxSignIn.readPoll(HttpsAnswer(code: 200, body: "<html>"), 0) else { Issue.record("read"); return }
        }

        @Test func slowDownAddsFiveSecondsAndAMissedPollIsNoFailure() throws {
            service.override = { r, before throws(XboxNoAnswer) in
                if r.step != "sign-in" { return nil }
                switch before {
                case 0: return FakeService.error(400, "slow_down")
                case 1: throw XboxNoAnswer(reason: "no network")
                case 2: return HttpsAnswer(code: 503, body: "")
                default: return FakeService.tokens(Secrets.refresh)
                }
            }
            #expect(try signIn.await(signIn.start()).refresh == Secrets.refresh)
            #expect(clock.sleeps == [5_000, 10_000, 10_000, 10_000])
        }

        @Test func aCodeNobodyUsesExpiresByOurOwnClockToo() {
            service.override = { r, _ in r.step == "sign-in" ? FakeService.error(400, "authorization_pending") : nil }
            #expect(end { () throws(XboxException) in _ = try signIn.await(signIn.start()) }?.failure == .codeExpired)
        }

        @Test func theQrCodeHoldsTheCodeWhenMicrosoftGivesNoCompleteAddress() throws {
            #expect(try signIn.start().qr == "https://microsoft.example/link?otc=ABCD1234")
            let complete = XboxSignIn.readDeviceCode(["device_code": "d", "user_code": "u", "verification_uri": "https://a", "verification_uri_complete": "https://a?u"], 0)
            #expect(complete?.qr == "https://a?u")
            #expect(XboxSignIn.readDeviceCode(["user_code": "u"], 0) == nil)
            service.override = { _, _ in FakeService.ok([:]) }
            #expect(end { () throws(XboxException) in _ = try signIn.start() }?.failure == .unreadable)
        }

        private func tokens(_ store: FakeStore) -> XboxTokens { XboxTokens(service, clock, store, log) }

        @Test func theChainIsReusedWhileFreshAndRenewedNearItsEnd() throws {
            let store = FakeStore(Secrets.refresh), tokens = tokens(store)
            #expect(try tokens.streaming().token == Secrets.gsToken)
            #expect(store.refreshToken == Secrets.refresh2, "a new refresh token replaces the kept one at once")
            _ = try tokens.streaming()
            #expect(service.count("streaming login") == 1)
            // Under a minute left of the four hours: the login again, with a renewed access token
            try clock.sleep(14_400_000 - 59_000)
            _ = try tokens.streaming()
            #expect(service.count("streaming login") == 2 && service.count("token renewal") == 2)
        }

        @Test func aRefusedAccessTokenIsRenewedOnce() throws {
            let tokens = tokens(FakeStore(Secrets.refresh))
            service.override = { r, before in r.step == "user token" && before == 0 ? HttpsAnswer(code: 401, body: "") : nil }
            _ = try tokens.streaming()
            #expect(service.count("token renewal") == 2)
            // Refused again: reported, not repeated forever
            service.override = { r, _ in r.step == "user token" ? HttpsAnswer(code: 401, body: "") : nil }
            let refused = end { () throws(XboxException) in _ = try tokens.streaming(anyway: true) }
            #expect(refused?.failure == .refused && refused?.status == 401)
        }

        @Test func onlyInvalidGrantEndsTheSignIn() {
            let rows: [(HttpsAnswer?, XboxFailure, Bool)] = [
                (FakeService.error(400, "invalid_grant"), .signedOut, false), (FakeService.error(400, "temporarily_unavailable"), .refused, true),
                (HttpsAnswer(code: 500, body: ""), .serviceDown, true), (HttpsAnswer(code: 200, body: "{}"), .unreadable, true), (nil, .noNetwork, true)]
            for (answer, failure, kept) in rows {
                let store = FakeStore(Secrets.refresh), tokens = tokens(store)
                service.override = { r, _ throws(XboxNoAnswer) in
                    if r.step != "token renewal" { return nil }
                    guard let answer else { throw XboxNoAnswer(reason: "offline") }
                    return answer
                }
                #expect(end { () throws(XboxException) in _ = try tokens.streaming() }?.failure == failure)
                #expect((store.refreshToken != nil) == kept && tokens.signedIn == kept, "\(failure)")
            }
        }

        @Test func anAccountRefusalCarriesItsCode() {
            let tokens = tokens(FakeStore(Secrets.refresh))
            service.override = { r, _ in r.step == "streaming token" ? HttpsAnswer(code: 401, body: #"{"XErr":2148916233,"Message":"for \#(Secrets.gamertag)"}"#) : nil }
            #expect(end { () throws(XboxException) in _ = try tokens.streaming() } == XboxException(.refused, "streaming token", 401, "2148916233"))
        }

        @Test func theTransferTokenNeverReplacesTheSignInUnlessItBringsANewOne() throws {
            let store = FakeStore(Secrets.refresh), tokens = tokens(store)
            #expect(try tokens.transferToken() == Secrets.transfer)
            #expect(store.refreshToken == Secrets.refresh)
            service.override = { r, _ in r.step == "transfer token" ? FakeService.tokens("rotated") : nil }
            _ = try tokens.transferToken()
            #expect(store.refreshToken == "rotated")
            service.override = { r, _ in r.step == "transfer token" ? FakeService.error(400, "invalid_grant") : nil }
            #expect(end { () throws(XboxException) in _ = try tokens.transferToken() }?.failure == .refused)
            #expect(tokens.signedIn)
            service.override = { r, _ in r.step == "transfer token" ? FakeService.ok([:]) : nil }
            #expect(end { () throws(XboxException) in _ = try tokens.transferToken() }?.failure == .unreadable)
        }

        /// From XboxAccountTest.kt.
        @Test func aSignInWithoutARefreshTokenDoesNotGoOnAsTheAccountBefore() {
            let store = FakeStore("of the account before"), tokens = tokens(store)
            store.account = "before"
            tokens.signIn(XboxAccessToken(access: "access", refresh: nil, expiresAt: clock.now() + 1))
            #expect(store.refreshToken == nil && store.account == nil && !tokens.signedIn)
            #expect(end { () throws(XboxException) in _ = try tokens.web() }?.failure == .signedOut)
        }

        /// The app may be closed at any moment after it: a login that runs, several calls long, neither holds it up nor brings anything back.
        @Test func aSignOutWaitsForNoLogin() {
            for step in ["token renewal", "user token", "web token", "transfer token"] {
                let store = FakeStore(Secrets.refresh), tokens = tokens(store)
                let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0), ended = BlockingQueue<XboxFailure>()
                service.override = { r, _ in
                    if r.step == step {
                        asked.signal()
                        _ = answer.wait(timeout: .now() + 2)
                    }
                    return nil
                }
                Thread.detachNewThread {
                    let failure = end { () throws(XboxException) in _ = step == "transfer token" ? try tokens.transferToken() : try tokens.web().token }
                    ended.put(failure?.failure ?? .unreadable)
                }
                asked.wait()
                tokens.signOut()
                #expect(ended.poll() == nil && store.refreshToken == nil && !tokens.signedIn, "\(step)")
                answer.signal()
                #expect(ended.poll(ms: 5_000) == .signedOut, "\(step)")
                #expect(store.refreshToken == nil && store.account == nil && !tokens.signedIn, "\(step)")
            }
        }

        @Test func theAccountIsAHashAndItsNameComesWithItsToken() throws {
            let store = FakeStore(Secrets.refresh), tokens = tokens(store)
            try tokens.learnAccount()
            #expect(store.account?.count == 32 && store.account?.contains(Secrets.userID) == false)
            let asked = service.count("web token")
            try tokens.learnAccount()
            #expect(service.count("web token") == asked, "once is enough")
            #expect(try tokens.gamertag() == Secrets.gamertag)
            service.override = { r, _ in r.step == "web token" ? FakeService.ok([:]) : r.step == "streaming login" ? FakeService.ok(["gsToken": "t"]) : nil }
            #expect(end { () throws(XboxException) in _ = try tokens.web() }?.failure == .unreadable)
            #expect(end { () throws(XboxException) in _ = try tokens.streaming() }?.code == "no_token_or_region")
        }

        @Test func theStreamingTokenGoesOnlyToTheServicesHosts() {
            for (address, ours) in [("https://a.b.xboxlive.com", true), ("http://a.xboxlive.com", false), ("https://xboxlive.com.evil.example", false), ("https://evilxboxlive.com", false),
                                    ("https://x.xboxlive.com@evil.example", false), ("nonsense", false), ("", false)] {
                #expect(XboxTokens.isServiceHost(address) == ours, "\(address)")
            }
        }

        @Test func theConsoleListTriesOtherRegionsThenTheDeviceList() throws {
            let empty = FakeService.ok(["results": []])
            service.override = { r, before in r.step == "console list" && before == 0 ? empty : nil }
            let api = XboxApi(service, tokens(FakeStore(Secrets.refresh)), .windows, log)
            #expect(try api.consoles().map(\.id) == [Secrets.consoleID])
            #expect(api.base == "https://second.xboxlive.com")
            service.override = { r, before in
                switch r.step {
                case "console list": before % 2 == 0 ? empty : HttpsAnswer(code: 500, body: "")
                case "device list": FakeService.ok(["result": [["id": "x1", "name": "Box", "powerState": "ConnectedStandby"], ["name": "without an id"]]])
                default: nil
                }
            }
            let asleep = try api.consoles()
            #expect(asleep.map { "\($0.name) \($0.power) \($0.type)" } == ["Box ConnectedStandby unknown"])
            #expect(api.base == "https://first.xboxlive.com")
            service.override = { r, _ in r.step == "console list" ? HttpsAnswer(code: 500, body: "") : nil }
            #expect(end { () throws(XboxException) in _ = try api.consoles() }?.failure == .serviceDown, "the default region's failure is the list's")
        }

        /// From XboxFirstLightTest.kt.
        @Test func whatLooksSecretIsRemovedEvenWhenNobodySaidSo() {
            let sizes = "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f", second = "second 10: 1920 × 1080, 60 pictures, 20.0 Mbit"
            for (text, clean) in [
                ("Authorization: Bearer abc.def", "Authorization: (removed)"), ("at 192.168.1.20 now", "at (removed) now"),
                ("at 2001:0:4136:e378:8000:63bf:3fff:fdd2 now", "at (removed) now"), ("console F4001122334455AA", "console (removed)"),
                ("id 0f0e0d0c-0b0a-4908-8706-050403020100.", "id (removed)."), ("t eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.x", "t (removed)"),
                (sizes, sizes), (second, second),
            ] { #expect(XboxLog { _ in }.clean(text) == clean) }
            log.hide("abc", "abcdef", nil, "xy", "abc")
            #expect(log.clean("ABCDEF abc xy") == "(removed) (removed) xy", "the longest first, and nothing shorter than three")
        }

        @Test func everyFailureHasItsSentenceAndSaysNoMoreThanItsCode() {
            #expect(Set(XboxFailure.allCases.map(\.sentence)).count == XboxFailure.allCases.count)
            #expect(XboxException(.refused, "step", 403, "Busy").description == "step · REFUSED · HTTP 403 · Busy")
            #expect(XboxException(.endedByService, "s", nil, "KickForStopCommand").quitByPlayer && !XboxException(.endedByService, "s").quitByPlayer)
        }
    }

    /// The real clock and what ends its waits.
    @Suite struct Clock {
        private let clock = SystemXboxClock()

        @Test func aStopEndsEveryWaitAndTheCleanupStillRuns() async throws {
            let clock = clock
            let from = clock.now()
            let wait = Task { try await blocking { () throws(XboxException) in try clock.sleep(60_000) } }
            try await Task.sleep(for: .milliseconds(20))
            wait.cancel()
            await #expect(throws: CancellationError.self) { try await wait.value }
            #expect(clock.now() - from < 5_000)
            let stop = XboxStop()
            stop.stop()
            stop.run {
                #expect(XboxStop.isStopped)
                XboxStop.uncancelled { #expect(!XboxStop.isStopped) }
                #expect(XboxStop.isStopped, "and is stopped again after it")
                #expect((try? clock.take(BlockingQueue<Int>(), 1_000)) == nil)
            }
            let ran = BlockingQueue<Int>()
            stop.onStop { ran.put(1) }()
            #expect(ran.poll() == 1, "at once when the stop was before")
        }

        @Test func plansRunOnceOrAgainUntilTheyAreClosed() throws {
            let queue = BlockingQueue<Int>()
            clock.later(20) { queue.put(2) }.close()
            _ = clock.later(5) { queue.put(1) }
            #expect(try clock.take(queue, 2_000) == 1)
            let every = clock.every(5) { queue.put(3) }
            #expect(try clock.take(queue, 2_000) == 3)
            #expect(try clock.take(queue, 2_000) == 3)
            every.close()
            #expect(try clock.take(BlockingQueue<Int>(), 1) == nil)
            #expect(XboxThread("test") {}.join(ms: 2_000))
        }
    }
}
#endif
