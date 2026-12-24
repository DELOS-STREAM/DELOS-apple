import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Time the system grants an app in the background before it suspends it: to keep a console session open
/// (``StreamController`` parks it, PsSessionPark of DELOS for Android) and to finish the stop of a stream (``StreamStops``).
/// Android keeps a parked session for 5 minutes; iOS, iPadOS and tvOS suspend the app instead, and a background task buys only
/// a short while (about 30 seconds).
@MainActor
protocol BackgroundGrace: AnyObject {
    /// Starts the grace and returns how long it lasts; nil where the system grants none. `expired` runs if the system
    /// ends it before ``end()``.
    func begin(expired: @escaping @MainActor () -> Void) -> Duration?
    /// Gives the time back (the app returned, or the session is closed).
    func end()
}

#if canImport(UIKit)
/// UIKit's background task (`beginBackgroundTask(withName:expirationHandler:)`).
@MainActor
final class SystemBackgroundGrace: BackgroundGrace {
    /// The task's name in the system's log.
    private let name: String
    private var task = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        self.name = name
    }

    func begin(expired: @escaping @MainActor () -> Void) -> Duration? {
        end()
        task = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { expired() }
        }
        guard task != .invalid else { return nil }
        let remaining = UIApplication.shared.backgroundTimeRemaining
        // Still being moved to the background, the system reports no limit yet: the park's own cap applies
        return remaining.isFinite && remaining < 3600 ? .milliseconds(Int(remaining * 1000)) : .seconds(3600)
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
#endif
