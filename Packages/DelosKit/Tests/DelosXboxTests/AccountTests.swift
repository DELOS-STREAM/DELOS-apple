#if DELOS_XBOX
import CoreGraphics
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// Signing in, the consoles and signing out as the interface sees them, against the scripted service (XboxAccountTest.kt).
    @MainActor @Suite final class Account {
        private final class FakeProfiles: XboxProfileStore, @unchecked Sendable {
            var kept: XboxKeptProfile?
            func read() -> XboxKeptProfile? { kept }
            func write(_ profile: XboxKeptProfile?) { kept = profile }
        }

        /// The pictures' host: ``bytes`` nil is no answer.
        private final class FakePictures: XboxPictures, @unchecked Sendable {
            var asked: [String] = []
            var bytes: Data? = Data([1, 2, 3])
            var version: String?
            var sent = 0
            func fetch(_ url: String, version: String?) throws(XboxNoPicture) -> XboxPictureFile? {
                asked.append(url)
                if let version, version == self.version { return nil }
                guard let bytes else { throw .unreached("offline") }
                sent += 1
                return XboxPictureFile(bytes: bytes, version: self.version)
            }
        }

        private let clock = FakeClock()
        private let service: FakeService
        private let store = FakeStore()
        private let records = TestRecords()
        private let kept: XboxConsoleStore
        private let lines = Lines()
        private let profileStore = FakeProfiles()
        private let pictures = FakePictures()
        private let wall = Box<Int64>(1_800_000_000_000)

        init() {
            service = FakeService(clock)
            kept = XboxConsoleStore(records.again)
        }

        private func account(_ http: (any XboxHttp)? = nil) -> XboxAccount {
            let (http, clock, store, log, wall) = (http ?? service, clock, store, lines.log, { @Sendable [wall] in wall.value })
            // A picture as wide as its file is long
            let profiles = XboxProfiles(http: http, pictures: pictures, log: log) { file in
                file.isEmpty ? nil : CGContext(data: nil, width: file.count, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
            }
            let tokens = Later { XboxTokens(http, clock, store, log) }
            return XboxAccount(http, clock, store, kept, profiles, profileStore, log, wall: wall, tokens: { tokens.value })
        }

        private func later(_ ms: Int64) { wall.value += ms }
        private func silent() { #expect(Secrets.found(in: lines.text).isEmpty) }

        /// Runs `call` and waits for what it started.
        private func done(_ account: XboxAccount, _ call: (XboxAccount) -> Void) async {
            call(account)
            await account.settled()
        }

        private func signedIn() async -> XboxAccount {
            store.refreshToken = Secrets.refresh
            let account = account()
            await done(account) { $0.open() }
            return account
        }

        @Test func aSignInGoesFromTheCodeToTheConsoles() async {
            let account = account()
            await done(account) { $0.open() }
            #expect(account.state.signedIn == false)
            let shown = Box<[XboxSignInState]>([])
            service.override = { r, _ in
                if r.step == "sign-in" { DispatchQueue.main.sync { MainActor.assumeIsolated { shown.value.append(account.state.signIn) } } }
                return nil
            }
            await done(account) { $0.signIn() }
            guard case .waiting(let code)? = shown.value.first else { Issue.record("no code"); return }
            #expect(code.userCode == Secrets.userCode)
            #expect(account.state.signIn == .idle && account.state.signedIn == true && !account.state.loading)
            #expect(account.state.listed?.map(\.id) == [Secrets.consoleID])
            #expect(store.refreshToken == Secrets.refresh)
            #expect(kept.consoles.isEmpty, "nothing is chosen for the player")
            #expect(account.state.profile?.gamertag == Secrets.gamertag)
            await done(account) { _ = $0.signOut() }
            #expect(account.state.profile == nil && profileStore.kept == nil, "the name goes with the sign-in")
            silent()
        }

        @Test func theTimeLeftCountsDownToZero() {
            let code = XboxDeviceCode(deviceCode: "d", userCode: "u", page: "p", qr: "q", expiresAt: 900_000, intervalMs: 5_000)
            #expect([0, 1, 1_000, 899_999, 900_000, 950_000].map { code.secondsLeft($0) } == [900, 900, 899, 1, 0, 0])
        }

        @Test func howASignInEndsWithoutOne() async {
            let rows: [(String, HttpsAnswer?, XboxSignInState)] = [
                ("sign-in", FakeService.error(400, "expired_token"), .expired), ("sign-in", FakeService.error(400, "authorization_pending"), .expired),
                ("sign-in", FakeService.error(400, "authorization_declined"), .refused(code: "authorization_declined")), ("sign-in code", nil, .failed(.noNetwork)),
                ("sign-in code", HttpsAnswer(code: 503, body: ""), .failed(.serviceDown)),
                // Approved, but the account has no XBOX profile
                ("streaming token", HttpsAnswer(code: 401, body: #"{"XErr":2148916233}"#), .refused(code: "2148916233"))]
            for (step, answer, end) in rows {
                service.override = { r, _ throws(XboxNoAnswer) in
                    if r.step != step { return nil }
                    guard let answer else { throw XboxNoAnswer(reason: "offline") }
                    return answer
                }
                let account = account()
                await done(account) { $0.signIn() }
                #expect(account.state.signIn == end)
                #expect(account.state.signedIn != true && store.refreshToken == nil, "\(end)")
                // And from there a new code works
                service.override = { _, _ in nil }
                await done(account) { $0.signIn() }
                #expect(account.state.signedIn == true)
                store.refreshToken = nil
            }
            silent()
        }

        private func offline(_ step: String) { service.override = { r, _ throws(XboxNoAnswer) in if r.step == step { throw XboxNoAnswer(reason: "offline") } else { nil } } }

        @Test func aFailedListKeepsTheSignInAndTheLastConsoles() async {
            let account = await signedIn()
            #expect(account.state.listed?.count == 1)
            offline("console list")
            await done(account) { $0.refresh() }
            #expect(account.state.failure == .noNetwork && account.state.listed?.count == 1 && account.state.signedIn == true)
            service.override = { _, _ in nil }
            await done(account) { $0.refresh() }
            #expect(account.state.failure == nil)
        }

        private func over() { service.override = { r, _ in r.step == "token renewal" ? FakeService.error(400, "invalid_grant") : nil } }

        @Test func aSignInMicrosoftNoLongerAcceptsEnds() async {
            over()
            let account = await signedIn()
            #expect(account.state.signedIn == false && account.state.failure == .signedOut && store.refreshToken == nil)
            service.forget()
            await done(account) { $0.refresh() }
            #expect(service.requests.isEmpty, "signed out there is nothing to ask for")
        }

        @Test func aStartThatDidNotReachTheConsoleShowsUntilTheNextList() async {
            let account = await signedIn()
            account.startFailed("a", .timedOut)
            #expect(account.state.unreachable.isEmpty)
            account.startFailed("a", .consoleOffline)
            account.startFailed("b", .remoteFeaturesOff)
            #expect(account.state.unreachable == ["a", "b"])
            await done(account) { $0.refresh() }
            #expect(account.state.unreachable.isEmpty)
        }

        @Test func signingOutForgetsEverythingAndCanBeUndone() async {
            let account = await signedIn()
            kept.add(account.state.listed![0])
            let undo = account.signOut()
            #expect(account.state == XboxAccountState(signedIn: false))
            await account.settled()
            #expect(store.refreshToken == nil && store.account == nil && kept.consoles.isEmpty)
            await done(account) { _ in undo() }
            #expect(account.state.signedIn == true && account.state.listed?.count == 1 && kept.consoles.count == 1 && store.refreshToken != nil)
        }

        @Test func undoDoesNotReplaceANewSignIn() async {
            let account = await signedIn()
            let undo = account.signOut()
            await done(account) { $0.signIn() }
            let now = store.refreshToken
            await done(account) { _ in undo() }
            #expect(now == Secrets.refresh && store.refreshToken == now)
        }

        @Test func leavingAfterTheApprovalLeavesNoHalfSignIn() async {
            let account = account()
            service.override = { r, before in
                if r.step == "console list", before == 0 {
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated {
                            #expect(account.state.signIn == .finishing)
                            account.cancelSignIn()
                            account.signIn()
                        }
                    }
                }
                return nil
            }
            await done(account) { $0.signIn() }
            #expect(service.count("sign-in code") == 1, "no second code")
            #expect(account.state.signedIn == true && account.state.signIn == .idle && account.state.listed?.count == 1)
        }

        @Test func anotherAccountStartsWithoutTheConsolesOfTheOneBefore() async {
            let account = await signedIn()
            kept.add(account.state.listed![0])
            // The sign-in ends by itself, and another account signs in
            func live(_ id: String) {
                service.override = { r, _ in
                    guard ["user token", "web token", "streaming token"].contains(r.step) else { return nil }
                    return FakeService.ok(["Token": .text(Secrets.xsts), "DisplayClaims": ["xui": [["uhs": .text(Secrets.hash), "gtg": .text(Secrets.gamertag), "xid": .text(id)]]]])
                }
            }
            live(Secrets.userID)
            await done(account) { $0.signIn() }
            #expect(kept.consoles.count == 1, "the same account keeps them")
            live("2533274899999999")
            await done(account) { $0.signIn() }
            #expect(kept.consoles.isEmpty)
        }

        // MARK: - The profile

        @Test func theRealNameStandsBesideTheGamertagOnlyWhereItIsAnotherOne() async {
            func nameOf(_ display: String?, _ own: @escaping @Sendable () -> HttpsAnswer? = { FakeService.ownName(nil) }) async -> String? {
                profileStore.kept = nil
                service.forget()
                service.override = { r, _ in r.step == "profile" ? FakeService.profile(name: display) : r.step == "profile name" ? own() ?? HttpsAnswer(code: 503, body: "") : nil }
                let account = await signedIn()
                await done(account) { $0.sideShown() }
                #expect(account.state.profile?.gamertag == Secrets.gamertag && account.state.profile?.gamerscore == 48250)
                return account.state.profile?.name
            }
            #expect(await nameOf(Secrets.realName) == Secrets.realName)
            #expect(service.count("profile name") == 0, "nothing more is asked for")
            #expect(await nameOf(nil) == nil)
            #expect(await nameOf(" \(Secrets.gamertag.lowercased()) ") == nil, "the gamertag again is no name")
            #expect(await nameOf(Secrets.gamertag) { FakeService.ownName(Secrets.realName) } == Secrets.realName, "his privacy shows others the gamertag, his own name comes alone")
            #expect(await nameOf(Secrets.gamertag) { FakeService.ownName(Secrets.gamertag) } == nil)
            for refused in [HttpsAnswer(code: 400, body: ""), HttpsAnswer(code: 403, body: ""), HttpsAnswer(code: 200, body: "?")] {
                #expect(await nameOf(Secrets.gamertag) { refused } == nil, "a refusal costs nothing else")
            }
            for name in ["Žofie Říhová", "山田 花子", "Олена Шевченко", "김민지"] { #expect(await nameOf(name) == name) }
            #expect(await nameOf(" Quiet\n\u{200E}Owner\t") == "Quiet Owner", "one line")
            #expect((await nameOf(String(repeating: "Long ", count: 400))?.count ?? 0) <= XboxProfiles.longestName)
        }

        @Test func aNameThatIsNotAnsweredStaysWithItsGamertag() async {
            service.override = { r, _ in r.step == "profile" ? FakeService.profile(name: nil) : r.step == "profile name" ? HttpsAnswer(code: 500, body: "") : nil }
            for (gamertag, name) in [(Secrets.gamertag, Secrets.realName), ("Somebody else", nil)] as [(String, String?)] {
                profileStore.kept = XboxKeptProfile(gamertag: gamertag, gamerscore: 1, at: 0, name: Secrets.realName)
                let account = await signedIn()
                await done(account) { $0.sideShown() }
                #expect(account.state.profile?.name == name)
            }
        }


        @Test func theProfileIsAskedForWhenTheSideShowsAndNotTwiceInFiveMinutes() async {
            let account = await signedIn()
            #expect(service.count("profile") == 0, "not before the side shows")
            await done(account) { $0.sideShown() }
            let profile = account.state.profile
            #expect(profile?.gamerscore == 48250 && profile?.picture?.width == 3)
            #expect(pictures.asked == ["https://images-eds-ssl.xboxlive.com/image?url=pictureOfTheOwner..&format=png&w=424&h=424"], "over HTTPS, in the circle's size")
            #expect(service.requests.last { $0.step == "profile" }?.headers["x-xbl-contract-version"] == "2")
            later(4 * 60_000)
            await done(account) { $0.sideShown() }
            await done(account) { $0.refresh(all: false) }
            #expect(service.count("profile") == 1, "fresh for some minutes")
            // The next run of the app has it at once, without the network
            let next = self.account()
            await done(next) { $0.open() }
            #expect(next.state.profile?.gamertag == profile?.gamertag && next.state.profile?.picture?.width == 3)
            await done(next) { $0.sideShown() }
            #expect(service.count("profile") == 1)
            let shown = next.state.profile?.picture
            later(2 * 60_000)
            service.override = { r, _ in r.step == "profile" ? FakeService.profile(score: "48300") : nil }
            await done(next) { $0.sideShown() }
            #expect(service.count("profile") == 2 && next.state.profile?.gamerscore == 48300)
            #expect(next.state.profile?.picture === shown, "the same picture is not drawn anew")
            silent()
        }

        /// The app opens before its Wi-Fi is there, or comes back hours later: a console must not stay unknown or off until the player asks for a new
        /// list himself.
        @Test func aListThatDidNotComeOrIsOldIsAskedForWhenTheSideShows() async throws {
            store.refreshToken = Secrets.refresh
            service.override = { _, _ throws(XboxNoAnswer) in throw XboxNoAnswer(reason: "offline") }
            let account = account()
            await done(account) { $0.open() }
            #expect(account.state.failure == .noNetwork && account.state.listed == nil)
            service.override = { _, _ in nil }
            await done(account) { $0.sideShown() }
            #expect(account.state.failure == nil && account.state.listed?.first?.power == "On")
            // Asked for a moment ago
            let asked = service.count("console list")
            service.power = "Off"
            await done(account) { $0.sideShown() }
            try clock.sleep(4 * 60_000)
            await done(account) { $0.sideShown() }
            #expect(service.count("console list") == asked)
            try clock.sleep(60_000)
            await done(account) { $0.sideShown() }
            #expect(service.count("console list") == asked + 1 && account.state.listed?.first?.power == "Off")
            // Not beside a sign-in, which it would end
            try clock.sleep(5 * 60_000)
            await done(account) { $0.signIn(); $0.sideShown() }
            #expect(account.state.signIn == .idle && account.state.signedIn == true && service.count("sign-in") > 0)
        }

        /// Microsoft ends the sign-in in the cloud library or a stream, with the same tokens: the start side must not go on as signed in.
        @Test func aSignInThatEndedElsewhereEndsHereWhenTheSideShows() async throws {
            store.refreshToken = Secrets.refresh
            let tokens = XboxTokens(service, clock, store, lines.log)
            let account = XboxAccount(service, clock, store, kept, XboxProfiles(http: service, pictures: pictures, log: lines.log) { _ in nil }, profileStore, lines.log, tokens: { tokens })
            await done(account) { $0.open() }
            service.override = { r, _ in r.step == "token renewal" ? FakeService.error(400, "invalid_grant") : nil }
            try clock.sleep(5 * 60 * 60_000)
            #expect(end { () throws(XboxException) in _ = try tokens.web() }?.failure == .signedOut)
            #expect(account.state.signedIn == true, "nobody told it yet")
            await done(account) { $0.sideShown() }
            #expect(account.state.signedIn == false && account.state.failure == .signedOut && account.state.profile == nil)
        }

        @Test func aChangedPictureIsThereAfterFiveMinutesAndOnThePlayersOwnRefreshAtOnce() async throws {
            let account = await signedIn()
            await done(account) { $0.sideShown() }
            // The address may stay the same for a new picture
            pictures.bytes = Data(count: 5)
            await done(account) { $0.sideShown() }
            #expect(account.state.profile?.picture?.width == 3)
            later(6 * 60_000)
            try clock.sleep(6 * 60_000)
            await done(account) { $0.sideShown() }
            #expect(account.state.profile?.picture?.width == 5)
            pictures.bytes = Data(count: 7)
            await done(account) { $0.refresh() }
            #expect(account.state.profile?.picture?.width == 7 && profileStore.kept?.picture?.count == 7 && service.count("profile") == 3)
            // A failed try does not hold up the player's wish
            offline("profile")
            await done(account) { $0.refresh() }
            #expect(account.state.profile?.picture?.width == 7, "the old one stays")
            service.override = { _, _ in nil }
            await done(account) { $0.refresh() }
            #expect(service.count("profile") == 5)
        }

        @Test func aPictureOfTheSameVersionIsNotFetchedAgain() async {
            pictures.version = "v1"
            let account = await signedIn()
            await done(account) { $0.sideShown() }
            let shown = account.state.profile?.picture
            await done(account) { $0.refresh() }
            #expect(account.state.profile?.picture === shown && pictures.sent == 1)
            #expect(profileStore.kept?.picture?.count == 3 && profileStore.kept?.at == wall.value)
            // The version belongs to its address
            pictures.bytes = Data(count: 4)
            service.override = { r, _ in r.step == "profile" ? FakeService.profile(picture: "https://images-eds-ssl.xboxlive.com/image?url=pictureOfTheOwner2") : nil }
            await done(account) { $0.refresh() }
            #expect(account.state.profile?.picture?.width == 4)
        }

        @Test func anAccountWithoutAPictureLosesTheOldOne() async {
            profileStore.kept = XboxKeptProfile(gamertag: "old", gamerscore: 1, at: 0, picture: Data([9]))
            let account = await signedIn()
            #expect(account.state.profile?.picture?.width == 1, "the old one is there at once")
            service.override = { r, _ in r.step == "profile" ? FakeService.profile(picture: "") : nil }
            await done(account) { $0.sideShown() }
            #expect(account.state.profile?.picture == nil && profileStore.kept?.picture == nil && account.state.profile?.gamerscore == 48250 && pictures.asked.isEmpty)
            // One at a foreign host is not asked for, and the old one stays
            service.override = { r, _ in r.step == "profile" ? FakeService.profile(picture: "https://example.com/a") : nil }
            await done(account) { $0.refresh() }
            #expect(pictures.asked.isEmpty)
        }

        @Test func withoutAnAnswerTheOldProfileStaysAndIsAskedForAgain() async throws {
            for answer in [nil, HttpsAnswer(code: 403, body: ""), HttpsAnswer(code: 200, body: #"{"profileUsers":[]}"#)] {
                profileStore.kept = XboxKeptProfile(gamertag: "old", gamerscore: 1, at: 0, picture: Data([9]))
                let account = await signedIn()
                service.forget()
                service.override = { r, _ throws(XboxNoAnswer) in
                    if r.step != "profile" { return nil }
                    guard let answer else { throw XboxNoAnswer(reason: "offline") }
                    return answer
                }
                await done(account) { $0.sideShown() }
                #expect(account.state.profile?.gamertag == "old" && account.state.profile?.picture?.width == 1)
                #expect(account.state.signedIn == true, "a refused profile is no end of the sign-in")
                await done(account) { $0.sideShown() }
                #expect(service.count("profile") == 1, "not on every showing")
                service.override = { _, _ in nil }
                try clock.sleep(6 * 60_000)
                await done(account) { $0.sideShown() }
                #expect(account.state.profile?.picture?.width == 3)
            }
        }

        @Test func aPictureThatDoesNotLoadLeavesTheOldOneAndIsAskedForAgain() async {
            for broken in [nil, Data()] {
                profileStore.kept = XboxKeptProfile(gamertag: "old", gamerscore: 1, at: 0, picture: Data([9]))
                pictures.bytes = broken
                let account = await signedIn()
                await done(account) { $0.sideShown() }
                #expect(account.state.profile?.gamerscore == 48250 && account.state.profile?.picture?.width == 1)
                pictures.bytes = Data([1, 2, 3])
                await done(account) { $0.refresh() }
                #expect(account.state.profile?.picture?.width == 3)
            }
        }

        @Test func theProfileGoesWithTheSignIn() async throws {
            let account = await signedIn()
            await done(account) { $0.sideShown() }
            let undo = account.signOut()
            await account.settled()
            #expect(account.state.profile == nil && profileStore.kept == nil)
            await done(account) { _ in undo() }
            #expect(account.state.profile?.picture?.width == 3 && profileStore.kept?.gamerscore == 48250)
            // Microsoft ends the sign-in
            later(25 * 60 * 60_000)
            try clock.sleep(2 * 60 * 60_000)
            over()
            await done(account) { $0.sideShown() }
            #expect(account.state.signedIn == false && account.state.profile == nil && profileStore.kept == nil)
            // A rest of an account that is gone
            profileStore.kept = XboxKeptProfile(gamertag: "old", gamerscore: 1, at: 1)
            await done(self.account()) { $0.open() }
            #expect(profileStore.kept == nil)
        }

        @Test func onlyMicrosoftsPictureHostsOverHttps() {
            #expect(XboxProfiles.pictureAddress("https://images-eds-ssl.xboxlive.com/image?url=a..b") == "https://images-eds-ssl.xboxlive.com/image?url=a..b&format=png&w=424&h=424")
            for other in ["https://example.com/a.png", "https://xboxlive.com.example.com/a", "https://evilxboxlive.com/a", "ftp://images-eds.xboxlive.com/a",
                          "https://user@images-eds.xboxlive.com/a", "https://images-eds.xboxlive.com:8443/a", "not an address", "/a"] {
                #expect(XboxProfiles.pictureAddress(other) == nil, "\(other)")
            }
            #expect(XboxProfiles.image(Data([1, 2, 3])) == nil)
        }

        // MARK: - Leaving while a call runs

        /// Holds the answer of one step until it is let go or the thread is stopped.
        private final class Slow: XboxHttp, @unchecked Sendable {
            let step: String, inner: FakeService
            let asked = BlockingQueue<Int>(), answer = BlockingQueue<Int>(), stopped = BlockingQueue<Int>()
            init(_ step: String, _ inner: FakeService) { (self.step, self.inner) = (step, inner) }
            func send(_ request: XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer {
                if request.step == step {
                    asked.put(1)
                    if answer.poll(ms: 10_000) == nil { stopped.put(1); throw XboxNoAnswer(reason: "stopped") }
                }
                return try inner.send(request)
            }
        }

        private func next(_ queue: BlockingQueue<Int>) async throws {
            let from = ContinuousClock.now
            while queue.poll() == nil {
                try #require(ContinuousClock.now - from < .seconds(5))
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        @Test func aSignOutDuringTheRequestLeavesNothingBehind() async throws {
            let slow = Slow("profile", service)
            store.refreshToken = Secrets.refresh
            let account = account(slow)
            await done(account) { $0.open() }
            account.sideShown()
            try await next(slow.asked)
            _ = account.signOut()
            try await next(slow.stopped)
            await account.settled()
            #expect(store.refreshToken == nil && profileStore.kept == nil && account.state.profile == nil)
        }

        /// A wait for the player is ended by leaving, and a sign-out by nothing.
        @Test func leavingEndsTheWaitAndASignOutAlwaysFinishes() async throws {
            let slow = Slow("sign-in", service)
            store.refreshToken = Secrets.refresh
            let account = account(slow)
            account.signIn()
            try await next(slow.asked)
            account.cancelSignIn()
            try await next(slow.stopped)
            #expect(account.state.signIn == .idle)
            // Work that begins right after a sign-out waits for it
            _ = account.signOut()
            account.signIn()
            account.cancelSignIn()
            await account.settled()
            #expect(store.refreshToken == nil && account.state.signIn == .idle)
        }
    }

    /// The kept sign-in and profile: in the Keychain only, and never plain text (XboxTokenStoreTest.kt).
    @Suite struct TokenStore {
        private let kept = TestRecords()
        private let secrets = FakeSecrets()
        private let lines = Lines()

        private func store() -> XboxTokenStore { XboxTokenStore(records: kept.again, secret: secrets, log: lines.log) }
        private var written: String { (try? String(contentsOf: kept.file, encoding: .utf8)) ?? "" }

        @Test func theRefreshTokenIsKeptInTheKeychainAlone() {
            #expect(store().refreshToken == nil && !store().signedIn)
            store().refreshToken = Secrets.refresh
            store().account = "hash"
            #expect(store().refreshToken == Secrets.refresh && store().signedIn && !written.contains(Secrets.refresh))
            // A Keychain that is closed now may open again
            secrets.broken = true
            #expect(store().refreshToken == nil)
            secrets.broken = false
            #expect(store().refreshToken == Secrets.refresh)
            // A device that cannot keep it keeps nothing
            secrets.broken = true
            store().refreshToken = Secrets.refresh2
            #expect(!store().signedIn && store().account == nil)
            secrets.broken = false
            #expect(store().refreshToken == nil && secrets.items.isEmpty)
            #expect(store().installID == store().installID)
            #expect(Secrets.found(in: lines.text).isEmpty)
        }

        @Test func theRecordsAreInNoBackupAndAnUnreadableFileIsNotWrittenOver() throws {
            store().refreshToken = Secrets.refresh
            #expect(try kept.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
            let closed = kept.folder.appending(path: "folder")
            try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
            let unreadable = XboxRecords(.file(closed))
            unreadable["a"] = 1
            #expect(!unreadable.readable && unreadable["a"] == nil)
            #expect(XboxTokenStore(records: unreadable, secret: secrets, log: lines.log).refreshToken == nil)
            #expect(secrets.items["tokens"] != nil, "the sign-in is not taken for a rest of an earlier installation")
            let prefs = TestPrefs()
            XboxRecords(.preferences(prefs.defaults, key: "k"))["a"] = 1
            #expect(XboxRecords(.preferences(prefs.defaults, key: "k"))["a"] == 1)
        }

        @Test func aRecordOfAnEarlierInstallationGoesAndALostOneEndsTheSignIn() {
            secrets.items["tokens"] = Data("left".utf8)
            #expect(store().refreshToken == nil && secrets.items.isEmpty)
            store().refreshToken = Secrets.refresh
            secrets.items = [:]
            #expect(store().refreshToken == nil && !store().signedIn)
            store().pendingSession = "a"
            #expect(store().pendingSession == "a")
            store().pendingSession = nil
            #expect(store().pendingSession == nil)
        }

        @Test func theProfileIsKeptWithItsPictureInTheCachesAndGoesWhole() throws {
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), picture = folder.appending(path: "player")
            defer { try? FileManager.default.removeItem(at: folder) }
            let cache = XboxProfileCache(secret: secrets, folder: folder, log: lines.log)
            let whole = XboxKeptProfile(gamertag: Secrets.gamertag, gamerscore: 48250, at: 7, picture: Data([1, 2]), address: Secrets.picture, version: "v1")
            cache.write(whole)
            #expect(cache.read() == whole)
            // The system emptied the caches: the rest stays and is no longer fresh
            try FileManager.default.removeItem(at: picture)
            #expect(cache.read()?.at == 0 && cache.read()?.gamertag == Secrets.gamertag)
            cache.write(XboxKeptProfile(gamertag: nil, gamerscore: nil, at: 7))
            #expect(cache.read()?.at == 7, "one without a picture is whole")
            cache.write(whole)
            cache.write(nil)
            #expect(cache.read() == nil && !FileManager.default.fileExists(atPath: picture.path) && secrets.items.isEmpty)
            // A record that is none takes the picture along
            cache.write(whole)
            secrets.items["profile"] = Data("x".utf8)
            #expect(cache.read() == nil && !FileManager.default.fileExists(atPath: picture.path))
            secrets.broken = true
            cache.write(whole)
            #expect(cache.read() == nil && !FileManager.default.fileExists(atPath: picture.path))
            #expect(Secrets.found(in: lines.text).isEmpty)
        }
    }
}
#endif
