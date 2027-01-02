#if os(iOS)
import DelosInput
import UIKit

/// The toast of ``KishiDriverHint`` on an iPad: the Razer Kishi vibrates only with DELOS's driver turned on, and the
/// toast's action opens DELOS's page in Settings, whose Drivers section has the switch. One for the app's whole interface
/// (the shell and a stream share the toast stage), started with it; nothing on an iPhone, which runs no drivers, and in a
/// build that does not carry the driver.
@MainActor
final class KishiDriverNotice {
    private let toasts: Toasts
    private var hint: KishiDriverHint?

    init(toasts: Toasts) {
        self.toasts = toasts
    }

    func start() {
        guard hint == nil, UIDevice.current.userInterfaceIdiom == .pad else { return }
        let hint = KishiDriverHint(isRunning: { KishiDriverLink.isRunning }) { [weak self] in self?.show() }
        self.hint = hint
        hint.start()
    }

    /// As long and as many lines as the Home button notice, the other notice whose action leads to Settings.
    private func show() {
        toasts.show(
            L("kishi_driver_hint"), icon: Symbols.vibration,
            action: ToastAction(label: L("kishi_driver_hint_action")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            },
            durationMs: HomeButtonNotice.durationMs, kind: .info, maxLines: HomeButtonNotice.maxLines)
    }
}
#endif
