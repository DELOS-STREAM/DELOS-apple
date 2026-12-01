import Foundation

/// Whether the tutorial was seen (`TutorialStore` of DELOS for Android): it belongs to the device, not to a profile.
@MainActor enum TutorialStore {
    static let key = "tutorialSeen"

    static func seen(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
    static func markSeen(_ defaults: UserDefaults = .standard) { defaults.set(true, forKey: key) }

    /// A plain start offers the tutorial to someone who has profiles but has not seen it (`TutorialStart.shouldShow`); the
    /// first run gets it after its profile, and a start that opens a stream link keeps its own flow.
    static func shouldShow(seen: Bool, hasProfiles: Bool, deferForStream: Bool) -> Bool {
        !seen && hasProfiles && !deferForStream
    }
}
