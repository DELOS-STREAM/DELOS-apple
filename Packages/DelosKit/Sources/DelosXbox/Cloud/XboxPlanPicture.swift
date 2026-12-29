#if DELOS_XBOX && DELOS_XBOX_CLOUD
/// The best picture Cloud gaming gives a plan (XboxPlanPicture.kt; decision of 2026-12-29): its `lines` and about how many `megabits` a second it gets. A
/// console of the player's own is not bound to a plan, so this is never said of one.
///
/// Microsoft's table (support.xbox.com, "What stream quality can I expect", read 2026-12-28) names 1440p for Ultimate alone. The Starter Edition is not in
/// it: 1080p at about 12 is what DELOS measured with it.
package struct XboxPlanPicture: Equatable, Sendable {
    package let lines: Int
    package let megabits: Int

    /// What the best plan gives.
    package static let mostLines = 1440

    /// For a `plan` as ``XboxLiveLibrary/plan(_:)`` names it; nil when it is not known, and then nothing is said.
    package static func of(_ plan: String?) -> XboxPlanPicture? {
        guard let plan, plan.hasPrefix("Game Pass ") else { return nil } // l10n-ignore
        return plan.hasSuffix(" Ultimate") ? XboxPlanPicture(lines: mostLines, megabits: 30) : XboxPlanPicture(lines: 1080, megabits: 12) // l10n-ignore
    }
}
#endif
