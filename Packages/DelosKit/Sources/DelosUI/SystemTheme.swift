import DelosData
import Observation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The system's dark / light mode, which the Auto theme follows (`SystemTheme` of DELOS for Android). It is the system's own mode, never the
/// scheme DELOS asks for, which is set on the window (``SwiftUI/View/windowTheme(_:streaming:)``) and holds for all that lies in it. Read
/// above the window: on iPhone, iPad and Apple TV from the app's scene, on the Mac from the application's effective appearance.
@MainActor
@Observable
final class SystemTheme {
    static let shared = SystemTheme()

    /// Whether the system is dark now; dark, DELOS's own look, where the system does not say.
    private(set) var dark = true
    @ObservationIgnored private var observer: Any?

    private init() {
        #if os(macOS)
        observer = NSApplication.shared.observe(\.effectiveAppearance, options: .initial) { [weak self] app, _ in
            MainActor.assumeIsolated { self?.update(dark: app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .aqua) }
        }
        #else
        // Until the scene is there
        update(dark: UITraitCollection.current.userInterfaceStyle != .light)
        observer = NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { [weak self] note in
            let scene = note.object as? UIWindowScene
            MainActor.assumeIsolated { if let scene { self?.follow(scene) } }
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { follow(scene) }
        #endif
    }

    func update(dark: Bool) {
        if dark != self.dark { self.dark = dark }
    }

    #if !os(macOS)
    /// An external display's scene has a mode of its own: only the app's scenes tell the system's.
    private func follow(_ scene: UIWindowScene) {
        guard scene.session.role == .windowApplication else { return }
        update(dark: scene.traitCollection.userInterfaceStyle != .light)
        scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _: UITraitCollection) in
            self?.update(dark: scene.traitCollection.userInterfaceStyle != .light)
            // Leaving the screen, the system takes a picture of the app in each mode, right after this
            if Returning.shared.now { Self.drawNow(scene) }
        }
    }

    private static func drawNow(_ scene: UIWindowScene) {
        for window in scene.windows {
            var controllers = [window.rootViewController].compactMap(\.self)
            while let controller = controllers.popLast() {
                controller.viewIfLoaded?.setNeedsLayout()
                controllers += controller.children
            }
            window.layoutIfNeeded()
        }
    }
    #endif
}

extension View {
    /// The window's own light or dark scheme (text fields, the keyboard, menus, the system's glass): the theme's, not the system's. Not
    /// `preferredColorScheme`: on iOS 27 it overrides the whole scene, and nothing tells the app any more when the system's mode changes.
    /// [streaming]: a stream's picture fills the window, the same in both themes.
    func windowTheme(_ colors: DelosColors, streaming: Bool) -> some View {
        background(WindowTheme(colors: colors, streaming: streaming).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true))
    }
}

#if os(macOS)
private struct WindowTheme: NSViewRepresentable {
    let colors: DelosColors
    let streaming: Bool

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.dark = colors.dark }

    final class Probe: NSView {
        var dark = true { didSet { apply() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            let name = dark ? NSAppearance.Name.darkAqua : .aqua
            if let window, window.appearance?.name != name { window.appearance = NSAppearance(named: name) }
        }
    }
}
#else
private struct WindowTheme: UIViewRepresentable {
    let colors: DelosColors
    let streaming: Bool

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {
        view.streaming = streaming
        view.colors = colors
    }

    final class Probe: UIView {
        var streaming = false
        var colors: DelosColors? { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, let colors else { return }
            let style = colors.dark ? UIUserInterfaceStyle.dark : .light
            if window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
            Returning.shared.shows(colors, in: window, covered: !streaming)
        }
    }
}
#endif

extension Appearance {
    /// Whether the dark theme shows: what every reader of the theme takes, never ``Appearance/dark`` and never the system's mode
    /// (`AppearanceStore.kt · resolved`).
    @MainActor var showsDark: Bool { followSystem ? SystemTheme.shared.dark : dark }
}

/// Whether the interface is out of sight or coming back (`ShellHost.kt · rememberReturning`): from the moment it leaves the screen until its
/// first frames after it returns. What changed meanwhile (the system's mode under the Auto theme) is there with the first of them: a
/// cross-fade would show the old theme first, a bright flash in a dark room. Nothing is drawn again for it.
@MainActor
final class Returning {
    static let shared = Returning()

    private(set) var now = false
    private var observers: [any NSObjectProtocol] = []
    private let frames = DisplayFrames()
    private var settling: Task<Void, Never>?
    #if !os(macOS)
    private var cover: UIView?
    /// Whether the window's theme is dark, and whether the one the player saw last is.
    private var dark = true, seen = true
    #endif

    private init() {
        #if os(macOS)
        observe(NSApplication.didChangeOcclusionStateNotification) { $0.inSight(NSApplication.shared.occlusionState.contains(.visible)) }
        #else
        observe(UIApplication.didEnterBackgroundNotification) { $0.inSight(false) }
        observe(UIApplication.willEnterForegroundNotification) { $0.inSight(true) }
        #endif
    }

    private func observe(_ name: Notification.Name, _ change: @escaping @MainActor (Returning) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { change(self) } }
        })
    }

    func inSight(_ visible: Bool) {
        settling?.cancel()
        guard visible else {
            #if !os(macOS)
            if !now { seen = dark }
            #endif
            return now = true
        }
        guard now else { return }
        settling = Task {
            var left = 3
            for await _ in frames.frames() ?? AsyncStream(unfolding: { nil }) {
                left -= 1
                if left == 0 { break }
            }
            guard !Task.isCancelled else { return }
            now = false
            #if !os(macOS)
            uncover()
            #endif
        }
    }

    #if !os(macOS)
    /// [window] shows the theme of [colors]. A theme that changed out of sight lies under a cover of its own color until the first frames on
    /// the way back: nothing may use the GPU in the background, so SwiftUI leaves there what it draws with it (texts under an effect, the
    /// backdrop) in the old theme, and the system's picture of the app in that mode would show the two mixed. [covered] false: a stream's picture
    /// is there, which no theme's color may cover.
    func shows(_ colors: DelosColors, in window: UIWindow, covered: Bool) {
        dark = colors.dark
        guard now else { return }
        cover?.removeFromSuperview()
        cover = nil
        guard covered, dark != seen else { return }
        let view = UIView(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = UIColor(colors.bg.color)
        view.isUserInteractionEnabled = false
        window.addSubview(view)
        cover = view
    }

    private func uncover() {
        guard let view = cover else { return }
        cover = nil
        UIView.animate(withDuration: Motion.fade / 1000) { view.alpha = 0 } completion: { _ in view.removeFromSuperview() }
    }
    #endif
}
