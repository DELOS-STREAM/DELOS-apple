#if os(macOS)
import DelosCore
import DelosData
import Observation
import SwiftUI

// The in-app update of DELOS for Mac (docs/ARCHITECTURE.md, "In-app update (Mac)"): the state machine of DELOS for Android's
// UpdateController.kt, its offer card (ui/UpdateOfferCard.kt) and its Settings > About rows (NativeSettings.kt:523-537), in front of
// Sparkle 2. The app target's `SparkleUpdates` (App/macOS) is the engine: Sparkle reads the appcast, downloads, checks the EdDSA
// signature and installs; its user driver hands every step to ``MacUpdates``, so the look and the rules stay DELOS's. iPhone, iPad
// and Apple TV update through the App Store and TestFlight, so none of this exists there.

/// What Sparkle does for DELOS (App/macOS/SparkleUpdates.swift).
@MainActor
public protocol MacUpdateEngine: AnyObject {
    /// False without the update key in the build (`SUPublicEDKey`) or when Sparkle did not start: nothing is checked.
    var ready: Bool { get }
    /// Whether a check may start now (no update session is open).
    var canCheck: Bool { get }
    /// A check: in the background (silent unless there is something to offer) or asked for by the user (Check now).
    func check(userInitiated: Bool)
}

/// The user's answer to an offer, handed back to Sparkle (`SPUUserUpdateChoice`).
public enum MacUpdateChoice: Sendable {
    case install, dismiss
}

/// Why an update stopped (UpdateController.kt `UpdateFailure`, as far as the Mac has them); the card maps it to a sentence.
enum UpdateFailure: Equatable {
    case download, checksum, install
}

/// A newer version on offer: its [tag] (the version Later is pressed for), its name on the card and its notes' first lines.
struct UpdateCandidate: Equatable {
    let tag: String
    let label: String
    let notes: String
}

/// What the offer card shows (UpdateController.kt `UpdateState`).
enum UpdateState: Equatable {
    case idle
    /// A newer version: Update or Later.
    case offer(UpdateCandidate)
    /// [total] is 0 while unknown.
    case downloading(UpdateCandidate, received: Int64, total: Int64)
    /// Downloaded and checked; Sparkle installs it once the card shows, then DELOS quits and starts again (Android's `Verified` and
    /// `Installing`).
    case installing(UpdateCandidate)
    case failed(UpdateCandidate, UpdateFailure)

    var candidate: UpdateCandidate? {
        switch self {
        case .idle: nil
        case .offer(let c), .downloading(let c, _, _), .installing(let c), .failed(let c, _): c
        }
    }

    /// A download or an install in progress: a check does not replace it, and Later does not end it.
    var busy: Bool {
        switch self {
        case .downloading, .installing: true
        default: false
        }
    }

    /// The kind of state, for the card's focus (a progress step keeps it).
    fileprivate var kind: Int {
        switch self {
        case .idle: 0
        case .offer: 1
        case .downloading: 2
        case .installing: 3
        case .failed: 4
        }
    }
}

/// The one updater of the app (Updates.kt + UpdateController.kt): the schedule, the offer, Later, and Sparkle's steps on the card.
@MainActor
@Observable
public final class MacUpdates {
    public static let shared = MacUpdates()

    /// The appcast of the newest release (tools/release-mac.sh uploads it with the disk image).
    public static let releaseFeed = "https://github.com/DELOS-STREAM/DELOS-apple/releases/latest/download/appcast.xml"

    static let primaryID = "update-primary"
    static let laterID = "update-later"

    private(set) var state: UpdateState = .idle {
        didSet { if state.kind != oldValue.kind || state.candidate?.tag != oldValue.candidate?.tag { focus = FocusModel(initial: Self.primaryID) } }
    }
    /// True while the current offer came from Check now: the user asked, so the card shows over every platform's settings too.
    private(set) var requested = false
    /// The card's own focus: it starts on its first button.
    private(set) var focus = FocusModel(initial: MacUpdates.primaryID)
    /// Whether the card is on screen now (``MacUpdateHost``): Sparkle installs only then (Android's `installVerified`).
    private(set) var cardShown = false

    /// The engine; the app sets it when it starts.
    @ObservationIgnored public var engine: MacUpdateEngine?
    @ObservationIgnored let store = UpdateStore()
    /// When the last background check started (epoch ms), kept across the app's trips to the background (Shell.kt `lastUpdateCheck`).
    @ObservationIgnored private var lastBackgroundCheck: Int64 = 0
    /// The answer to the offer Sparkle waits for; nil once given (after Cancel, Update asks Sparkle again).
    @ObservationIgnored private var offerReply: ((MacUpdateChoice) -> Void)?
    /// Sparkle's install step, waiting for the card to show.
    @ObservationIgnored private var installReply: ((MacUpdateChoice) -> Void)?
    @ObservationIgnored private var cancelDownload: (() -> Void)?
    /// Check now waits for Sparkle's answer.
    @ObservationIgnored private var pendingCheck: CheckedContinuation<CheckResult, Never>?
    /// Update was pressed on an offer whose Sparkle session had ended: the next offer of this tag installs at once.
    @ObservationIgnored private var acceptOnOffer: String?
    @ObservationIgnored private var userInitiated = false

    /// Whether this copy updates itself: one from the Mac App Store or TestFlight carries a receipt and updates through the store.
    public nonisolated static var selfUpdating: Bool {
        !FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/_MASReceipt").path)
    }

    /// The appcast to read: the release's, or a debug build's test appcast; nil when this build asks nothing (Updates.kt `UpdatePolicy`).
    public var feedURL: String? {
        guard Self.selfUpdating else { return nil }
        return AboutSetting.debugBuild ? store.debugServer : Self.releaseFeed
    }

    private nonisolated static var nowMs: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }

    // MARK: Checks

    /// The checks while the interface is in front (Shell.kt:415-428): at once, then every ``UpdateSchedule/recheckWhileOpenMs``, but
    /// never more often than that across trips to the background; the caller cancels it when the app leaves the front or a
    /// stream starts.
    func runChecks() async {
        // The root view can appear before the app delegate has set the engine
        while engine == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
        guard let engine, engine.ready, feedURL != nil else { return }
        while !Task.isCancelled {
            let wait = UpdateSchedule.nextCheckIn(now: Self.nowMs, last: lastBackgroundCheck)
            if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
            if Task.isCancelled { return }
            lastBackgroundCheck = Self.nowMs
            // The check of the schedule: silent unless there is something to offer, and hidden for 3 days after "Later"
            // (``updateFound(version:notes:notesAreHTML:reply:)``); not while an offer, a download or an install is open
            if store.enabled, engine.canCheck {
                userInitiated = false
                engine.check(userInitiated: false)
            }
        }
    }

    /// Settings > About > Check now: an offer shows even after "Later", at once, over Settings.
    func checkNow() async -> CheckResult {
        if !store.enabled { return .disabled }
        guard feedURL != nil, let engine, engine.ready else { return .debugBuild }
        // An offer, a download or an install is already open: that is the answer
        if let candidate = state.candidate, !engine.canCheck {
            requested = true
            return .available(candidate.label)
        }
        guard engine.canCheck else { return .failed(network: false) }
        pendingCheck?.resume(returning: .failed(network: false))
        return await withCheckedContinuation { continuation in
            pendingCheck = continuation
            userInitiated = true
            engine.check(userInitiated: true)
        }
    }

    private func answerCheck(_ result: CheckResult) {
        pendingCheck?.resume(returning: result)
        pendingCheck = nil
    }

    // MARK: Sparkle's steps (the user driver)

    /// Sparkle found a newer version (`showUpdateFound`). A background offer of a version Later hides is dismissed at once.
    public func updateFound(version: String, notes: String, notesAreHTML: Bool, reply: @escaping (MacUpdateChoice) -> Void) {
        let candidate = UpdateCandidate(tag: version, label: version,
                                        notes: notesAreHTML ? ReleaseNotes.summary(html: notes) : ReleaseNotes.summary(notes))
        let asked = userInitiated
        answerCheck(.available(candidate.label))
        if acceptOnOffer == candidate.tag {
            acceptOnOffer = nil
            reply(.install)
            requested = asked || requested
            return
        }
        if !asked, UpdateSchedule.hidden(now: Self.nowMs, tag: candidate.tag, laterTag: store.laterTag, laterUntil: store.laterUntil) {
            DiagLog.i("Update", "\(candidate.tag) is hidden by Later")
            reply(.dismiss)
            return
        }
        offerReply = reply
        requested = asked
        withAnimation(.easeOut(duration: 0.3)) { state = .offer(candidate) }
    }

    /// Nothing newer (`showUpdateNotFoundWithError`).
    public func updateNotFound() {
        answerCheck(.upToDate)
    }

    /// Sparkle failed (`showUpdaterError`): [code] is its error code (SUErrors.h), [network] whether a connection failed.
    public func updaterFailed(code: Int, network: Bool, message: String) {
        DiagLog.w("Update", "Sparkle: \(code) \(message)")
        answerCheck(.failed(network: network))
        guard let candidate = state.candidate, state.busy else { return }
        let failure: UpdateFailure = switch code {
        case 3001, 3002: .checksum  // SUSignatureError, SUValidationError: the EdDSA signature or the code signature did not match
        case 3000, 4000...4999: .install
        default: .download
        }
        state = .failed(candidate, failure)
    }

    /// The download started (`showDownloadInitiated`); [cancel] stops it.
    public func downloadStarted(cancel: @escaping () -> Void) {
        cancelDownload = cancel
        guard let candidate = state.candidate else { return }
        state = .downloading(candidate, received: 0, total: 0)
    }

    public func downloadExpected(length: UInt64) {
        guard case .downloading(let c, let received, _) = state else { return }
        state = .downloading(c, received: received, total: Int64(clamping: length))
    }

    public func downloadReceived(length: UInt64) {
        guard case .downloading(let c, let received, let total) = state else { return }
        state = .downloading(c, received: received + Int64(clamping: length), total: total)
    }

    /// Downloaded; Sparkle checks and unpacks it (`showDownloadDidStartExtractingUpdate`).
    public func extracting() {
        cancelDownload = nil
        guard let candidate = state.candidate else { return }
        state = .installing(candidate)
    }

    /// Checked and ready (`showReadyToInstallAndRelaunch`): it installs once the card shows, never during a stream.
    public func readyToInstall(reply: @escaping (MacUpdateChoice) -> Void) {
        if let candidate = state.candidate { state = .installing(candidate) }
        installReply = reply
        installIfShown()
    }

    /// Sparkle's session ended (`dismissUpdateInstallation`): an offer whose answer is still open stays as it is, a finished
    /// install or a cancelled background session closes the card.
    public func sessionEnded() {
        offerReply = nil
        installReply = nil
        cancelDownload = nil
        answerCheck(state.candidate.map { .available($0.label) } ?? .upToDate)
        switch state {
        case .downloading, .installing: withAnimation(.easeOut(duration: 0.25)) { state = .idle }
        default: break
        }
    }

    // MARK: The card's buttons

    /// "Update" and "Try again": Sparkle downloads, checks and installs; DELOS then starts again.
    func accept() {
        guard let candidate = state.candidate, !state.busy else { return }
        if let reply = offerReply {
            offerReply = nil
            state = .downloading(candidate, received: 0, total: 0)
            reply(.install)
        } else if let engine, engine.canCheck {
            // The session of this offer has ended (Cancel, a failure): Sparkle is asked again and the offer installs at once
            acceptOnOffer = candidate.tag
            state = .downloading(candidate, received: 0, total: 0)
            userInitiated = true
            engine.check(userInitiated: true)
        }
    }

    /// Cancel while downloading: stops it and returns to the offer.
    func cancel() {
        guard case .downloading(let candidate, _, _) = state else { return }
        cancelDownload?()
        cancelDownload = nil
        acceptOnOffer = nil
        state = .offer(candidate)
    }

    /// "Later" (and B on an offer or a failure): hides this version for 3 days; a newer one shows at once.
    func later() {
        guard let candidate = state.candidate, !state.busy else { return }
        store.later(tag: candidate.tag, until: UpdateSchedule.laterUntil(Self.nowMs))
        offerReply?(.dismiss)
        offerReply = nil
        withAnimation(.easeOut(duration: 0.25)) { state = .idle }
        requested = false
    }

    /// B on the card (Shell.kt `updateBack`): Cancel while downloading, else Later; nothing while installing.
    func back() {
        if case .downloading = state { cancel() } else { later() }
    }

    /// The card shows or hides (``MacUpdateHost``).
    func setCardShown(_ shown: Bool) {
        cardShown = shown
        installIfShown()
    }

    private func installIfShown() {
        guard cardShown, let reply = installReply else { return }
        installReply = nil
        DiagLog.i("Update", "installing \(state.candidate?.tag ?? "?"); DELOS starts again")
        reply(.install)
    }

    /// Whether the card shows now (Shell.kt:430-433): a background offer on the start and home screens, an offer from Check now
    /// over the settings too; never with the problem card, a layer, the side menu or the portal up.
    func shown(screen: Screen, layerOpen: Bool, sideMenu: Bool, portal: Bool) -> Bool {
        state != .idle && ProblemOffers.shared.problem == nil && !layerOpen && !sideMenu && !portal && Self.shows(on: screen, requested: requested)
    }

    /// The screens an offer comes over; [requested]: by Check now, a row of every platform's settings.
    nonisolated static func shows(on screen: Screen, requested: Bool) -> Bool {
        switch screen {
        case .start, .home: true
        case .settings, .playStationSettings: requested
        #if DELOS_XBOX
        case .xboxSettings: requested
        #endif
        default: false
        }
    }
}

/// The card and the updater's part of the root (Shell.kt:411-441), placed after the problem card: the checks while the interface
/// is in front, the card where it may show, and its commands in the router (B is Later, or Cancel while downloading).
struct MacUpdateHost: View {
    let router: ShellRouter
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let updates = MacUpdates.shared
        let shown = updates.shown(screen: router.navigator.current, layerOpen: router.layers.isOpen, sideMenu: router.sideMenu != nil,
                                  portal: router.actions.connection.portal != nil)
        UpdateOfferCard(updates: updates, shown: shown)
            .onAppear { [router] in
                router.updateCard = { [weak router] in
                    guard let router else { return nil }
                    let updates = MacUpdates.shared
                    return updates.shown(screen: router.navigator.current, layerOpen: router.layers.isOpen, sideMenu: router.sideMenu != nil,
                                         portal: router.actions.connection.portal != nil) ? updates.focus : nil
                }
                router.updateBack = { MacUpdates.shared.back() }
            }
            // Never during a stream (Android: the stream is another activity, so the shell is not resumed)
            .task(id: scenePhase == .active && !router.navigator.current.isStream) {
                guard scenePhase == .active, !router.navigator.current.isStream else { return }
                await updates.runChecks()
            }
            .onChange(of: shown, initial: true) { _, now in updates.setCardShown(now) }
    }
}

/// The offer of an update (UpdateOfferCard.kt), built from the problem card's parts: the glass card in the middle of the start and
/// home screens (and over Settings after Check now), the dim behind it, the round accent icon, the title and sentence, the release
/// notes or the download's progress, and the same pill buttons. Touch still reaches the screen behind it.
struct UpdateOfferCard: View {
    let updates: MacUpdates
    let shown: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    /// The card's width in stage pixels, the problem card's (UpdateOfferCard.kt `UPDATE_CARD_WIDTH`).
    static let width = 936.0

    var body: some View {
        let compact = stage.compact
        let visible = shown && updates.state != .idle
        ZStack {
            // Android `OfferScrim`, as the problem card's
            Color.black.opacity(visible ? ProblemOfferCard.scrim : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .animation(.linear(duration: 0.22), value: visible)
            ZStack {
                if visible, let candidate = updates.state.candidate {
                    card(candidate, updates.state)
                        .frame(width: stage.px(compact ? min(Self.width, stage.width - 2 * Compact.margin) : Self.width))
                        // The problem card's pop (Android `popEnter`/`popExit`)
                        .transition(reducedMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentAreaPadding()
        }
        .animation(.easeOut(duration: 0.3), value: visible)
    }

    private func card(_ candidate: UpdateCandidate, _ state: UpdateState) -> some View {
        let texts = VStack(alignment: .leading, spacing: stage.px(ProblemOfferLayout.gap)) {
            HStack(spacing: stage.px(28)) {
                ZStack {
                    Circle().fill(colors.accent.color)
                    SymbolView(symbol: Symbols.download, size: 46, color: colors.onAccent, filled: true)
                }
                .frame(width: stage.px(84), height: stage.px(84))
                VStack(alignment: .leading, spacing: stage.px(10)) {
                    Text(L("update_card_title", candidate.label))
                        .font(DelosFonts.unbounded(stage.tpx(28)))
                        .foregroundStyle(colors.text.color)
                    Text(Self.sentence(state))
                        .font(DelosFonts.figtree(stage.tpx(22)))
                        .lineSpacing(stage.tpx(22) * 0.45)
                        .foregroundStyle(colors.text2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if case .offer = state, !candidate.notes.isEmpty {
                Text(candidate.notes)
                    .font(DelosFonts.figtree(stage.tpx(18)))
                    .lineSpacing(stage.tpx(18) * 0.45)
                    .foregroundStyle(colors.text3.color)
                    .lineLimit(3)
                    .truncationMode(.tail)
            }
            if case .downloading(_, let received, let total) = state {
                let percent = Self.percent(received, total)
                VStack(alignment: .leading, spacing: stage.px(8)) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(colors.line.color)
                        if let percent {
                            GeometryReader { box in
                                Capsule().fill(colors.accent.color).frame(width: box.size.width * Double(percent) / 100)
                            }
                        }
                    }
                    .frame(height: stage.px(10))
                    .clipShape(Capsule())
                    .animation(reducedMotion ? nil : .easeOut(duration: 0.2), value: percent)
                    if let percent {
                        Text(L("update_card_percent", percent))
                            .font(DelosFonts.figtree(stage.tpx(18)))
                            .foregroundStyle(colors.text3.color)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        return DialogStack {
            ScrollView(.vertical, showsIndicators: false) {
                texts.edgeDissolveItem()
            }
            .focusable(false)
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeFade(.vertical, FadeEdges(ProblemOfferLayout.fade))
            VStack(alignment: .leading, spacing: 0) {
                if case .installing = state {} else {
                    ViewThatFits(in: .horizontal) {
                        FocusRow(gap: stage.compact ? Compact.buttonGap : 18, anchor: .start) { buttons(state) }
                        FocusColumn(gap: ProblemOfferLayout.rows.gap, alignment: .leading) { buttons(state) }
                    }
                    // UpdateOfferCard.kt `footerGap = 32f`
                    .padding(.top, stage.px(32))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(stage.px(stage.compact ? ProblemOfferLayout.padding : 52))
        .background {
            GlassShape(RoundedRectangle(cornerRadius: stage.px(34)), tint: colors.surface, role: .panel)
                .overlay(RoundedRectangle(cornerRadius: stage.px(34)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }

    /// The buttons of [state] (UpdateOfferCard.kt `updateCardPrimary`): the first is focused and bound to A, the second is B.
    @ViewBuilder private func buttons(_ state: UpdateState) -> some View {
        switch state {
        case .offer:
            FocusItem(id: MacUpdates.primaryID, model: updates.focus, action: { updates.accept() }) { focused in
                PillButton(label: L("update_card_update"), icon: Symbols.download, primary: true, focused: focused, glyph: .south, compact: true)
            }
            later
        case .failed:
            FocusItem(id: MacUpdates.primaryID, model: updates.focus, action: { updates.accept() }) { focused in
                PillButton(label: L("update_card_retry"), icon: Symbols.refresh, primary: true, focused: focused, glyph: .south, compact: true)
            }
            later
        case .downloading:
            FocusItem(id: MacUpdates.primaryID, model: updates.focus, clickCue: .back, action: { updates.cancel() }) { focused in
                PillButton(label: L("update_card_cancel"), icon: Symbols.close, focused: focused, glyph: .east, compact: true)
            }
        case .idle, .installing:
            EmptyView()
        }
    }

    private var later: some View {
        FocusItem(id: MacUpdates.laterID, model: updates.focus, clickCue: .back, action: { updates.later() }) { focused in
            PillButton(label: L("update_card_later"), icon: Symbols.close, focused: focused, glyph: .east, compact: true)
        }
    }

    /// The sentence under the title (UpdateCardTexts.kt of DELOS for Linux, which also installs and starts again).
    static func sentence(_ state: UpdateState) -> String {
        switch state {
        case .failed(_, let failure): failureText(failure)
        case .downloading: L("update_card_downloading")
        case .installing: L("update_card_installing_desktop")
        case .offer, .idle: L("update_card_question_desktop")
        }
    }

    /// UpdateOfferCard.kt `updateFailureText`.
    static func failureText(_ failure: UpdateFailure) -> String {
        switch failure {
        case .download: L("update_card_failed_download")
        case .checksum: L("update_card_failed_checksum")
        case .install: L("update_card_failed_install_desktop")
        }
    }

    /// The whole percent of a download; nil while the size is unknown (UpdateOfferCard.kt `downloadPercent`).
    static func percent(_ received: Int64, _ total: Int64) -> Int? {
        total <= 0 ? nil : Int(min(max(received * 100 / total, 0), 100))
    }
}

/// Settings > About > Updates (NativeSettings.kt:523-537): Check for updates (device-wide, on by default; off means no request at
/// all) and Check now with the answer as its value. A copy from the Mac App Store has neither.
enum UpdateSetting {
    static let checkID = "about_update_check"
    static let nowID = "about_update_now"

    static func rows(_ tab: SettingsTab, enabled: Bool, status: String?, offered: Bool = MacUpdates.selfUpdating) -> [SettingRow] {
        guard tab == .about, offered else { return [] }
        let section = L("settings_native_section_updates")
        return [
            SettingRow(
                id: checkID, tab: .about, section: section, icon: Symbols.cloudDownload, label: L("settings_native_update_check_title"),
                value: .toggle(enabled), help: L("settings_native_update_check_description_mac")),
            SettingRow(
                id: nowID, tab: .about, section: section, icon: Symbols.refresh, label: L("settings_native_update_now_title"),
                value: .action(label: status ?? L("settings_native_update_now_value")), help: L("settings_native_update_now_description"),
                enabled: enabled),
        ]
    }

    /// The value of the Check now row after a check (UpdateStatusText.kt `updateResultText`).
    static func resultText(_ result: CheckResult) -> String {
        switch result {
        case .disabled: L("settings_native_update_result_disabled")
        case .debugBuild: L("settings_native_update_result_debug")
        case .upToDate: L("settings_native_update_result_current")
        case .available(let label): L("settings_native_update_result_available", label)
        case .failed(network: true): L("settings_native_update_result_network")
        case .failed: L("settings_native_update_result_failed")
        }
    }
}
#endif
