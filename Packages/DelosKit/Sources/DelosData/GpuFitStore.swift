import DelosMedia
import Foundation

/// The display a benchmark measured for: its landscape size and its highest refresh rate (Android `GpuDisplay`).
public struct GpuDisplay: Equatable, Sendable {
    public var width: Int, height: Int, refreshHz: Double

    public init(width: Int, height: Int, refreshHz: Double) {
        self.width = max(width, height)
        self.height = min(width, height)
        self.refreshHz = refreshHz
    }
}

/// What the stream would run with (Android `GpuStream`).
public struct GpuStream: Equatable, Sendable {
    public var width: Int, height: Int, fps: Double, hdr: Bool
    /// DELOS Pearl is on in its Pearl mode (not Sharpen only).
    public var pearl: Bool
    public var supersamplingLevel: Int, frameGenerationMultiplier: Int

    public init(width: Int, height: Int, fps: Double, hdr: Bool, pearl: Bool, supersamplingLevel: Int, frameGenerationMultiplier: Int) {
        self.width = width
        self.height = height
        self.fps = fps
        self.hdr = hdr
        self.pearl = pearl
        self.supersamplingLevel = supersamplingLevel
        self.frameGenerationMultiplier = frameGenerationMultiplier
    }

    /// The sizes the benchmark runs at for this stream on `display`.
    public func size(_ display: GpuDisplay) -> GpuFit.Size {
        GpuFit.Size.of(stream: (width, height), output: (display.width, display.height), supersamplingLevel: supersamplingLevel,
                       tenBit: hdr)
    }
}

/// Whether DELOS Pearl and DELOS Tide fit this stream on this device (``GpuFit``; Android `GpuVerdict`). `pearlFits` and
/// `tideFits` are true while nothing was measured for these sizes yet (`measured` false): only a measurement greys an option out.
public struct GpuVerdict: Equatable, Sendable {
    public var pearlFits: Bool, tideRoom: Bool, tideFits: Bool, fps: Int, refreshHz: Int, lines: Int
    /// A benchmark measured these sizes (GpuFitStore.kt:48).
    public var measured: Bool
    /// Not measured yet and the benchmark for these sizes is running or waiting its turn (GpuFitStore.kt:49-50).
    public var testing: Bool

    public init(pearlFits: Bool, tideRoom: Bool, tideFits: Bool, fps: Int, refreshHz: Int, lines: Int, measured: Bool = true,
                testing: Bool = false) {
        self.pearlFits = pearlFits
        self.tideRoom = tideRoom
        self.tideFits = tideFits
        self.fps = fps
        self.refreshHz = refreshHz
        self.lines = lines
        self.measured = measured
        self.testing = testing
    }

    /// The verdict of `stream` on `display` with the benchmark's `cost` (nil: not measured yet) and the measured `baseMs`.
    public static func of(_ stream: GpuStream, display: GpuDisplay, cost: GpuFit.Cost?, baseMs: Double) -> GpuVerdict {
        let room = GpuFit.tideRoom(fps: stream.fps, refreshHz: display.refreshHz)
        let pearl = cost.map { GpuFit.pearlFits($0, baseMs: baseMs, fps: stream.fps) } ?? true
        let tide = cost.map {
            GpuFit.tideFits($0, baseMs: baseMs, fps: stream.fps, refreshHz: display.refreshHz,
                            multiplier: stream.frameGenerationMultiplier, pearl: stream.pearl && pearl)
        } ?? true
        return GpuVerdict(pearlFits: pearl, tideRoom: room, tideFits: room && tide, fps: Int(stream.fps.rounded()),
                          refreshHz: Int(display.refreshHz.rounded()), lines: stream.height, measured: cost != nil)
    }
}

/// The benchmark's result for a row: it fits, it does not, or the benchmark is still running (Android `GpuFitState`).
public enum GpuFitState: Sendable {
    case fits, tooSlow, testing
}

/// The benchmark's result as a row and its help show it: its `state` and the sentence that says so (Android `GpuFitNote`).
public struct GpuFitNote: Equatable, Sendable {
    public var state: GpuFitState
    public var text: String

    public init(state: GpuFitState, text: String) {
        self.state = state
        self.text = text
    }
}

/// This device's benchmark results (``GpuFit``; Android `GpuFitStore.kt`), kept until the app's version changes: the passes'
/// cost per set of sizes and the base cost of a shown frame that streams measured. Settings runs the benchmark for sizes it
/// has no cost for (``GpuBenchmark``) and greys out what does not fit; a stream starts without it (``apply(to:display:)``).
public struct GpuFitStore: Sendable, Equatable {
    static let prefix = "gpuFit."
    static let costPrefix = prefix + "cost."
    static let versionKey = prefix + "version"
    static let baseSDR = prefix + "baseSdr", baseHDR = prefix + "baseHdr"

    private let suiteName: String?

    public init(suiteName: String? = nil, version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") {
        self.suiteName = suiteName
        let defaults = self.defaults
        if defaults.string(forKey: Self.versionKey) != version {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) { defaults.removeObject(forKey: key) }
            defaults.set(version, forKey: Self.versionKey)
        }
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public func cost(_ size: GpuFit.Size) -> GpuFit.Cost? {
        defaults.string(forKey: Self.costPrefix + size.key).flatMap(GpuFit.Cost.init(encoded:))
    }

    public func record(_ size: GpuFit.Size, _ cost: GpuFit.Cost) {
        defaults.set(cost.encoded, forKey: Self.costPrefix + size.key)
    }

    /// The base cost of a shown frame that streams measured (`tenBit`: HDR), 0 when none did.
    public func base(tenBit: Bool) -> Double { defaults.double(forKey: tenBit ? Self.baseHDR : Self.baseSDR) }

    public func recordBase(tenBit: Bool, ms: Double) {
        if ms > 0, ms.isFinite { defaults.set(ms, forKey: tenBit ? Self.baseHDR : Self.baseSDR) }
    }

    /// The verdict of `stream` on `display`.
    public func verdict(_ stream: GpuStream, display: GpuDisplay) -> GpuVerdict {
        GpuVerdict.of(stream, display: display, cost: cost(stream.size(display)), baseMs: base(tenBit: stream.hdr))
    }

    /// A stream starts with what Settings shows: DELOS Pearl or DELOS Tide greyed out for `options` do not run. Tide without
    /// room runs, as it makes no frames there.
    public func apply(to options: inout VideoRenderOptions, display: GpuDisplay) {
        let pearl = options.upscaler.enabled && options.upscaler.mode == .pearl
        let stream = GpuStream(
            width: options.streamWidth, height: options.streamHeight, fps: Double(options.frameRate), hdr: options.hdr, pearl: pearl,
            supersamplingLevel: options.upscaler.supersamplingLevel,
            frameGenerationMultiplier: options.frameGeneration.enabled ? options.frameGeneration.multiplier : 1)
        let verdict = verdict(stream, display: display)
        if pearl && !verdict.pearlFits { options.upscaler.enabled = false }
        if options.frameGeneration.enabled && verdict.tideRoom && !verdict.tideFits { options.frameGeneration.enabled = false }
    }
}
