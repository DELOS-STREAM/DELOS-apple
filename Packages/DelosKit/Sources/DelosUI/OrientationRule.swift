import Foundation

/// Which orientations the app turns to. DELOS is landscape only (DELOS for Android: `sensorLandscape`), except on iPhone Duo (owner,
/// 2026-12-24): its outer display is held upright and stands on its side like a tent, its inner display is used wide, upright and as a
/// clamshell. Every other iPhone's
/// display is at most ``largestPhoneSide`` points on its shorter side; iPad and Apple TV stay landscape.
public enum OrientationRule {
    public enum Turns: Sendable { case landscape, both }

    /// The shorter side of the largest iPhone's display besides iPhone Duo's (440 × 956), points.
    public static let largestPhoneSide = 440.0

    /// For a phone (`phone`) whose display is `width` × `height` points.
    public static func turns(phone: Bool, width: Double, height: Double) -> Turns {
        phone && min(width, height) > largestPhoneSide ? .both : .landscape
    }
}
