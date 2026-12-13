import Foundation

/// Whether DELOS Pearl and DELOS Tide fit this device's frame budget (owner, 2026-12-13; Android `GpuFit.java`): a short benchmark
/// of their real passes at the stream's and the display's sizes (``GpuBenchmark``) measures what one picture costs, and Settings
/// shows an option that does not fit greyed out with the reason. No device lists: the measured passes decide on every device.
///
/// The rule, per game frame (`1000 / fps` ms): the work must take at most ``share`` of it, the rest being decoding, presenting
/// and the system's own work. DELOS Pearl: the base (each shown frame's presentation) and one Pearl picture. DELOS Tide: the base
/// on every refresh the game frame spans, Pearl's picture when Pearl runs, the first generated frame of the pair and every
/// further step. Tide has no room at all when a game frame spans fewer than two refreshes (60 fps on 90 Hz).
public enum GpuFit {
    /// The share of a game frame the measured work may take (Android `GpuFit.SHARE`).
    public static let share = 0.9

    /// The sizes a benchmark runs at: the stream, Pearl's internal size (with its supersampling), the display; ten-bit (HDR).
    public struct Size: Equatable, Hashable, Sendable {
        public var streamWidth: Int, streamHeight: Int, internalWidth: Int, internalHeight: Int, outputWidth: Int, outputHeight: Int
        public var tenBit: Bool

        public init(streamWidth: Int, streamHeight: Int, internalWidth: Int, internalHeight: Int, outputWidth: Int, outputHeight: Int,
                    tenBit: Bool) {
            self.streamWidth = streamWidth
            self.streamHeight = streamHeight
            self.internalWidth = internalWidth
            self.internalHeight = internalHeight
            self.outputWidth = outputWidth
            self.outputHeight = outputHeight
            self.tenBit = tenBit
        }

        /// The stream on a display of `output` pixels at Pearl's `supersamplingLevel`: the internal size the output would draw
        /// (Android `GpuFit.Size.of`, ``UpscalerDimensions``).
        public static func of(stream: (width: Int, height: Int), output: (width: Int, height: Int), supersamplingLevel: Int,
                              tenBit: Bool) -> Size {
            let plan = UpscalerDimensions.plan(source: stream, presentation: output, maxTextureSize: Int.max,
                                               supersamplingLevel: supersamplingLevel)
            return Size(streamWidth: stream.width, streamHeight: stream.height, internalWidth: plan.internalWidth,
                        internalHeight: plan.internalHeight, outputWidth: plan.presentationWidth, outputHeight: plan.presentationHeight,
                        tenBit: tenBit)
        }

        /// The stored result's key, e.g. `1920x1080-2560x1440-1920x1080-hdr` (Android `key()`).
        public var key: String {
            "\(streamWidth)x\(streamHeight)-\(internalWidth)x\(internalHeight)-\(outputWidth)x\(outputHeight)-\(tenBit ? "hdr" : "sdr")"
        }
    }

    /// What one benchmark measured at one ``Size``, the median milliseconds per pass; a negative Tide time: Tide cannot run.
    public struct Cost: Equatable, Sendable {
        public var pearlMs: Double, tideFirstMs: Double, tideStepMs: Double, presentMs: Double

        public init(pearlMs: Double, tideFirstMs: Double, tideStepMs: Double, presentMs: Double) {
            self.pearlMs = pearlMs
            self.tideFirstMs = tideFirstMs
            self.tideStepMs = tideStepMs
            self.presentMs = presentMs
        }

        public var encoded: String {
            String(format: "%.3f,%.3f,%.3f,%.3f", locale: Locale(identifier: "en_US_POSIX"), pearlMs, tideFirstMs, tideStepMs, presentMs)
        }

        /// The ``encoded`` cost, or nil when `text` is not one.
        public init?(encoded text: String) {
            let parts = text.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 4, text.split(separator: ",").count == 4 else { return nil }
            self.init(pearlMs: parts[0], tideFirstMs: parts[1], tideStepMs: parts[2], presentMs: parts[3])
        }
    }

    /// The refreshes of a `refreshHz` display one frame of a `fps` game spans (``TideDecisions/refreshes(_:_:)``).
    public static func refreshes(fps: Double, refreshHz: Double) -> Int {
        guard fps > 0, refreshHz > 0 else { return 1 }
        return TideDecisions.refreshes(Int64((1e9 / fps).rounded()), Int64((1e9 / refreshHz).rounded()))
    }

    /// Whether DELOS Tide has a refresh to fill: a `fps` game frame spans two refreshes or more of a `refreshHz` display.
    public static func tideRoom(fps: Double, refreshHz: Double) -> Bool { refreshes(fps: fps, refreshHz: refreshHz) >= 2 }

    /// Whether DELOS Pearl fits a `fps` game frame with `cost` and the measured `baseMs` of a shown frame.
    public static func pearlFits(_ cost: Cost, baseMs: Double, fps: Double) -> Bool {
        base(cost, baseMs) + cost.pearlMs <= share * 1000 / fps
    }

    /// Whether DELOS Tide at `multiplier` fits a `fps` game frame on a `refreshHz` display, with DELOS Pearl's picture when
    /// `pearl` runs too. False without room or when Tide cannot run here.
    public static func tideFits(_ cost: Cost, baseMs: Double, fps: Double, refreshHz: Double, multiplier: Int, pearl: Bool) -> Bool {
        let refreshes = refreshes(fps: fps, refreshHz: refreshHz)
        guard refreshes >= 2, cost.tideFirstMs >= 0 else { return false }
        let steps = TideDecisions.steps(refreshes, max(2, multiplier))
        let work = base(cost, baseMs) * Double(refreshes) + (pearl ? cost.pearlMs : 0) + cost.tideFirstMs
            + Double(max(0, steps - 2)) * cost.tideStepMs
        return work <= share * 1000 / fps
    }

    private static func base(_ cost: Cost, _ baseMs: Double) -> Double { max(cost.presentMs, baseMs) }
}
