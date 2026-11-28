import CoreVideo
import ImageIO
import Testing
@testable import DelosMedia

@Suite struct ScreenshotImageTests {
    @Test func pqUsesAbsoluteNitsRatherThanDisplayHeadroom() {
        #expect(ScreenshotImage.pqLinear(0) == 0)
        #expect(abs(ScreenshotImage.pqLinear(1) - 10000 / 203) < 0.0001)
        #expect(abs(ScreenshotImage.pqLinear(0.580689) - 1) < 0.001)
        #expect(abs(ScreenshotImage.pqLinear(0.751827) - 1000 / 203) < 0.001)
    }
    @Test func highlightShoulderPreservesBlackAndRollsOffAboveWhite() {
        #expect(ScreenshotImage.highlightScale(luminance: 0) == 0)
        #expect(ScreenshotImage.highlightScale(luminance: -1) == 0)
        let white: Float = 1000 / 203
        #expect(abs(white * ScreenshotImage.highlightScale(luminance: white) - 1) < 0.00001)
        #expect(ScreenshotImage.highlightScale(luminance: 2) < ScreenshotImage.highlightScale(luminance: 1))
        #expect(ScreenshotImage.highlightScale(luminance: 0.01) > 0.99)
    }

    @Test func pngKeepsDecodedDimensionsAndExcludesViewSize() throws {
        var buffer: CVPixelBuffer?
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 32, 18, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess)
        let frame = ScreenshotFrame(try #require(buffer))
        CVPixelBufferLockBaseAddress(frame.buffer, [])
        let address = try #require(CVPixelBufferGetBaseAddress(frame.buffer))
        address.initializeMemory(as: UInt8.self, repeating: 128, count: CVPixelBufferGetBytesPerRow(frame.buffer) * 18)
        CVPixelBufferUnlockBaseAddress(frame.buffer, [])
        let capture = try #require(ScreenshotImage.make(frame))
        #expect(capture.image.width == 32)
        #expect(capture.image.height == 18)
        #expect(Array(capture.png.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
        let encoded = try #require(CGImageSourceCreateWithData(capture.png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(encoded, 0, nil))
        #expect(image.width == 32)
        #expect(image.height == 18)
    }
}
