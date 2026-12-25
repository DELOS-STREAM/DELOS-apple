import SwiftUI

/// How the side menu is presented, decided in one place: the full-height panel on the left edge (``edge``) or, in a large
/// window (an iPad, the inner display of iPhone Duo) and on Apple TV, a rounded glass box floating with the same gap to the
/// left, top and bottom edges of the screen (``box``): the content, width and touch drag are the same. The Mac's window gets
/// the box as an iPad's does (owner, 2026-12-20: the same menu as the iPad); an iPhone's window (the outer display of iPhone
/// Duo too) keeps the edge panel.
struct SideMenuStyle: Equatable, Sendable {
    /// iPhone, iPad and the Mac are one kind: the window's size decides, not the device (``Stage/largeWindow``).
    enum Device: Sendable { case window, tv }
    enum Kind: Sendable { case edge, box }

    let kind: Kind

    /// The panel's usual width in stage pixels (the safe area on its left comes on top for the edge panel).
    static let width = 680.0
    /// The gap between the panel's sides and its content, stage pixels (Android `Layers.kt · SIDE_MENU_PADDING`).
    static let padding = 40.0
    /// The widest the panel grows for its header's texts, as a share of the stage's width (Android `SIDE_MENU_MAX_SHARE`).
    static let maxShare = 0.6

    /// The panel's width in stage pixels for a header that needs [need] (``SideMenuHeader/need(_:stage:)``): ``width``, or wider
    /// when the streaming time and the last stream need more at their full size, up to ``maxShare`` of the stage (owner,
    /// 2026-12-18: the menu makes room, the primary reading never shrinks; Android `Layers.kt · sideMenuWidth`).
    static func width(need: Double, stageWidth: Double, share: Double = maxShare) -> Double {
        min(max(need + 2 * padding, width), max(width, stageWidth * share))
    }
    /// ``maxShare`` on iPhone Duo's upright and bent inner display, which are narrow.
    static let duoShare = 0.8
    /// The floating box's gap to the left, top and bottom edges beyond the deepest of their safe areas, and its corner radius,
    /// in stage pixels.
    static let inset = 48.0, radius = 40.0
    /// The box's sides on iPhone Duo, where the header's two values need the room.
    static let duoPadding = 28.0

    /// The device this build runs on.
    static var device: Device {
        #if os(tvOS)
        .tv
        #else
        .window
        #endif
    }

    /// The style for a [device] on [stage]: the box on tvOS, and on iPhone, iPad and the Mac in a ``Stage/largeWindow`` whose
    /// stage is at least ``Stage/compactWidth`` wide (a narrow Split View, Slide Over or Mac window has no room for a floating
    /// box and gets the edge panel); the edge panel everywhere else. The box follows the window as it changes: unfolding
    /// iPhone Duo or widening a Mac window turns the edge panel into the box, folding or narrowing it turns it back.
    init(device: Device = Self.device, stage: Stage) {
        switch device {
        case .tv: kind = .box
        case .window: kind = stage.duo != nil || stage.footerless || stage.largeWindow && stage.width >= Stage.compactWidth ? .box : .edge
        }
    }

    /// The panel's frame in stage pixels in the stage's coordinates (the origin at the top left of the window).
    /// The edge panel is flush with the left, top and bottom edges and reaches under the safe area (its content keeps
    /// clear of it, ``contentInsets(_:)``); the box keeps ``gap(_:)`` away from the left, top and bottom edges of the
    /// screen, the same on all three as the eye measures it.
    ///
    /// Beside iPhone Duo's rail the box keeps the content's margin all around and ends at the rail.
    func frame(_ stage: Stage, need: Double = 0) -> CGRect {
        if stage.duo != nil {
            return CGRect(x: Duo.margin, y: Duo.margin, width: min(Self.width(need: need, stageWidth: stage.width), stage.width - Duo.margin - max(stage.railWidth, Duo.margin)),
                          height: stage.height - 2 * Duo.margin)
        }
        let width = Self.width(need: need, stageWidth: stage.width, share: stage.duoSide == nil ? Self.maxShare : Self.duoShare)
        switch kind {
        case .edge:
            return CGRect(x: 0, y: 0, width: width + stage.safe.leading, height: stage.height)
        case .box:
            return CGRect(x: Self.gap(stage), y: Self.gap(stage), width: width, height: stage.height - 2 * Self.gap(stage))
        }
    }

    /// The box's gap to the left, top and bottom edges of the screen: ``inset`` beyond the deepest safe area of the three, so
    /// a status bar, a home indicator or a TV's title-safe margin on one edge does not make that gap larger than the others.
    static func gap(_ stage: Stage) -> Double {
        inset + max(stage.safe.leading, stage.safe.top, stage.safe.bottom)
    }

    /// The gap in stage pixels between the panel's edge and its content: the edge panel covers the status bar and the hint bar,
    /// so its content keeps the content area's gap from the edges it reaches, the safe area included (Layers.kt · SideMenuLayer,
    /// docs/DESIGN_SYSTEM.md L1–L2); the box is inside the safe area already.
    func contentInsets(_ stage: Stage) -> EdgeInsets {
        switch kind {
        case .edge:
            let area = stage.contentArea(.edge, .edge)
            return EdgeInsets(top: area.top, leading: Self.padding + stage.safe.leading, bottom: area.bottom, trailing: Self.padding)
        case .box:
            let side = stage.duo == nil ? Self.padding : Self.duoPadding
            return EdgeInsets(top: Self.padding, leading: side, bottom: Self.padding, trailing: side)
        }
    }

    /// The corner radius in stage pixels (0: square).
    var cornerRadius: Double { kind == .box ? Self.radius : 0 }
}
