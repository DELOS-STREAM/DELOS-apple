#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import Metal
import Testing
import UniformTypeIdentifiers
@testable import DelosUI

/// Pictures the backgrounds' Metal functions draw, and their pixels: blue, green, red, alpha.
enum MetalPicture {
    static let device = MTLCreateSystemDefaultDevice()

    static func target(width: Int, height: Int, format: MTLPixelFormat) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return try #require(device?.makeTexture(descriptor: descriptor))
    }

    /// One background function alone over a picture of its own.
    @MainActor static func render(_ name: String, _ uniforms: [Float], width: Int, height: Int, format: MTLPixelFormat = .bgra8Unorm,
                                  textures: [any MTLTexture] = []) throws -> any MTLTexture {
        let device = try #require(device)
        let library = try device.makeDefaultLibrary(bundle: .module)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "delosAmbientVertex")
        try #require(library.functionNames.contains(name))
        descriptor.fragmentFunction = library.makeFunction(name: name)
        descriptor.colorAttachments[0].pixelFormat = format
        let shaders = name == "delosAmbientContour" ? ["delosContour"] : name == "delosAmbientLights" ? Array(AmbientRenderer.shaderIndex.keys) : []
        let linked = MTLLinkedFunctions()
        linked.functions = shaders.compactMap { library.makeFunction(name: $0) }
        descriptor.fragmentLinkedFunctions = linked
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let target = try target(width: width, height: height, format: format)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let buffer = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try #require(buffer.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(uniforms, length: MemoryLayout<Float>.stride * uniforms.count, index: 0)
        if let first = textures.first { encoder.setFragmentTextures([first, textures.last], range: 0..<2) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        #expect(buffer.status == .completed, "\(String(describing: buffer.error))")
        return target
    }

    static func bytes(_ texture: any MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private static let order = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func bytes(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let context = try #require(CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                 space: space, bitmapInfo: order))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    static func image(_ texture: any MTLTexture) throws -> CGImage { try image(bytes(texture), width: texture.width) }

    static func image(_ bytes: [UInt8], width: Int) throws -> CGImage {
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        return try #require(CGImage(width: width, height: bytes.count / width / 4, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                    bitmapInfo: CGBitmapInfo(rawValue: order), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    /// Both pictures and how far they are apart (60 times brighter), to look at.
    static func save(_ before: [UInt8], _ after: [UInt8], _ apart: [Int], width: Int, to folder: URL, name: String) throws {
        let far = apart.enumerated().map { $0.offset % 4 == 3 ? 255 : UInt8(min($0.element * 60, 255)) }
        for (part, bytes) in [("before", before), ("after", after), ("apart", far)] {
            let url = folder.appending(path: "\(name) \(part).png")
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try image(bytes, width: width), nil)
            CGImageDestinationFinalize(destination)
        }
    }
}
#endif
