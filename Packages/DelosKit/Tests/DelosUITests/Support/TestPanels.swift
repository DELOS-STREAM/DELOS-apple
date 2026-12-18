import SwiftUI
@testable import DelosUI

/// A panel as the window sees it (pixels and the density Android reports, dpi; a point is Android's dp), for the layout fit tests:
/// its stage at an interface size, planned by the point rule (no physical size), as ``Stage`` does on a panel of unknown size
/// (Android `TestPanel`, TestPanels.kt).
struct TestPanel: CustomStringConvertible, Sendable {
    let name: String
    let widthPx: Double
    let heightPx: Double
    let dpi: Double

    /// The window in points.
    var points: CGSize { CGSize(width: widthPx / (dpi / 160), height: heightPx / (dpi / 160)) }

    func stage(_ size: Double = 1, safeArea: EdgeInsets = EdgeInsets(), minimumText: Double = 0) -> Stage {
        Stage(size: points, safeArea: safeArea, sizing: StageSizing(size: size), minimumText: minimumText)
    }

    var description: String { name }
}

/// The shapes the fit tests check (docs/HANDHELD_DEVICES.md of DELOS for Android); stages at the Automatic size in the comments.
enum TestPanels {
    /// Settings → Appearance → Interface scale: the smallest, Automatic and the largest. A larger interface is a smaller stage.
    static let sizes = [0.8, 1, 1.2]

    /// 1920 × 1080.
    static let odin = TestPanel(name: "16:9", widthPx: 1920, heightPx: 1080, dpi: 369)
    /// 1920 × 1200.
    static let sixteenTen = TestPanel(name: "16:10", widthPx: 1920, heightPx: 1200, dpi: 320)
    /// 2400 × 1080.
    static let twentyNine = TestPanel(name: "20:9", widthPx: 2400, heightPx: 1080, dpi: 369)
    /// 1452 × 1089.
    static let fourThree = TestPanel(name: "4:3", widthPx: 1440, heightPx: 1080, dpi: 369)
    /// 1634 × 1089 (a 3:2 tablet at 492 dpi); not in ``all``.
    static let threeTwo = TestPanel(name: "3:2", widthPx: 2160, heightPx: 1440, dpi: 492)
    /// The full-size shapes that never scroll a screen at the Automatic size (16:9, 3:2, 16:10, 20:9).
    static let neverScroll = [odin, threeTwo, sixteenTen, twentyNine]
    /// 1080 × 1080 (the smallest stage's width).
    static let square = TestPanel(name: "1:1", widthPx: 720, heightPx: 720, dpi: 255)
    /// 1099 × 957.
    static let thor = TestPanel(name: "Thor bottom", widthPx: 1240, heightPx: 1080, dpi: 420)
    /// 1108 × 831.
    static let retroidMini = TestPanel(name: "Retroid Mini", widthPx: 1280, heightPx: 960, dpi: 430)
    /// 1082 × 722.
    static let micro = TestPanel(name: "Pocket Micro", widthPx: 960, heightPx: 640, dpi: 330)

    static let standard = [odin, sixteenTen, twentyNine, fourThree]
    static let small = [square, thor, retroidMini, micro]
    static let all = standard + small
}
