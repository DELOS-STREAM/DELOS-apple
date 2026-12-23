import CoreGraphics
import CoreVideo
import Metal
import QuartzCore
import Testing
@testable import DelosMedia

struct HDRRenderingTests {
    @MainActor @Test func hdrLayerUsesTenBitDrawablesAndMatchingTransferAndReturnsToSDR() throws {
        let layer = CAMetalLayer()
        for transfer in [ColorConversion.Transfer.pq, .hlg] {
            let conversion = ColorConversion(matrix: .bt2020, range: .limited, transfer: transfer, bitDepth: 10)
            LayerRetagger.configure(layer, conversion: conversion)
            #expect(layer.pixelFormat == .bgr10a2Unorm)
            #expect(layer.wantsExtendedDynamicRangeContent)
            let space = try #require(layer.colorspace)
            #expect(space.name == conversion.layerColorSpaceName)
        }
        LayerRetagger.configure(layer, conversion: ColorConversion())
        #expect(layer.pixelFormat == .bgra8Unorm)
        #expect(!layer.wantsExtendedDynamicRangeContent)
        #expect(layer.colorspace?.name == CGColorSpace.itur_709)
    }

    @Test func onlyAnIPhonesHDRDrawablesAreReadable() {
        #expect(!LayerRetagger.framebufferOnly(isHDR: true, phone: true))
        #expect(LayerRetagger.framebufferOnly(isHDR: false, phone: true))
        #expect(LayerRetagger.framebufferOnly(isHDR: true, phone: false))
    }

    /// PQ/HLG code values are passed through, not EOTF-decoded a second time beneath a PQ/HLG layer tag, and the HDR
    /// drawable's 10 bits hold them to within one code value (1/1023); through Sharpen only within one and a half, the
    /// half-float picture it sharpens rounding once more.
    @Test func tenBitBT2020PQAndHLGShaderOutputMatchesCPUReferenceInTheDrawableFormat() throws {
        let drawer = try #require(MetalFrameDrawer())
        for transfer in [ColorConversion.Transfer.pq, .hlg] {
            let conversion = ColorConversion(matrix: .bt2020, range: .limited, transfer: transfer, bitDepth: 10)
            let target = try Self.target(drawer, format: LayerRetagger.drawableFormat(conversion), size: 8)
            #expect(target.pixelFormat == .bgr10a2Unorm)
            for (y, cb, cr) in [(64, 512, 512), (940, 512, 512), (502, 300, 700), (721, 448, 560)] {
                let buffer = try PixelBuffers.make(width: 8, height: 8, format: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                                                   luma: { _, _ in y }, chroma: { _, _ in (cb, cr) })
                let expected = conversion.rgb(y: y, cb: cb, cr: cr)
                let code = SIMD3<Double>(
                    min(max(expected.x, 0), 1), min(max(expected.y, 0), 1), min(max(expected.z, 0), 1)) * 1023
                for upscale in [nil, UpscaleRequest(settings: UpscalerSettings(enabled: true, mode: .sharpen), sequence: y, qn: 0)] {
                    let command = try #require(drawer.queue.makeCommandBuffer())
                    #expect(drawer.draw(buffer, conversion: conversion, into: target, commandBuffer: command, upscale: upscale))
                    command.commit()
                    command.waitUntilCompleted()
                    #expect(command.status == .completed)
                    let values = try Self.codeValues(target)
                    for pixel in [0, 27, 63].map({ values[$0] }) {
                        let error = SIMD3<Double>(Double(pixel.x), Double(pixel.y), Double(pixel.z)) - code
                        #expect(max(abs(error.x), abs(error.y), abs(error.z)) <= (upscale == nil ? 1 : 1.5),
                                "\(transfer) \(y),\(cb),\(cr) upscale \(upscale != nil)")
                    }
                }
            }
        }
    }

    static func target(_ drawer: MetalFrameDrawer, format: MTLPixelFormat, size: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try #require(drawer.device.makeTexture(descriptor: descriptor))
    }

    /// The red, green and blue 10-bit code values of a `bgr10a2Unorm` texture, row by row.
    static func codeValues(_ texture: any MTLTexture) throws -> [SIMD3<UInt16>] {
        try #require(texture.pixelFormat == .bgr10a2Unorm)
        var words = [UInt32](repeating: 0, count: texture.width * texture.height)
        texture.getBytes(
            &words, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        // Blue in bits 0-9, green 10-19, red 20-29
        return words.map {
            SIMD3(UInt16(truncatingIfNeeded: $0 >> 20 & 0x3FF), UInt16(truncatingIfNeeded: $0 >> 10 & 0x3FF),
                  UInt16(truncatingIfNeeded: $0 & 0x3FF))
        }
    }
}
