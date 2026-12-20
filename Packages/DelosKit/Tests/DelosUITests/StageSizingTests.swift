import SwiftUI
import Testing
@testable import DelosUI

/// The stage from the panel's real size (Android `StagePlannerTest`, `PanelSizeTest`; docs/DESIGN_SYSTEM.md L14 of DELOS for
/// Android): a stage pixel has the Odin's physical size, growing up to 120 % with more room, never under the smallest stage.
@Suite struct StageSizingTests {
    private func close(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

    /// A window of [width] × [height] points whose point is [mm] millimetres, at the interface [size].
    private func stage(_ width: Double, _ height: Double, mm: Double?, size: Double = 1) -> Stage {
        Stage(size: CGSize(width: width, height: height), sizing: StageSizing(mmPerPoint: mm, size: size))
    }

    /// How large a stage pixel is against the Odin's.
    private func physicalShare(_ stage: Stage, mm: Double) -> Double { stage.scale * mm / Stage.referenceMmPerPixel }

    @Test func theMacGetsTheIPadProsDensityOnAScreenOfUnknownSize() {
        // A 4K TV at "looks like 1920 × 1080": the Mac's stage holds about the iPad Pro 13-inch's 2290 stage pixels across
        let mac = Stage(size: CGSize(width: 1920, height: 1080), sizing: StageSizing(fitShare: StageSizing.macFitShare))
        #expect(close(mac.width, 2285.7, 0.1) && close(mac.height, 1285.7, 0.1))
        #expect(mac.shape == .standard)
        // A known panel keeps its physical rule: the share is only for a screen of unknown size
        let odin = Stage(size: CGSize(width: 1920, height: 1080), sizing: StageSizing(mmPerPoint: 25.4 / 318.976, fitShare: StageSizing.macFitShare))
        #expect(odin.width == 1920 && odin.height == 1080)
    }

    @Test func theOdinKeepsItsStageExactlyWithItsRealPanelSize() {
        // The Odin 2 Portal: 1920 × 1080 px at 318.976 ppi, here at one pixel per point
        let odin = stage(1920, 1080, mm: 25.4 / 318.976)
        #expect(odin.width == 1920 && odin.height == 1080)
        #expect(odin.shape == .standard)
    }

    @Test func aSmallHandheldGetsTheOdinsTextSizeDownToTheSmallestStage() {
        // A 3.5 in 960 × 640 panel at 330 ppi (one pixel per point): the Odin's stage pixel would leave a stage of about 928 × 619,
        // so the stage stops at its least height and the text is smaller there (86 % of the Odin's)
        let mm = 25.4 / 330
        let small = stage(960, 640, mm: mm)
        #expect(close(small.height, Stage.minStageHeight, 0.01))
        #expect(close(small.width, 1080, 0.5))
        #expect(close(physicalShare(small, mm: mm), 0.86, 0.01))
        #expect(small.compact)
    }

    @Test func aHandheldWithRoomGetsTheOdinsTextSize() {
        // An iPhone 16 in landscape (852 × 393 points, 460 ppi @3x)
        let mm = PanelSize.mmPerPoint(.phone, model: "iPhone17,3", pixelsPerPoint: 3)!
        let phone = stage(852, 393, mm: mm)
        #expect(close(physicalShare(phone, mm: mm), Stage.physicalTolerance, 0.001))
        #expect(phone.width < Stage.designWidth && phone.width >= Stage.minStageWidth && phone.height >= Stage.minStageHeight)
        #expect(phone.compact)
    }

    @Test func aTabletsTextGrowsAtMostToTheTabletCap() {
        // An iPad 13 (1376 × 1032 points, 264 ppi @2x, 13.03 in): the window has room beyond 145 %, the stage pixel stops at
        // maxPhysicalTablet of the Odin's and the stage holds more stage pixels (Android StagePlannerTest)
        let mm = PanelSize.mmPerPoint(.pad, model: "iPad16,5", pixelsPerPoint: 2)!
        let pad = stage(1376, 1032, mm: mm)
        #expect(close(physicalShare(pad, mm: mm), Stage.maxPhysicalTablet, 0.001))
        #expect(close(pad.width, 2293, 1))
        #expect(close(pad.width / pad.height, 1376 / 1032, 0.001))
        // The 11 in iPad Air / Pro (1210 × 834 points): 2016 × 1390, the prototype's height
        let air = stage(1210, 834, mm: mm)
        #expect(close(air.width, 2016, 2) && close(air.height, 1390, 2))
        // The iPad mini (1133 × 744 points, 326 ppi, 8.3 in): its cap ramps to 1.275, the 1920 × 1080 fit is under it
        let miniMm = PanelSize.mmPerPoint(.pad, model: "iPad16,1", pixelsPerPoint: 2)!
        let mini = stage(1133, 744, mm: miniMm)
        #expect(mini.width == 1920 && close(mini.height, 1261, 1))
    }

    @Test func aHandheldKeepsItsCapAndTheTabletCapRampsInWithoutAJump() {
        #expect(Stage.maxPhysical(inches: 6.9) == Stage.maxPhysical)
        #expect(Stage.maxPhysical(inches: Stage.tabletRampFrom) == Stage.maxPhysical)
        #expect(close(Stage.maxPhysical(inches: 8.5), (Stage.maxPhysical + Stage.maxPhysicalTablet) / 2, 1e-9))
        #expect(Stage.maxPhysical(inches: Stage.tabletInches) == Stage.maxPhysicalTablet)
        #expect(Stage.maxPhysical(inches: 13) == Stage.maxPhysicalTablet)
        // Rising and continuous: a tenth of an inch never moves the cap by more than a tenth of the step
        var inches = 7.0
        while inches < 10 {
            let step = Stage.maxPhysical(inches: inches + 0.1) - Stage.maxPhysical(inches: inches)
            #expect(step >= 0 && step <= (Stage.maxPhysicalTablet - Stage.maxPhysical) / 10 + 1e-9, "\(inches) in")
            inches += 0.1
        }
        // The cap follows the panel's diagonal: the same window in points on a smaller panel keeps the handheld's
        #expect(close(Stage.automatic(fit: 10, mmPerPoint: 0.1, inches: 13) / Stage.maxPhysicalTablet,
                      Stage.automatic(fit: 10, mmPerPoint: 0.1, inches: 6) / Stage.maxPhysical, 1e-9))
    }

    @Test func aTVOrAnUnknownPanelKeepsThePointRule() {
        for (w, h) in [(1920.0, 1080.0), (1194, 834), (2560, 1440)] {
            let unknown = stage(w, h, mm: nil)
            let rule = Stage(size: CGSize(width: w, height: h))
            #expect(unknown.width == rule.width && unknown.height == rule.height && unknown.scale == rule.scale, "\(w) x \(h)")
        }
    }

    @Test func theInterfaceSizeScalesTheStagePixel() {
        let tv = stage(1920, 1080, mm: nil)
        for size in [0.8, 0.9, 1.1, 1.2] {
            let sized = stage(1920, 1080, mm: nil, size: size)
            #expect(close(sized.scale, tv.scale * size, 1e-9), "\(size)")
            #expect(close(sized.width, 1920 / size, 0.05), "\(size)")
        }
        // 120 % turns the Odin's stage into a compact 1600 × 900 one; the smallest stage holds
        let large = stage(1920, 1080, mm: 25.4 / 318.976, size: 1.2)
        #expect(close(large.width, 1600, 0.5) && close(large.height, 900, 0.5) && large.compact)
        #expect(close(stage(960, 640, mm: 25.4 / 330, size: 1.2).height, Stage.minStageHeight, 0.01))
    }

    @Test func eachPanelHasItsPublishedDensity() {
        // ppi × points per pixel: the iPhone 12 mini's 476, the 14 Plus's 458, the 16's 460, an unknown later @3x iPhone 460, the
        // SE's 326, the iPad mini's 326 and an iPad Pro's 264
        #expect(PanelSize.ppi(.phone, model: "iPhone13,1", pixelsPerPoint: 3) == 476)
        #expect(PanelSize.ppi(.phone, model: "iPhone14,8", pixelsPerPoint: 3) == 458)
        #expect(PanelSize.ppi(.phone, model: "iPhone17,3", pixelsPerPoint: 3) == 460)
        #expect(PanelSize.ppi(.phone, model: "iPhone99,1", pixelsPerPoint: 3) == 460)
        #expect(PanelSize.ppi(.phone, model: "iPhone14,6", pixelsPerPoint: 2) == 326)
        #expect(PanelSize.ppi(.pad, model: "iPad16,1", pixelsPerPoint: 2) == 326)
        #expect(PanelSize.ppi(.pad, model: "iPad16,5", pixelsPerPoint: 2) == 264)
        #expect(PanelSize.ppi(.other, model: "AppleTV14,1", pixelsPerPoint: 2) == nil)
        // A point is its pixels: Display Zoom draws an iPhone 16's point at 3.38 pixels (852 → 754 points)
        #expect(close(PanelSize.mmPerPoint(.phone, model: "iPhone17,3", pixelsPerPoint: 3)!, 25.4 * 3 / 460, 1e-9))
        #expect(close(PanelSize.mmPerPoint(.phone, model: "iPhone17,3", pixelsPerPoint: 2556.0 / 754)!, 25.4 * 2556 / 754 / 460, 1e-9))
    }
}
