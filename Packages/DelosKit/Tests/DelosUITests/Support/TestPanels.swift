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

    func stage(_ size: Double = 1, safeArea: EdgeInsets = EdgeInsets(), minimumText: Double? = nil) -> Stage {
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

extension TestPanels {
    /// A phone in a grip, 2400 × 1080 at 400 dpi: 1920 × 864.
    static let phone = TestPanel(name: "phone", widthPx: 2400, heightPx: 1080, dpi: 400)

    /// The tablet stages of the prototype (`build/tablet-proto`): the 11 in iPad Pro at 120 % and at 145 % of the Odin's size,
    /// stage px (Android `TestPanels.TABLETS`). Each screen takes its tablet variant there.
    static let tablets: [(width: Double, height: Double)] = [(2405, 1680), (1990, 1390)]

    /// Where no screen takes its tablet variant (``RoomShare/tablet(compact:areaHeight:)``), with the interface sizes (Android
    /// `TestPanels.notTablet`): the Odin at Automatic and larger (at 80 % its 2400 × 1350 stage has a tablet's room), 16:10 at
    /// 1920 × 1200 and 20:9 likewise, a phone, Thor's lower screen, 1:1 and the Pocket Micro at every size.
    static let notTablet: [(panel: TestPanel, sizes: [Double])] = [
        (odin, [1, 1.2]), (sixteenTen, [1, 1.2]), (twentyNine, [1, 1.2]), (phone, sizes), (thor, sizes), (square, sizes), (micro, sizes),
    ]

    /// The iPads at the Automatic size, their stages from the panel's real size (``PanelSize``) and the system's safe area in
    /// landscape (the status bar's 24 points, the home indicator's 20).
    static let iPadPro13 = PhysicalPanel(name: "iPad Pro 13", points: CGSize(width: 1376, height: 1032), model: "iPad16,5")
    static let iPadAir11 = PhysicalPanel(name: "iPad Air 11", points: CGSize(width: 1210, height: 834), model: "iPad14,8")
    static let iPadMini = PhysicalPanel(name: "iPad mini", points: CGSize(width: 1133, height: 744), model: "iPad16,1")
    /// The iPad mini (A20 Pro): 2316 × 1512 at 326 ppi, 8.5 in.
    static let iPadMiniA20 = PhysicalPanel(name: "iPad mini (A20 Pro)", points: CGSize(width: 1158, height: 756), model: "iPad19,1")
    /// The iPhones in landscape: the largest (16 Pro Max), a common one (16) and the smallest (SE).
    static let iPhones = [
        PhysicalPanel(name: "iPhone 16 Pro Max", points: CGSize(width: 956, height: 440), model: "iPhone17,2", device: .phone, pixelsPerPoint: 3,
                      safe: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)),
        PhysicalPanel(name: "iPhone 16", points: CGSize(width: 852, height: 393), model: "iPhone17,3", device: .phone, pixelsPerPoint: 3,
                      safe: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        PhysicalPanel(name: "iPhone SE", points: CGSize(width: 667, height: 375), model: "iPhone14,6", device: .phone, pixelsPerPoint: 2,
                      safe: EdgeInsets()),
    ]
    /// Where every screen takes its tablet variant: the 13 in and the 11 in iPad.
    static let appleTablets = [iPadPro13, iPadAir11]
    /// Where none does: the iPad mini (its content area is 1.24 × the Odin's) and every iPhone.
    static let appleNotTablets = [iPadMini, iPadMiniA20] + iPhones
}

extension TestPanels {
    /// An Apple TV's stage at the interface scale [size]: 1920 × 1080 points at every resolution, its share of the fit, its title-safe
    /// area and its smallest text, as the app plans it (``StageSizing/tvFitShare``).
    static func appleTV(_ size: Double = 1) -> Stage {
        Stage(size: CGSize(width: 1920, height: 1080), safeArea: Stage.tvTitleSafeArea,
              sizing: StageSizing(size: size, fitShare: StageSizing.tvFitShare), minimumText: Stage.tvMinimumText)
    }
}

/// A panel of known size (an iPad, an iPhone) as the app sees it: its window in [points], its model's panel density
/// (``PanelSize``) and its safe area; its stage at the Automatic size is planned physically, as ``Stage`` does on the device.
struct PhysicalPanel: CustomStringConvertible, Sendable {
    let name: String
    let points: CGSize
    let model: String
    var device: PanelSize.DeviceClass = .pad
    var pixelsPerPoint = 2.0
    var safe = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)

    func stage(_ size: Double = 1, safeArea: Bool = true) -> Stage {
        Stage(size: points, safeArea: safeArea ? safe : EdgeInsets(),
              sizing: StageSizing(mmPerPoint: PanelSize.mmPerPoint(device, model: model, pixelsPerPoint: pixelsPerPoint), size: size), minimumText: nil)
    }

    var description: String { name }
}

extension TestPanels {
    /// A stage exactly [width] × [height] stage px that is not compact (a point per stage pixel: a panel whose growth cap binds,
    /// ``Stage/maxPhysicalTablet`` of the Odin's stage pixel), for the prototype's tablet stages (``tablets``).
    static func tabletStage(_ width: Double, _ height: Double) -> Stage {
        Stage(size: CGSize(width: width, height: height),
              sizing: StageSizing(mmPerPoint: Stage.referenceMmPerPixel * Stage.maxPhysicalTablet), minimumText: nil)
    }
}
