#if os(macOS)
import AppKit
import DelosCore
import DelosUI
import Sparkle

/// DELOS for Mac's update engine (docs/ARCHITECTURE.md, "In-app update (Mac)"): Sparkle 2 reads the appcast of the newest GitHub
/// release, compares the versions, downloads the disk image, checks its EdDSA signature (`SUPublicEDKey`) and Apple's code signature,
/// installs it through its installer service (the app is sandboxed: `SUEnableInstallerLauncherService` and the `-spks`/`-spki`
/// mach-lookup exception) and starts DELOS again. Sparkle shows nothing itself: this user driver hands each step to ``MacUpdates``,
/// which keeps DELOS's offer card, schedule and "Later" (Android's UpdateController.kt). Sparkle's own schedule is off
/// (`SUEnableAutomaticChecks` NO): DELOS asks it at start and every 15 minutes while the window is in front.
@MainActor
final class SparkleUpdates: NSObject, MacUpdateEngine, SPUUserDriver, SPUUpdaterDelegate {
    private var updater: SPUUpdater?

    override init() {
        super.init()
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        // A build without the update key (a local or CI build) never updates: Sparkle would refuse every update anyway
        guard !key.isEmpty, MacUpdates.shared.feedURL != nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        updater.automaticallyChecksForUpdates = false
        updater.automaticallyDownloadsUpdates = false
        updater.sendsSystemProfile = false
        do {
            try updater.start()
            self.updater = updater
        } catch {
            DiagLog.w("Update", "Sparkle did not start: \(error.localizedDescription)")
        }
    }

    var ready: Bool { updater != nil }
    var canCheck: Bool { updater?.canCheckForUpdates == true && updater?.sessionInProgress == false }

    func check(userInitiated: Bool) {
        if userInitiated { updater?.checkForUpdates() } else { updater?.checkForUpdatesInBackground() }
    }

    // MARK: SPUUpdaterDelegate

    /// The release's appcast, or a debug build's test appcast (`update_debug_server`).
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated { MacUpdates.shared.feedURL }
    }

    // MARK: SPUUserDriver

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // DELOS has its own setting (Settings → About → Check for updates) and schedule; no system profile is sent
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let format = appcastItem.itemDescriptionFormat ?? "html"
        MacUpdates.shared.updateFound(
            version: appcastItem.displayVersionString, notes: appcastItem.itemDescription ?? "", notesAreHTML: format == "html"
        ) { choice in
            reply(choice == .install ? .install : .dismiss)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        MacUpdates.shared.updateNotFound()
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let ns = error as NSError
        MacUpdates.shared.updaterFailed(code: ns.code, network: Self.isNetwork(ns), message: ns.localizedDescription)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        MacUpdates.shared.downloadStarted(cancel: cancellation)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        MacUpdates.shared.downloadExpected(length: expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        MacUpdates.shared.downloadReceived(length: length)
    }

    func showDownloadDidStartExtractingUpdate() {
        MacUpdates.shared.extracting()
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        MacUpdates.shared.readyToInstall { choice in reply(choice == .install ? .install : .dismiss) }
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        MacUpdates.shared.sessionEnded()
    }

    /// Whether [error] or one under it is a failed connection.
    private static func isNetwork(_ error: NSError) -> Bool {
        var current: NSError? = error
        while let e = current {
            if e.domain == NSURLErrorDomain { return true }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}
#endif
