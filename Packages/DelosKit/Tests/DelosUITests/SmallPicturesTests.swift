import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// A picture drawn at less than half its size (Android `SmallPicturesTest`, `SmallPictureBitmapsTest`).
@Suite struct SmallPicturesTests {
    private func target(_ width: Int, _ height: Int, _ w: Int, _ h: Int, fit: Bool = false) -> [Int]? {
        SmallPictures.target(width: width, height: height, box: .init(width: w, height: h), fit: fit).map { [$0.width, $0.height] }
    }

    @Test func theSmallestHalfThatIsStillLargerThanItIsDrawn() {
        // A cover on a PC's card, in the library of a 1080p TV, and at half its size or more
        #expect(target(600, 900, 55, 81) == [75, 112])
        #expect(target(600, 900, 292, 438) == [300, 450])
        #expect(target(600, 900, 300, 450) == nil && target(600, 900, 400, 600) == nil && target(600, 900, 900, 1350) == nil)
        // Cropped to fill a box the longer way counts, whole in it the shorter
        #expect(target(1000, 500, 100, 100) == [250, 125] && target(1000, 500, 100, 100, fit: true) == [125, 62])
        #expect(target(0, 900, 55, 81) == nil && target(600, 900, 0, 0) == nil)
    }

    /// Lines two pixels wide, black and white: drawn 11 times smaller in one step they turn into broad bands.
    private func lines(_ width: Int = 600, _ height: Int = 900) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        for x in stride(from: 2, to: width, by: 4) { context.fill(CGRect(x: x, y: 0, width: 2, height: height)) }
        return try #require(context.makeImage())
    }

    /// How far the greys of the middle row lie apart, without its outermost columns.
    private func spread(_ image: CGImage) throws -> Int {
        let data = try #require(image.dataProvider?.data), bytes = try #require(CFDataGetBytePtr(data))
        let greys = (1..<image.width - 1).map { Int(bytes[image.height / 2 * image.bytesPerRow + $0 * 4]) }
        return greys.max()! - greys.min()!
    }

    @Test func aFinePatternBecomesEvenGrey() throws {
        let source = try lines(), size = try #require(SmallPictures.target(width: 600, height: 900, box: .init(width: 55, height: 81)))
        let small = try #require(SmallPictures.halved(source, size))
        #expect(small.width == 75 && small.height == 112)
        #expect(try spread(source) == 255)
        #expect(try spread(small) <= 8)
    }

    @MainActor @Test func aPictureIsMadeOncePerSizeAndOnlyAFewAreKept() async throws {
        let source = try lines(), sizes = [300, 150, 75, 37].map { SmallPictures.Size(width: $0, height: $0 * 3 / 2) }
        #expect(SmallPictures.cached(source, sizes[0]) == nil)
        let first = await SmallPictures.of(source, sizes[0]), again = await SmallPictures.of(source, sizes[0])
        #expect(first != nil && first === again && first === SmallPictures.cached(source, sizes[0]))
        for size in sizes.dropFirst() { _ = await SmallPictures.of(source, size) }
        #expect(SmallPictures.cached(source, sizes[0]) == nil && SmallPictures.cached(source, sizes[3]) != nil)
    }

    /// A picture taken of a view that has just appeared has the halved one too, once that is made for it.
    @MainActor @Test func aPreparedPictureIsSmoothInItsFirstFrame() async throws {
        let source = try lines(), box = CGSize(width: 55, height: 81)
        await SmallPicture.prepare(source, box: box, displayScale: 1)
        let drawn = try #require(ImageRenderer(content: SmallPicture(source, box: box).frame(width: 55, height: 81)).cgImage)
        #expect(try spread(drawn) <= 12)
    }

    @Test func aCoverTooSmallForItsTitleHasNone() {
        #expect(!CoverTitle.shown(80) && !CoverTitle.shown(139) && CoverTitle.shown(140) && CoverTitle.shown(300))
        for kind in BundledArtwork.Kind.allCases {
            #expect(BundledArtwork.url(kind, .cover, titled: false)?.lastPathComponent == "cover-untitled.jpg")
            #expect(BundledArtwork.url(kind, .wide, titled: false) == BundledArtwork.url(kind, .wide))
        }
    }
}
