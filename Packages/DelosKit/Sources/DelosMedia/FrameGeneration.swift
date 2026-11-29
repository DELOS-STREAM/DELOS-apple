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

/// CPU decisions ported from Android's FrameGenerationDecisions; times are nanoseconds.
enum FrameGenerationDecisions {
    static let CELLS_X = 64, CELLS_Y = 36, MOVING_PAIR_CELLS = 60
    static let CHANGED_LEVEL = 24, MAX_CHANGED_CELLS = CELLS_X * CELLS_Y / 200, REFINE_PERCENT = 35
    static let MAX_GAP_INTERVALS = 3

    static func refinement(_ changed: Int, _ lastWasRepeat: Bool, _ lastPictureCells: Int) -> Bool {
        !lastWasRepeat && changed > MAX_CHANGED_CELLS && lastPictureCells >= MOVING_PAIR_CELLS
            && changed * 100 < lastPictureCells * REFINE_PERCENT
    }
    static func repeated(_ changed: Int, _ refinement: Bool) -> Bool {
        changed <= MAX_CHANGED_CELLS || refinement
    }
    static func damping(_ error: Int, _ previousError: Int) -> Float {
        previousError > 0 && error * 10 < previousError * 7 ? max(0.3, Float(error) / Float(previousError)) : 1
    }
    static func validPair(_ frames: Int, _ interval: Int64, _ period: Int64, _ previousInterval: Int64) -> Bool {
        frames > 0 && interval > 0 && period > 0
            && (previousInterval == 0 || interval <= previousInterval * Int64(MAX_GAP_INTERVALS))
    }
    static func smoothInterval(_ previous: Int64, _ interval: Int64) -> Int64 {
        previous == 0 ? interval : (previous * 3 + interval) / 4
    }
    static func refreshes(_ interval: Int64, _ period: Int64) -> Int {
        max(1, Int((Float(interval) / Float(period)).rounded()))
    }
    static func steps(_ refreshes: Int, _ multiplier: Int) -> Int { min(refreshes, multiplier) }
    static func offset(_ nextStep: Int, _ refreshes: Int, _ steps: Int) -> Int {
        Int((Float(nextStep * refreshes) / Float(steps)).rounded())
    }
}

/// A fixed plan per game picture, not per decoded frame. Late steps are skipped, never shifted.
struct FrameGenerationPacer {
    private(set) var interval: Double = 0
    private var intervalNs: Int64 = 0
    private var sourceTime: Double?
    private var presentation: Double?
    private var nextStep = 1
    private var hasPair = false
    private var plannedRefreshes = 1
    private var plannedSteps = 1

    init(fps: Int) {}

    mutating func reset() {
        sourceTime = nil
        presentation = nil
        interval = 0
        intervalNs = 0
        nextStep = 1
        hasPair = false
    }

    mutating func real(source: Double, presentedAt time: Double, refresh: Double = 1.0 / 120, multiplier: Int = 4) {
        let delta = sourceTime.map { Int64(((source - $0) * 1_000_000_000).rounded()) } ?? 0
        let period = refresh.isFinite && refresh > 0 ? Int64((refresh * 1_000_000_000).rounded()) : 0
        hasPair = FrameGenerationDecisions.validPair(sourceTime == nil ? 0 : 1, delta, period, intervalNs)
        if hasPair {
            intervalNs = FrameGenerationDecisions.smoothInterval(intervalNs, delta)
            plannedRefreshes = FrameGenerationDecisions.refreshes(intervalNs, period)
            plannedSteps = FrameGenerationDecisions.steps(plannedRefreshes, multiplier)
        } else {
            intervalNs = 0
            plannedRefreshes = 1
            plannedSteps = 1
        }
        interval = Double(intervalNs) / 1_000_000_000
        sourceTime = source
        presentation = time
        nextStep = 1
    }

    mutating func step(at time: Double, refresh: Double, multiplier: Int) -> Float? {
        guard hasPair, let presentation, refresh.isFinite, refresh > 0 else { return nil }
        let count = min(plannedSteps, multiplier)
        let due = Int(((time - presentation) / refresh).rounded())
        while nextStep < count {
            let offset = FrameGenerationDecisions.offset(nextStep, plannedRefreshes, count)
            if offset > due { return nil }
            nextStep += 1
            if offset == due { return Float(offset) / Float(plannedRefreshes) }
        }
        return nil
    }
}

/// Android's 64×36 difference grid, sixteen RGB samples per cell. Reading decoded planes avoids a GPU
/// readback stall; matrix and range match the renderer. Both sample buffers are allocated once.
struct FramePictureCadence {
    private static let columns = 64, rows = 36
    private var samples = [SIMD3<Float>](repeating: .zero, count: Self.columns * Self.rows * 16)
    private var current = [SIMD3<Float>](repeating: .zero, count: Self.columns * Self.rows * 16)
    private var dimensions = SIMD2<Int>.zero
    private var format: OSType = 0
    private var valid = false
    private var lastPictureCells = 0
    private var lastWasRepeat = false
    private var pairError = 0
    private(set) var damping: Float = 1
    private(set) var changed = 0
    private(set) var formatChanged = false
    var updatesPicture: Bool { changed > 0 }

    mutating func reset() {
        valid = false; lastPictureCells = 0; lastWasRepeat = false; pairError = 0; damping = 1
    }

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
        formatChanged = first
        if first { lastPictureCells = 0; lastWasRepeat = false; pairError = 0; damping = 1 }
        dimensions = SIMD2(width, height)
        self.format = format
        valid = true
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        guard let conversion = ColorConversion(pixelBuffer: buffer) else { reset(); return true }
        let u = conversion.uniforms
        func sample(_ base: UnsafeMutableRawPointer, _ stride: Int, _ w: Int, _ h: Int,
                    _ uv: SIMD2<Float>, _ channels: Int, _ channel: Int) -> Float {
            let p = uv * SIMD2(Float(w), Float(h)) - SIMD2(repeating: 0.5)
            let ix = Int(floor(p.x)), iy = Int(floor(p.y))
            let fx = p.x - Float(ix), fy = p.y - Float(iy)
            func value(_ x: Int, _ y: Int) -> Float {
                let row = base + min(h - 1, max(0, y)) * stride
                let index = min(w - 1, max(0, x)) * channels + channel
                return wide ? Float(row.assumingMemoryBound(to: UInt16.self)[index]) / 65535
                    : Float(row.assumingMemoryBound(to: UInt8.self)[index]) / 255
            }
            let a = value(ix, iy) * (1 - fx) + value(ix + 1, iy) * fx
            let b = value(ix, iy + 1) * (1 - fx) + value(ix + 1, iy + 1) * fx
            return a * (1 - fy) + b * fy
        }
        var changed = 0, error = 0
        for cy in 0..<Self.rows {
            for cx in 0..<Self.columns {
                var largest: Float = 0, sum: Float = 0
                for sy in 0..<4 {
                    for sx in 0..<4 {
                        let uv = SIMD2((Float(cx) + (Float(sx) + 0.5) / 4) / Float(Self.columns),
                                       (Float(cy) + (Float(sy) + 0.5) / 4) / Float(Self.rows))
                        let y = (sample(luma, yStride, width, height, uv, 1, 0) - u.range.x) * u.range.y
                        let cb = (sample(chroma, uvStride, chromaWidth, chromaHeight, uv, 2, 0) - u.range.z) * u.range.w
                        let cr = (sample(chroma, uvStride, chromaWidth, chromaHeight, uv, 2, 1) - u.range.z) * u.range.w
                        let rgb = SIMD3(y + u.column2.x * cr, y + u.column1.y * cb + u.column2.y * cr,
                                        y + u.column1.z * cb).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
                        let offset = (cy * Self.columns + cx) * 16 + sy * 4 + sx
                        let delta = rgb - samples[offset]
                        let m = max(abs(delta.x), max(abs(delta.y), abs(delta.z)))
                        largest = max(largest, m)
                        sum += m
                        current[offset] = rgb
                    }
                }
                if Int((min(largest * 8, 1) * 255).rounded()) > FrameGenerationDecisions.CHANGED_LEVEL { changed += 1 }
                error += Int((min(sum / 16 * 4, 1) * 255).rounded())
            }
        }
        if first || changed > 0 { swap(&samples, &current) }
        self.changed = first ? 0 : changed
        if first { return true }
        let refinement = FrameGenerationDecisions.refinement(changed, lastWasRepeat, lastPictureCells)
        let repeated = FrameGenerationDecisions.repeated(changed, refinement)
        if !repeated {
            lastPictureCells = changed
            damping = FrameGenerationDecisions.damping(error, pairError)
            pairError = error
        }
        lastWasRepeat = repeated
        return !repeated
    }
}
