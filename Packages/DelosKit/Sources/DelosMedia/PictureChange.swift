import CoreVideo

/// How much a picture changed, ported from DELOS for Android's `PictureChange.java` (#116): DELOS Tide's repeat test
/// (``FramePictureCadence``) and DELOS Pearl's test before it shows a near-empty frame's previous picture again
/// (``PearlSteps/reuseNearEmpty``, ``MetalFrameDrawer``). Two pictures are compared on a ``TideDecisions/CELLS_X`` ×
/// ``TideDecisions/CELLS_Y`` grid of cells of 4 × 4 samples each; the result is in ``difference``. For a stream of decoded
/// frames only each frame's grid of samples is kept (``sample(_:)``): the newest one and a reference.
///
/// A difference from Android, a technical limit kept from the Tide port: Android draws the grid from the converted RGB
/// picture on the GPU and reads it back; here the decoded Y'CbCr planes are read on the CPU (8-bit code values, the top
/// 8 bits of a 10-bit one), as ``FramePictureCadence`` always did. Storage is allocated once, never per frame.
struct PictureChange {
    private static let columns = TideDecisions.CELLS_X, rows = TideDecisions.CELLS_Y, samplesPerCell = 16 * 3

    /// One comparison (Android `TideDecisions.Difference`): the cells that changed (a sample moved by more than 3 of 255),
    /// the summed mean difference (Android DIFF's G channel: per cell the mean of the samples' largest channel difference,
    /// ×4, as a byte, summed over the cells: how far the picture moved, Tide.java:366-370), and the largest sample
    /// difference of any cell in code values.
    struct Difference {
        var changed = 0, error = 0, largest = 0

        /// Whether no sample moved by `limit` (0–1) or more.
        func below(_ limit: Float) -> Bool { Float(largest) < limit * 255 }
    }

    /// The latest comparison.
    private(set) var difference = Difference()
    private var samples = [[UInt16]](repeating: [UInt16](repeating: 0, count: columns * rows * samplesPerCell), count: 2)
    private var dimensions = SIMD2<Int>.zero
    private var format: OSType = 0
    /// The slot of the reference frame's samples and of the newest frame's (-1: none).
    private var kept = -1, newest = -1

    /// Reads the grid of samples of the decoded frame `buffer` as the newest frame. True when a reference frame of the same
    /// size and format is kept to ``compareNewest()`` it with; a buffer that cannot be read forgets the reference.
    mutating func sample(_ buffer: CVPixelBuffer) -> Bool {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let wide = ColorConversion(pixelFormat: format, matrix: nil, transfer: nil).map { $0.bitDepth > 8 } ?? false
        guard CVPixelBufferGetPlaneCount(buffer) == 2, width > 0, height > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { forget(); return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { forget(); return false }
        if dimensions != SIMD2(width, height) || self.format != format { kept = -1 }
        dimensions = SIMD2(width, height)
        self.format = format
        newest = kept == 0 ? 1 : 0
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        func code(_ row: UnsafeMutableRawPointer, _ index: Int) -> UInt16 {
            wide ? row.assumingMemoryBound(to: UInt16.self)[index] >> 8 : UInt16(row.assumingMemoryBound(to: UInt8.self)[index])
        }
        samples[newest].withUnsafeMutableBufferPointer { out in
            for cy in 0..<Self.rows {
                for sy in 0..<4 {
                    let y = min(height - 1, (cy * 4 + sy) * height / (Self.rows * 4))
                    let yRow = luma + y * yStride
                    let uvRow = chroma + min(chromaHeight - 1, y * chromaHeight / height) * uvStride
                    for cx in 0..<Self.columns {
                        for sx in 0..<4 {
                            let x = min(width - 1, (cx * 4 + sx) * width / (Self.columns * 4))
                            let uv = min(chromaWidth - 1, x * chromaWidth / width) * 2
                            let offset = ((cy * Self.columns + cx) * 16 + sy * 4 + sx) * 3
                            out[offset] = code(yRow, x)
                            out[offset + 1] = code(uvRow, uv)
                            out[offset + 2] = code(uvRow, uv + 1)
                        }
                    }
                }
            }
        }
        return kept >= 0
    }

    /// Compares the newest frame's samples with the reference's into ``difference``.
    mutating func compareNewest() {
        var changed = 0, error = 0, most = 0
        samples[newest].withUnsafeBufferPointer { now in
            samples[kept].withUnsafeBufferPointer { before in
                for cell in 0..<(Self.columns * Self.rows) {
                    var largest = 0, sum = 0
                    for i in (cell * Self.samplesPerCell)..<((cell + 1) * Self.samplesPerCell) where i % 3 == 0 {
                        let m = max(abs(Int(before[i]) - Int(now[i])), abs(Int(before[i + 1]) - Int(now[i + 1])),
                                    abs(Int(before[i + 2]) - Int(now[i + 2])))
                        largest = max(largest, m)
                        sum += m
                    }
                    // A cell changed when a sample moved by more than 3 of 255 (DIFF's R ×8 above 24)
                    if largest > 3 { changed += 1 }
                    most = max(most, largest)
                    error += min(255, (sum + 2) / 4)
                }
            }
        }
        difference = Difference(changed: changed, error: error, largest: most)
    }

    /// The newest frame becomes the reference.
    mutating func keepNewest() { kept = newest }

    /// Forgets the reference: the next frame starts over.
    mutating func forget() { kept = -1; newest = -1 }
}
