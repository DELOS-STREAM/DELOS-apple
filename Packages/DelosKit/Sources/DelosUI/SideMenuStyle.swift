import SwiftUI

/// Where the side menu stands: a rounded glass box floating at the left on every device (owner, 2026-12-30; `SideMenuLayer` of DELOS for Android). What does
/// not fit scrolls inside it.
enum SideMenuStyle {
    /// The box's usual width in stage pixels.
    static let width = 680.0
    /// The gap between the box's sides and its content, stage pixels (Android `Layers.kt · SIDE_MENU_PADDING`).
    static let padding = 40.0
    /// The widest the box grows for its header's texts, as a share of the stage's width (Android `SIDE_MENU_MAX_SHARE`).
    static let maxShare = 0.6
    /// ``maxShare`` on iPhone Duo's upright and bent inner display, which are narrow.
    static let duoShare = 0.8
    /// The gap to the edges beyond their safe areas, and the corner radius, in stage pixels.
    static let inset = 48.0, radius = 40.0
    /// The box's sides beside iPhone Duo's rail, where the header's two values need the room.
    static let duoPadding = 28.0
    /// How many rows are seen under a header that stays; with fewer the header scrolls with them.
    static let leastRows = 2.5

    /// The box's width in stage pixels for a header that needs [need] (``SideStats/need(_:)``): ``width``, or wider when the streaming time and the last
    /// stream need more at their full size, up to ``maxShare`` of the stage (owner, 2026-12-18: the menu makes room, the primary reading never shrinks;
    /// Android `Layers.kt · sideMenuWidth`).
    static func width(need: Double, stageWidth: Double, share: Double = maxShare) -> Double {
        min(max(need + 2 * padding, width), max(width, stageWidth * share))
    }

    #if os(tvOS)
    static let onTV = true
    #else
    static let onTV = false
    #endif

    /// The box in stage pixels in the stage's coordinates (the origin at the top left of the window). Above and below the gap is the same, beyond the deeper of
    /// the two safe areas, so a status bar or a home indicator does not make one of them larger; at the left a camera cutout counts too, which costs no height.
    /// In a small window with a compact stage the hint bar reaches under the box, which ends above it there. A [tv]'s safe area is a title-safe frame, no
    /// cutout: its three gaps are the same. The width leaves ``inset`` free at the right.
    ///
    /// Beside iPhone Duo's rail the box keeps the content's margin all around and ends at the rail.
    static func frame(_ stage: Stage, need: Double = 0, tv: Bool = onTV) -> CGRect {
        if stage.duo != nil {
            return CGRect(x: Duo.margin, y: Duo.margin, width: min(width(need: need, stageWidth: stage.width), stage.width - Duo.margin - max(stage.railWidth, Duo.margin)),
                          height: stage.height - 2 * Duo.margin)
        }
        let left = inset + max(stage.safe.leading, stage.safe.top, stage.safe.bottom), top = tv ? left : inset + max(stage.safe.top, stage.safe.bottom)
        let hints = stage.compact && !stage.largeWindow && !stage.footerless ? inset + ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom) : 0
        let wide = width(need: need, stageWidth: stage.width, share: stage.duoSide == nil ? maxShare : duoShare)
        return CGRect(x: left, y: top, width: max(min(wide, stage.width - left - inset), 0), height: max(stage.height - top - max(top, hints), 0))
    }

    /// The gap in stage pixels between the box's sides and its content.
    static func sides(_ stage: Stage) -> Double { stage.duo == nil ? padding : duoPadding }
}
