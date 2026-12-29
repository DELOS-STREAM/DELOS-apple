#if DELOS_XBOX
import DelosXbox
import Observation
import SwiftUI

/// What the XBOX side shows and does with the account (`XboxWorld.kt`), and what the start screen remembers of it while the app runs.
@MainActor @Observable
final class XboxWorld {
    let source: any XboxSource
    /// The side with the cloud's half and texts.
    let offersCloud: Bool
    /// The half on show (`XboxHalves`): the player's consoles or the cloud.
    var cloud = false
    /// The focus id of the console (or "Add console") the focus was on last: the consoles' half comes back to it.
    @ObservationIgnored var console: String?
    /// The element of the line left last: Up from the settings goes back there.
    var lastInLine: String?
    /// The player asked for a new list; the start screen says when it is there.
    fileprivate(set) var refreshAsked = false

    /// Fixed states in place of the account (screen previews and the demo).
    let preview: Bool

    init(_ source: any XboxSource, preview: Bool = false, cloud: Bool = true) {
        self.source = source
        self.preview = preview
        #if DELOS_XBOX_CLOUD
        offersCloud = cloud
        #else
        offersCloud = false
        #endif
    }

    /// The account of this device; the demo's invented one ([-DelosXboxPreview <state>], ``XboxFakes/states``); nil where the app does not show the side.
    static var current: XboxWorld? {
        guard PlatformSide.shown.contains(.xbox) else { return nil }
        #if DEBUG
        let defaults = UserDefaults.standard, state = defaults.string(forKey: "DelosXboxPreview")
        if DemoHarness.on || state != nil {
            let world = XboxWorld(XboxFakes(state, walk: defaults.bool(forKey: "DelosXboxWalk")), preview: true,
                                  cloud: defaults.object(forKey: "DelosXboxCloud") == nil || defaults.bool(forKey: "DelosXboxCloud"))
            #if DELOS_XBOX_CLOUD
            world.cloud = defaults.string(forKey: "DelosXboxHalf") == "cloud"
            #endif
            return world
        }
        #endif
        #if DELOS_XBOX_CLOUD
        LiveXbox.shared.library.streaming = { XboxLiveStream.running > 0 }
        LiveXbox.shared.servers.streaming = { XboxLiveStream.running > 0 }
        #endif
        return XboxWorld(LiveXbox.shared)
    }

    #if DELOS_XBOX_CLOUD
    /// The account's cloud library; the previews' invented one ([-DelosXboxLibrary <state>], ``XboxLibraryFake``).
    @ObservationIgnored private(set) lazy var library: any XboxLibrary = {
        #if DEBUG
        if preview {
            let fake = XboxLibraryFake(UserDefaults.standard.string(forKey: "DelosXboxLibrary") ?? "ready")
            Task { await fake.run() }
            return fake
        }
        #endif
        return LiveXbox.shared.library
    }()

    /// What is installed on the account's consoles; the previews' invented answer ([-DelosXboxInstalled <answer>], ``XboxConsoleGamesFake``).
    @ObservationIgnored private(set) lazy var consoleGames: any XboxConsoleGames = {
        #if DEBUG
        if preview { return XboxConsoleGamesFake(UserDefaults.standard.string(forKey: "DelosXboxInstalled"), games: library.state.games) }
        #endif
        return LiveXbox.shared.consoleGames
    }()

    /// The cloud's servers to choose from; the previews' invented ones ([-DelosXboxServers <state>], ``XboxServersFake``).
    @ObservationIgnored private(set) lazy var servers: any XboxServers = {
        #if DEBUG
        if preview { return XboxServersFake(UserDefaults.standard.string(forKey: "DelosXboxServers") ?? "") }
        #endif
        return LiveXbox.shared.servers
    }()

    /// How much the library's pictures take on the device, bytes, as last measured.
    private(set) var picturesSize: Int64 = 0

    func measurePictures() async { picturesSize = await library.picturesSize() }

    /// The other half: a focus in the line goes along to it, one on the settings or the switch stays there.
    func pick(_ to: Bool, _ focus: FocusModel) {
        guard XboxStart(self).halves, to != cloud else { return }
        cloud = to
        let now = XboxStart(self).focus
        if let focused = focus.focused as? String, focused.hasPrefix("xbox-"), !now.always.contains(focused) {
            focus.focus(now.landing(cloud: to, console))
        }
    }
    #endif

    /// Signs out, says so and offers to take it back (`XboxStart.kt · signOutOfXbox`).
    func signOut(_ toasts: Toasts, _ memory: StartFocus) {
        let undo = source.signOut()
        memory.lastXbox = nil
        cloud = false
        console = nil
        toasts.show(L("xbox_signed_out"), icon: Symbols.logout, action: ToastAction(label: L("profile_undo")) { undo() })
    }

    func refresh() {
        refreshAsked = true
        source.refresh(all: true)
    }

    /// Says once that the list the player asked for is there; a failure shows on the consoles themselves (`XboxRefreshed`).
    func sayRefreshed(_ toasts: Toasts) async {
        guard refreshAsked else { return }
        // The request starts off the main thread
        for _ in 0..<10 where !source.account.loading { try? await Task.sleep(for: .milliseconds(50)) }
        while source.account.loading {
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
        }
        refreshAsked = false
        if source.account.failure == nil, source.account.signedIn == true { toasts.show(L("xbox_refreshed"), icon: Symbols.checkCircle, kind: .success) }
    }
}
#endif
