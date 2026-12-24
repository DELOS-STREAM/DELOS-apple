import DelosUI
import SwiftUI
#if os(iOS)
import UIKit

/// Locks the app to landscape. The Info.plist lists only the landscape orientations, but iPadOS 26 and later no longer
/// honour `UIRequiresFullScreen`, and the device still started to turn to portrait before snapping back (owner's iPad
/// and iPhone); the application delegate's answer is the one the system asks at every rotation.
final class OrientationLock: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLockedContainer.mask(for: window?.windowScene)
    }

    /// Also tells each window scene that it is landscape only, so the system does not start a rotation it then
    /// refuses (the device still played the rotation animation with the delegate's answer alone).
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = LandscapeScene.self
        return configuration
    }
}

/// Asks the scene's geometry for landscape when it connects, and once SwiftUI has made its window, puts the hosting
/// controller inside ``OrientationLockedContainer``, the root view controller iPadOS asks for the orientations (SwiftUI's
/// own hosting controller cannot be told).
///
/// SwiftUI looks for its hosting controller at the window's root to tell it the scene's phase: inside the container it is not
/// found, and `scenePhase` stayed `active` for good, so no stream closed in the background (every version up to 1.7.2). The
/// delegate therefore keeps the phase itself, and ``FedScenePhase`` gives it to the views.
@Observable
final class LandscapeScene: NSObject, UIWindowSceneDelegate {
    private(set) var phase = ScenePhase.inactive

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        OrientationLockedContainer.requestLandscape(windowScene)
    }

    func sceneWillEnterForeground(_ scene: UIScene) { phase = .inactive }
    func sceneWillResignActive(_ scene: UIScene) { phase = .inactive }
    func sceneDidEnterBackground(_ scene: UIScene) { phase = .background }

    func sceneDidBecomeActive(_ scene: UIScene) {
        phase = .active
        guard let window = (scene as? UIWindowScene)?.keyWindow, let root = window.rootViewController,
              !(root is OrientationLockedContainer) else { return }
        window.rootViewController = OrientationLockedContainer(content: root)
    }
}

/// Gives the views the phase of their scene as its delegate knows it (``LandscapeScene``); SwiftUI puts the delegate into the
/// environment of the scene's views.
private struct FedScenePhase: ViewModifier {
    @Environment(LandscapeScene.self) private var scene: LandscapeScene?
    @Environment(\.scenePhase) private var systemPhase

    func body(content: Content) -> some View {
        content.environment(\.scenePhase, scene?.phase ?? systemPhase)
    }
}

/// Holds SwiftUI's hosting controller as its only child, allows only the landscape orientations and, while a stream wants
/// it, prefers the pointer locked (iPadOS asks only the root view controller; SwiftUI's hosting controller cannot be told).
///
/// It does not prefer the orientation locked (`prefersInterfaceOrientationLocked`): a lock taken while the device was held
/// in portrait froze the system's orientation there, so Control Center and the system gestures came from the side, and a
/// lock stops the turn between the two landscape sides (Discord report, 2026-12-17). The lock holds only the app, never the
/// system: with iPadOS's Windowed Apps the system turns to portrait anyway and shows the landscape app on its side
/// (TN3192), which no app setting prevents; with Full Screen Apps the landscape orientations hold without a lock.
final class OrientationLockedContainer: UIViewController {
    private let content: UIViewController

    init(content: UIViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(content)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }

    /// Landscape, and on iPhone Duo portrait too (``OrientationRule``), read from the display the scene is on now: folding or
    /// unfolding asks again.
    static func mask(for scene: UIWindowScene?) -> UIInterfaceOrientationMask {
        guard let scene else { return .landscape }
        let size = scene.screen.nativeBounds.size, scale = max(scene.screen.nativeScale, 1)
        let phone = scene.traitCollection.userInterfaceIdiom == .phone
        return switch OrientationRule.turns(phone: phone, width: size.width / scale, height: size.height / scale) {
        case .landscape: .landscape
        case .both: [.landscape, .portrait]
        }
    }

    /// Asks a landscape-only scene for landscape. Not on iPhone Duo: a request stays in force on the next display, so DELOS closed upright
    /// stood as an upright band in the middle of the opened device; there the answers above are enough.
    static func requestLandscape(_ scene: UIWindowScene?) {
        guard let scene, mask(for: scene) == .landscape else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // A fold or unfold moves the app to the other display: its orientations are asked again once it is there
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.updateOrientations() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateOrientations()
    }

    private func updateOrientations() {
        setNeedsUpdateOfSupportedInterfaceOrientations()
        Self.requestLandscape(view.window?.windowScene)
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { Self.mask(for: view.window?.windowScene) }
    override var prefersPointerLocked: Bool { StreamPointerLock.prefersLocked }
    override var childForStatusBarHidden: UIViewController? { content }
    override var childForHomeIndicatorAutoHidden: UIViewController? { content }
    override var childForScreenEdgesDeferringSystemGestures: UIViewController? { content }
}
#endif

@main
struct DELOSApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(OrientationLock.self) private var orientationLock
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var macDelegate
    #endif

    /// `art://` links and `.art` files opened with DELOS, until the shell handles them.
    @State private var links = ShellLinkInbox()

    init() {
        // The diagnostic log and the crash capture first, so the rest of the start is in the log (docs/DIAGNOSTICS.md)
        Diagnostics.start()
        DelosFonts.register()
    }

    var body: some Scene {
        #if os(macOS)
        // One window: a second one would be a second interface over the one streaming core. It opens at 1920 × 1080
        // points (the system keeps it on the screen), resizes to any shape (the Stage adapts) and goes full screen.
        // The title bar is hidden, so the traffic lights lie over the corner of the stage; below 960 × 540 points
        // the status bar's first button would reach them.
        Window("DELOS", id: "main") {
            DelosRoot(links: links)
                .frame(minWidth: 960, minHeight: 540)
                .onOpenURL { links.receive($0) }
        }
        .defaultSize(width: 1920, height: 1080)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        #else
        WindowGroup {
            DelosRoot(links: links)
                .tvInterfaceScale()
                .onOpenURL { links.receive($0) }
                #if os(iOS)
                .modifier(FedScenePhase())
                #endif
        }
        #endif
    }
}
