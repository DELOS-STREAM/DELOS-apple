import CoreGraphics
#if canImport(UIKit)
import UIKit

/// The app's own window scene on this device, and the screen it is on now: the scene of the application's role in the
/// foreground (else the first of them), never an external display's. On iPhone Duo the app moves between the outer and
/// the inner display as the phone folds, and `UIScreen.main` kept the outer display's size while the app was on the inner
/// one (iOS 27.2 simulator): sizes, refresh rates, brightness and HDR are read from the scene's screen instead.
@MainActor public enum AppScene {
    public static var current: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    /// The screen the app's window is on.
    public static var screen: UIScreen? { current?.screen }

    /// The app's key window, else its first.
    public static var window: UIWindow? {
        guard let scene = current else { return nil }
        return scene.keyWindow ?? scene.windows.first
    }

    /// The safe area of the app's window on this device, as its layout last reported it. What a view's body reads comes from here:
    /// `UIWindow.safeAreaInsets` asks the root view for its status bar, which runs the whole interface's bodies again inside the one that
    /// asked, and the stack of a device's main thread has no room for both.
    public static var safeArea = UIEdgeInsets.zero
}
#endif

/// The pixels a window shows: on iPhone Duo the display it is on now, on a full-screen iPhone or iPad the whole screen.
public enum WindowPixels {
    /// A window of `size` points on a screen of `scale` (`UIScreen.nativeScale`), in pixels.
    public static func of(_ size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}
