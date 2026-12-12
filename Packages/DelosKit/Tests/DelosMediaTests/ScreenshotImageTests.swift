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

    /// An HDR stream's screenshot (Android 63ec36fb7): the decoder's own 10-bit PQ picture, read before any upscaler or
    /// sharpening pass, so the upscaler's state never changes what is captured; PQ reference white (58 % code) lands near
    /// SDR white instead of failing or blowing out.
    @Test func aTenBitPQPictureIsToneMapped() throws {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 16, 8, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, attributes, &buffer)
            == kCVReturnSuccess)
        let pixels = try #require(buffer)
        CVBufferSetAttachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
        CVBufferSetAttachment(pixels, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(pixels, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        CVPixelBufferLockBaseAddress(pixels, [])
        // Video range: luma 64 + 0.58 × 876, neutral chroma 512, in the high 10 bits of 16
        for (plane, value) in [(0, UInt16(64 + 0.58 * 876)), (1, UInt16(512))] {
            let rows = CVPixelBufferGetHeightOfPlane(pixels, plane), stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, plane)
            let base = try #require(CVPixelBufferGetBaseAddressOfPlane(pixels, plane))
            base.initializeMemory(as: UInt16.self, repeating: value << 6, count: rows * stride / 2)
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        let capture = try #require(ScreenshotImage.make(ScreenshotFrame(pixels)))
        #expect(capture.image.width == 16 && capture.image.height == 8)
        let data = try #require(capture.image.dataProvider?.data as Data?)
        // Reference white maps to light grey, never black and never clipped to full white
        #expect((150...250).contains(Int(data[0])), "red \(data[0])")
        #expect(abs(Int(data[0]) - Int(data[1])) <= 6 && abs(Int(data[1]) - Int(data[2])) <= 6)
    }
}
