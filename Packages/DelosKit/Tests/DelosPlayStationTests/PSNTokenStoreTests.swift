import Foundation
import Testing
@testable import DelosPlayStation

/// Internet play's sign-in: opt-in, kept in the Keychain, used while fresh, refreshed near its end, kept while internet play is
/// off and reused when it is turned on again, forgotten when PSN refuses it, on sign-out, with the last console or when an
/// earlier installation left it; another account's console matches go (PsnTokenStoreTest of DELOS for Android).
struct PSNTokenStoreTests {
    /// A stand-in for the Keychain: keeps the record in memory, and can be made to fail.
    final class FakeKeychain: PSNSecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private var data: Data?
        private var brokenValue = false
        var broken: Bool {
            get { lock.withLock { brokenValue } }
            set { lock.withLock { brokenValue = newValue } }
        }

        struct NoKey: Error {}

        func read() throws -> Data? { try lock.withLock { if brokenValue { throw NoKey() }; return data } }
        func write(_ data: Data) throws { try lock.withLock { if brokenValue { throw NoKey() }; self.data = data } }
        func delete() { lock.withLock { data = nil } }
    }

    private let keychain = FakeKeychain()
    private let suite = "psn-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let store: PSNTokenStore
    private let now = PSNClock.nowMs()

    init() {
        defaults = UserDefaults(suiteName: suite)!
        store = PSNTokenStore(defaults: defaults, secret: keychain)
    }

    private var stored: String { defaults.dictionaryRepresentation().values.map { "\($0)" }.joined(separator: " ") }

    private func tokens(_ access: String, _ expiresAtMs: Int64, account: String = "111") -> PSNTokens {
        PSNTokens(access: access, refresh: "refresh-1", expiresAtMs: expiresAtMs, duid: "duid-1", account: account)
    }

    @Test func withoutASignInThereAreNoTokensAndNoRefresh() throws {
        #expect(!store.isSignedIn)
        #expect(try store.validTokens { Issue.record("refreshed without tokens"); return $0 } == nil)
    }

    @Test func freshTokensAreUsedAsTheyAreAndSignInTurnsInternetPlayOn() throws {
        let t = tokens("access-1", now + 3_600_000)
        store.tokens = t
        #expect(store.isSignedIn)
        #expect(store.isOn)
        #expect(try store.validTokens { Issue.record("refreshed fresh tokens"); return $0 } == t)
    }

    @Test func turningInternetPlayOffKeepsTheSignInAndTurningItOnAgainNeedsNoSignIn() {
        let t = tokens("access-1", now + 3_600_000)
        store.tokens = t
        store.setConsoleDUID("aabbccddeeff", "duid-console")
        store.turnOff()
        #expect(!store.isOn)
        #expect(store.isSignedIn)
        #expect(store.tokens == t)
        #expect(store.consoleDUID("aabbccddeeff") == "duid-console")
        // A fresh sign-in is used as it is: on again without asking PSN
        #expect(store.turnOn { Issue.record("refreshed fresh tokens"); return $0 })
        #expect(store.isOn)
        #expect(store.tokens == t)
    }

    @Test func turningOnRefreshesAnOldSignInSilently() {
        store.tokens = tokens("access-1", now - 1000)
        store.turnOff()
        let renewed = tokens("access-2", now + 3_600_000)
        #expect(store.turnOn { _ in renewed })
        #expect(store.isOn)
        #expect(store.tokens == renewed)
    }

    @Test func turningOnAfterPsnRefusedTheSignInAsksForANewOne() {
        store.tokens = tokens("access-1", now - 1000)
        store.turnOff()
        #expect(!store.turnOn { _ in throw PSRemoteError.signInNeeded("PSN token: HTTP 400") })
        #expect(!store.isOn)
        #expect(!store.isSignedIn)
        #expect(store.tokens == nil)
        // Without any sign-in there is nothing to turn on
        #expect(!store.turnOn { Issue.record("refreshed without tokens"); return $0 })
    }

    @Test func turningOnWithoutANetworkKeepsTheSignInForTheNextStart() {
        let old = tokens("access-1", now - 1000)
        store.tokens = old
        store.turnOff()
        #expect(store.turnOn { _ in throw PSRemoteError.io("no network") })
        #expect(store.isOn)
        #expect(store.tokens == old)
    }

    private func account(_ userID: String) -> [UInt8] { try! PSAccountID.fromUserID(userID) }

    @Test func pairingsSignInKeepsTheTokensAndTurnsInternetPlayOn() {
        store.tokens = tokens("access-1", now + 3_600_000)
        store.turnOff()
        #expect(store.signedIn(tokens("access-2", now + 3_600_000), accountID: account("111")))
        #expect(store.isOn)
        keychain.broken = true
        #expect(!store.signedIn(tokens("access-3", now + 3_600_000), accountID: account("111")))
        #expect(!store.isOn)
    }

    @Test func pairingWithAnotherAccountSignsTheOldOneOutAndTheSameAccountKeepsIt() {
        store.tokens = tokens("access-1", now + 3_600_000, account: "111")
        store.setConsoleDUID("aabbccddeeff", "duid-console")
        store.turnOff()
        // Pairing again with the kept sign-in's account (internet play off) keeps it for turning internet play on
        #expect(!store.signedIn(nil, accountID: account("111")))
        #expect(store.isSignedIn)
        #expect(store.consoleDUID("aabbccddeeff") == "duid-console")
        // Another account: the old account's sign-in and console matches go, so internet play cannot come back on with them
        #expect(!store.signedIn(nil, accountID: account("222")))
        #expect(!store.isSignedIn)
        #expect(store.tokens == nil)
        #expect(store.consoleDUID("aabbccddeeff") == nil)
        #expect(!store.turnOn { Issue.record("refreshed the old account's sign-in"); return $0 })
    }

    @Test func anotherAccountWhoseTokensCannotBeKeptAlsoSignsTheOldOneOut() {
        store.tokens = tokens("access-1", now + 3_600_000, account: "111")
        // Internet play asked for, but PSN gave no refresh token for the new account: the console still pairs with it
        #expect(!store.signedIn(nil, accountID: account("222")))
        #expect(!store.isSignedIn)
        #expect(!store.isOn)
    }

    @Test func aSignInAnEarlierInstallationLeftInTheKeychainIsDeleted() {
        // The Keychain outlives a deleted app, its preferences do not: a record without them is stale
        store.tokens = tokens("access-1", now + 3_600_000)
        let fresh = UserDefaults(suiteName: "psn-\(UUID().uuidString)")!
        let reinstalled = PSNTokenStore(defaults: fresh, secret: keychain)
        #expect(!reinstalled.isSignedIn)
        #expect(!reinstalled.isOn)
        #expect(reinstalled.tokens == nil)
        // The same installation keeps its sign-in at the next start
        store.tokens = tokens("access-2", now + 3_600_000)
        let restarted = PSNTokenStore(defaults: defaults, secret: keychain)
        #expect(restarted.isOn)
        #expect(restarted.tokens?.access == "access-2")
    }

    @Test func theTokensAreNeverKeptInThePreferences() {
        store.tokens = tokens("access-secret", now + 3_600_000)
        #expect(!stored.contains("access-secret"))
        #expect(!stored.contains("refresh-1"))
        #expect(store.tokens?.access == "access-secret")
    }

    @Test func aKeychainThatCannotBeUsedMeansSignedOutNeverPlainText() {
        keychain.broken = true
        store.tokens = tokens("access-1", now + 3_600_000)
        #expect(store.tokens == nil)
        #expect(!store.isSignedIn)
        #expect(!stored.contains("access-1"))
        // A record kept before the Keychain failed is forgotten when it cannot be read
        keychain.broken = false
        store.tokens = tokens("access-2", now + 3_600_000)
        keychain.broken = true
        #expect(store.tokens == nil)
        #expect(!store.isSignedIn)
    }

    @Test func tokensNearTheirEndAreRefreshedAndKept() throws {
        store.tokens = tokens("access-1", now + PSNTokens.refreshMarginMs - 1000)
        let renewed = tokens("access-2", now + 3_600_000)
        var seen: PSNTokens?
        #expect(try store.validTokens { seen = $0; return renewed } == renewed)
        #expect(seen?.refresh == "refresh-1")
        // The next connection uses the stored new token without refreshing again
        #expect(try store.validTokens { Issue.record("refreshed again"); return $0 } == renewed)
    }

    @Test func aRefusalForgetsTheTokensButNoNetworkKeepsThem() throws {
        let old = tokens("access-1", now - 1000)
        store.tokens = old
        #expect(throws: PSRemoteError.self) { try store.validTokens { _ in throw PSRemoteError.io("no network") } }
        #expect(store.tokens == old)
        do { _ = try store.validTokens { _ in throw PSRemoteError.signInNeeded("PSN token: HTTP 400") }; Issue.record("not refused") } catch {
            guard case PSRemoteError.signInNeeded = error else { Issue.record("\(error)"); return }
        }
        #expect(store.tokens == nil)
        #expect(!store.isSignedIn)
        #expect(try store.validTokens { Issue.record("refreshed after a refusal"); return $0 } == nil)
    }

    @Test func anotherAccountForgetsTheConsoleMatchesTheSameAccountKeepsThem() {
        store.tokens = tokens("access-1", now + 3_600_000, account: "111")
        store.setConsoleDUID("aabbccddeeff", "duid-console")
        store.tokens = tokens("access-2", now + 3_600_000, account: "111")
        #expect(store.consoleDUID("aabbccddeeff") == "duid-console")
        store.tokens = tokens("access-3", now + 3_600_000, account: "222")
        #expect(store.consoleDUID("aabbccddeeff") == nil)
    }

    @Test func signingOutForgetsEverything() {
        store.tokens = tokens("access-1", now + 3_600_000)
        store.setConsoleDUID("aabbccddeeff", "duid-console")
        store.pendingSession = "session-1"
        store.turnOff()
        store.signOut()
        #expect(store.tokens == nil)
        #expect(!store.isSignedIn)
        #expect(!store.isOn)
        #expect(store.consoleDUID("aabbccddeeff") == nil)
        #expect(store.pendingSession == nil)
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    }

    @Test func removingAConsoleForgetsItsMatchAndTheLastOneTheSignIn() {
        store.tokens = tokens("access-1", now + 3_600_000)
        store.setConsoleDUID("aa", "duid-a")
        store.setConsoleDUID("bb", "duid-b")
        store.consoleRemoved("aa", anyLeft: true)
        #expect(store.consoleDUID("aa") == nil)
        #expect(store.consoleDUID("bb") == "duid-b")
        #expect(store.isSignedIn)
        // Also while internet play is off: the last PlayStation takes the sign-in with it
        store.turnOff()
        store.consoleRemoved("bb", anyLeft: false)
        #expect(store.tokens == nil)
        #expect(!store.isSignedIn)
        #expect(store.consoleDUID("bb") == nil)
    }

    @Test func internetPlayIsAvailableOnlyForAPs5WhileItIsOn() {
        #expect(!PSRemotePlay.available(target: .ps5v1, store: store))
        store.tokens = tokens("access-1", now + 3_600_000)
        #expect(PSRemotePlay.available(target: .ps5v1, store: store))
        // A PS4 keeps the LAN path
        #expect(!PSRemotePlay.available(target: .ps4v10, store: store))
        // Off with the sign-in kept is off; on again it is available without a new sign-in
        store.turnOff()
        #expect(!PSRemotePlay.available(target: .ps5v1, store: store))
        #expect(store.turnOn { Issue.record("refreshed fresh tokens"); return $0 })
        #expect(PSRemotePlay.available(target: .ps5v1, store: store))
        store.signOut()
        #expect(!PSRemotePlay.available(target: .ps5v1, store: store))
    }

    final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [PSRemoteStep] = []
        func add(_ s: PSRemoteStep) { lock.withLock { list.append(s) } }
        var all: [PSRemoteStep] { lock.withLock { list } }
    }

    @Test func aRouteClosedBeforeItOpensReachesNoConsole() {
        store.tokens = tokens("access-1", now + 3_600_000)
        let steps = Steps()
        let route = PSInternetRoute(store: store, consoleID: "aabbccddeeff", names: ["Living room"]) { steps.add($0) }
        // Back before the start went anywhere: it ends after the sign-in check, without asking PSN for the consoles
        route.close()
        do { try route.open(); Issue.record("opened a closed route") } catch {
            #expect("\(error)".contains("closed"))
        }
        #expect(steps.all == [.signIn])
        #expect(store.consoleDUID("aabbccddeeff") == nil)
    }

    /// Records whether another thread could read the store while each change was being announced.
    final class Readable: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Bool] = []
        func add(_ value: Bool) { lock.withLock { list.append(value) } }
        var all: [Bool] { lock.withLock { list } }
    }

    @Test func aChangeIsAnnouncedWithTheStoreUnlocked() {
        // An observer on the main queue (the start screen's) reads the store while a background switch waits for it: the
        // announcement must not hold the store's lock, or the app hangs (turning internet play off in Settings)
        let readable = Readable()
        let store = self.store
        let observer = NotificationCenter.default.addObserver(forName: PSNTokenStore.changed, object: store, queue: nil) { _ in
            let read = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { _ = store.isOn; read.signal() }
            readable.add(read.wait(timeout: .now() + 2) == .success)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        store.tokens = tokens("access-1", now - 1000)
        store.turnOff()
        #expect(store.turnOn { $0 })
        store.signOut()
        store.tokens = tokens("access-1", now - 1000)
        _ = try? store.validTokens { _ in throw PSRemoteError.signInNeeded("PSN token: HTTP 400") }
        #expect(readable.all == [true, true, true, true, true, true])
    }

    @Test func theStoreCanBeReadWhilePsnAnswersARefresh() {
        // A refresh may wait for PSN's whole time-out; the screens read the store meanwhile (Settings makes its view anew with
        // every focus step) and must not wait for it. A sign-out meanwhile stands.
        store.tokens = tokens("access-1", now - 1000)
        let store = self.store
        let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let renewed = tokens("access-2", now + 3_600_000)
        DispatchQueue.global().async {
            _ = try? store.validTokens { _ in asked.signal(); answer.wait(); return renewed }
            done.signal()
        }
        asked.wait()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { _ = store.isOn; read.signal() }
        let readable = read.wait(timeout: .now() + 2) == .success
        #expect(readable)
        // A store locked for the refresh would make the sign-out below wait for it forever
        guard readable else { answer.signal(); done.wait(); return }
        store.signOut()
        answer.signal()
        done.wait()
        #expect(!store.isSignedIn)
        #expect(store.tokens == nil)
    }

    /// Sony's token endpoints, answered in place (no network): the token answer [tokenBody], then the user id.
    struct Sony: PSNHTTP {
        let tokenBody: String
        func execute(_ request: URLRequest) throws -> (status: Int, body: Data) {
            (200, Data((request.url!.path.hasSuffix("/token") ? tokenBody : "{\"user_id\":\"1234567890\"}").utf8))
        }
    }

    @Test func aSignInWithoutARefreshTokenStillPairs() throws {
        // Pairing needs only the account id: an answer that cannot keep a sign-in gives it, without tokens
        let (tokens, account) = try PSNAuth.exchange(code: "code", duid: "duid-1", http: Sony(tokenBody: "{\"access_token\":\"A\",\"expires_in\":3600}"),
                                                     base: "https://auth.example")
        #expect(tokens == nil)
        #expect(account == (try PSAccountID.fromUserID("1234567890")))
    }

    @Test func aFullSignInKeepsTokensForItsAccount() throws {
        let (tokens, account) = try PSNAuth.exchange(code: "code", duid: "duid-1",
                                                     http: Sony(tokenBody: "{\"access_token\":\"A\",\"refresh_token\":\"R\",\"expires_in\":3600}"),
                                                     base: "https://auth.example")
        let t = try #require(tokens)
        #expect(t.refresh == "R")
        #expect(t.account == "1234567890")
        #expect(t.duid == "duid-1")
        #expect(account.count == 8)
    }
}
