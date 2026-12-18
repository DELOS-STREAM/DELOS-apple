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

    @Test func aTabletsTextGrowsAtMostToTheCap() {
        // An iPad 13 (1376 × 1032 points, 264 ppi @2x): the window has room beyond 120 %, the stage holds more stage pixels
        let mm = PanelSize.mmPerPoint(.pad, model: "iPad16,5", pixelsPerPoint: 2)!
        let pad = stage(1376, 1032, mm: mm)
        #expect(close(physicalShare(pad, mm: mm), Stage.maxPhysical, 0.001))
        #expect(pad.width > Stage.designWidth)
        #expect(close(pad.width / pad.height, 1376 / 1032, 0.001))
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
