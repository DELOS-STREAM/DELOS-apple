import DelosCore
import Foundation
import GameController

/// The notice that a Razer Kishi vibrates on an iPad only with DELOS's driver turned on (``KishiDriverHaptics``). The
/// driver runs only after the user turned it on in Settings → DELOS → Drivers, so when a Kishi V3 Pro / Pro XL connects
/// and the driver is still not running a moment later (it starts with the plug, not always before GameController
/// announces the pad), the notice is asked for, once per launch; Android likewise says why before it asks for its USB
/// permission (`razer_haptics_permission_toast`). Only the iPad uses it (`KishiDriverNotice`): an iPhone runs no drivers,
/// and the Mac reaches the Kishi without one.
@MainActor
public final class KishiDriverHint {
    /// How long after a Kishi connects the driver must be running before the notice is asked for.
    public static let settle: Duration = .seconds(3)

    private let settle: Duration
    private let embedded: Bool
    private let isRunning: @MainActor () -> Bool
    private let onShow: @MainActor () -> Void
    /// The notice was asked for in this launch: never again until DELOS starts anew.
    public private(set) var shownThisLaunch = false
    /// A connected Kishi's wait for the driver is running.
    private var waiting = false
    private var observer: NSObjectProtocol?

    /// [embedded]: whether this build carries the driver (``isEmbedded(in:)``); without it there is nothing to turn on, and no notice.
    /// [isRunning]: whether the driver runs (``KishiDriverLink/isRunning`` on an iPad).
    public init(settle: Duration = KishiDriverHint.settle, embedded: Bool = KishiDriverHint.isEmbedded(in: Bundle.main.bundleURL),
                isRunning: @escaping @MainActor () -> Bool, onShow: @escaping @MainActor () -> Void) {
        self.settle = settle
        self.embedded = embedded
        self.isRunning = isRunning
        self.onShow = onShow
    }

    /// Whether the [app] carries a driver: a build made with DELOS_EMBED_KISHI_DRIVER=NO (Shared.xcconfig) has none.
    nonisolated public static func isEmbedded(in app: URL) -> Bool {
        let drivers = try? FileManager.default.contentsOfDirectory(atPath: app.appending(path: "SystemExtensions").path)
        return drivers?.contains { $0.hasSuffix(".dext") } ?? false
    }

    /// Watches the controllers that connect from now on and the ones already connected.
    public func start() {
        guard embedded, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            let kishi = (note.object as? GCController).map { RazerHaptics.isKishi($0) } ?? false
            MainActor.assumeIsolated {
                guard kishi else { return }
                Task { await self?.kishiConnected() }
            }
        }
        if GCController.controllers().contains(where: { RazerHaptics.isKishi($0) }) {
            Task { await kishiConnected() }
        }
    }

    public func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// A Kishi connected: after the settle time, the notice when the driver does not run, once per launch.
    func kishiConnected() async {
        guard embedded, !shownThisLaunch, !waiting else { return }
        waiting = true
        try? await Task.sleep(for: settle)
        waiting = false
        guard !shownThisLaunch else { return }
        let running = isRunning()
        DiagLog.i("Rumble", "Razer haptics: a Kishi connected, its driver \(running ? "runs" : "does not run")")
        guard !running else { return }
        shownThisLaunch = true
        onShow()
    }
}
