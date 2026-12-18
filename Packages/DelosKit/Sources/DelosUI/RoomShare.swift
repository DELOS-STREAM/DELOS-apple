import Foundation

/// Free room (docs/DESIGN_SYSTEM.md L7 / L15 of DELOS for Android; owner, 2026-12-18, #306, prototype `build/tablet-proto`;
/// Android `ui/RoomShare.kt`): how much more room than the Odin's a full-size stage gives its large parts, and whether a screen
/// takes its tablet variant. One share for every screen, capped per part (covers ``coverCap``); text and gaps keep their size (L5).
/// Stage pixels.
enum RoomShare {
    /// The Odin's content area height (status bar to hint bar, both zoomed): 766.8 on its 1920 × 1080 stage.
    static var odinArea: Double {
        ContentArea(stageHeight: Stage.designHeight, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar).height
    }

    /// A screen takes its tablet variant where its content area is at least this share of the Odin's height (an 11 in iPad: 1.40,
    /// a 13 in one: 1.83; the iPad mini: 1.24, a 1920 × 1200 stage: 1.16, 21:9: 1.0) and the stage is not compact.
    static let tabletArea = 1.25

    /// The covers' and pictures' cap (Home's cover row, Game info's header cover, the start screen's circles).
    static let coverCap = 1.25

    /// The share of the Odin's room a stage [stageWidth] wide with a content area [areaHeight] high has: its narrower axis, never
    /// under 1.
    static func share(stageWidth: Double, areaHeight: Double) -> Double {
        max(1, min(stageWidth / Stage.designWidth, areaHeight / odinArea))
    }

    /// ``share(stageWidth:areaHeight:)`` capped for one part at [cap].
    static func of(stageWidth: Double, areaHeight: Double, cap: Double) -> Double {
        min(share(stageWidth: stageWidth, areaHeight: areaHeight), cap)
    }

    /// Whether a screen with a content area [areaHeight] high on a stage that is not [compact] takes its tablet variant.
    static func tablet(compact: Bool, areaHeight: Double) -> Bool { !compact && areaHeight >= tabletArea * odinArea }
}
