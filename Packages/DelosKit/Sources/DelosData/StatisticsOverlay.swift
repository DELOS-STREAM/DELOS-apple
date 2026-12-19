import Foundation

/// What the statistics overlay of a stream shows (`checkbox_enable_perf_overlay` and `checkbox_enable_perf_overlay_lite` of
/// DELOS for Android, which keeps the two as separate switches): nothing, the full panel in a corner, or the compact
/// line at the top center. The stream menu's Statistics page (behind the Overlay tile) switches them, and the profile keeps
/// the last one for its next streams.
public enum StatisticsOverlay: String, CaseIterable, Codable, Sendable {
    case off
    case full
    case compact

    public var isShown: Bool { self != .off }
}

/// How large the statistics overlay is drawn, in percent (Android `StatsSize`, StreamStats.kt; owner, 2026-12-19): Settings →
/// Display → Statistics and the stream menu's Statistics page, ``min`` to ``max`` in steps of ``step``, kept per game over the
/// profile and on a console in the PlayStation settings. The overlay is laid out on its own stage zoomed by ``scale(_:)``
/// (`Stage.zoomed(by:)`), so Full and Compact grow as a whole; the menu's boxes for it scale with it (`statsMenuBox`).
public enum StatsSize {
    public static let min = 80
    public static let max = 120
    public static let step = 5
    public static let defaultPercent = 100

    /// [percent] inside ``min``...``max`` on the nearest step: a stored value from elsewhere never draws an odd size.
    public static func clamp(_ percent: Int) -> Int {
        (Swift.min(Swift.max(percent, min), max) - min + step / 2) / step * step + min
    }

    /// The overlay's zoom for [percent].
    public static func scale(_ percent: Int) -> Double { Double(clamp(percent)) / 100 }
}
