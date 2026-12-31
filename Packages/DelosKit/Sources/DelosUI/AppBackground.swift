#if canImport(UIKit)
import UIKit
#endif

/// Whether the app is in the background: what a GPU is given there fails, so a picture counts as drawn only outside it.
@MainActor enum AppBackground {
    static var now: Bool {
        #if canImport(UIKit)
        UIApplication.shared.applicationState == .background
        #else
        false
        #endif
    }
}
