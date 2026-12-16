import DelosMedia
import Foundation

/// The display a benchmark measured for: its landscape size, its highest refresh rate, and whether it shows HDR (Android
/// `GpuDisplay`, GpuFitStore.kt:10).
public struct GpuDisplay: Equatable, Sendable {
    public var width: Int, height: Int, refreshHz: Double, hdr: Bool

    public init(width: Int, height: Int, refreshHz: Double, hdr: Bool = false) {
        self.width = max(width, height)
        self.height = min(width, height)
        self.refreshHz = refreshHz
        self.hdr = hdr
    }
}

/// What the stream would run with (Android `GpuStream`).
public struct GpuStream: Equatable, Sendable {
    public var width: Int, height: Int, fps: Double, hdr: Bool
    /// DELOS Pearl is on in its Pearl mode (not Sharpen only).
    public var pearl: Bool
    public var supersamplingLevel: Int, frameGenerationMultiplier: Int
    /// The benchmark's limits are ignored (``GpuStream/ignoreLimitsKey``): an option too slow for the device can be turned on
    /// anyway (GpuFitStore.kt:20).
    public var ignoreLimits: Bool

    /// The setting that ignores the benchmark's limits (owner, 2026-12-14; GpuFitStore.kt:47 `IGNORE_LIMITS_KEY`): red options
    /// stay red but can be turned on.
    public static let ignoreLimitsKey = "checkbox_ignore_gpu_fit"

    public init(width: Int, height: Int, fps: Double, hdr: Bool, pearl: Bool, supersamplingLevel: Int, frameGenerationMultiplier: Int,
                ignoreLimits: Bool = false) {
        self.width = width
        self.height = height
        self.fps = fps
        self.hdr = hdr
        self.pearl = pearl
        self.supersamplingLevel = supersamplingLevel
        self.frameGenerationMultiplier = frameGenerationMultiplier
        self.ignoreLimits = ignoreLimits
    }

    /// The sizes the benchmark runs at for this stream on `display`.
    public func size(_ display: GpuDisplay) -> GpuFit.Size {
        GpuFit.Size.of(stream: (width, height), output: (display.width, display.height), supersamplingLevel: supersamplingLevel,
                       tenBit: hdr)
    }
}

/// How well DELOS Pearl and DELOS Tide fit this stream on this device (``GpuFit``; Android `GpuVerdict`, GpuFitStore.kt:49-75):
/// `pearl` and `tide` are ``GpuFit/Fit/fits`` while nothing was measured for these sizes yet (`measured` false). ``pearlFits`` and
/// ``tideFits`` say whether the option may run: anything but red, or red with the limits ignored (`ignoreLimits`); Tide never
/// runs without room.
public struct GpuVerdict: Equatable, Sendable {
    public var pearl: GpuFit.Fit, tideRoom: Bool, tide: GpuFit.Fit, fps: Int, refreshHz: Int, lines: Int
    /// A benchmark measured these sizes (GpuFitStore.kt:54).
    public var measured: Bool
    /// Not measured yet and the benchmark for these sizes is running or waiting its turn (GpuFitStore.kt:55-56).
    public var testing: Bool
    public var ignoreLimits: Bool

    public init(pearl: GpuFit.Fit, tideRoom: Bool, tide: GpuFit.Fit, fps: Int, refreshHz: Int, lines: Int, measured: Bool = true,
                testing: Bool = false, ignoreLimits: Bool = false) {
        self.pearl = pearl
        self.tideRoom = tideRoom
        self.tide = tide
        self.fps = fps
        self.refreshHz = refreshHz
        self.lines = lines
        self.measured = measured
        self.testing = testing
        self.ignoreLimits = ignoreLimits
    }

    /// DELOS Pearl may run: not red, or red with the limits ignored.
    public var pearlFits: Bool { pearl != .tooSlow || ignoreLimits }
    /// DELOS Tide may run: it has room, and it is not red or the limits are ignored.
    public var tideFits: Bool { tideRoom && (tide != .tooSlow || ignoreLimits) }

    /// The verdict of `stream` on `display` with the benchmark's full-speed `cost` (nil: not measured yet), the chip's `slowdown`
    /// under sustained load and the measured `baseMs` (GpuFitStore.kt `GpuVerdict.of`).
    public static func of(_ stream: GpuStream, display: GpuDisplay, cost: GpuFit.Cost?, slowdown: GpuFit.Slowdown = .none,
                          baseMs: Double) -> GpuVerdict {
        let room = GpuFit.tideRoom(fps: stream.fps, refreshHz: display.refreshHz)
        let pearl = cost.map {
            GpuFit.fit(full: GpuFit.pearlLoad($0, baseMs: baseMs, fps: stream.fps),
                       slowed: GpuFit.pearlLoad(slowdown.apply($0), baseMs: baseMs, fps: stream.fps))
        } ?? .fits
        let pearlRuns = stream.pearl && (pearl != .tooSlow || stream.ignoreLimits)
        let tide = cost.map {
            GpuFit.fit(full: GpuFit.tideLoad($0, baseMs: baseMs, fps: stream.fps, refreshHz: display.refreshHz,
                                             multiplier: stream.frameGenerationMultiplier, pearl: pearlRuns),
                       slowed: GpuFit.tideLoad(slowdown.apply($0), baseMs: baseMs, fps: stream.fps, refreshHz: display.refreshHz,
                                               multiplier: stream.frameGenerationMultiplier, pearl: pearlRuns))
        } ?? .fits
        return GpuVerdict(pearl: pearl, tideRoom: room, tide: room ? tide : .tooSlow, fps: Int(stream.fps.rounded()),
                          refreshHz: Int(display.refreshHz.rounded()), lines: stream.height, measured: cost != nil,
                          ignoreLimits: stream.ignoreLimits)
    }
}

/// The benchmark's result for a row: it fits, it is on the edge, it does not, or the benchmark is still running (Android
/// `GpuFitState`, GpuFitStore.kt:77).
public enum GpuFitState: Sendable {
    case fits, edge, tooSlow, testing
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

/// This device's benchmark results (``GpuFit``; Android `GpuFitStore.kt`), kept until the benchmark's revision changes
/// (``GpuFit/revision``): the passes' cost per set of sizes, the base cost of a shown frame that streams measured, and whether the
/// device benchmark ran or was skipped. Settings runs the benchmark for sizes it has no cost for (``GpuBenchmark``) and greys out
/// what does not fit; a stream starts without it (``apply(to:display:ignoreLimits:)``).
public struct GpuFitStore: Sendable, Equatable {
    static let prefix = "gpuFit."
    static let costPrefix = prefix + "cost."
    static let revisionKey = prefix + "revision"
    static let baseSDR = prefix + "baseSdr", baseHDR = prefix + "baseHdr"
    static let slowdownKey = prefix + "slowdown"
    static let deviceBenchmarkKey = prefix + "deviceBenchmark", deviceBenchmarkSeenKey = prefix + "deviceBenchmarkSeen"

    private let suiteName: String?

    public init(suiteName: String? = nil, revision: Int = GpuFit.revision) {
        self.suiteName = suiteName
        let defaults = self.defaults
        if defaults.object(forKey: Self.revisionKey) as? Int != revision {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) { defaults.removeObject(forKey: key) }
            defaults.set(revision, forKey: Self.revisionKey)
        }
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    public func cost(_ size: GpuFit.Size) -> GpuFit.Cost? {
        defaults.string(forKey: Self.costPrefix + size.key).flatMap(GpuFit.Cost.init(encoded:))
    }

    /// Keeps `cost` measured at full speed at `size` (a single size measured on its own; the device benchmark's slow-down applies to
    /// it; GpuFitStore.kt `record`).
    public func record(_ size: GpuFit.Size, _ cost: GpuFit.Cost) {
        defaults.set(cost.encoded, forKey: Self.costPrefix + size.key)
    }

    /// Keeps a whole device benchmark (``GpuBenchmark/runAll(_:progress:)``): its full-speed costs, how much slower each pass ran
    /// under sustained load, and that it ran; earlier costs are dropped so every size is measured the same way
    /// (GpuFitStore.kt `recordDeviceBenchmark`).
    public func recordDeviceBenchmark(_ costs: [String: GpuFit.Cost], slowdown: GpuFit.Slowdown) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.costPrefix) { defaults.removeObject(forKey: key) }
        for (key, cost) in costs { defaults.set(cost.encoded, forKey: Self.costPrefix + key) }
        defaults.set(slowdown.encoded, forKey: Self.slowdownKey)
        defaults.set(true, forKey: Self.deviceBenchmarkKey)
        defaults.set(true, forKey: Self.deviceBenchmarkSeenKey)
    }

    /// How much slower each pass ran under sustained load in the last device benchmark (none before one ran).
    public var slowdown: GpuFit.Slowdown { GpuFit.Slowdown(encoded: defaults.string(forKey: Self.slowdownKey)) }

    /// Whether the device benchmark ran with this revision.
    public var deviceBenchmarkRan: Bool { defaults.bool(forKey: Self.deviceBenchmarkKey) }

    /// Whether the device benchmark ran or was skipped with this revision: the start does not offer it again.
    public var deviceBenchmarkSeen: Bool { defaults.bool(forKey: Self.deviceBenchmarkSeenKey) }

    public func markDeviceBenchmarkSeen() { defaults.set(true, forKey: Self.deviceBenchmarkSeenKey) }

    /// The base cost of a shown frame that streams measured (`tenBit`: HDR), 0 when none did.
    public func base(tenBit: Bool) -> Double { defaults.double(forKey: tenBit ? Self.baseHDR : Self.baseSDR) }

    public func recordBase(tenBit: Bool, ms: Double) {
        if ms > 0, ms.isFinite { defaults.set(ms, forKey: tenBit ? Self.baseHDR : Self.baseSDR) }
    }

    /// The verdict of `stream` on `display`.
    public func verdict(_ stream: GpuStream, display: GpuDisplay) -> GpuVerdict {
        GpuVerdict.of(stream, display: display, cost: cost(stream.size(display)), slowdown: slowdown, baseMs: base(tenBit: stream.hdr))
    }

    /// A stream starts with what Settings shows: DELOS Pearl or DELOS Tide greyed out for `options` do not run, unless the
    /// benchmark's limits are ignored (`ignoreLimits`, ``GpuStream/ignoreLimitsKey``). Tide without room runs, as it makes no
    /// frames there.
    public func apply(to options: inout VideoRenderOptions, display: GpuDisplay, ignoreLimits: Bool) {
        let pearl = options.upscaler.enabled && options.upscaler.mode == .pearl
        let stream = GpuStream(
            width: options.streamWidth, height: options.streamHeight, fps: Double(options.frameRate), hdr: options.hdr, pearl: pearl,
            supersamplingLevel: options.upscaler.supersamplingLevel,
            frameGenerationMultiplier: options.frameGeneration.enabled ? options.frameGeneration.multiplier : 1, ignoreLimits: ignoreLimits)
        let verdict = verdict(stream, display: display)
        if pearl && !verdict.pearlFits { options.upscaler.enabled = false }
        if options.frameGeneration.enabled && verdict.tideRoom && !verdict.tideFits { options.frameGeneration.enabled = false }
    }
}
