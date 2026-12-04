import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A QR code's modules, row by row from the top (true: dark), with a quiet zone of ``quietZone`` light modules round it.
struct PhoneKeyQR: Equatable {
    /// ZXing's QRCodeWriter default (`QUIET_ZONE_SIZE`), which `phoneKeyQr` of DELOS for Android keeps.
    static let quietZone = 4
    let width: Int
    let height: Int
    let modules: [Bool]

    subscript(x: Int, y: Int) -> Bool { modules[y * width + x] }

    /// [url] at medium error correction (`phoneKeyQr`, PhoneKeyQr.kt): Core Image draws the symbol one pixel per module;
    /// it is read back, cut to the symbol and given the four-module quiet zone. Nil when Core Image draws nothing.
    init?(_ url: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        let extent = image.extent.integral
        let w = Int(extent.width), h = Int(extent.height)
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt8](repeating: 255, count: w * h)
        CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
            .render(image, toBitmap: &pixels, rowBytes: w, bounds: extent, format: .L8, colorSpace: nil)
        let dark = pixels.map { $0 < 128 }
        // The symbol's bounds
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where dark[y * w + x] {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= minX, maxY >= minY else { return nil }
        let size = maxX - minX + 1, rows = maxY - minY + 1
        var symbol = [Bool](repeating: false, count: size * rows)
        for y in 0..<rows { for x in 0..<size { symbol[y * size + x] = dark[(minY + y) * w + minX + x] } }
        // A bitmap that came out bottom row first has no finder pattern top right: turned the right way up
        if !Self.finderRow(symbol, size: size, x: size - 7, y: 3) {
            symbol = (0..<rows).reversed().flatMap { y in symbol[(y * size)..<((y + 1) * size)] }
        }
        let zone = Self.quietZone
        width = size + 2 * zone
        height = rows + 2 * zone
        var modules = [Bool](repeating: false, count: width * height)
        for y in 0..<rows { for x in 0..<size { modules[(y + zone) * width + x + zone] = symbol[y * size + x] } }
        self.modules = modules
    }

    /// The middle row of a finder pattern (dark, light, three dark, light, dark) at [x], [y].
    private static func finderRow(_ symbol: [Bool], size: Int, x: Int, y: Int) -> Bool {
        guard x >= 0, x + 7 <= size else { return false }
        return (0..<7).map { symbol[y * size + x + $0] } == [true, false, true, true, true, false, true]
    }
}
