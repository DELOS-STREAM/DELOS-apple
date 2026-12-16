import Foundation

/// Whether DELOS Pearl and DELOS Tide fit this device's frame budget (owner, 2026-12-13; three levels 2026-12-14; Android
/// `GpuFit.java`): a benchmark of their real passes under full load at the stream's and the display's sizes (``GpuBenchmark``)
/// measures what one picture costs. No device lists: the measured passes decide on every device.
///
/// The rule, per game frame (`1000 / fps` ms): the work's load (``pearlLoad(_:baseMs:fps:)``, ``tideLoad(_:baseMs:fps:refreshHz:multiplier:pearl:)``)
/// is its share of that frame. Up to ``fitsLoad`` it fits (green), the rest being decoding, presenting and the system's own work;
/// up to ``limitLoad`` it is on the edge (yellow: it can run, frames may drop); above, the chip cannot finish it within a frame at
/// all (red: Settings greys the option out and turns it off unless the benchmark's limits are ignored). DELOS Pearl: the base
/// (each shown frame's presentation) and one Pearl picture. DELOS Tide: the base on every refresh the game frame spans, Pearl's
/// picture when Pearl runs, the first generated frame of the pair and every further step. Tide has no room at all when a game
/// frame spans fewer than two refreshes (60 fps on 90 Hz). A chip that slows down under sustained load (owner, 2026-12-16: the
/// fanless iPad Pro M5 halves its GPU speed after about 20 s flat out) is judged at both speeds (``fit(full:slowed:)``): green only
/// when the work fits once slowed (``Slowdown``), red only when it does not fit even at full speed, yellow between.
public enum GpuFit {
    /// The share of a game frame the measured work may take and still fit (green; GpuFit.java:27 `FITS_LOAD`).
    public static let fitsLoad = 0.8
    /// The share of a game frame above which the work does not fit at all (red); between the two it is on the edge (yellow;
    /// GpuFit.java:29 `LIMIT_LOAD`).
    public static let limitLoad = 1.0

    /// How well some work fits a game frame (GpuFit.java:32 `Fit`).
    public enum Fit: Equatable, Sendable {
        case fits, edge, tooSlow
    }

    /// The level of a `load` (the work's share of a game frame) on a chip that keeps its speed.
    public static func fit(_ load: Double) -> Fit { fit(full: load, slowed: load) }

    /// The level of some work whose share of a game frame is `full` at the chip's full speed and `slowed` once it slowed down under
    /// sustained load: it fits when it fits slowed, it is too slow when it does not fit even at full speed, on the edge between
    /// (GpuFit.java `fit(float, float)`).
    public static func fit(full: Double, slowed: Double) -> Fit {
        slowed <= fitsLoad ? .fits : full <= limitLoad ? .edge : .tooSlow
    }

    /// What a step of a benchmark of several sizes is doing, for its progress (GpuFit.java:42 `Step`).
    public enum Step: Equatable, Sendable {
        case warmup, pearl, tide, present, heat
    }

    /// The benchmark's revision (owner, 2026-12-14; GpuFit.java:48 `REVISION`): results are kept across app updates and the
    /// device benchmark runs again only when this changes, which we do when DELOS Pearl's or DELOS Tide's work changes enough to
    /// move the verdicts.
    public static let revision = 2

    /// The progress of a benchmark of several sizes: `step` starts at `size` (`index` of `count`); called on the benchmark's
    /// thread. False stops the benchmark (it then has no result; GpuFit.java:54 `Progress`).
    public typealias Progress = @Sendable (_ step: Step, _ size: Size, _ index: Int, _ count: Int) -> Bool

    /// The costs of a benchmark of several sizes by ``Size/key`` at the chip's full speed (a size that could not run is missing)
    /// and how much slower each pass ran once the chip held full load until its speed settled (GpuFit.java `Result`).
    public struct Result: Equatable, Sendable {
        public var costs: [String: Cost]
        public var slowdown: Slowdown

        public init(costs: [String: Cost], slowdown: Slowdown) {
            self.costs = costs
            self.slowdown = slowdown
        }
    }

    /// How many times longer each pass took once the chip held full load until its speed settled, against its full speed (each
    /// ≥ 1; 1 where it did not slow down): the passes slow down by different amounts (the iPad Pro M5: Pearl ×2.2, Tide's first
    /// frame ×1.5; GpuFit.java `Slowdown`).
    public struct Slowdown: Equatable, Sendable {
        /// Below this a slow-down is noise.
        public static let noise = 1.05
        public static let none = Slowdown(pearl: 1, tideFirst: 1, tideStep: 1, present: 1)
        public let pearl: Double, tideFirst: Double, tideStep: Double, present: Double

        public init(pearl: Double, tideFirst: Double, tideStep: Double, present: Double) {
            self.pearl = Self.settle(pearl)
            self.tideFirst = Self.settle(tideFirst)
            self.tideStep = Self.settle(tideStep)
            self.present = Self.settle(present)
        }

        /// The slow-down from the `full`-speed costs to the `slowed` ones at the same size.
        public init(full: Cost, slowed: Cost) {
            func ratio(_ slowed: Double, _ full: Double) -> Double { full > 0 && slowed > 0 ? slowed / full : 1 }
            self.init(pearl: ratio(slowed.pearlMs, full.pearlMs), tideFirst: ratio(slowed.tideFirstMs, full.tideFirstMs),
                      tideStep: ratio(slowed.tideStepMs, full.tideStepMs), present: ratio(slowed.presentMs, full.presentMs))
        }

        /// 1 below the noise; otherwise rounded to its stored precision, so a kept slow-down reads back the same.
        private static func settle(_ factor: Double) -> Double {
            factor > noise && factor.isFinite ? (factor * 1000).rounded() / 1000 : 1
        }

        /// `cost` once slowed down; a negative Tide time (Tide cannot run) stays as it is.
        public func apply(_ cost: Cost) -> Cost {
            Cost(pearlMs: cost.pearlMs * pearl, tideFirstMs: cost.tideFirstMs < 0 ? cost.tideFirstMs : cost.tideFirstMs * tideFirst,
                 tideStepMs: cost.tideStepMs < 0 ? cost.tideStepMs : cost.tideStepMs * tideStep, presentMs: cost.presentMs * present)
        }

        public var encoded: String {
            String(format: "%.3f,%.3f,%.3f,%.3f", locale: Locale(identifier: "en_US_POSIX"), pearl, tideFirst, tideStep, present)
        }

        /// The ``encoded`` slow-down, or ``none`` when `text` is not one.
        public init(encoded text: String?) {
            guard let text, let parts = Cost(encoded: text) else { self = .none; return }
            self.init(pearl: parts.pearlMs, tideFirst: parts.tideFirstMs, tideStep: parts.tideStepMs, present: parts.presentMs)
        }
    }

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

    /// What one benchmark measured at one ``Size``: the milliseconds each pass takes under full load (its throughput with the
    /// chip busy); a negative Tide time: Tide cannot run.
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

    /// DELOS Pearl's share of a `fps` game frame with `cost` and the measured `baseMs` of a shown frame (GpuFit.java:151).
    public static func pearlLoad(_ cost: Cost, baseMs: Double, fps: Double) -> Double {
        (base(cost, baseMs) + cost.pearlMs) * fps / 1000
    }

    /// DELOS Tide's share at `multiplier` of a `fps` game frame on a `refreshHz` display with `cost` and the measured `baseMs` of a
    /// shown frame, with DELOS Pearl's picture when `pearl` runs too. Infinite without room or when Tide cannot run here
    /// (GpuFit.java:159).
    public static func tideLoad(_ cost: Cost, baseMs: Double, fps: Double, refreshHz: Double, multiplier: Int, pearl: Bool) -> Double {
        let refreshes = refreshes(fps: fps, refreshHz: refreshHz)
        guard refreshes >= 2, cost.tideFirstMs >= 0 else { return .infinity }
        let steps = TideDecisions.steps(refreshes, max(2, multiplier))
        let work = base(cost, baseMs) * Double(refreshes) + (pearl ? cost.pearlMs : 0) + cost.tideFirstMs
            + Double(max(0, steps - 2)) * cost.tideStepMs
        return work * fps / 1000
    }

    private static func base(_ cost: Cost, _ baseMs: Double) -> Double { max(cost.presentMs, baseMs) }
}
