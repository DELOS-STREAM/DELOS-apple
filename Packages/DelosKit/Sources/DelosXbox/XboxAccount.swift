#if DELOS_XBOX
import Foundation
import Observation

/// Where a sign-in is.
package enum XboxSignInState: Equatable, Sendable {
    /// None under way: the screen shows the notice about the risk.
    case idle
    /// Asking Microsoft for a code.
    case asking
    /// Waiting until the player approved the code.
    case waiting(XboxDeviceCode)
    /// The code was not used in time.
    case expired
    /// The player refused on Microsoft's page, or the account cannot be used for XBOX (`code`: the service's, when it gave one).
    case refused(code: String?)
    /// It could not be carried out: no internet, or the service is down.
    case failed(XboxFailure)
}

extension XboxDeviceCode {
    /// The seconds the code is still good for.
    package var secondsLeft: Int { secondsLeft(SystemXboxClock().now()) }

    /// The same at `now` on the ``XboxClock``.
    func secondsLeft(_ now: Int64) -> Int { Int(max(0, (expiresAt - now + 999) / 1000)) }
}

/// The account and its consoles, as the interface shows them.
package struct XboxAccountState: Equatable, Sendable {
    /// Nil until the kept sign-in was read.
    package var signedIn: Bool?
    package var signIn: XboxSignInState
    /// The consoles are being asked for.
    package var loading: Bool
    /// The account's consoles of the last answer; nil before one.
    package var listed: [XboxConsole]?
    /// Why the last request failed; the `listed` of the one before stays.
    package var failure: XboxFailure?
    /// Consoles a start did not reach since the last answer.
    package var unreachable: Set<String>
    /// The player's name, Gamerscore and picture, once they are known.
    package var profile: XboxProfile?

    package init(signedIn: Bool? = nil, signIn: XboxSignInState = .idle, loading: Bool = false, listed: [XboxConsole]? = nil, failure: XboxFailure? = nil,
                 unreachable: Set<String> = [], profile: XboxProfile? = nil) {
        (self.signedIn, self.signIn, self.loading, self.listed, self.failure) = (signedIn, signIn, loading, listed, failure)
        (self.unreachable, self.profile) = (unreachable, profile)
    }
}

/// The signed-in Microsoft account for the interface (XboxAccount.kt): signing in with a code, the consoles of the account and signing out. Its
/// functions return at once; the blocking calls run on threads of their own and one thing at a time: what begins ends what was under way.
@MainActor @Observable
package final class XboxAccount {
    package private(set) var state = XboxAccountState()

    @ObservationIgnored private let http: any XboxHttp
    @ObservationIgnored private let clock: any XboxClock
    @ObservationIgnored private let store: any XboxStore
    @ObservationIgnored private let kept: XboxConsoleStore
    @ObservationIgnored private let profiles: XboxProfiles
    @ObservationIgnored private let profileStore: any XboxProfileStore
    @ObservationIgnored private let log: XboxLog
    @ObservationIgnored private let wall: @Sendable () -> Int64
    /// What else is the account's and goes with it: the cloud library.
    @ObservationIgnored private let forgetMore: @MainActor () async -> Void
    /// Reading the kept sign-in opens the Keychain: never asked for on the main thread.
    @ObservationIgnored private let tokens: @Sendable () -> XboxTokens

    @ObservationIgnored private var job: Task<Void, Never>?
    /// The last sign-out: what comes after it waits for it instead of ending it, or the sign-in would stay on the device.
    @ObservationIgnored private var signingOut: Task<Void, Never>?
    // The profile has its own job: asking for the consoles again does not end it
    @ObservationIgnored private var profileJob: Task<Void, Never>?
    @ObservationIgnored private var profileRuns = false
    @ObservationIgnored private var keptProfile: XboxKeptProfile?
    @ObservationIgnored private var profileTriedAt: Int64?
    /// Set from the moment an approved sign-in is taken until XBOX was asked about its account: whether somebody was signed in before. Leaving the
    /// page in that time must not leave half a sign-in.
    @ObservationIgnored private var arriving: Bool?

    init(_ http: any XboxHttp, _ clock: any XboxClock, _ store: any XboxStore, _ kept: XboxConsoleStore, _ profiles: XboxProfiles,
         _ profileStore: any XboxProfileStore, _ log: XboxLog, wall: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
         forgetMore: @escaping @MainActor () async -> Void = {}, tokens: @escaping @Sendable () -> XboxTokens) {
        (self.http, self.clock, self.store, self.kept, self.profiles, self.profileStore, self.log) = (http, clock, store, kept, profiles, profileStore, log)
        (self.wall, self.forgetMore, self.tokens) = (wall, forgetMore, tokens)
    }

    private func begin(_ work: @escaping @MainActor () async throws -> Void) {
        let before = job, out = signingOut
        job = Task {
            if let before, before != out { before.cancel(); await before.value }
            await out?.value
            if !Task.isCancelled { try? await work() }
        }
    }

    /// Runs the blocking `call` elsewhere; a job that was cancelled meanwhile goes no further.
    private func away<T: Sendable>(_ call: @escaping @Sendable () throws(XboxException) -> T) async throws -> T {
        let value = try await blocking(call)
        try Task.checkCancellation()
        return value
    }

    /// Waits until nothing runs any more (tests).
    func settled() async {
        while let now = job {
            await now.value
            await profileJob?.value
            if now == job { return }
        }
    }

    /// Reads the kept sign-in, and the consoles when there is one.
    package func open() {
        begin { [self] in
            let (tokens, profiles, profileStore) = (tokens, profiles, profileStore)
            // Together with the sign-in: the start screen opens with the picture, not with the outline first
            let (signedIn, old, shown) = try await away { () throws(XboxException) -> (Bool, XboxKeptProfile?, XboxProfile?) in
                guard tokens().signedIn else { profileStore.write(nil); return (false, nil, nil) }
                let old = profileStore.read()
                return (true, old, old.map(profiles.shown))
            }
            keptProfile = old
            state.signedIn = signedIn
            state.profile = shown
            if signedIn { _ = try await load() }
        }
    }

    /// Asks for a code and waits for the player; also for a new code while one is shown.
    package func signIn() {
        // Approved already: what follows takes a moment, and a new code would be for an account that is signed in
        if arriving != nil { return }
        state.signIn = .asking
        begin { [self] in
            let signIn = XboxSignIn(http: http, clock: clock, log: log), tokens = tokens
            do {
                let code = try await away { () throws(XboxException) in try signIn.start() }
                state.signIn = .waiting(code)
                let token = try await away { () throws(XboxException) in try signIn.await(code) }
                let back = try await away { tokens().signedIn }
                arriving = back
                await forgetProfile()
                try await away { tokens().signIn(token) }
                state.signedIn = true
                state.loading = true
                state.failure = nil
                state.listed = nil
                state.profile = nil
                try await arrived(back: back, onPage: true)
            } catch let error as XboxException {
                arriving = nil
                log.line("sign-in ended: \(error)")
                state.signIn = switch error.failure {
                case .codeExpired: .expired
                case .declined, .refused: .refused(code: error.code)
                default: .failed(error.failure)
                }
            }
        }
    }

    /// The sign-in is on the device: looks whether XBOX takes the account. `back`: somebody was signed in before; `onPage`: the player still
    /// looks at the sign-in.
    private func arrived(back: Bool, onPage: Bool) async throws {
        let refused = try await load()
        arriving = nil
        // An account without an XBOX profile is approved by Microsoft and refused by XBOX: that is no sign-in
        if let refused, !back {
            let tokens = tokens
            try await away { _ = tokens().signOut() }
            state = XboxAccountState(signedIn: false, signIn: onPage ? .refused(code: refused.code) : .idle)
        } else {
            state.signIn = .idle
            sideShown()
        }
    }

    /// The player left the sign-in; one that is there already stays, and what was not asked yet about it is asked now.
    package func cancelSignIn() {
        if state.signIn == .idle { return }
        state.signIn = .idle
        begin { [self] in
            guard let back = arriving else { return }
            let tokens = tokens
            let signedIn = try await away { tokens().signedIn }
            state.signedIn = signedIn
            if signedIn { try await arrived(back: back, onPage: false) } else { arriving = nil }
        }
    }

    /// Asks for the account's consoles again, and with `all`, the player's own wish, for his profile, whatever its age.
    package func refresh(all: Bool = true) {
        guard state.signedIn == true, state.signIn == .idle, arriving == nil else { return }
        begin { [self] in
            _ = try await load()
            if all { askProfile() }
        }
    }

    /// The XBOX side is on the screen: asks for the profile when the kept one, or the last try, is more than some minutes old.
    package func sideShown() {
        if let keptProfile, (0..<Self.profileFreshMs).contains(wall() - keptProfile.at) { return }
        if let profileTriedAt, clock.now() - profileTriedAt < Self.profileFreshMs { return }
        askProfile()
    }

    private func askProfile() {
        guard state.signedIn == true, state.signIn == .idle, !profileRuns else { return }
        profileTriedAt = clock.now()
        profileRuns = true
        profileJob = Task {
            try? await profile()
            profileRuns = false
        }
    }

    /// Gets the profile and keeps it; without an answer the one there stays.
    private func profile() async throws {
        let old = keptProfile, now = wall()
        let (tokens, profiles, profileStore) = (tokens, profiles, profileStore)
        do {
            let fresh = try await away { () throws(XboxException) in
                let fresh = try profiles.load(tokens(), old, now)
                // Not for an account that signed out meanwhile
                if !XboxStop.isStopped { profileStore.write(fresh) }
                return fresh
            }
            keptProfile = fresh
            var shown: XboxProfile
            if let before = state.profile, let picture = old?.picture, fresh.picture == picture {
                // The same picture stays the same object: nothing to fade
                shown = before
                (shown.gamertag, shown.gamerscore) = (fresh.gamertag, fresh.gamerscore)
            } else {
                shown = try await away { profiles.shown(fresh) }
            }
            state.profile = shown
        } catch let error as XboxException {
            log.line("profile: \(error)")
            guard error.failure == .signedOut else { return }
            keptProfile = nil
            state.signedIn = false
            state.failure = error.failure
            state.profile = nil
            try await blocking { profileStore.write(nil) }
            await forgetMore()
        }
    }

    /// Ends a request for the profile and removes the kept one.
    private func forgetProfile() async {
        profileJob?.cancel()
        await profileJob?.value
        await forgetMore()
        keptProfile = nil
        profileTriedAt = nil
        let profileStore = profileStore
        // Also in a job that was cancelled
        await Task { try? await blocking { profileStore.write(nil) } }.value
    }

    /// Gets the consoles; returns the refusal when the account itself was refused, for the sign-in that led here.
    private func load() async throws -> XboxException? {
        state.loading = true
        state.failure = nil
        let (http, tokens, log) = (http, tokens, log)
        do {
            let listed = try await away { () throws(XboxException) in try XboxApi(http, tokens(), .windows, log).consoles() }
            kept.update(listed, account: store.account)
            state.loading = false
            state.listed = listed
            state.unreachable = []
            return nil
        } catch let error as XboxException {
            log.line("consoles: \(error)")
            let out = error.failure == .signedOut
            if out { await forgetProfile() }
            state.loading = false
            state.failure = error.failure
            state.signedIn = !out
            if out { state.profile = nil }
            return error.failure == .refused && Self.accountSteps.contains(error.step) ? error : nil
        } catch {
            state.loading = false
            throw error
        }
    }

    /// A start of console `id` failed with `failure`: when it was not reached, it shows as unreachable until the next answer.
    package func startFailed(_ id: String, _ failure: XboxFailure) {
        if failure == .consoleOffline || failure == .remoteFeaturesOff { state.unreachable.insert(id) }
    }

    /// Signs out: the sign-in and the profile go from this device, the consoles from the start screen. The returned function takes all back (the
    /// toast's Undo), unless someone has signed in since; until then only the running app remembers the sign-in.
    package func signOut() -> @MainActor () -> Void {
        let consoles = kept.clear()
        let shown = state.profile, profile = keptProfile
        let (tokens, profileStore) = (tokens, profileStore)
        arriving = nil
        state = XboxAccountState(signedIn: false)
        var sign: (@Sendable () -> Void)?
        begin { [self] in
            // The sign-in first: whatever else is interrupted, it does not come back at the next start
            profileJob?.cancel()
            sign = try await blocking { tokens().signOut() }
            await forgetProfile()
        }
        signingOut = job
        return { [self] in
            guard state.signedIn == false, state.signIn == .idle else { return }
            begin { [self] in
                if let sign { try await away { sign() } }
                let signedIn = try await away { tokens().signedIn }
                if signedIn {
                    consoles()
                    if let profile {
                        try await away { profileStore.write(profile) }
                        keptProfile = profile
                    }
                }
                state.signedIn = signedIn
                state.profile = signedIn ? shown : nil
                if signedIn { _ = try await load() }
            }
        }
    }

    static let profileFreshMs: Int64 = 5 * 60_000

    /// The steps in which XBOX looks at the account, not at a console.
    private static let accountSteps: Set<String> = ["user token", "streaming token", "streaming login"]
}
#endif
