import DelosData
import DelosMedia
import Foundation
import Observation
import os
import Synchronization

/// Runs Settings' GPU benchmark in the background (Android `rememberGpuFit`, NativeSettings.kt): sizes nothing was measured for
/// are benchmarked (``GpuBenchmark``) once the settings rest for a moment, one at a time, and stored (``GpuFitStore``); the
/// screens that read ``revision`` then grey out what does not fit. Until a measurement exists nothing is greyed out except DELOS
/// Tide without room; the rows say the graphics chip is being tested (``testing(_:)``). No benchmark runs while a stream does
/// (``gate``).
@MainActor @Observable
final class GpuFitRunner {
    static let shared = GpuFitRunner()

    /// Keeps every benchmark of this runner away from streams: the stream screen holds it while it is shown.
    let gate = GpuBenchmarkGate(rest: prewarmDelay)

    /// Grows with every finished measurement: reading it makes a screen's rows follow the results.
    private(set) var revision = 0
    @ObservationIgnored private var last: Task<Void, Never>?
    /// The sizes whose benchmark finished or could not run (NativeSettings.kt:103-104 `testing` false).
    @ObservationIgnored private var ended: Set<GpuFit.Size> = []

    /// How long the settings rest before a benchmark of newly chosen sizes runs, so stepping through resolutions measures only the one chosen
    /// (Android `GPU_BENCHMARK_SETTLE_MS`).
    static let settle: Duration = .milliseconds(600)

    /// How long after start the background benchmark waits, so it never competes with the start's own animation
    /// (Shell.kt `GPU_PREWARM_DELAY_MS`).
    static let prewarmDelay: Duration = .milliseconds(4000)

    /// Whether `size` is not measured yet and its benchmark is running or waiting its turn (NativeSettings.kt:103-104).
    func testing(_ size: GpuFit.Size?) -> Bool {
        _ = revision
        guard let size else { return false }
        return !ended.contains(size) && GpuFitStore().cost(size) == nil
    }

    /// The player scrolls a settings list: no benchmark begins meanwhile, the chip is busy with the picture.
    @ObservationIgnored var playerScrolls = false

    /// Measures `size` unless it was measured already, once the settings have rested for `rest` and no finger scrolls them; nil measures
    /// nothing. Cancelled while it waits, it skips.
    func measure(_ size: GpuFit.Size?, after rest: Duration) async {
        // One that could not be measured is not tried again at every opening
        guard let size, !ended.contains(size), GpuFitStore().cost(size) == nil else { return }
        try? await Task.sleep(for: rest)
        while playerScrolls, !Task.isCancelled { try? await Task.sleep(for: Self.settle) }
        guard !Task.isCancelled else { return }
        await run(size)
    }

    /// `size`'s cost measured off the main thread, after any benchmark before it and outside streams (``gate``), and kept
    /// (NativeSettings.kt `measureGpuFit`). A size measured meanwhile (the device benchmark) is not measured again.
    private func run(_ size: GpuFit.Size) async {
        let previous = last
        let gate = gate
        let task = Task.detached(priority: .utility) {
            await previous?.value
            guard let cost = await gate.run(abandoned: { GpuFitStore().cost(size) != nil }, { GpuBenchmark.run(size, stop: $0) })
            else { return }
            GpuFitStore().record(size, cost)
        }
        last = task
        await task.value
        ended.insert(size)
        revision += 1
    }

    /// The sizes' streams the background benchmark and the device benchmark measure: the current profile's stream settings and
    /// both consoles' settings; a PS4 whose settings were never opened has none yet and is left to its Settings.
    private static func streamSources() -> (own: StreamSettings?, consoles: [StreamSettings]) {
        let own = Profiles.stored().current.map { StreamSettingsStore().load(profile: $0.id) }
        var consoles = [PlayStationSettings(ps5: true).streamSettings]
        if UserDefaults(suiteName: "ps_settings_ps4")?.persistentDomain(forName: "ps_settings_ps4")?["list_resolution"] != nil {
            consoles.append(PlayStationSettings(ps5: false).streamSettings)
        }
        return (own, consoles)
    }

    /// The device benchmark (``DeviceBenchmark``, owner 2026-12-14; NativeSettings.kt:160-185 `runDeviceBenchmark`): the sizes of the
    /// current profile's and both consoles' settings and the resolution classes, measured in one go off the main thread, after
    /// any benchmark before it and outside streams (``gate``), and kept. `onProgress` gets, when a step starts, the share of the
    /// whole run it covers (0 to 1, ``DeviceBenchmark/span(_:index:count:)``), the step and its size on the main actor; `stop`
    /// stops it. Nil when it could not run or was stopped.
    func runDeviceBenchmark(stop: DeviceBenchmarkStop,
                            onProgress: @escaping @MainActor (ClosedRange<Double>, GpuFit.Step, GpuFit.Size) -> Void) async -> DeviceBenchmarkOutcome? {
        let device = StreamDevice.current
        let sources = Self.streamSources()
        let ownForm = sources.own.map { StreamSettingsForm(settings: $0, device: device) }
        let display = ownForm?.gpuDisplay ?? StreamSettingsForm(settings: StreamSettings(), device: device).gpuDisplay
        let own = ownForm?.gpuStream
        let consoles = sources.consoles.map { StreamSettingsForm(settings: $0, device: device).gpuStream }
        let aspect = sources.own?.text(.aspectRatio) ?? AspectRatios.native
        let plan = DeviceBenchmark.plan(display: display, own: own, others: consoles, aspect: aspect)
        let previous = last
        let gate = gate
        let task = Task.detached(priority: .userInitiated) { () -> DeviceBenchmarkOutcome? in
            await previous?.value
            let result = await gate.run(abandoned: { stop.stopped }) { streaming in
                GpuBenchmark.runAll(plan.sizes, stop: { streaming() || stop.stopped }) { step, size, index, count in
                    let span = DeviceBenchmark.span(step, index: index, count: count)
                    Task { @MainActor in onProgress(span, step, size) }
                    return !stop.stopped
                }
            }
            guard let result, !result.costs.isEmpty else { return nil }
            GpuFitStore().recordDeviceBenchmark(result.costs, slowdown: result.slowdown)
            return DeviceBenchmarkOutcome(plan: plan, display: display, stream: own, result: result)
        }
        last = Task { _ = await task.value }
        let outcome = await task.value
        revision += 1
        return outcome
    }

    /// At start, in the background (owner, 2026-12-13; NativeSettings.kt `prewarmGpuFit`): the sizes of the current profile's
    /// stream settings and both consoles' settings are measured one at a time, so Settings shows DELOS Pearl's and DELOS Tide's
    /// result at once. A PS4 whose settings were never opened has none yet and is left to its Settings.
    func prewarm() async {
        let device = StreamDevice.current
        let sources = Self.streamSources()
        for settings in [sources.own].compactMap({ $0 }) + sources.consoles {
            guard let size = StreamSettingsForm(settings: settings, device: device).gpuSize, GpuFitStore().cost(size) == nil else { continue }
            await run(size)
        }
    }
}

/// The background benchmark as one settings screen asks for it: of the sizes it opens with only once it has rested as long as the app's start
/// does (``GpuFitRunner/prewarmDelay``: it loads the graphics chip fully for some seconds, which fell into the screen's entrance and the first
/// scroll), of those the player chooses in it after ``GpuFitRunner/settle``.
@MainActor
final class GpuFitAsk {
    private var shown: GpuFit.Size?

    /// How long the benchmark of `size` waits.
    func rest(_ size: GpuFit.Size?) -> Duration {
        defer { shown = size }
        return shown == nil || shown == size ? GpuFitRunner.prewarmDelay : GpuFitRunner.settle
    }

    func measure(_ size: GpuFit.Size?) async { await GpuFitRunner.shared.measure(size, after: rest(size)) }
}

/// A finished device benchmark: what it measured (`plan`), on which `display`, for which stream (`stream`: the profile's, if
/// any), and its `result` (NativeSettings.kt:147-152 `DeviceBenchmarkOutcome`).
struct DeviceBenchmarkOutcome: Sendable {
    let plan: DeviceBenchmark.Plan
    let display: GpuDisplay
    let stream: GpuStream?
    let result: GpuFit.Result
}

/// Keeps the GPU benchmark away from streams (owner, 2026-12-14): its full load slowed a stream's DELOS Pearl and DELOS Tide, so
/// they missed refreshes. A benchmark waits while a stream runs and starts ``rest`` after the last one ended; one that runs
/// when a stream starts stops before its next pass (``GpuBenchmark/Stop``) and is measured again after the stream.
final class GpuBenchmarkGate: Sendable {
    private struct State {
        /// The streams running now (``streamStarted()``).
        var streams: Set<UUID> = []
        /// Streams started so far: a benchmark during which this grew was stopped by one.
        var started = 0
        /// Benchmarks waiting for the streams to end.
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())
    /// How long the app rests after a stream before a benchmark runs, so it never competes with the return from the stream.
    let rest: Duration

    init(rest: Duration) {
        self.rest = rest
    }

    /// A stream started: a running benchmark stops before its next pass, and none starts until ``streamEnded(_:)`` with the
    /// token this returns.
    func streamStarted() -> UUID {
        let id = UUID()
        state.withLock {
            $0.streams.insert(id)
            $0.started += 1
        }
        return id
    }

    /// The stream of `id` ended: with no other stream left the waiting benchmarks go on (after ``rest``).
    func streamEnded(_ id: UUID) {
        let waiting = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.streams.remove(id)
            guard s.streams.isEmpty else { return [] }
            defer { s.waiting.removeAll() }
            return s.waiting
        }
        for benchmark in waiting { benchmark.resume() }
    }

    /// `work`'s result once it ran with no stream running. `work` gets the stop its benchmark asks before every pass (true
    /// once a stream started); stopped by a stream (nil), it runs again after the stream. Nil when `work` gave none for
    /// another reason, or when `abandoned` says, before a run, that it is no longer wanted.
    func run<Value>(abandoned: () -> Bool = { false }, _ work: (_ stop: @escaping GpuBenchmark.Stop) -> Value?) async -> Value? {
        while true {
            // After a stream the app rests first; a stream may start again meanwhile
            if await streamsEnded() {
                try? await Task.sleep(for: rest)
                continue
            }
            if abandoned() { return nil }
            let begun = state.withLock { $0.started }
            let stop: GpuBenchmark.Stop = { [self] in state.withLock { !$0.streams.isEmpty || $0.started != begun } }
            if let result = work(stop) { return result }
            if !stop() { return nil }
        }
    }

    /// Waits until no stream runs; true when it had to wait.
    private func streamsEnded() async -> Bool {
        var waited = false
        await withCheckedContinuation { (benchmark: CheckedContinuation<Void, Never>) in
            waited = state.withLock { s in
                guard !s.streams.isEmpty else { return false }
                s.waiting.append(benchmark)
                return true
            }
            if !waited { benchmark.resume() }
        }
        return waited
    }
}

/// Stops a running device benchmark: set from the page (B, leaving), read on the benchmark's thread.
final class DeviceBenchmarkStop: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    var stopped: Bool { state.withLock { $0 } }
    func stop() { state.withLock { $0 = true } }
}
