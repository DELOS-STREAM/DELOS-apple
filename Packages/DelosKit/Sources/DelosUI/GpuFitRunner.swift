import DelosData
import DelosMedia
import Foundation
import Observation
import os

/// Runs Settings' GPU benchmark in the background (Android `rememberGpuFit`, NativeSettings.kt): sizes nothing was measured for
/// are benchmarked (``GpuBenchmark``) once the settings rest for a moment, one at a time, and stored (``GpuFitStore``); the
/// screens that read ``revision`` then grey out what does not fit. Until a measurement exists nothing is greyed out except DELOS
/// Tide without room; the rows say the graphics chip is being tested (``testing(_:)``).
@MainActor @Observable
final class GpuFitRunner {
    static let shared = GpuFitRunner()

    /// Grows with every finished measurement: reading it makes a screen's rows follow the results.
    private(set) var revision = 0
    @ObservationIgnored private var last: Task<Void, Never>?
    /// The sizes whose benchmark finished or could not run (NativeSettings.kt:103-104 `testing` false).
    @ObservationIgnored private var ended: Set<GpuFit.Size> = []

    /// How long the settings rest before a benchmark runs, so stepping through resolutions measures only the one chosen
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

    /// Measures `size` unless it was measured already; nil measures nothing. Cancelled while it settles, it skips.
    func measure(_ size: GpuFit.Size?) async {
        guard let size, GpuFitStore().cost(size) == nil else { return }
        try? await Task.sleep(for: Self.settle)
        guard !Task.isCancelled else { return }
        await run(size)
    }

    /// `size`'s cost measured now off the main thread, after any benchmark before it, and kept (NativeSettings.kt `measureGpuFit`).
    private func run(_ size: GpuFit.Size) async {
        let previous = last
        let task = Task.detached(priority: .utility) {
            await previous?.value
            let store = GpuFitStore()
            guard store.cost(size) == nil, let cost = GpuBenchmark.run(size) else { return }
            store.record(size, cost)
        }
        last = task
        await task.value
        ended.insert(size)
        revision += 1
    }

    /// The sizes' streams the background benchmark and the device benchmark measure: the current profile's stream settings and
    /// both consoles' settings; a PS4 whose settings were never opened has none yet and is left to its Settings.
    private static func streamSources() -> (own: StreamSettings?, consoles: [StreamSettings]) {
        let own = ProfileStore().current.map { StreamSettingsStore().load(profile: $0.id) }
        var consoles = [PlayStationSettings(ps5: true).streamSettings]
        if UserDefaults(suiteName: "ps_settings_ps4")?.persistentDomain(forName: "ps_settings_ps4")?["list_resolution"] != nil {
            consoles.append(PlayStationSettings(ps5: false).streamSettings)
        }
        return (own, consoles)
    }

    /// The device benchmark (``DeviceBenchmark``, owner 2026-12-14; NativeSettings.kt:160-185 `runDeviceBenchmark`): the sizes of the
    /// current profile's and both consoles' settings and the resolution classes, measured in one go off the main thread, after
    /// any benchmark before it, and kept. `onProgress` gets, when a step starts, the share of the whole run it covers (0 to 1,
    /// ``DeviceBenchmark/span(_:index:count:)``), the step and its size on the main actor; `stop` stops it. Nil when it could not
    /// run or was stopped.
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
        let task = Task.detached(priority: .userInitiated) { () -> DeviceBenchmarkOutcome? in
            await previous?.value
            guard !stop.stopped else { return nil }
            let result = GpuBenchmark.runAll(plan.sizes) { step, size, index, count in
                let span = DeviceBenchmark.span(step, index: index, count: count)
                Task { @MainActor in onProgress(span, step, size) }
                return !stop.stopped
            }
            guard let result, !result.costs.isEmpty else { return nil }
            GpuFitStore().recordDeviceBenchmark(result.costs, heat: result.heat)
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

/// A finished device benchmark: what it measured (`plan`), on which `display`, for which stream (`stream`: the profile's, if
/// any), and its `result` (NativeSettings.kt:147-152 `DeviceBenchmarkOutcome`).
struct DeviceBenchmarkOutcome: Sendable {
    let plan: DeviceBenchmark.Plan
    let display: GpuDisplay
    let stream: GpuStream?
    let result: GpuFit.Result
}

/// Stops a running device benchmark: set from the page (B, leaving), read on the benchmark's thread.
final class DeviceBenchmarkStop: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    var stopped: Bool { state.withLock { $0 } }
    func stop() { state.withLock { $0 = true } }
}
