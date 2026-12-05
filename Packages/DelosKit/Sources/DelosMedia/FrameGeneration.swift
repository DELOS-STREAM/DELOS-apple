import Foundation
import CoreVideo

/// DELOS Tide predicts future pictures from the latest decoded pair; no future frame is held back.
public struct FrameGenerationSettings: Equatable, Sendable {
    public var enabled: Bool
    public var multiplier: Int

    public init(enabled: Bool = false, multiplier: Int = 2) {
        self.enabled = enabled
        self.multiplier = min(max(multiplier, 2), 4)
    }

    public init(value: String) {
        let value = Int(value) ?? 0
        self.init(enabled: (2...4).contains(value), multiplier: value == 0 ? 2 : value)
    }

    public var storedValue: String { enabled ? String(min(max(multiplier, 2), 4)) : "0" }
}

/// Places each predicted step on the nearest refresh, never twice on one refresh and never beyond the next real frame.
/// The display may show fewer steps than requested (60 → 120 Hz has one spare refresh, even at 4×).
struct FrameGenerationPacer {
    private(set) var interval: Double
    private var sourceTime: Double?
    private var presentation: Double?
    private var nextStep = 1
    private var hasPair = false

    init(fps: Int) { interval = 1 / Double(max(fps, 1)) }

    mutating func reset() {
        sourceTime = nil
        presentation = nil
        nextStep = 1
        hasPair = false
    }

    mutating func real(source: Double, presentedAt time: Double) {
        if let previous = sourceTime {
            let delta = source - previous
            hasPair = delta > 0 && delta <= max(interval * 3, 0.05)
            if hasPair { interval = delta }
        }
        sourceTime = source
        presentation = time
        nextStep = 1
    }

    /// The generated step a refresh at `time` shows, without taking it: a late-latching refresh asks before it waits for
    /// the next real picture (``MetalPipeline``), and one that has a step draws it at once instead.
    func phase(at time: Double, refresh: Double, multiplier: Int) -> Float? {
        guard hasPair, let presentation, refresh.isFinite, refresh > 0, interval.isFinite, interval > 0 else { return nil }
        let refreshes = max(1, Int((interval / refresh).rounded()))
        let count = min(min(max(multiplier, 2), 4), refreshes)
        guard nextStep < count else { return nil }
        let elapsed = time - presentation
        // Stop at the expected next frame: a stalled stream must never keep moving indefinitely.
        guard elapsed > 0, elapsed < interval - refresh * 0.25 else { return nil }
        let slot = max(1, Int((Double(nextStep) * Double(refreshes) / Double(count)).rounded()))
        guard elapsed + refresh * 0.25 >= Double(slot) * refresh else { return nil }
        return Float(min(elapsed / interval, 1))
    }

    /// Takes the generated step a refresh at `time` shows (``phase(at:refresh:multiplier:)``).
    mutating func step(at time: Double, refresh: Double, multiplier: Int) -> Float? {
        guard let phase = phase(at: time, refresh: refresh, multiplier: multiplier) else { return nil }
        nextStep += 1
        return phase
    }
}

/// The game may run at 30 fps inside a 60 fps video stream. Compare a fixed 64×36 grid, with sixteen Y'CbCr samples per
/// cell (Android `FrameGenerationDecisions`, FrameGenerator.java:789-814): a picture repeats the last one when at most 1 in
/// 200 cells changed (re-encoding noise), or, right after a picture that moved (at least 60 cells), when fewer than 35 % of
/// that picture's changed cells did: on fast motion the console's encoder sends the repeat as a refinement of the same
/// picture (about 15-20 % of the cells, measured on the Odin). Without this rule fast motion feeds Tide a pair with almost
/// no motion and then a jump, so only slow motion looked smooth. Storage is allocated once, never per frame.
struct FramePictureCadence {
    private static let columns = 64, rows = 36, samplesPerCell = 16 * 3
    private static let maxChangedCells = columns * rows / 200, movingPairCells = 60, refinePercent = 35
    private var samples = [UInt16](repeating: 0, count: Self.columns * Self.rows * Self.samplesPerCell)
    private var dimensions = SIMD2<Int>.zero
    private var format: OSType = 0
    private var valid = false
    private var lastPictureCells = 0
    private var lastWasRepeat = false

    mutating func reset() { valid = false; lastPictureCells = 0; lastWasRepeat = false }

    mutating func isNew(_ buffer: CVPixelBuffer) -> Bool {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let wide = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
        guard CVPixelBufferGetPlaneCount(buffer) == 2, width > 0, height > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { reset(); return true }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { reset(); return true }
        let first = !valid || dimensions != SIMD2(width, height) || self.format != format
        dimensions = SIMD2(width, height)
        self.format = format
        valid = true
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        func code(_ row: UnsafeMutableRawPointer, _ index: Int) -> UInt16 {
            wide ? row.assumingMemoryBound(to: UInt16.self)[index] >> 8
                : UInt16(row.assumingMemoryBound(to: UInt8.self)[index])
        }
        var changed = 0
        for cy in 0..<Self.rows {
            for cx in 0..<Self.columns {
                var differs = false
                for sy in 0..<4 {
                    let y = min(height - 1, (cy * 4 + sy) * height / (Self.rows * 4))
                    let yRow = luma + y * yStride
                    let uvRow = chroma + min(chromaHeight - 1, y / 2) * uvStride
                    for sx in 0..<4 {
                        let x = min(width - 1, (cx * 4 + sx) * width / (Self.columns * 4))
                        let uv = min(chromaWidth - 1, x / 2) * 2
                        let offset = ((cy * Self.columns + cx) * 16 + sy * 4 + sx) * 3
                        let yCode = code(yRow, x), cb = code(uvRow, uv), cr = code(uvRow, uv + 1)
                        differs = differs || abs(Int(samples[offset]) - Int(yCode)) > 3
                            || abs(Int(samples[offset + 1]) - Int(cb)) > 3 || abs(Int(samples[offset + 2]) - Int(cr)) > 3
                        samples[offset] = yCode
                        samples[offset + 1] = cb
                        samples[offset + 2] = cr
                    }
                }
                if differs { changed += 1 }
            }
        }
        if first { lastPictureCells = changed; lastWasRepeat = false; return true }
        let refinement = !lastWasRepeat && changed > Self.maxChangedCells && lastPictureCells >= Self.movingPairCells
            && changed * 100 < lastPictureCells * Self.refinePercent
        let repeated = changed <= Self.maxChangedCells || refinement
        if !repeated { lastPictureCells = changed }
        lastWasRepeat = repeated
        return !repeated
    }
}
