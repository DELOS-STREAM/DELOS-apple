import DelosData
import DelosMedia
import Foundation
import Observation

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

    /// Measures `size` unless it was measured already; nil (PyroWave) measures nothing. Cancelled while it settles, it skips.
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

    /// At start, in the background (owner, 2026-12-13; NativeSettings.kt `prewarmGpuFit`): the sizes of the current profile's
    /// stream settings and both consoles' settings are measured one at a time, so Settings shows DELOS Pearl's and DELOS Tide's
    /// result at once. A PS4 whose settings were never opened has none yet and is left to its Settings.
    func prewarm() async {
        let device = StreamDevice.current
        var sources: [StreamSettings] = []
        if let profile = ProfileStore().current?.id { sources.append(StreamSettingsStore().load(profile: profile)) }
        sources.append(PlayStationSettings(ps5: true).streamSettings)
        if UserDefaults(suiteName: "ps_settings_ps4")?.persistentDomain(forName: "ps_settings_ps4")?["list_resolution"] != nil {
            sources.append(PlayStationSettings(ps5: false).streamSettings)
        }
        for settings in sources {
            guard let size = StreamSettingsForm(settings: settings, device: device).gpuSize, GpuFitStore().cost(size) == nil else { continue }
            await run(size)
        }
    }
}
