import DelosMedia
import Foundation

/// The device benchmark (owner, 2026-12-14; Android `DeviceBenchmark.kt`): once after the tutorial, again at a start when
/// ``GpuFit/revision`` changed, and from Settings, DELOS measures DELOS Pearl and DELOS Tide under full load (``GpuFit``) at every
/// stream size a player is likely to choose, so Settings shows green, yellow or red at once and the screen can show the result
/// per size.
public enum DeviceBenchmark {
    /// The resolutions measured besides the streams' own: the classes of the stream's shape from HD up to the display (at most
    /// 4K; DeviceBenchmark.kt:12-13).
    static let lowestLines = 720
    static let highestLines = 2160

    /// The warm chip at most this much slower is noise: it "holds" (DeviceBenchmark.kt:16 `HEAT_HOLDS`).
    public static let heatHolds = 1.05

    /// What a device benchmark measures: `sizes` in the order they run, `table` (the SDR sizes the result shows, smallest first),
    /// `own` (the current profile's stream size, marked in the table when it is one of them) and `hdr` (Full HD in HDR, when the
    /// display shows HDR; DeviceBenchmark.kt:23 `Plan`).
    public struct Plan: Equatable, Sendable {
        public var sizes: [GpuFit.Size], table: [GpuFit.Size], own: GpuFit.Size?, hdr: GpuFit.Size?
    }

    /// The plan on `display` for the current profile's stream `own` and the consoles' `others`: those streams' sizes first (the
    /// first is the warm-up and the heat check), then the resolution classes of `aspect` from HD up to the display's lines (at
    /// least Full HD, at most 4K) in SDR at `own`'s supersampling, then Full HD in HDR when the display shows HDR. No size twice
    /// (DeviceBenchmark.kt:30-42 `plan`).
    public static func plan(display: GpuDisplay, own: GpuStream?, others: [GpuStream], aspect: String) -> Plan {
        let streams = [own].compactMap { $0 } + others
        let supersampling = own?.supersamplingLevel ?? 1
        let top = max(1080, min(display.height, highestLines))
        let classes = AspectRatios.resolutions(aspect: aspect, width: display.width, height: display.height)
            .filter { (lowestLines...top).contains($0.height) }
        let output = (width: display.width, height: display.height)
        let table = unique(classes.map {
            GpuFit.Size.of(stream: ($0.width, $0.height), output: output, supersamplingLevel: supersampling, tenBit: false)
        })
        let hdr = display.hdr ? classes.first { (1080...1200).contains($0.height) }.map {
            GpuFit.Size.of(stream: ($0.width, $0.height), output: output, supersamplingLevel: supersampling, tenBit: true)
        } : nil
        return Plan(sizes: unique(streams.map { $0.size(display) } + table + [hdr].compactMap { $0 }), table: table,
                    own: own?.size(display), hdr: hdr)
    }

    private static func unique(_ sizes: [GpuFit.Size]) -> [GpuFit.Size] {
        var seen: Set<String> = []
        return sizes.filter { seen.insert($0.key).inserted }
    }

    /// The share of the benchmark done (0 to 1) when `step` starts at size `index` of `count`: each size's passes in thirds, the
    /// heat check last (DeviceBenchmark.kt:45-55 `progress`).
    public static func progress(_ step: GpuFit.Step, index: Int, count: Int) -> Double {
        guard count > 0 else { return 0 }
        let within: Double = switch step {
        case .warmup, .pearl: 0
        case .tide: 1.0 / 3.0
        case .present: 2.0 / 3.0
        case .heat: 0.9
        }
        return min(1, max(0, (Double(index) + within) / Double(count)))
    }

    /// How some work fits a game frame and what it takes of it, in ms; a nil `ms`: no room (DELOS Tide on a display not fast
    /// enough; DeviceBenchmark.kt:58 `Cell`).
    public struct Cell: Equatable, Sendable {
        public var fit: GpuFit.Fit, ms: Double?
    }

    /// One size of the result: DELOS Pearl, DELOS Tide alone and both together (DeviceBenchmark.kt:61 `Row`).
    public struct Row: Equatable, Sendable {
        public var size: GpuFit.Size, own: Bool, pearl: Cell, tide: Cell, both: Cell
    }

    /// The result's rows for the `plan`'s table sizes measured in `costs` (by key), as a stream at `fps` with DELOS Tide at
    /// `multiplier` on a `refreshHz` display would run them, with the measured `baseMs` of a shown frame; sizes without a cost are
    /// left out. The player's own resolution is marked whether it streams in SDR or HDR (DeviceBenchmark.kt:68-73 `rows`).
    public static func rows(_ plan: Plan, costs: [String: GpuFit.Cost], fps: Double, refreshHz: Double, multiplier: Int,
                            baseMs: (Bool) -> Double) -> [Row] {
        plan.table.compactMap { size in
            guard let cost = costs[size.key] else { return nil }
            let own = plan.own.map { $0.streamWidth == size.streamWidth && $0.streamHeight == size.streamHeight } ?? false
            return row(size, cost: cost, fps: fps, refreshHz: refreshHz, multiplier: multiplier, baseMs: baseMs(size.tenBit), own: own)
        }
    }

    /// One size's ``Row`` (DeviceBenchmark.kt:76-83 `row`).
    public static func row(_ size: GpuFit.Size, cost: GpuFit.Cost, fps: Double, refreshHz: Double, multiplier: Int, baseMs: Double,
                           own: Bool) -> Row {
        let frameMs = 1000 / fps
        func cell(_ load: Double) -> Cell { load.isInfinite ? Cell(fit: .tooSlow, ms: nil) : Cell(fit: GpuFit.fit(load), ms: load * frameMs) }
        let room = GpuFit.tideRoom(fps: fps, refreshHz: refreshHz)
        let none = Cell(fit: .tooSlow, ms: nil)
        let pearl = cell(GpuFit.pearlLoad(cost, baseMs: baseMs, fps: fps))
        let tide = room ? cell(GpuFit.tideLoad(cost, baseMs: baseMs, fps: fps, refreshHz: refreshHz, multiplier: multiplier, pearl: false)) : none
        let both = room ? cell(GpuFit.tideLoad(cost, baseMs: baseMs, fps: fps, refreshHz: refreshHz, multiplier: multiplier, pearl: true)) : none
        return Row(size: size, own: own, pearl: pearl, tide: tide, both: both)
    }
}
