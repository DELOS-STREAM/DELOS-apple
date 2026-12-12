import Foundation

/// The Camera cutout setting (DELOS for Android `CameraCutout.kt`, #166): what the stream does with the notch or the Dynamic
/// Island. ``whole``, the default, draws the picture over the whole panel and the cutout hides a little of it; ``beside``
/// keeps the picture out of the cutout's band, which stays black, and the screen's native resolution becomes the panel
/// without that band (``freeSize(width:height:left:top:right:bottom:)``), so the host renders exactly what is seen. The row
/// exists only on a screen that has a cutout (an iPhone with a notch or the Dynamic Island).
public enum CameraCutout {
    public static let key = SettingKey.displayCutout
    public static let whole = "whole"
    public static let beside = "beside"

    /// The step the cutout-free size is rounded down to: a multiple every hardware encoder takes (Android `ALIGN`).
    public static let align = 8

    /// Whether [settings] keep the picture beside the cutout.
    public static func isBeside(_ settings: StreamSettings) -> Bool { settings.text(.displayCutout) == beside }

    /// The landscape size of a [width] × [height] screen (as it is turned now) without the cutout's insets [left], [top],
    /// [right] and [bottom] (pixels, in the same orientation), each side rounded down to ``align``; nil when the insets are
    /// all zero (Android `CameraCutout.freeSize`).
    public static func freeSize(width: Int, height: Int, left: Int, top: Int, right: Int, bottom: Int) -> StreamResolution? {
        if left <= 0, top <= 0, right <= 0, bottom <= 0 { return nil }
        let w = width - left - right, h = height - top - bottom
        guard w > 0, h > 0 else { return nil }
        return StreamResolution(width: max(w, h) / align * align, height: min(w, h) / align * align)
    }
}
