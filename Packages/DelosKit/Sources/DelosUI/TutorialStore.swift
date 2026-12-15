import Foundation

/// Whether the tutorial was seen (`settings/TutorialStore.kt` of DELOS for Android): it belongs to the device, not to a profile. It is
/// kept as the ``current`` version of the tutorial the player finished or skipped: a new tutorial (1.7.0's, owner 2026-12-16) raises it,
/// so a player who saw an older one gets the new one once, at the next start, and never again after it.
@MainActor enum TutorialStore {
    /// The first tutorial's flag (version 1) and the version seen last.
    static let key = "tutorialSeen"
    static let versionKey = "tutorialVersion"

    /// The tutorial's version: 1 the first (2026-11-24), 2 the five-lesson remaster of 1.7.0.
    nonisolated static let current = 2

    /// The version a device has seen: the stored one, or 1 where only the first tutorial's flag is set.
    nonisolated static func versionOf(stored: Int, legacySeen: Bool) -> Int { max(stored, legacySeen ? 1 : 0) }

    /// Whether the current tutorial was finished or skipped.
    static func seen(_ defaults: UserDefaults = .standard) -> Bool {
        versionOf(stored: defaults.integer(forKey: versionKey), legacySeen: defaults.bool(forKey: key)) >= current
    }

    static func markSeen(_ defaults: UserDefaults = .standard) {
        defaults.set(current, forKey: versionKey)
        defaults.set(true, forKey: key)
    }

    /// A plain start offers the tutorial to someone who has profiles but has not seen it (`TutorialStart.shouldShow`); the
    /// first run gets it after its profile, and a start that opens a stream link keeps its own flow.
    nonisolated static func shouldShow(seen: Bool, hasProfiles: Bool, deferForStream: Bool) -> Bool {
        !seen && hasProfiles && !deferForStream
    }
}
