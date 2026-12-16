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
    /// `own` (the current profile's stream size, marked in the table when it is one of them) and `hdrTable` (the same sizes in HDR
    /// when the display shows HDR, else empty; DeviceBenchmark.kt:19-24 `Plan`).
    public struct Plan: Equatable, Sendable {
        public var sizes: [GpuFit.Size], table: [GpuFit.Size], own: GpuFit.Size?, hdrTable: [GpuFit.Size]
    }

    /// The plan on `display` for the current profile's stream `own` and the consoles' `others`: those streams' sizes first (the
    /// first is the warm-up and the heat check), then the resolution classes of `aspect` from HD up to the display's lines (at
    /// least Full HD, at most 4K) in SDR at `own`'s supersampling, then the same classes in HDR when the display shows HDR (owner,
    /// 2026-12-14: a first start measures SDR and HDR at once, so the result never waits for a later measurement). No size twice
    /// (DeviceBenchmark.kt:26-44 `plan`).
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
        let hdrTable = display.hdr ? unique(classes.map {
            GpuFit.Size.of(stream: ($0.width, $0.height), output: output, supersamplingLevel: supersampling, tenBit: true)
        }) : []
        return Plan(sizes: unique(streams.map { $0.size(display) } + table + hdrTable), table: table, own: own?.size(display),
                    hdrTable: hdrTable)
    }

    private static func unique(_ sizes: [GpuFit.Size]) -> [GpuFit.Size] {
        var seen: Set<String> = []
        return sizes.filter { seen.insert($0.key).inserted }
    }

    /// How long each step runs, in seconds (``GpuBenchmark``: the warm-up 1 s, Pearl 1 s, Tide's two passes 1 s each, the
    /// presentation 0.5 s, the sustained check's passes 3.5 s; rests and the hold of a chip that slows down come on top): the
    /// progress moves in proportion to time (DeviceBenchmark.kt `seconds`).
    private static func seconds(_ step: GpuFit.Step) -> Double {
        switch step {
        case .warmup: 1
        case .pearl: 1
        case .tide: 2
        case .present: 0.5
        case .heat: 3.5
        }
    }

    private static let sizeSeconds = 3.5
    /// ``GpuBenchmark``'s `sustainSeconds`: full load the run holds before its sustained check (DeviceBenchmark.kt `SUSTAIN_SECONDS`).
    private static let sustainSeconds = 25.0

    /// The share of the benchmark done (0 to 1) when `step` starts at size `index` of `count`, and when it ends: in proportion to
    /// the steps' run times (``seconds(_:)``), the warm-up first and the heat check (more than one size) last
    /// (DeviceBenchmark.kt:58-75 `span`).
    public static func span(_ step: GpuFit.Step, index: Int, count: Int) -> ClosedRange<Double> {
        guard count > 0 else { return 0...0 }
        let warmup = seconds(.warmup)
        // The sustained check holds full load until sustainSeconds of it, then measures its passes
        let sustained = max(0, sustainSeconds - warmup - sizeSeconds * Double(count)) + seconds(.heat)
        let total = warmup + sizeSeconds * Double(count) + (count > 1 ? sustained : 0)
        let size = warmup + sizeSeconds * Double(index)
        let before: Double = switch step {
        case .warmup: 0
        case .pearl: size
        case .tide: size + seconds(.pearl)
        case .present: size + seconds(.pearl) + seconds(.tide)
        case .heat: warmup + sizeSeconds * Double(count)
        }
        let start = min(1, max(0, before / total))
        return start...min(1, max(start, (before + (step == .heat ? sustained : seconds(step))) / total))
    }

    /// How some work fits a game frame and what it takes of it, in ms; a nil `ms`: no room (DELOS Tide on a display not fast
    /// enough). `maxFps`: for a cell that does not fit, the highest frame rate offered where it would (nil: none, or not asked;
    /// DeviceBenchmark.kt:78-82 `Cell`).
    public struct Cell: Equatable, Sendable {
        public var fit: GpuFit.Fit, ms: Double?, maxFps: Int? = nil
    }

    /// One size of the result: DELOS Pearl, DELOS Tide alone and both together, in SDR, and the same in `hdr` when it was measured
    /// (DeviceBenchmark.kt:85-86 `Row`).
    public struct Row: Equatable, Sendable {
        public var size: GpuFit.Size, own: Bool, pearl: Cell, tide: Cell, both: Cell
        public var hdr: HDRRow? = nil
    }

    /// A size's HDR result (``Row/hdr``; a struct cannot hold itself, Android's `Row.hdr: Row?`).
    public struct HDRRow: Equatable, Sendable {
        public var size: GpuFit.Size, own: Bool, pearl: Cell, tide: Cell, both: Cell

        init(_ row: Row) {
            size = row.size
            own = row.own
            pearl = row.pearl
            tide = row.tide
            both = row.both
        }
    }

    /// The result's rows for the `plan`'s table sizes measured in `costs` (by key, at full speed, the chip slowing down by
    /// `slowdown` under sustained load), as a stream at `fps` with DELOS Tide at `multiplier` on a `refreshHz` display would run
    /// them, with the measured `baseMs` of a shown frame; sizes without a cost are left out. The player's own resolution is marked
    /// whether it streams in SDR or HDR (DeviceBenchmark.kt `rows`).
    public static func rows(_ plan: Plan, costs: [String: GpuFit.Cost], slowdown: GpuFit.Slowdown = .none, fps: Double, refreshHz: Double,
                            multiplier: Int, choices: [Int] = [], baseMs: (Bool) -> Double) -> [Row] {
        plan.table.compactMap { size in
            guard let cost = costs[size.key] else { return nil }
            let own = plan.own.map { $0.streamWidth == size.streamWidth && $0.streamHeight == size.streamHeight } ?? false
            // Each row carries its size's HDR result when the plan measured it (DeviceBenchmark.kt:99-101)
            let hdr = plan.hdrTable.first { $0.streamWidth == size.streamWidth && $0.streamHeight == size.streamHeight }.flatMap { high in
                costs[high.key].map {
                    HDRRow(row(high, cost: $0, slowdown: slowdown, fps: fps, refreshHz: refreshHz, multiplier: multiplier,
                               baseMs: baseMs(true), own: own, choices: choices))
                }
            }
            var result = row(size, cost: cost, slowdown: slowdown, fps: fps, refreshHz: refreshHz, multiplier: multiplier,
                             baseMs: baseMs(size.tenBit), own: own, choices: choices)
            result.hdr = hdr
            return result
        }
    }

    /// The stream frame rates the result can be shown for (owner, 2026-12-14): the common ones (DeviceBenchmark.kt:101 `FRAME_RATES`).
    static let commonFrameRates = [30, 60, 72, 90, 120, 144, 165, 240]

    /// The frame rates the result offers on a `refreshHz` display for a profile streaming at `own`: the common ones the display
    /// can show, and `own` itself, lowest first. The costs are measured once, so every one of them is shown without measuring
    /// again (DeviceBenchmark.kt:103-108 `frameRates`).
    public static func frameRates(own: Int, refreshHz: Double) -> [Int] {
        let top = Int(refreshHz.rounded())
        return Array(Set(commonFrameRates.filter { $0 <= top } + [own])).sorted()
    }

    /// One size's ``Row``. A cell that does not fit at `fps` carries the highest of `choices` where it would (``Cell/maxFps``), so
    /// the player sees what helps (owner, 2026-12-14: "No room" alone was confusing at 144 fps on a 144 Hz screen;
    /// DeviceBenchmark.kt:110-122 `row`).
    public static func row(_ size: GpuFit.Size, cost: GpuFit.Cost, slowdown: GpuFit.Slowdown = .none, fps: Double, refreshHz: Double,
                           multiplier: Int, baseMs: Double, own: Bool, choices: [Int] = []) -> Row {
        var row = measuredRow(size, cost: cost, slowdown: slowdown, fps: fps, refreshHz: refreshHz, multiplier: multiplier, baseMs: baseMs,
                              own: own)
        guard !choices.isEmpty, [row.pearl, row.tide, row.both].contains(where: { $0.fit == .tooSlow }) else { return row }
        let others = choices.sorted(by: >).map {
            (measuredRow(size, cost: cost, slowdown: slowdown, fps: Double($0), refreshHz: refreshHz, multiplier: multiplier,
                         baseMs: baseMs, own: own), $0)
        }
        func best(_ cell: Cell, _ of: (Row) -> Cell) -> Cell {
            guard cell.fit == .tooSlow else { return cell }
            var cell = cell
            cell.maxFps = others.first { of($0.0).fit != .tooSlow }?.1
            return cell
        }
        row.pearl = best(row.pearl) { $0.pearl }
        row.tide = best(row.tide) { $0.tide }
        row.both = best(row.both) { $0.both }
        return row
    }

    /// The cells at `fps`: their level from both speeds (``GpuFit/fit(full:slowed:)``), their ms at full speed (DeviceBenchmark.kt
    /// `measuredRow`).
    private static func measuredRow(_ size: GpuFit.Size, cost: GpuFit.Cost, slowdown: GpuFit.Slowdown, fps: Double, refreshHz: Double,
                                    multiplier: Int, baseMs: Double, own: Bool) -> Row {
        let frameMs = 1000 / fps
        let slowed = slowdown.apply(cost)
        func cell(_ load: (GpuFit.Cost) -> Double) -> Cell {
            let full = load(cost)
            return full.isInfinite ? Cell(fit: .tooSlow, ms: nil) : Cell(fit: GpuFit.fit(full: full, slowed: load(slowed)), ms: full * frameMs)
        }
        let room = GpuFit.tideRoom(fps: fps, refreshHz: refreshHz)
        let none = Cell(fit: .tooSlow, ms: nil)
        let pearl = cell { GpuFit.pearlLoad($0, baseMs: baseMs, fps: fps) }
        let tide = room ? cell { GpuFit.tideLoad($0, baseMs: baseMs, fps: fps, refreshHz: refreshHz, multiplier: multiplier, pearl: false) } : none
        let both = room ? cell { GpuFit.tideLoad($0, baseMs: baseMs, fps: fps, refreshHz: refreshHz, multiplier: multiplier, pearl: true) } : none
        return Row(size: size, own: own, pearl: pearl, tide: tide, both: both)
    }
}
