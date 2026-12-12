import Foundation

/// Which orientations the app turns to. DELOS is landscape only (DELOS for Android: `sensorLandscape`), with one
/// exception: iPhone Duo's inner display held upright. iOS does not turn a landscape-only app there; it shows it as a
/// band across the middle of the display (iOS 27.2 simulator), and Apple's guidance asks a game to fill the display in
/// every pose. A phone's display whose shorter side has at least ``Stage/largeWindowSide`` points is that inner display;
/// every other iPhone's is at most 440, and iPad and Apple TV stay landscape.
public enum OrientationRule {
    /// Portrait too: on a phone (`phone`) whose display is `width` × `height` points.
    public static func allowsPortrait(phone: Bool, width: Double, height: Double) -> Bool {
        phone && min(width, height) >= Stage.largeWindowSide
    }
}
