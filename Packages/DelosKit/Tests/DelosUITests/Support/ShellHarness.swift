#if os(macOS)
import DelosData
import DelosHost
import DelosInput
import SwiftUI
@testable import DelosUI

/// The shell without the app: the real screens, the real top bar, side menu and layers, laid out in a window that is never
/// shown, with the real ``ShellRouter`` giving the commands to whoever owns them. A test presses buttons with
/// ``press(_:)`` and reads where the focus is.
@MainActor
final class ShellHarness {
    let fx: ShellFixture
    let router: ShellRouter
    let host: ScreenHost
    /// The start screen's side, which outlives its screen as the app's does.
    let side = ShellSide()
    /// A point of the shell that moves and nothing else, for what one frame of any movement costs (``ShellTick``).
    let tick = ShellTick()

    init(device: TestDevice = TestDevice.all[0], root: Screen = .start, pcs: [(id: String, name: String, online: Bool)]? = nil,
         apps: [HostApp] = ShellFixture.library, key: String? = nil, metadataOn: Bool = true, picture: Data = Data("png".utf8), animated: Data? = nil, moves: Bool = false) {
        let fixture = pcs.map { ShellFixture(pcs: $0, apps: apps, key: key, metadataOn: metadataOn, picture: picture, animated: animated) }
            ?? ShellFixture(apps: apps, key: key, metadataOn: metadataOn, picture: picture, animated: animated)
        fx = fixture
        router = ShellRouter(navigator: fixture.navigator, layers: fixture.layers, toasts: fixture.toasts, actions: fixture.actions)
        router.transition = { $0() }
        router.animate = { _, change in change() }
        fixture.navigator.reset(to: root, focus: fixture.actions.startFocus())
        let (router, side, tick) = (router, side, tick)
        host = ScreenHost(size: device.size, safeArea: device.safe, sizing: device.sizing) {
            HarnessRoot(fx: fixture, router: router, side: side, moves: moves).overlay { ShellTickView(tick: tick) }
        }
    }

    var navigator: Navigator { fx.navigator }
    var layers: Layers { fx.layers }
    /// The focused item of the screen shown.
    var focused: String? { navigator.focus.focused as? String }

    /// Waits until the screen shown has registered [id].
    @discardableResult
    func waitFor(_ id: AnyHashable) async -> Bool {
        await host.until { self.navigator.focus.registeredFrames[id] != nil }
    }

    /// Waits until the open layer has registered [id].
    @discardableResult
    func waitForLayer(_ id: AnyHashable) async -> Bool {
        await host.until { self.layers.focus.registeredFrames[id] != nil }
    }

    /// A press of [command], as a controller's button or a key gives it. Returns nothing: read the state after it.
    func press(_ command: MenuCommand, repeatCount: Int = 0) {
        router.route(command, repeatCount: repeatCount)
    }

    func pressAll(_ commands: MenuCommand...) {
        for command in commands { press(command) }
    }

    /// Lets the accept gates of a screen change or an opening pass, as time does.
    func letGatesPass() {
        navigator.armInputGate(at: .distantPast)
    }

    func open(_ screen: Screen, focus: AnyHashable? = nil) async {
        navigator.push(screen, focus: focus)
        _ = await host.until { self.navigator.focus.registeredFrames.count > 1 }
    }
}

@MainActor @Observable
final class ShellTick {
    var count = 0
}

struct ShellTickView: View {
    let tick: ShellTick
    var body: some View { Color.clear.frame(width: 1, height: 1).offset(x: Double(tick.count % 2)).allowsHitTesting(false).accessibilityHidden(true) }
}

/// What the root view of the app shows, without its state: the current screen, the top bar, the side menu and the layers.
struct HarnessRoot: View {
    let fx: ShellFixture
    let router: ShellRouter
    let side: ShellSide
    /// The library is the app's in front with its motion on: art plays.
    var moves = false
    @State private var appearance = Appearance()

    var body: some View {
        let navigator = fx.navigator
        let entry = navigator.stack[navigator.stack.count - 1]
        fx.environment(
            ZStack {
                ForEach(navigator.mounted, id: \.id) { mounted in
                    screen(mounted).modifier(KeptScreenMotion(
                        covered: mounted.screen.isKept ? mounted.id != ObjectIdentifier(navigator.focus) : nil, reduced: true))
                }
                if case .stream = entry.screen {} else {
                    TopBar(
                        brand: entry.screen != .start,
                        navigation: entry.screen.showsNavigation ? TopBar.Navigation(
                            buttons: TopNav.buttons(
                                current: entry.screen, onSettings: { navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus) },
                                onProfile: { navigator.openFromNavigation(.profile, focus: "change-avatar") },
                                onDevices: { navigator.openFromNavigation(.devices, focus: fx.actions.devicesFocus()) }),
                            focus: entry.focus) : nil,
                        pc: entry.screen.showsNavigation ? (name: "Meiton-PC", online: true) : nil,
                        onBack: navigator.canGoBack ? { router.arrowBack() } : nil)
                        .id(ObjectIdentifier(entry.focus))
                }
                if let sideMenu = router.sideMenu {
                    SideMenu(header: .profile(fx.profiles.current, pc: .pc("Meiton-PC", .online), playtime: router.sidePlaytime), focus: sideMenu, appearance: appearance,
                             onStep: { _, _ in }, hidden: fx.actions.hiddenRow(pcName: "Meiton-PC"))
                }
                LayerHost(layers: fx.layers, navigator: navigator)
                // The portal into a PC, as the root shows it: the start screen's PC connects through it
                if let portal = fx.actions.connection.portal {
                    PortalOverlay(portal: portal, burst: fx.actions.connection.burst, focus: router.portalFocus, onCancel: { fx.actions.connection.cancel() })
                }
            }
            .modifier(ModalFocus(router: router)))
    }

    @ViewBuilder private func screen(_ entry: Navigator.Entry) -> some View {
        let navigator = fx.navigator
        switch entry.screen {
        case .boot:
            WelcomeIntro(focus: entry.focus, appearance: appearance, playback: IntroPlayback(), onBegin: {}, onSkip: {})
                .environment(\.reducedMotion, true)
        case .createProfile(let editing):
            CreateProfileScreen(editing: editing, initial: editing ? fx.profiles.current : nil, focus: entry.focus, actions: fx.actions) { _, _ in }
        case .start:
            StartScreen(focus: entry.focus, profile: fx.profiles.current, defaultPC: nil, actions: fx.actions, onPC: { fx.actions.connect($0.id) },
                        onPair: { navigator.push(.pair, focus: PairPCScreen.firstFocus(fx.hosts.hosts)) }, side: side)
        case .profile:
            ProfileScreen(profile: fx.profiles.current!, count: 1, focus: entry.focus, actions: fx.actions,
                          onChangeAvatar: { navigator.push(.createProfile(editing: true), focus: CreateProfileScreen.avatarID(0)) },
                          onAdd: { navigator.push(.createProfile(editing: false), focus: CreateProfileScreen.avatarID(0)) })
        case .devices:
            DevicesScreen(focus: entry.focus, activeID: fx.actions.libraryHostID, actions: fx.actions,
                          onPair: { navigator.push(.pair, focus: PairPCScreen.firstFocus(fx.hosts.hosts)) })
        case .pair:
            PairPCScreen(focus: entry.focus, onHost: { _ in }, onCode: { _ in }, onAddress: {})
        case .home(let hostID):
            KeptScreen(covered: entry.id != ObjectIdentifier(navigator.focus)) { HomeScreen(hostID: hostID, focus: entry.focus, actions: fx.actions).steady() }.steady()
                .transformEnvironment(\.reducedMotion) { if moves { $0 = false } }.transformEnvironment(\.scenePhase) { if moves { $0 = .active } }
        case .settings:
            KeptScreen(covered: entry.id != ObjectIdentifier(navigator.focus), ahead: navigator.resting?.focus === entry.focus) {
                SettingsScreen(profileID: fx.profiles.current?.id ?? "", appearance: $appearance, focus: entry.focus, navigator: navigator,
                               feedback: nil, actions: fx.actions, tab: nil, session: fx.settingsSession)
            }
            .steady()
        case .artwork(let hostID, let appID):
            if let app = fx.hosts.apps[hostID]?.first(where: { $0.id == appID }) {
                ArtworkScreen(hostID: hostID, app: app, focus: entry.focus, navigator: navigator, actions: fx.actions)
            }
        case .appSettings(let hostID, let appID):
            if let app = fx.hosts.apps[hostID]?.first(where: { $0.id == appID }) {
                GameSettingsScreen(hostID: hostID, app: app, focus: entry.focus, navigator: navigator, actions: fx.actions,
                                   profileID: fx.profiles.current?.id ?? "")
            }
        case .oscPreview:
            OnScreenControlsPreview(profileID: fx.profiles.current?.id ?? "", onBack: { navigator.back() })
        case .streamMenuPreview:
            if let model = fx.actions.interfaceTest.streamMenu { StreamMenuPreview(focus: entry.focus, model: model, navigator: navigator) }
        case .debugInfo, .hapticsTrial:
            DebugInfoScreen(profileID: fx.profiles.current?.id ?? "", focus: entry.focus, navigator: navigator, feedback: nil, actions: fx.actions,
                            trial: entry.screen == .hapticsTrial ? fx.layers.feedback.map {
                                HapticsTrial(feedback: $0, store: CueTuningStore(defaults: UserDefaults(suiteName: "ShellHarness.haptics")!))
                            } : nil)
        case .reportCode(let code):
            ReportCodeScreen(code: code, focus: entry.focus) { navigator.back() }
        case .deviceBenchmark:
            DeviceBenchmarkScreen(focus: entry.focus, navigator: navigator, actions: fx.actions)
        case .deviceDetails:
            DeviceDetailsScreen(focus: entry.focus) { navigator.back() }
        case .playStationSettings:
            PlayStationSettingsScreen(ps5: true, focus: entry.focus, actions: fx.actions, profileID: fx.profiles.current?.id ?? "", appearance: .constant(Appearance()),
                                      settings: fx.playStationSettings, supportsHDR: true, session: fx.settingsSession)
        case .playStationInternetSignIn, .playStationPair: EmptyView() // needs a PlayStationWorld; no harness test opens it
                .environment(\.delosColors, .playStation(dark: true))
        #if DELOS_XBOX
        case .xbox, .xboxSettings, .xboxStream: EmptyView() // need an XboxWorld; no harness test opens them
        #endif
        #if DELOS_XBOX_CLOUD
        case .xboxCloud: EmptyView()
        #endif
        case .pin, .pairCode, .stream, .playStationStream, .tutorial, .phoneKey: Color.clear
        }
    }
}
#endif
