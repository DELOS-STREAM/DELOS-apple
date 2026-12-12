import CoreGraphics
import Metal
import Testing
@testable import DelosMedia

/// iPhone Duo folds and unfolds during a stream: the stream keeps the resolution it started with and the picture is fitted
/// into the display the app moved to (docs/ARCHITECTURE.md, "iPhone Duo").
@Suite struct IPhoneDuoPictureTests {
    /// The outer display in landscape (678 × 466 points) and the inner one (951 × 669 points), at 3 pixels per point.
    static let outer = WindowPixels.of(CGSize(width: 678, height: 466), scale: 3)
    static let inner = WindowPixels.of(CGSize(width: 951, height: 669), scale: 3)

    @Test func theWindowIsMeasuredInPixelsOfTheDisplayItIsOn() {
        #expect(Self.outer == CGSize(width: 2034, height: 1398))
        #expect(Self.inner == CGSize(width: 2853, height: 2007))
        // A fractional point size rounds to whole pixels
        #expect(WindowPixels.of(CGSize(width: 402.5, height: 874.25), scale: 3) == CGSize(width: 1208, height: 2623))
    }

    /// A stream started folded (1570 × 1080, the outer display's shape) shown unfolded, and one started unfolded
    /// (1534 × 1080) shown folded: the whole picture, undistorted, centred, with bars only on the axis that differs.
    @Test func aStreamStartedOnOneDisplayIsFittedIntoTheOther() {
        let cases: [(video: (Int, Int), target: CGSize)] = [((1570, 1080), Self.inner), ((1534, 1080), Self.outer)]
        for (video, size) in cases {
            let target = (width: Int(size.width), height: Int(size.height))
            let geometry = PictureGeometry.make(video: video, target: target, mode: .fit)
            let view = geometry.viewport
            #expect(view.width <= Double(target.width) && view.height <= Double(target.height))
            #expect(view.width == Double(target.width) || view.height == Double(target.height), "touches two edges")
            let aspect = Double(video.0) / Double(video.1)
            #expect(abs(view.width / view.height - aspect) < 0.002, "not distorted")
            #expect(abs(view.originX * 2 + view.width - Double(target.width)) <= 1)
            #expect(abs(view.originY * 2 + view.height - Double(target.height)) <= 1)
        }
    }
}
