import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Calls [action] each time the system says that it runs out of memory, for as long as it is held.
@MainActor final class MemoryWarning: NSObject {
    #if canImport(UIKit)
    static let name = UIApplication.didReceiveMemoryWarningNotification
    #else
    /// A Mac says nothing of the kind.
    static let name = Notification.Name("MemoryWarning")
    #endif
    private let action: @MainActor () -> Void

    init(_ center: NotificationCenter, _ action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init()
        center.addObserver(self, selector: #selector(warned), name: Self.name, object: nil)
    }

    @objc private func warned() { action() }
}
