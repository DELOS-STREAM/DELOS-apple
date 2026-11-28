import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// A retained decoder buffer. The decoder does not reuse its storage while this reference exists.
public struct ScreenshotFrame: @unchecked Sendable {
    public let buffer: CVPixelBuffer
    public init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

public struct ScreenshotImage: Sendable {
    public let image: CGImage
    public let png: Data

    /// Extended Reinhard, with SDR white at 203 nits and highlight white at 1000 nits.
    public static func highlightScale(luminance: Float) -> Float {
        guard luminance > 0 else { return 0 }
        let white: Float = 1000 / 203
        return (1 + luminance / (white * white)) / (1 + luminance)
    }

    /// SMPTE ST 2084 code value to light relative to 203-nit SDR white.
    static func pqLinear(_ code: Float) -> Float {
        let e = pow(Double(max(0, min(1, code))), 1 / 78.84375)
        return Float(10000 * pow(max(e - 0.8359375, 0) / (18.8515625 - 18.6875 * e), 1 / 0.1593017578125) / 203)
    }

    private static let pq = (0..<4096).map { pqLinear(Float($0) / 4095) }

    private static func pqLookup(_ code: Float) -> Float {
        let value = code.isFinite ? min(1, max(0, code)) : 0
        return pq[Int((value * 4095).rounded())]
    }

    /// Core Image expands YCbCr without color management; PQ and BT.2020 conversion are explicit so HDR white never
    /// depends on a display's EDR headroom. Work runs only on capture and retains the decoded dimensions.
    public static func make(_ frame: ScreenshotFrame) -> ScreenshotImage? {
        let buffer = frame.buffer
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return nil }
        let source = CIImage(cvPixelBuffer: buffer)
        let context = CIContext(options: [.cacheIntermediates: false])
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let transfer = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        let hdr = transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        let image: CGImage?
        if hdr {
            let raw = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            let rawContext = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
            var linear = [Float](repeating: 0, count: width * height * 4)
            linear.withUnsafeMutableBytes { bytes in
                rawContext.render(raw, toBitmap: bytes.baseAddress!, rowBytes: width * 16,
                                  bounds: raw.extent, format: .RGBAf, colorSpace: nil)
            }
            var rgba = Data(count: width * height * 4)
            rgba.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                let output = bytes.bindMemory(to: UInt8.self)
                for pixel in 0..<(width * height) {
                    let i = pixel * 4
                    let lr = pqLookup(linear[i]), lg = pqLookup(linear[i + 1]), lb = pqLookup(linear[i + 2])
                    let r = max(0, 1.6605 * lr - 0.5876 * lg - 0.0728 * lb)
                    let g = max(0, -0.1246 * lr + 1.1329 * lg - 0.0083 * lb)
                    let b = max(0, -0.0182 * lr - 0.1006 * lg + 1.1187 * lb)
                    let scale = highlightScale(luminance: 0.2126 * r + 0.7152 * g + 0.0722 * b)
                    output[i] = channel(r * scale)
                    output[i + 1] = channel(g * scale)
                    output[i + 2] = channel(b * scale)
                    output[i + 3] = 255
                }
            }
            guard let provider = CGDataProvider(data: rgba as CFData) else { return nil }
            image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: srgb,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        } else {
            image = context.createCGImage(source, from: source.extent, format: .RGBA8, colorSpace: srgb)
        }
        guard let image else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ScreenshotImage(image: image, png: data as Data)
    }

    private static func channel(_ linear: Float) -> UInt8 {
        let encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
        return UInt8((min(1, max(0, encoded.isFinite ? encoded : 0)) * 255).rounded())
    }
}
